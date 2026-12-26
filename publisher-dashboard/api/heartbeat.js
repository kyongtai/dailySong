import { put } from "@vercel/blob";
export default async function handler(req, res) {
  if (req.method !== "POST") { res.setHeader("Allow","POST"); return res.status(405).json({error:"Method not allowed"}); }
  const expected = process.env.DASHBOARD_AGENT_SECRET;
  const auth = req.headers.authorization || "";
  if (!expected || auth !== `Bearer ${expected}`) return res.status(401).json({error:"Unauthorized"});
  let body = req.body;
  if (typeof body === "string") { try { body = JSON.parse(body); } catch { return res.status(400).json({error:"Invalid JSON"}); } }
  if (!body || typeof body !== "object") return res.status(400).json({error:"Invalid payload"});
  const safe = {
    updatedAt: new Date().toISOString(),
    status: String(body.status || "").slice(0,500),
    stage: String(body.stage || "").slice(0,120),
    detail: String(body.detail || "").slice(0,500),
    jobTitle: String(body.jobTitle || "MORO WAVES Publisher").slice(0,160),
    progress: Math.max(0,Math.min(100,Number(body.progress)||0)),
    progressLabel: String(body.progressLabel || "").slice(0,120),
    elapsed: String(body.elapsed || "").slice(0,120),
    isRunning: !!body.isRunning,
    googleConnected: !!body.googleConnected,
    channelName: String(body.channelName || "").slice(0,160),
    lastRunAt: body.lastRunAt || null,
    nextRunAt: body.nextRunAt || null,
    tracks: Array.isArray(body.tracks) ? body.tracks.slice(0,30).map(t=>({title:String(t.title||"").slice(0,180),state:String(t.state||"").slice(0,60)})) : [],
    steps: Array.isArray(body.steps) ? body.steps.slice(0,5).map(s=>({state:String(s.state||"").slice(0,30),detail:String(s.detail||"").slice(0,180)})) : [],
    logs: Array.isArray(body.logs) ? body.logs.slice(-40).map(x=>({message:String(x.message||"").slice(0,500),time:String(x.time||"").slice(0,40)})) : []
  };
  try {
    await put("publisher/status/latest.json", JSON.stringify(safe), {access:"private", addRandomSuffix:false, allowOverwrite:true, contentType:"application/json"});
    return res.status(200).json({ok:true,updatedAt:safe.updatedAt});
  } catch (e) { return res.status(500).json({error:"Status storage failed",detail:String(e.message||e).slice(0,200)}); }
}
