#!/usr/bin/env python3
"""Gemini creates the daily song concept and lyrics; ACE-Step generates the MP3."""
import argparse
import difflib
import json
import logging
import os
import re
import subprocess
import sys
import time
from datetime import date, datetime
from zoneinfo import ZoneInfo
from pathlib import Path

import requests

PLACE = os.getenv("SONG_PLACE", "부산")
LANG = os.getenv("SONG_LANG", "영어")
OUT_DIR = Path(os.getenv("SONG_OUT_DIR", str(Path(__file__).resolve().parent / "songs"))).expanduser()
GEMINI_MODEL = os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite")
GEMINI_API_BASE = "https://generativelanguage.googleapis.com/v1beta/models"
ACESTEP_URL = os.getenv("ACESTEP_URL", "http://127.0.0.1:8001")
ACESTEP_MODEL = os.getenv("ACESTEP_MODEL", "acestep-v15-turbo")
ACESTEP_POLL_SECONDS = 20
ACESTEP_MAX_POLLS = 720  # up to 4 hours

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("daily_song")


def _extract_json(text: str) -> dict:
    text = text.strip()
    text = re.sub(r"^\s*```(?:json)?\s*|\s*```\s*$", "", text, flags=re.IGNORECASE)
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        start, end = text.find("{"), text.rfind("}")
        if start < 0 or end <= start:
            raise ValueError("Gemini 응답에서 JSON 객체를 찾지 못했습니다.")
        return json.loads(text[start:end + 1])


def get_korean_season(today: date) -> str:
    """Return a deterministic four-season label using Korea's calendar months."""
    month = today.month
    if month in (3, 4, 5):
        return "Spring"
    if month in (6, 7, 8):
        return "Summer"
    if month in (9, 10, 11):
        return "Autumn"
    return "Winter"


# Rotating daily topic directions keep adjacent songs from defaulting to the same story.
THEME_ROTATION = [
    "small everyday victories and personal routines",
    "unexpected friendship and human connection",
    "freedom, independence, and choosing your own path",
    "playful humor and an ordinary day gone sideways",
    "travel, movement, and unfamiliar places",
    "memory, family stories, and the passage of time",
    "creative ambition and the courage to begin",
    "quiet observations of strangers and city life",
    "reconciliation, forgiveness, and rebuilding trust",
    "curiosity, discovery, and trying something new",
    "work-life balance and reclaiming personal time",
    "confidence after a setback",
    "a chance encounter that changes a perspective",
    "simple pleasures, food, and shared moments",
    "the tension between expectations and authenticity",
    "community, kindness, and helping someone",
    "a humorous inner monologue",
    "nature and the changing world beyond the window",
    "nostalgia without heartbreak or romantic longing",
    "an imaginative, slightly surreal slice of daily life"
]


def get_daily_theme(today: date) -> str:
    return THEME_ROTATION[(today.timetuple().tm_yday - 1) % len(THEME_ROTATION)]


# 1. Gemini: concept and lyrics (no Google Search)
def record_gemini_usage(result: dict) -> None:
    """Persist aggregate Gemini usage for the desktop dashboard."""
    usage_file = Path(__file__).resolve().parent / "logs" / "gemini-usage.json"
    usage_file.parent.mkdir(parents=True, exist_ok=True)
    try:
        current = json.loads(usage_file.read_text(encoding="utf-8")) if usage_file.exists() else {}
    except (OSError, json.JSONDecodeError):
        current = {}
    now = datetime.now(ZoneInfo("Asia/Seoul"))
    month_key = now.strftime("%Y-%m")
    meta = result.get("usageMetadata") or {}
    prompt_tokens = int(meta.get("promptTokenCount", 0))
    candidate_tokens = int(meta.get("candidatesTokenCount", 0))

    # Lifetime totals are never reset. Only the monthly counters roll over in Korea time.
    current["requests"] = int(current.get("requests", 0)) + 1
    current["promptTokens"] = int(current.get("promptTokens", 0)) + prompt_tokens
    current["candidateTokens"] = int(current.get("candidateTokens", 0)) + candidate_tokens

    if current.get("monthlyMonth") != month_key:
        current["monthlyMonth"] = month_key
        current["monthlyRequests"] = 0
        current["monthlyPromptTokens"] = 0
        current["monthlyCandidateTokens"] = 0

    current["monthlyRequests"] = int(current.get("monthlyRequests", 0)) + 1
    current["monthlyPromptTokens"] = int(current.get("monthlyPromptTokens", 0)) + prompt_tokens
    current["monthlyCandidateTokens"] = int(current.get("monthlyCandidateTokens", 0)) + candidate_tokens
    current["lastRequest"] = now.strftime("%Y-%m-%d %H:%M:%S")
    usage_file.write_text(json.dumps(current, ensure_ascii=False, indent=2), encoding="utf-8")


def make_concept(today: date, used_titles: list[str] | None = None) -> dict:
    used_titles = list(used_titles or [])
    api_key = os.environ.get("GEMINI_API_KEY")
    if not api_key:
        raise RuntimeError(
            f"GEMINI_API_KEY 환경변수가 설정되지 않았습니다. 요청 예정 모델: {GEMINI_MODEL}"
        )

    endpoint = f"{GEMINI_API_BASE}/{GEMINI_MODEL}:generateContent"
    season = get_korean_season(today)
    daily_theme = get_daily_theme(today)
    log.info("Gemini 요청 설정: model=%s | endpoint=%s | season=%s | theme=%s", GEMINI_MODEL, endpoint, season, daily_theme)

    prompt = f"""오늘 날짜는 {today.isoformat()} ({today.strftime('%A')}), 한국 기준 계절은 {season}이야.
오늘의 핵심 주제 방향은 "{daily_theme}"이야. 이 주제를 구체적인 인물, 장소 또는 사물, 상황, 작은 갈등, 변화가 있는 독창적인 이야기로 발전시켜.
창작 참고 장소는 {PLACE}지만, 이야기와 자연스럽게 어울릴 때만 사용해. 모든 곡을 부산이나 도시 이야기로 만들지 마.
계절은 {season}으로 고정해. 설정·이미지·감정·악기 중 한두 요소에만 자연스럽게 반영하고, 계절과 직접 관련 없는 이야기도 허용해.
외부 검색이나 Google Search를 사용하지 마. 실시간 날씨를 확인했다고 주장하거나 기온·강수량을 지어내지 마. weather에는 "실시간 날씨 검색 생략, 계절감 기반"이라고 표시해.

작곡 및 가사 조건:
- 가사 언어는 {LANG}이야. 2~3분 분량의 완성된 노래로 작성해.
- 주제 문장을 그대로 반복하지 말고, 듣는 사람이 장면을 떠올릴 수 있도록 구체적인 행동·대화·소품·감각적 디테일을 넣어.
- 가사에 시작과 변화가 있어야 해. Verse에서는 상황을 보여주고, Chorus에서는 핵심 감정이나 메시지를 선명하게 만들고, Bridge에서는 관점이나 에너지를 전환해.
- 매번 다른 정서와 에너지(유쾌함, 장난스러움, 자신감, 따뜻함, 낙관, 여유, 호기심 등)를 선택해. 사랑·이별·외로움·도시의 밤을 기본값처럼 사용하지 마.
- 흔한 문구, 추상적인 감정 설명, 의미 없는 라임으로 줄을 채우지 마. 제목만 바꾸고 이전 곡과 같은 이야기나 후렴을 재사용하지 마.
- 제목은 짧고 독창적이며 노래의 핵심 장면이나 반전을 담아. "Busan" 같은 도시명이나 지역명을 습관적으로 제목 앞에 붙이지 말고, 이야기의 핵심일 때만 사용해.
- 오늘 이미 만든 곡들과는 제목뿐 아니라 인물, 사건, 장소, 전개, 후렴의 핵심 문장까지 확실히 다르게 만들어. 같은 주제를 다루더라도 완전히 다른 구체적 상황과 이야기로 써.
- 기존 곡의 제목이나 후렴 문구를 변형해 재사용하지 마. 제목만 바꾸는 식의 반복도 금지해.
- MORO의 음악 방향인 Soul, Jazz, Lo-fi Hop, Groove Pop을 매번 다르게 조합해. BPM·그루브·악기·보컬 톤도 주제와 정서에 맞게 선택해.
- 랩은 이야기에 도움이 될 때만 자연스럽게 포함하고, 매번 억지로 넣지 마.
- [Verse 1], [Pre-Chorus], [Chorus], [Verse 2], [Bridge], [Final Chorus] 등의 구조 태그를 사용하되, 곡에 맞게 구성을 변주해.
- 기존 곡의 가사나 실존 아티스트 이름을 쓰지 마.
- style은 영어로 장르, 분위기, BPM, 주요 악기, 보컬 스타일을 포함해 200자 이내로 작성해.

JSON 객체만 출력해. 필수 키는 season, weather, title, mood, style, lyrics야.
lyrics 값에는 구조 태그를 포함한 전체 가사를 넣어."""

    last_error = None
    max_attempts = 4
    api_failures = 0
    for attempt in range(1, max_attempts + 1):
        log.info(
            "Gemini 생성 시도 %d/%d | model=%s",
            attempt, max_attempts, GEMINI_MODEL,
        )
        try:
            excluded = "\n".join(f"- {title}" for title in used_titles) or "- 없음"
            attempt_prompt = (
                prompt
                + "\n\n오늘 이미 생성했거나 중복 판정된 제목 목록(이 제목 및 비슷한 표현 사용 금지):\n"
                + excluded
                + "\n이번 곡은 위 곡들과 제목, 이야기, 후렴이 명확히 달라야 해."
            )
            payload = {
                "contents": [{"role": "user", "parts": [{"text": attempt_prompt}]}],
                "generationConfig": {"temperature": 0.95, "maxOutputTokens": 5000},
            }
            response = requests.post(
                endpoint,
                headers={"x-goog-api-key": api_key, "Content-Type": "application/json"},
                json=payload,
                timeout=180,
            )
            if not response.ok:
                request_id = (
                    response.headers.get("x-request-id")
                    or response.headers.get("x-goog-request-id")
                    or "없음"
                )
                error_detail = response.text[:1500].replace("\\n", " ")
                raise RuntimeError(
                    f"Gemini API 오류 | model={GEMINI_MODEL} | "
                    f"HTTP {response.status_code} | request_id={request_id} | "
                    f"response={error_detail}"
                )
            result = response.json()
            record_gemini_usage(result)
            parts = ((result.get("candidates") or [{}])[0].get("content") or {}).get("parts") or []
            text = "\\n".join(part.get("text", "") for part in parts if part.get("text"))
            if not text.strip():
                raise RuntimeError(f"Gemini 응답에 텍스트가 없습니다. model={GEMINI_MODEL}")
            concept = _extract_json(text)
            for key in ("title", "style", "lyrics"):
                if not str(concept.get(key, "")).strip():
                    raise ValueError(f"Gemini 결과에 {key}가 없습니다. model={GEMINI_MODEL}")
            candidate_title = str(concept["title"]).strip()
            if title_is_too_similar(candidate_title, used_titles):
                log.warning("중복 제목 감지, 새 제목으로 재생성: %s", candidate_title)
                used_titles.append(candidate_title)
                last_error = ValueError(f"기존 곡과 제목이 같거나 유사합니다: {candidate_title}")
                if attempt < max_attempts:
                    continue
                break
            log.info("Gemini 생성 성공 | model=%s | attempt=%d/%d", GEMINI_MODEL, attempt, max_attempts)
            return concept
        except Exception as exc:
            last_error = exc
            api_failures += 1
            log.warning(
                "Gemini 생성 실패 | model=%s | attempt=%d/%d | error=%s",
                GEMINI_MODEL, attempt, max_attempts, exc,
            )
            # Keep the previous API/JSON error retry limit at two; extra attempts are only for duplicate titles.
            if api_failures < 2 and attempt < max_attempts:
                log.info("Gemini 재시도 대기 3초 | model=%s", GEMINI_MODEL)
                time.sleep(3)
            else:
                break
    raise RuntimeError(
        f"Gemini 컨셉 생성 실패 | model={GEMINI_MODEL} | "
        f"attempts={max_attempts} | last_error={last_error}"
    )


# 2. ACE-Step local API: generate and retrieve an MP3
def wait_for_acestep() -> None:
    for _ in range(180):
        try:
            response = requests.get(f"{ACESTEP_URL}/health", timeout=5)
            if response.ok:
                log.info("ACE-Step API 준비 완료")
                return
        except requests.RequestException:
            pass
        time.sleep(10)
    raise TimeoutError("ACE-Step API 서버가 30분 안에 준비되지 않았습니다.")


def acestep_generate(concept: dict, output_path: Path) -> None:
    payload = {
        "prompt": concept["style"],
        "lyrics": concept["lyrics"],
        "thinking": False,
        "vocal_language": "ko" if LANG.lower() in ("한국어", "korean", "ko") else "en",
        "audio_format": "mp3",
        "audio_duration": 180,
        "model": ACESTEP_MODEL,
        "inference_steps": 8,
    }
    response = requests.post(f"{ACESTEP_URL}/release_task", json=payload, timeout=120)
    if not response.ok:
        raise RuntimeError(f"ACE-Step 작업 요청 실패 {response.status_code}: {response.text[:1000]}")
    body = response.json()
    data = body.get("data") or {}
    task_id = data.get("task_id") or data.get("id")
    if not task_id:
        raise RuntimeError(f"ACE-Step 응답에 task_id가 없습니다: {json.dumps(body)[:1000]}")
    log.info("ACE-Step 생성 작업 시작: %s", task_id)

    for _ in range(ACESTEP_MAX_POLLS):
        time.sleep(ACESTEP_POLL_SECONDS)
        status_response = requests.post(
            f"{ACESTEP_URL}/query_result",
            json={"task_id_list": [task_id]},
            timeout=60,
        )
        if not status_response.ok:
            raise RuntimeError(f"ACE-Step 상태 조회 실패: {status_response.status_code} {status_response.text[:500]}")
        status_body = status_response.json()
        rows = (status_body.get("data") or [])
        if not rows:
            continue
        task = rows[0]
        status = task.get("status")
        if status == 2:
            raise RuntimeError(f"ACE-Step 음악 생성 실패: {task.get('result', task)}")
        if status != 1:
            continue

        result_value = task.get("result", [])
        if isinstance(result_value, str):
            result_value = json.loads(result_value)
        if isinstance(result_value, dict):
            result_value = [result_value]
        audio_file = next((item.get("file") for item in result_value if item.get("file")), None)
        if not audio_file:
            raise RuntimeError(f"ACE-Step 완료 응답에 오디오 파일이 없습니다: {json.dumps(task)[:1000]}")
        audio_url = audio_file if audio_file.startswith("http") else f"{ACESTEP_URL}{audio_file}"
        with requests.get(audio_url, stream=True, timeout=300) as audio_response:
            audio_response.raise_for_status()
            with output_path.open("wb") as output:
                for chunk in audio_response.iter_content(1024 * 1024):
                    if chunk:
                        output.write(chunk)
        if not output_path.exists() or output_path.stat().st_size < 100_000:
            raise RuntimeError("ACE-Step MP3 다운로드 결과가 비어 있거나 너무 작습니다.")
        log.info("MP3 저장 완료: %s (%s bytes)", output_path, output_path.stat().st_size)
        return
    raise TimeoutError("ACE-Step 음악 생성이 4시간 안에 완료되지 않았습니다.")


def normalize_title(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", " ", value.lower()).strip()


def title_is_too_similar(candidate: str, existing_titles: list[str]) -> bool:
    candidate_norm = normalize_title(candidate)
    if not candidate_norm:
        return True
    candidate_words = set(candidate_norm.split())
    for existing in existing_titles:
        # Older filenames may contain underscores where lowercase "s" was accidentally replaced.
        variants = {existing, existing.replace("_", " "), existing.replace("_", "s")}
        for variant in variants:
            existing_norm = normalize_title(variant)
            if not existing_norm:
                continue
            if candidate_norm == existing_norm:
                return True
            ratio = difflib.SequenceMatcher(None, candidate_norm, existing_norm).ratio()
            existing_words = set(existing_norm.split())
            union = candidate_words | existing_words
            overlap = len(candidate_words & existing_words) / len(union) if union else 0
            if ratio >= 0.72 or overlap >= 0.60:
                return True
    return False


def existing_titles_for_date(today: date) -> list[str]:
    prefix = f"{today.isoformat()}_"
    titles = []
    for path in OUT_DIR.glob(f"{prefix}*.mp3"):
        stem = path.stem[len(prefix):]
        stem = re.sub(r"-\d{2}$", "", stem)
        if stem:
            titles.append(stem)
    return titles


def safe_name(value: str) -> str:
    # Preserve all letters; replace only invalid filename characters and whitespace.
    return re.sub(r'[\\/:*?"<>|\s]+', "_", value).strip("_")[:50] or "song"

def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--force", action="store_true", help="오늘 곡이 있어도 다시 생성")
    args = parser.parse_args()

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    today = datetime.now(ZoneInfo("Asia/Seoul")).date()
    if not args.force and any(OUT_DIR.glob(f"{today.isoformat()}_*.mp3")):
        log.info("오늘 MP3가 이미 있어 건너뜁니다. (--force 로 재생성)")
        return 0

    used_titles = existing_titles_for_date(today)
    if used_titles:
        log.info("오늘 이미 생성된 제목: %s", " | ".join(used_titles))
    concept = make_concept(today, used_titles=used_titles)
    log.info("계절: %s | 날씨: %s", concept.get("season"), concept.get("weather"))
    log.info("곡: %s | %s | %s", concept["title"], concept.get("mood", ""), concept["style"])

    wait_for_acestep()
    base_path = OUT_DIR / f"{today.isoformat()}_{safe_name(concept['title'])}"
    output_path = Path(str(base_path) + ".mp3")
    suffix = 2
    while output_path.exists():
        output_path = Path(f"{base_path}-{suffix:02d}.mp3")
        suffix += 1
    acestep_generate(concept, output_path)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        log.exception("실패")
        sys.exit(1)
