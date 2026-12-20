const MODEL = process.env.GEMINI_MODEL || "gemini-3.5-flash-lite";
const PLACE = process.env.SONG_PLACE || "부산";
const LANG = process.env.SONG_LANG || "영어";
function seasonForKorea(month) { if ([3,4,5].includes(month)) return "Spring"; if ([6,7,8].includes(month)) return "Summer"; if ([9,10,11].includes(month)) return "Autumn"; return "Winter"; }
function parseJson(raw) {
  const tick = String.fromCharCode(96);
  let cleaned = String(raw || "").trim()
    .replace(new RegExp("^\\s*" + tick + "{3}(?:json)?\\s*", "i"), "")
    .replace(new RegExp("\\s*" + tick + "{3}\\s*$"), "");
  const start = cleaned.indexOf("{");
  const end = cleaned.lastIndexOf("}");
  if (start < 0 || end <= start) throw new Error("Gemini 응답에서 JSON을 찾지 못했습니다.");
  cleaned = cleaned.slice(start, end + 1);

  // Gemini가 문자열 안의 잘못된 역슬래시 이스케이프를 반환한 경우 보정.
  let fixed = "", inString = false;
  for (let i = 0; i < cleaned.length; i++) {
    const ch = cleaned[i];
    if (!inString) {
      if (ch === '"') inString = true;
      fixed += ch;
      continue;
    }
    if (ch.charCodeAt(0) === 92) {
      const next = cleaned[i + 1];
      if (next && ['"', String.fromCharCode(92), '/', 'b', 'f', 'n', 'r', 't', 'u'].includes(next)) {
        fixed += ch + next;
        i++;
      } else {
        fixed += String.fromCharCode(92) + String.fromCharCode(92);
      }
      continue;
    }
    if (ch === '"') inString = false;
    fixed += ch;
  }
  try { return JSON.parse(fixed); }
  catch (error) {
    throw new Error("Gemini 가사 응답의 JSON 형식이 올바르지 않습니다. 다시 생성해 주세요. (" + error.message + ")");
  }
}
export default async function handler(req,res) {
  if (req.method !== "POST") { res.setHeader("Allow","POST"); return res.status(405).json({error:"POST 요청만 허용됩니다."}); }
  // Lightweight per-instance throttling to reduce accidental repeated requests.
  const nowMs=Date.now();
  const ip=String(req.headers["x-forwarded-for"]||"unknown").split(",")[0].trim();
  globalThis.__lyricsRateLimit=globalThis.__lyricsRateLimit||new Map();
  const previous=globalThis.__lyricsRateLimit.get(ip)||[];
  const recent=previous.filter(t=>nowMs-t<10*60*1000);
  if(recent.length>=5) return res.status(429).json({error:"요청이 너무 많습니다. 10분 뒤 다시 시도하세요."});
  recent.push(nowMs);
  globalThis.__lyricsRateLimit.set(ip,recent);
  const key=process.env.GEMINI_API_KEY;
  if(!key) return res.status(503).json({error:"Vercel 환경변수 GEMINI_API_KEY가 설정되지 않았습니다."});
  const now=new Date();
  const parts=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Seoul",year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(now);
  const p=Object.fromEntries(parts.map(x=>[x.type,x.value]));
  const today=p.year+"-"+p.month+"-"+p.day;
  const weekdayIndex=new Date(today+"T00:00:00+09:00").getDay();
  const weekday=["Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday"][weekdayIndex];
  const season=seasonForKorea(Number(p.month));
  const themes=["small everyday victories and personal routines","unexpected friendship and human connection","freedom, independence, and choosing your own path","playful humor and an ordinary day gone sideways","travel, movement, and unfamiliar places","memory, family stories, and the passage of time","creative ambition and the courage to begin","quiet observations of strangers and city life","reconciliation, forgiveness, and rebuilding trust","curiosity, discovery, and trying something new","work-life balance and reclaiming personal time","confidence after a setback","a chance encounter that changes a perspective","simple pleasures, food, and shared moments","the tension between expectations and authenticity","community, kindness, and helping someone","a humorous inner monologue","nature and the changing world beyond the window","nostalgia without heartbreak or romantic longing","an imaginative, slightly surreal slice of daily life"];
  const dayOfYear=Math.floor((Date.UTC(Number(p.year),Number(p.month)-1,Number(p.day))-Date.UTC(Number(p.year),0,1))/86400000)+1;
  const dailyTheme=themes[(dayOfYear-1)%themes.length];
  const prompt = "오늘 날짜는 "+today+" ("+weekday+"), 한국 기준 계절은 "+season+"이야.\n"+
"창작 참고 장소는 "+PLACE+"지만, 장소를 노래의 중심 소재로 삼을 필요는 없어. 장소는 이야기에 자연스럽게 어울릴 때만 활용해.\n"+
"계절은 위에 지정된 값을 그대로 사용하고 임의로 바꾸지 마. 외부 검색이나 Google Search 도구를 사용하지 마. 실제 날씨를 확인했다고 주장하거나 기온·강수량 등 수치를 지어내지 마.\n"+
"오늘의 날짜와 계절감을 바탕으로 완전히 새로운 오리지널 노래를 기획해. weather에는 실시간 날씨 검색 생략, 계절감 기반이라고 표시해.\n\n"+
"조건:\n- 가사 언어: "+LANG+". 날씨를 단순 나열하지 말고 감정과 이야기로 풀어줘.\n"+
"- 매일 다른 장르·분위기·템포·악기를 선택해. 최근 곡과 비슷한 콘셉트나 제목 패턴을 반복하지 마.\n"+
"- MORO 방향: Soul, Jazz, Lo-fi Hop, Groove Pop을 다양하게 조합하고 필요하면 자연스러운 랩 파트도 넣어.\n"+
"- 곡 제목은 매번 독창적이고 기억하기 쉽게 만들어. 도시명·지역명(예: Busan)을 제목 앞에 습관적으로 붙이지 마. 장소가 곡의 핵심 이야기일 때만 제목에 포함해.\n"+
"- [Verse 1] [Pre-Chorus] [Chorus] [Verse 2] [Bridge] [Final Chorus] 등 구조 태그를 사용해 2~3분 분량으로 작성해.\n"+
"- 기존 곡 가사나 실존 아티스트 이름은 쓰지 마. style은 영어 태그로 장르, 분위기, BPM, 악기, 보컬 스타일을 200자 이내로 작성해.\n"+
"JSON 객체만 출력해: {\"season\":\"계절\",\"weather\":\"날씨 요약\",\"title\":\"곡 제목\",\"mood\":\"분위기\",\"style\":\"English style tags\",\"lyrics\":\"[Verse 1]\\n가사\\n[Chorus]\\n가사\"}";
  try {
    const response=await fetch("https://generativelanguage.googleapis.com/v1beta/models/"+encodeURIComponent(MODEL)+":generateContent",{method:"POST",headers:{"x-goog-api-key":key,"Content-Type":"application/json"},body:JSON.stringify({contents:[{role:"user",parts:[{text:prompt}]}],generationConfig:{temperature:0.9,maxOutputTokens:5000,responseMimeType:"application/json"}})});
    const body=await response.json();
    if(!response.ok) return res.status(response.status>=500?502:response.status).json({error:(body&&body.error&&body.error.message)||("Gemini API 오류 (HTTP "+response.status+")")});
    const raw=(body.candidates&&body.candidates[0]&&body.candidates[0].content&&body.candidates[0].content.parts||[]).map(x=>x.text||"").join("\n");
    if(!raw.trim()) throw new Error("Gemini 응답에 텍스트가 없습니다.");
    const concept=parseJson(raw);
    for(const field of ["title","style","lyrics"]) if(!String(concept[field]||"").trim()) throw new Error("생성 결과에 "+field+"가 없습니다.");
    return res.status(200).json({date:today,title:concept.title,mood:concept.mood||"",style:concept.style,lyrics:concept.lyrics});
  } catch(error) { return res.status(500).json({error:error.message||"가사 생성에 실패했습니다."}); }
}