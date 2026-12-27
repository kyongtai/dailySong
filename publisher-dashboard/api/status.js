import { list, get } from "@vercel/blob";
export default async function handler(req, res) {
  if (req.method !== "GET") { res.setHeader("Allow","GET"); return res.status(405).json({error:"Method not allowed"}); }
  res.setHeader("Cache-Control","no-store, max-age=0");
  try {
    const found = await list({prefix:"publisher/status/latest.json"});
    if (!found.blobs || !found.blobs.length) return res.status(200).json({status:{macOnline:false,status:"Mac 연결 대기",progress:0,tracks:[],steps:[],logs:[]}});
    const item = found.blobs.sort((a,b)=>new Date(b.uploadedAt)-new Date(a.uploadedAt))[0];
    const result = await get(item.url,{access:"private"});
    if (!result || !result.stream) return res.status(200).json({status:{macOnline:false,status:"상태 데이터 없음",progress:0}});
    const text = await new Response(result.stream).text();
    const status = JSON.parse(text);
    const age = Date.now() - new Date(status.updatedAt).getTime();
    status.macOnline = Number.isFinite(age) && age < 35 * 60 * 1000;
    return res.status(200).json({status});
  } catch (e) { return res.status(500).json({error:"Status unavailable",detail:String(e.message||e).slice(0,200)}); }
}
