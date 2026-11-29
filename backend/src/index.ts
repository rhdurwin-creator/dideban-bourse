export interface Env {
  ALLOWED_ORIGIN?: string;
}

const MOFID_BASE = "https://bv.emofid.com/gateway";
const TAVAN_SYMBOL = "توان";
const INDEX_ISIN = "IREXOVERALLINDEX";
const CACHE_MS = 30_000;
let cache: { at: number; data: unknown } | null = null;

const json = (data: unknown, status = 200, origin = "*") =>
  new Response(JSON.stringify(data, null, 2), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "access-control-allow-origin": origin,
      "access-control-allow-methods": "GET,POST,OPTIONS",
      "access-control-allow-headers": "Content-Type",
    },
  });

function rows(value: any): any[] {
  if (Array.isArray(value)) return value;
  if (Array.isArray(value?.data)) return value.data;
  if (Array.isArray(value?.result)) return value.result;
  return [];
}

async function mofid(path: string, params: Record<string, string> = {}): Promise<any> {
  const url = new URL(MOFID_BASE + path);
  for (const [key, value] of Object.entries(params)) url.searchParams.set(key, value);
  const acceptInfo = `${Date.now() * 4564567}.3094776426`;
  const response = await fetch(url, {
    headers: {
      "Accept": "application/json, text/plain, */*",
      "Accept-Language": "fa-IR,fa;q=0.9,en;q=0.8",
      "Referer": "https://bv.emofid.com/market",
      "accept-info": acceptInfo,
    },
    signal: AbortSignal.timeout(20_000),
  });
  if (!response.ok) {
    throw new Error(`Mofid gateway HTTP ${response.status} at ${path}`);
  }
  return await response.json();
}

function norm(value: unknown): string {
  return String(value ?? "")
    .replaceAll("ك", "ک")
    .replaceAll("ي", "ی")
    .replace(/[\u200c\u200f\s]/g, "")
    .toLowerCase();
}

function numeric(value: any): number | null {
  const n = Number(value);
  return value === null || value === undefined || value === "" || !Number.isFinite(n) ? null : n;
}

async function snapshot() {
  if (cache && Date.now() - cache.at < CACHE_MS) return cache.data;

  // Resolve the instrument by its Persian symbol from Mofid's public ticker catalogue.
  const tickers = rows(await mofid("/stockTickers"));
  const candidates = tickers.filter((x) =>
    norm(x?.s) === norm(TAVAN_SYMBOL) ||
    (norm(x?.n).includes(norm(TAVAN_SYMBOL)) && norm(x?.n).includes("مفید"))
  );
  const tavan = candidates.find((x) => norm(x?.s) === norm(TAVAN_SYMBOL)) ?? candidates[0];
  if (!tavan?.i) {
    throw new Error("نماد توان در فهرست عمومی نمادهای کارگزاری مفید پیدا نشد.");
  }

  const [fundRows, indexRows] = await Promise.all([
    mofid("/symbolLatest", { isin: String(tavan.i) }),
    mofid("/symbolLatest", { isin: INDEX_ISIN }),
  ]);
  const fund = rows(fundRows).find((x) => String(x?.isin ?? tavan.i) === String(tavan.i)) ?? rows(fundRows)[0];
  const index = rows(indexRows).find((x) => String(x?.isin ?? INDEX_ISIN) === INDEX_ISIN) ?? rows(indexRows)[0];
  if (!fund || !index) {
    throw new Error("پاسخ قیمت توان یا شاخص کل از کارگزاری مفید خالی بود.");
  }

  const result = {
    ok: true,
    status: "mofid_public_snapshot",
    source: "Mofid Bourse View public gateway (unofficial, no login)",
    retrievedAt: new Date().toISOString(),
    cacheTtlSeconds: 30,
    units: "Rial",
    index: {
      name: index.tickerNameFA ?? index.tickerFA ?? "شاخص کل",
      isin: index.isin ?? INDEX_ISIN,
      lastPrice: numeric(index.close),
      closingPrice: numeric(index.closing),
      previousClosing: numeric(index.previousClosing),
      changePercent: numeric(index.closeChgPer),
      lastTradeTime: index.lastTradeTime ?? null,
    },
    fund: {
      symbol: fund.tickerFA ?? tavan.s ?? TAVAN_SYMBOL,
      name: fund.tickerNameFA ?? tavan.n ?? null,
      isin: fund.isin ?? tavan.i,
      lastPrice: numeric(fund.close),
      closingPrice: numeric(fund.closing),
      previousClosing: numeric(fund.previousClosing),
      changePercent: numeric(fund.closeChgPer),
      volume: numeric(fund.volume),
      value: numeric(fund.value),
      bid: numeric(fund.bidPrice),
      ask: numeric(fund.askPrice),
      lastTradeTime: fund.lastTradeTime ?? null,
    },
    validation: {
      symbolResolvedFromMofidCatalogue: true,
      indexIdentifier: INDEX_ISIN,
      fundIdentifier: tavan.i,
      warning: "این داده تیک‌به‌تیک نیست؛ پاسخ عمومی مفید ممکن است ۳۰ تا ۶۰ ثانیه تأخیر و کش داشته باشد.",
    },
  };
  cache = { at: Date.now(), data: result };
  return result;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const origin = env.ALLOWED_ORIGIN || "*";
    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          "access-control-allow-origin": origin,
          "access-control-allow-methods": "GET,POST,OPTIONS",
          "access-control-allow-headers": "Content-Type",
          "access-control-max-age": "86400",
        },
      });
    }
    if (url.pathname === "/health" && request.method === "GET") {
      return json({ ok: true, service: "dideban-bourse-api", dataSource: "MOFID_PUBLIC_GATEWAY", version: "0.5" }, 200, origin);
    }
    if (url.pathname === "/snapshot" && request.method === "GET") {
      try {
        return json(await snapshot(), 200, origin);
      } catch (error) {
        return json({
          ok: false,
          status: "mofid_source_unavailable",
          message: "دریافت داده از درگاه عمومی کارگزاری مفید ناموفق بود.",
          diagnostics: error instanceof Error ? error.message : String(error),
          data: null,
        }, 502, origin);
      }
    }
    if (url.pathname === "/command" && request.method === "POST") {
      let body: { command?: unknown };
      try { body = await request.json() as { command?: unknown }; }
      catch { return json({ ok: false, answer: "بدنه درخواست JSON معتبر نیست." }, 400, origin); }
      if (typeof body.command !== "string" || !body.command.trim()) {
        return json({ ok: false, answer: "فرمان متنی معتبر ارسال نشده است." }, 400, origin);
      }
      return json({
        ok: false,
        status: "analysis_engine_not_configured",
        answer: "فرمان دریافت شد، اما موتور تحلیل هنوز پیاده‌سازی نشده است.",
        command: body.command.trim(),
      }, 503, origin);
    }
    return json({ ok: false, message: "مسیر موردنظر پیدا نشد." }, 404, origin);
  },
};
