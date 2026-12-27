export default async function handler(req, res) {
  if (req.method !== "GET") { res.setHeader("Allow", "GET"); return res.status(405).json({ error: "Method not allowed" }); }
  res.setHeader("Cache-Control", "no-store, max-age=0");
  const base = (process.env.DASHBOARD_STATUS_WORKER_URL || "").replace(/\/+$/, "");
  if (!base) return res.status(503).json({ error: "Status service not configured", detail: "DASHBOARD_STATUS_WORKER_URL is missing" });
  try {
    const response = await fetch(`${base}/status`, { headers: { accept: "application/json" }, cache: "no-store" });
    const text = await response.text();
    res.status(response.status);
    res.setHeader("Content-Type", "application/json; charset=utf-8");
    return res.send(text);
  } catch (e) {
    return res.status(502).json({ error: "Status service unavailable", detail: String(e.message || e).slice(0, 200) });
  }
}
