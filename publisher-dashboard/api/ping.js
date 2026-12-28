export default async function handler(req, res) {
  if (req.method !== "POST") { res.setHeader("Allow", "POST"); return res.status(405).json({ error: "Method not allowed" }); }
  const base = (process.env.DASHBOARD_STATUS_WORKER_URL || "").replace(/\/+$/, "");
  if (!base) return res.status(503).json({ error: "Status service not configured" });
  try {
    const response = await fetch(`${base}/ping`, {
      method: "POST",
      headers: { authorization: req.headers.authorization || "" },
      cache: "no-store"
    });
    const body = await response.text();
    res.status(response.status);
    res.setHeader("Content-Type", "application/json; charset=utf-8");
    return res.send(body);
  } catch (e) {
    return res.status(502).json({ error: "Presence service unavailable", detail: String(e.message || e).slice(0, 200) });
  }
}
