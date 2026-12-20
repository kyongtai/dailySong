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
  let fixed = "", inString = false;
  for (let i = 0; i < cleaned.length; i++) {
    const ch = cleaned[i];
    if (!inString) { if (ch === '"') inString = true; fixed += ch; continue; }
    if (ch.charCodeAt(0) === 92) {
      const next = cleaned[i + 1];
      if (next && ['"', String.fromCharCode(92), '/', 'b', 'f', 'n', 'r', 't', 'u'].includes(next)) { fixed += ch + next; i++; }
      else fixed += String.fromCharCode(92) + String.fromCharCode(92);
      continue;
    }
    if (ch === '"') inString = false;
    fixed += ch;
  }
  try { return JSON.parse(fixed); }
  catch (error) { throw new Error("Gemini 가사 응답의 JSON 형식이 올바르지 않습니다. 다시 생성해 주세요. (" + error.message + ")"); }
}
export default async function handler(req,res) {
  if (req.method !== "POST") { res.setHeader("Allow","POST"); return res.status(405).json({error:"POST 요청만 허용됩니다."}); }
  const nowMs=Date.now(), ip=String(req.headers["x-forwarded-for"]||"unknown").split(",")[0].trim();
  globalThis.__lyricsRateLimit=globalThis.__lyricsRateLimit||new Map();
  const previous=globalThis.__lyricsRateLimit.get(ip)||[], recent=previous.filter(t=>nowMs-t<10*60*1000);
  if(recent.length>=5) return res.status(429).json({error:"요청이 너무 많습니다. 10분 뒤 다시 시도하세요."});
  recent.push(nowMs); globalThis.__lyricsRateLimit.set(ip,recent);
  const key=process.env.GEMINI_API_KEY;
  if(!key) return res.status(503).json({error:"Vercel 환경변수 GEMINI_API_KEY가 설정되지 않았습니다."});
  const now=new Date(), parts=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Seoul",year:"numeric",month:"2-digit",day:"2-digit"}).formatToParts(now);
  const p=Object.fromEntries(parts.map(x=>[x.type,x.value])), today=p.year+"-"+p.month+"-"+p.day;
  const weekdayIndex=new Date(today+"T00:00:00+09:00").getDay(), weekday=["Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday"][weekdayIndex];
  const season=seasonForKorea(Number(p.month));
  const themes=["small everyday victories and personal routines","unexpected friendship and human connection","freedom, independence, and choosing your own path","playful humor and an ordinary day gone sideways","travel, movement, and unfamiliar places","memory, family stories, and the passage of time","creative ambition and the courage to begin","quiet observations of strangers and city life","reconciliation, forgiveness, and rebuilding trust","curiosity, discovery, and trying something new","work-life balance and reclaiming personal time","confidence after a setback","a chance encounter that changes a perspective","simple pleasures, food, and shared moments","the tension between expectations and authenticity","community, kindness, and helping someone","a humorous inner monologue","nature and the changing world beyond the window","nostalgia without heartbreak or romantic longing","an imaginative, slightly surreal slice of daily life"];
  const dayOfYear=Math.floor((Date.UTC(Number(p.year),Number(p.month)-1,Number(p.day))-Date.UTC(Number(p.year),0,1))/86400000)+1;
  const dailyTheme=themes[(dayOfYear-1)%themes.length];
  const prompt = "오늘 날짜는 "+today+" ("+weekday+"), 한국 기준 계절은 "+season+"이야.\n"+
"오늘의 핵심 주제 방향은 '"+dailyTheme+"'이야. 이 주제를 구체적인 인물, 상황, 갈등, 변화가 있는 독창적인 이야기로 발전시켜.\n"+
"창작 참고 장소는 "+PLACE+"지만, 장소를 노래의 중심 소재로 삼을 필요는 없어. 장소는 이야기에 자연스럽게 어울릴 때만 활용해.\n"+
"계절은 지정된 값을 그대로 사용하고, 설정·이미지·감정·악기 중 1~2곳에 자연스럽게 반영해. 계절을 억지로 강조하거나 상투적인 계절 이미지로 채우지 마.\n"+
"외부 검색이나 Google Search 도구를 사용하지 마. 실제 날씨를 확인했다고 주장하거나 기온·강수량 등 수치를 지어내지 마. weather에는 실시간 날씨 검색 생략, 계절감 기반이라고 표시해.\n\n"+
"조건:\n- 원문 가사 언어: "+LANG+". 한 곡 전체를 완성하고, 원문 가사의 의미·정서·운율 흐름을 살린 자연스러운 한국어 번역도 함께 작성해. 번역은 요약하지 말고 모든 구절과 구조 태그를 빠짐없이 옮겨.\n"+
"- 원문과 번역은 동일한 섹션 순서와 줄 구성을 최대한 유지해. 번역문에 영어 원문을 섞지 말고, 고유명사·애드리브 등 필요한 경우만 예외로 해.\n"+
"- 매일 다른 장르·분위기·템포·악기를 선택해. 사랑·이별·외로움·도시의 밤으로 쉽게 회귀하지 말고, 제목만 바꾼 채 같은 이야기를 반복하지 마.\n"+
"- MORO 방향: Soul, Jazz, Lo-fi Hop, Groove Pop을 다양하게 조합하고 필요하면 자연스러운 랩 파트도 넣어.\n"+
"- 곡 제목은 매번 독창적이고 기억하기 쉽게 만들어. 도시명·지역명(예: Busan)을 제목 앞에 습관적으로 붙이지 마.\n"+
"- [Verse 1] [Pre-Chorus] [Chorus] [Verse 2] [Bridge] [Final Chorus] 등 구조 태그를 사용해 2~3분 분량으로 작성해.\n"+
"- 기존 곡 가사나 실존 아티스트 이름은 쓰지 마. style은 영어 태그로 장르, 분위기, BPM, 악기, 보컬 스타일을 200자 이내로 작성해.\n"+
"JSON 객체만 출력해: {\\"season\\":\\"계절\\",\\"weather\\":\\"날씨 요약\\",\\"title\\":\\"곡 제목\\",\\"mood\\":\\"분위기\\",\\"style\\":\\"English style tags\\",\\"lyrics\\":\\"원문 전체 가사\\",\\"korean_translation\\":\\"원문 전체의 자연스러운 한국어 번역\\"}";
  try {
    const response=await fetch("https://generativelanguage.googleapis.com/v1beta/models/"+encodeURIComponent(MODEL)+":generateContent",{method:"POST",headers:{"x-goog-api-key":key,"Content-Type":"application/json"},body:JSON.stringify({contents:[{role:"user",parts:[{text:prompt}]}],generationConfig:{temperature:0.9,maxOutputTokens:8000,responseMimeType:"application/json"}})});
    const body=await response.json();
    if(!response.ok) return res.status(response.status>=500?502:response.status).json({error:(body&&body.error&&body.error.message)||("Gemini API 오류 (HTTP "+response.status+")")});
    const raw=(body.candidates&&body.candidates[0]&&body.candidates[0].content&&body.candidates[0].content.parts||[]).map(x=>x.text||"").join("\n");
    if(!raw.trim()) throw new Error("Gemini 응답에 텍스트가 없습니다.");
    const concept=parseJson(raw);
    for(const field of ["title","style","lyrics","korean_translation"]) if(!String(concept[field]||"").trim()) throw new Error("생성 결과에 "+field+"가 없습니다.");
    return res.status(200).json({date:today,title:concept.title,mood:concept.mood||"",style:concept.style,lyrics:concept.lyrics,korean_translation:concept.korean_translation});
  } catch(error) { return res.status(500).json({error:error.message||"가사 생성에 실패했습니다."}); }
}