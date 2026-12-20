#!/usr/bin/env python3
"""Gemini creates the daily song concept and lyrics; ACE-Step generates the MP3."""
import argparse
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
OUT_DIR = Path(os.getenv("SONG_OUT_DIR", "songs"))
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
    meta = result.get("usageMetadata") or {}
    current["requests"] = int(current.get("requests", 0)) + 1
    current["promptTokens"] = int(current.get("promptTokens", 0)) + int(meta.get("promptTokenCount", 0))
    current["candidateTokens"] = int(current.get("candidateTokens", 0)) + int(meta.get("candidatesTokenCount", 0))
    current["lastRequest"] = datetime.now(ZoneInfo("Asia/Seoul")).strftime("%Y-%m-%d %H:%M:%S")
    usage_file.write_text(json.dumps(current, ensure_ascii=False, indent=2), encoding="utf-8")


def make_concept(today: date) -> dict:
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
창작 참고 장소는 {PLACE}지만, 장소를 노래의 중심 소재로 삼을 필요는 없어. 장소는 이야기에 자연스럽게 어울릴 때만 활용해.
계절은 위에 지정된 값을 그대로 사용하고 임의로 바꾸지 마.
외부 검색이나 Google Search 도구를 사용하지 마. 실제 날씨를 확인했다고 주장하거나 기온·강수량 등 수치를 지어내지 마.
오늘의 날짜와 계절감을 바탕으로 완전히 새로운 오리지널 노래를 기획해. 오늘의 우선 주제 방향은 "{daily_theme}"이야. 이 방향을 구체적인 인물·상황·갈등·전개가 있는 독창적인 이야기로 발전시켜. weather에는 "실시간 날씨 검색 생략, 계절감 기반"이라고 표시해.

조건:
- 가사 언어: {LANG}. 날씨를 단순 나열하지 말고 감정과 이야기로 풀어줘.
- 매일 다른 장르·분위기·템포·악기를 선택해. 지정된 오늘의 주제 방향을 우선 사용하고, 흔한 사랑·이별·외로움·도시의 밤으로 쉽게 회귀하지 마. 제목만 바꾸고 이야기 구조를 재사용하지 마.
- MORO 방향: Soul, Jazz, Lo-fi Hop, Groove Pop을 다양하게 조합하고 필요하면 자연스러운 랩 파트도 넣어.
- 곡 제목은 매번 독창적이고 기억하기 쉽게 만들어. 도시명·지역명(예: Busan)을 제목 앞에 습관적으로 붙이지 마. 장소가 곡의 핵심 이야기일 때만 제목에 포함해.
- [Verse 1] [Pre-Chorus] [Chorus] [Verse 2] [Bridge] [Final Chorus] 등 구조 태그를 사용해 2~3분 분량으로 작성해.
- 기존 곡 가사나 실존 아티스트 이름은 쓰지 마.
- style은 영어 태그로 장르, 분위기, BPM, 악기, 보컬 스타일을 200자 이내로 작성해.
- 현재 계절({season})을 소재와 정서에 자연스럽게 반영하되, 매번 전형적인 계절 소재를 강제로 쓰지 마. 계절은 배경·이미지·감정·악기 중 한두 요소로 활용하고 계절과 직접 관계없는 이야기도 허용해.\n- 계절에 맞춰도 매일 같은 정서가 되지 않도록 밝음·장난스러움·에너지·차분함·낙관 등 정서를 바꿔.\n- 날씨 확인 실패 시 weather에 "확인 실패"라고 표시하고 계절감으로 곡을 만들어.
JSON 객체만 출력해:
{{"season":"계절","weather":"날씨 요약","title":"곡 제목","mood":"분위기","style":"English style tags","lyrics":"[Verse 1]\\n가사\\n[Chorus]\\n가사"}}"""

    payload = {
        "contents": [{"role": "user", "parts": [{"text": prompt}]}],
        "generationConfig": {"temperature": 0.9, "maxOutputTokens": 5000},
    }
    last_error = None
    max_attempts = 2
    for attempt in range(1, max_attempts + 1):
        log.info(
            "Gemini 생성 시도 %d/%d | model=%s",
            attempt, max_attempts, GEMINI_MODEL,
        )
        try:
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
            log.info("Gemini 생성 성공 | model=%s | attempt=%d/%d", GEMINI_MODEL, attempt, max_attempts)
            return concept
        except Exception as exc:
            last_error = exc
            log.warning(
                "Gemini 생성 실패 | model=%s | attempt=%d/%d | error=%s",
                GEMINI_MODEL, attempt, max_attempts, exc,
            )
            if attempt < max_attempts:
                log.info("Gemini 재시도 대기 3초 | model=%s", GEMINI_MODEL)
                time.sleep(3)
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


def safe_name(value: str) -> str:
    return re.sub(r'[\\/:*?"<>|\\s]+', "_", value).strip("_")[:50] or "song"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--force", action="store_true", help="오늘 곡이 있어도 다시 생성")
    args = parser.parse_args()

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    today = datetime.now(ZoneInfo("Asia/Seoul")).date()
    if not args.force and any(OUT_DIR.glob(f"{today.isoformat()}_*.mp3")):
        log.info("오늘 MP3가 이미 있어 건너뜁니다. (--force 로 재생성)")
        return 0

    concept = make_concept(today)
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
