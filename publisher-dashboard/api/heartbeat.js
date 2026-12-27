export default async function handler(req, res) {
  if (req.method !== "POST") { res.setHeader("Allow", "POST"); return res.status(405).json({ error: "Method not allowed" }); }
  const base = (process.env.DASHBOARD_STATUS_WORKER_URL || "").replace(/\/+$/, "");
  if (!base) return res.status(503).json({ error: "Status service not configured", detail: "DASHBOARD_STATUS_WORKER_URL is missing" });
  let body = req.body;
  if (typeof body === "string") { try { body = JSON.parse(body); } catch { return res.status(400).json({ error: "Invalid JSON" }); } }
  if (!body || typeof body !== "object" || Array.isArray(body)) return res.status(400).json({ error: "Invalid payload" });
  try {
    const response = await fetch(`${base}/heartbeat`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        authorization: req.headers.authorization || ""
      },
      body: JSON.stringify(body),
      cache: "no-store"
    });
    const text = await response.text();
    res.status(response.status);
    res.setHeader("Content-Type", "application/json; charset=utf-8");
    return res.send(text);
  } catch (e) {
    return res.status(502).json({ error: "Status service unavailable", detail: String(e.message || e).slice(0, 200) });
  }
}
