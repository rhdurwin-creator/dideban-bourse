export interface Env {
  ALLOWED_ORIGIN?: string;
}

const API_BASE = "https://cdn.tsetmc.com/api";
const TAVAN_INSCODE = "41927452991671109";
const USER_AGENT = "Mozilla/5.0 (compatible; DidebanBourse/0.4; +https://github.com/rhdurwin-creator/dideban-bourse)";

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

type TsetmcResult = { ok: true; status: number; payload: any } |
  { ok: false; status: number; error: string };

async function fetchTsetmc(path: string): Promise<TsetmcResult> {
  try {
    const response = await fetch(`${API_BASE}${path}`, {
      headers: {
        "accept": "application/json",
        "user-agent": USER_AGENT,
        "referer": "https://www.tsetmc.com/",
      },
      signal: AbortSignal.timeout(15000),
    });
    if (!response.ok) return { ok: false, status: response.status, error: `HTTP ${response.status}` };
    const payload = await response.json() as any;
    return { ok: true, status: response.status, payload };
  } catch (error) {
    return {
      ok: false,
      status: 0,
      error: error instanceof Error ? error.message : String(error),
    };
  }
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
      return json({ ok: true, service: "dideban-bourse-api", dataSource: "TSETMC_CDN_REST", version: "0.4" }, 200, origin);
    }

    if (url.pathname === "/snapshot" && request.method === "GET") {
      const [indices, tavanQuote] = await Promise.all([
        fetchTsetmc("/Index/GetIndexB1LastAll/SelectedIndexes/1"),
        fetchTsetmc(`/ClosingPrice/GetClosingPriceInfo/${TAVAN_INSCODE}`),
      ]);

      if (!indices.ok || !tavanQuote.ok) {
        return json({
          ok: false,
          status: "market_source_unavailable",
          message: "دریافت داده از وب‌سرویس TSETMC ناموفق بود.",
          diagnostics: {
            indices: indices.ok ? { httpStatus: indices.status } : { httpStatus: indices.status, error: indices.error },
            fundQuote: tavanQuote.ok ? { httpStatus: tavanQuote.status } : { httpStatus: tavanQuote.status, error: tavanQuote.error },
          },
          data: null,
        }, 502, origin);
      }

      const indexRows = Array.isArray(indices.payload?.indexB1) ? indices.payload.indexB1 : [];
      const totalIndex = indexRows.find((x: any) =>
        String(x.lVal30 || "").replace(/\s/g, "").includes("شاخصکل")
      );
      const quote = tavanQuote.payload?.closingPriceInfo ?? tavanQuote.payload;

      if (!totalIndex || !quote || typeof quote !== "object" ||
          typeof quote.pClosing !== "number" || typeof quote.pDrCotVal !== "number") {
        return json({
          ok: false,
          status: "source_schema_unresolved",
          message: "پاسخ منبع دریافت شد، اما ساختار شاخص کل یا قیمت صندوق توان معتبر نبود.",
          diagnostics: {
            indexRows: indexRows.length,
            totalIndexFound: Boolean(totalIndex),
            quoteFound: Boolean(quote),
            quoteFields: quote && typeof quote === "object" ? Object.keys(quote) : [],
          },
          data: null,
        }, 502, origin);
      }

      return json({
        ok: true,
        status: "live_source_response",
        source: "TSETMC CDN REST (public, undocumented endpoints)",
        retrievedAt: new Date().toISOString(),
        data: {
          index: {
            name: totalIndex.lVal30,
            value: totalIndex.xDrNivJIdx004,
            change: totalIndex.indexChange,
            changePercent: totalIndex.xVarIdxJRfV,
            high: totalIndex.xPhNivJIdx004,
            low: totalIndex.xPbNivJIdx004,
            updateTime: totalIndex.hEven,
          },
          fund: {
            symbol: "توان",
            name: "صندوق سرمایه‌گذاری اهرمی توان مفید",
            insCode: TAVAN_INSCODE,
            quote: {
              lastPrice: quote.pDrCotVal,
              closingPrice: quote.pClosing,
              yesterdayPrice: quote.priceYesterday,
              priceChange: quote.priceChange,
              low: quote.priceMin,
              high: quote.priceMax,
              firstPrice: quote.priceFirst,
              tradeCount: quote.zTotTran,
              tradedVolume: quote.qTotTran5J,
              tradedValue: quote.qTotCap,
              marketDate: quote.finalLastDate ?? quote.dEven,
              lastTradeTime: quote.lastHEven ?? quote.hEven,
              marketStatus: quote.instrumentState?.cEtavalTitle ?? null,
              responseInstrumentCode: quote.insCode ?? null,
              instrumentCodeMatches: String(quote.insCode ?? "") === TAVAN_INSCODE,
            },
          },
        },
        limitations: [
          "این endpointها مستند رسمی و دارای تضمین پایداری نیستند.",
          "کد نماد توان برای حذف درخواست جست‌وجوی کند، ثابت تنظیم شده است.",
          "زمان واکشی سرور با زمان آخرین معامله یکسان نیست.",
          "تطبیق کد نماد داخل پاسخ قیمت باید در پایش بعدی کنترل شود.",
        ],
      }, 200, origin);
    }

    if (url.pathname === "/command" && request.method === "POST") {
      let body: { command?: unknown };
      try {
        body = await request.json() as { command?: unknown };
      } catch {
        return json({ ok: false, answer: "بدنه درخواست JSON معتبر نیست." }, 400, origin);
      }
      if (typeof body.command !== "string" || !body.command.trim()) {
        return json({ ok: false, answer: "فرمان متنی معتبر ارسال نشده است." }, 400, origin);
      }
      return json({
        ok: false,
        status: "analysis_engine_not_configured",
        answer: "فرمان دریافت شد، اما موتور تحلیل هنوز پیاده‌سازی نشده است.",
        command: body.command.trim()
      }, 503, origin);
    }

    return json({ ok: false, message: "مسیر موردنظر پیدا نشد." }, 404, origin);
  },
};
