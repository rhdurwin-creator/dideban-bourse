export interface Env {
  MARKET_DATA_URL?: string;
  ALLOWED_ORIGIN?: string;
}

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
      return json({ ok: true, service: "dideban-bourse-api", dataSourceConfigured: Boolean(env.MARKET_DATA_URL) }, 200, origin);
    }

    if (url.pathname === "/snapshot" && request.method === "GET") {
      if (!env.MARKET_DATA_URL) {
        return json({
          ok: false,
          status: "data_source_not_configured",
          message: "منبع داده بازار هنوز پیکربندی نشده است؛ هیچ داده‌ای ساختگی نمایش داده نمی‌شود.",
          asOf: null,
          data: null
        }, 503, origin);
      }

      try {
        const upstream = await fetch(env.MARKET_DATA_URL, {
          headers: { "accept": "application/json" },
          cf: { cacheTtl: 30, cacheEverything: true },
        });
        if (!upstream.ok) {
          return json({ ok: false, status: "upstream_error", upstreamStatus: upstream.status, data: null }, 502, origin);
        }
        const payload: unknown = await upstream.json();
        return json({
          ok: true,
          status: "source_response",
          source: "configured_public_feed",
          retrievedAt: new Date().toISOString(),
          data: payload
        }, 200, origin);
      } catch {
        return json({ ok: false, status: "upstream_unavailable", message: "دریافت داده از منبع بازار ناموفق بود.", data: null }, 502, origin);
      }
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
        answer: "فرمان دریافت شد، اما تا زمان اتصال منبع داده معتبر و پیاده‌سازی موتور تحلیل، تحلیل واقعی ارائه نمی‌شود.",
        command: body.command.trim()
      }, 503, origin);
    }

    return json({ ok: false, message: "مسیر موردنظر پیدا نشد." }, 404, origin);
  },
};
