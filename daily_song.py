#!/usr/bin/env python3
"""
매일 Gemini가 오늘의 계절·날씨를 검색해 노래를 만들고 mp3로 저장

흐름: Gemini(Google 검색으로 날씨 확인 + 계절 판단 + 컨셉/가사)
      -> Mureka(곡 생성) -> mp3 다운로드

필수 환경변수
  GEMINI_API_KEY       Gemini API 키 (Google AI Studio)
  MUREKA_API_KEY       Mureka API 키

선택 환경변수 (기본값)
  SONG_PLACE=부산  SONG_LANG=한국어  SONG_OUT_DIR=songs
  GEMINI_MODEL=gemini-2.5-flash
  MUREKA_API_BASE=https://api.mureka.ai  MUREKA_MODEL=auto

실행
  pip install requests
  python daily_song.py            # 오늘 곡이 이미 있으면 건너뜀(중복 과금 방지)
  python daily_song.py --force    # 강제로 다시 생성
"""
import argparse
import json
import logging
import os
import re
import sys
import time
from datetime import date
from pathlib import Path

import requests

# ---------- 설정 ----------
PLACE = os.getenv("SONG_PLACE", "부산")
LANG = os.getenv("SONG_LANG", "한국어")
OUT_DIR = Path(os.getenv("SONG_OUT_DIR", "songs"))
GEMINI_MODEL = os.getenv("GEMINI_MODEL", "gemini-2.5-flash")
GEMINI_API_BASE = "https://generativelanguage.googleapis.com/v1beta/models"

# Mureka 설정
MUREKA_BASE = os.getenv("MUREKA_API_BASE", "https://api.mureka.ai")
MUREKA_MODEL = os.getenv("MUREKA_MODEL", "auto")
GENERATE_PATH = "/v1/song/generate"
QUERY_PATH = "/v1/song/query/{task_id}"
POLL_INTERVAL = 10
POLL_MAX = 60

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("daily_song")


# ---------- 1. Gemini: 날씨 검색 + 컨셉 + 가사 ----------
def _extract_json(text: str) -> dict:
    text = text.strip()
    text = re.sub(r"^\s*```(?:json)?\s*|\s*```\s*$", "", text, flags=re.IGNORECASE)
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        start = text.find("{")
        end = text.rfind("}")
        if start < 0 or end <= start:
            raise ValueError("Gemini 응답에서 JSON 객체를 찾지 못했습니다.")
        return json.loads(text[start:end + 1])


def make_concept(today: date) -> dict:
    api_key = os.environ.get("GEMINI_API_KEY")
    if not api_key:
        raise RuntimeError("GEMINI_API_KEY 환경변수가 설정되지 않았습니다.")

    prompt = f"""오늘 날짜는 {today.isoformat()} ({today.strftime('%A')}), 장소는 {PLACE}야.

반드시 Google Search 도구를 사용해 오늘 {PLACE}의 실제 날씨를 조사해.
현재 기온, 체감온도, 하늘 상태, 최고/최저 기온, 강수 가능성, 바람 등 확인 가능한 정보를 찾아.
검색 결과의 날짜가 오늘과 맞는지 확인하고, 확인되지 않는 수치는 지어내지 마.
날씨를 확인한 뒤 날짜와 장소를 기준으로 현재 계절의 초·중반·끝자락을 판단해.
그 계절과 날씨를 소재로 완전히 새로운 오리지널 노래를 기획해.

조건:
- 가사 언어: {LANG}. 기온, 하늘, 빛, 공기, 소리 같은 감각 묘사를 자연스럽게 녹여줘.
- 날씨를 단순 나열하지 말고 하나의 감정과 이야기로 풀어줘.
- 매일 다른 곡이 되도록 날씨에 맞춰 장르, 분위기, 템포, 악기를 새롭게 선택해.
- MORO 음악 방향에 맞게 Soul, Jazz, Lo-fi Hop, Groove Pop 등을 활용하되 매일 똑같은 조합을 반복하지 마. 곡 흐름에 자연스러운 랩 파트도 필요하면 포함해.
- [Verse 1] [Pre-Chorus] [Chorus] [Verse 2] [Chorus] [Bridge] [Final Chorus] 등의 구조 태그를 사용하고 2~3분 분량으로 작성해.
- 기존 곡의 가사나 실존 아티스트 이름은 쓰지 마.
- style은 영어 태그를 쉼표로 나열하고 장르, 분위기, BPM, 주요 악기, 보컬 스타일을 포함해. 200자 이내.
- 검색으로 오늘 날씨를 확인하지 못하면 weather에 "확인 실패"라고 명시하고 계절감만으로 곡을 만들어.

최종 응답은 설명이나 마크다운 없이 아래 키를 포함한 JSON 객체 하나만 출력해:
{{"season":"겨울 한가운데","weather":"오늘 검색한 날씨 요약","title":"곡 제목","mood":"한 줄 분위기 설명","style":"English style tags","lyrics":"[Verse 1]\\n가사\\n[Chorus]\\n가사"}}"""

    url = f"{GEMINI_API_BASE}/{GEMINI_MODEL}:generateContent"
    payload = {
        "contents": [{"role": "user", "parts": [{"text": prompt}]}],
        "tools": [{"google_search": {}}],
        "generationConfig": {
            "temperature": 0.9,
            "maxOutputTokens": 5000,
            "responseMimeType": "application/json"
        }
    }
    last_err = None
    for attempt in range(2):
        try:
            response = requests.post(
                url,
                headers={"x-goog-api-key": api_key, "Content-Type": "application/json"},
                json=payload,
                timeout=180,
            )
            if not response.ok:
                raise RuntimeError(f"Gemini API 오류 {response.status_code}: {response.text[:1000]}")
            result = response.json()
            candidates = result.get("candidates") or []
            parts = (candidates[0].get("content") or {}).get("parts") or []
            response_text = "\n".join(p.get("text", "") for p in parts if p.get("text"))
            if not response_text.strip():
                raise RuntimeError(f"Gemini 응답에 텍스트가 없습니다: {json.dumps(result, ensure_ascii=False)[:1000]}")
            data = _extract_json(response_text)
            for key in ("title", "style", "lyrics"):
                if not str(data.get(key, "")).strip():
                    raise ValueError(f"'{key}' 누락")
            return data
        except Exception as exc:  # noqa: BLE001
            last_err = exc
            log.warning("Gemini 컨셉 생성 실패(%d/2): %s", attempt + 1, exc)
            if attempt == 0:
                time.sleep(3)
    raise RuntimeError(f"Gemini 컨셉 생성 실패: {last_err}")


# ---------- 2. Mureka: 곡 생성 ----------
def _headers() -> dict:
    return {"Authorization": f"Bearer {os.environ['MUREKA_API_KEY']}",
            "Content-Type": "application/json"}


def _audio_urls(data: dict) -> list[str]:
    urls = []
    for choice in data.get("choices") or []:
        url = choice.get("url") or choice.get("mp3_url") or choice.get("audio_url")
        if url:
            urls.append(url)
    return urls


def mureka_generate(concept: dict) -> list[str]:
    payload = {
        "lyrics": concept["lyrics"],
        "model": MUREKA_MODEL,
        "prompt": concept["style"],
    }
    response = requests.post(MUREKA_BASE + GENERATE_PATH, headers=_headers(),
                             json=payload, timeout=60)
    if not response.ok:
        raise RuntimeError(f"Mureka 요청 실패 {response.status_code}: {response.text[:500]}")
    data = response.json()
    task_id = data.get("id")
    log.info("Mureka 작업 등록: %s (status=%s)", task_id, data.get("status"))

    for _ in range(POLL_MAX):
        status = data.get("status")
        if status == "succeeded":
            urls = _audio_urls(data)
            if not urls:
                raise RuntimeError(f"성공했지만 오디오 URL이 없음: {json.dumps(data)[:500]}")
            return urls
        if status in ("failed", "timeouted", "cancelled"):
            raise RuntimeError(f"Mureka 생성 실패({status}): {data.get('failed_reason')}")
        if not task_id:
            raise RuntimeError(f"Mureka 응답에 작업 ID가 없습니다: {json.dumps(data)[:500]}")
        time.sleep(POLL_INTERVAL)
        query = requests.get(MUREKA_BASE + QUERY_PATH.format(task_id=task_id),
                             headers=_headers(), timeout=30)
        if not query.ok:
            raise RuntimeError(f"Mureka 조회 실패 {query.status_code}: {query.text[:500]}")
        data = query.json()
    raise TimeoutError("Mureka 생성 시간 초과")


# ---------- 3. 저장 ----------
def safe_name(value: str) -> str:
    return re.sub(r"[\\/:*?\"<>|\s]+", "_", value).strip("_")[:50] or "song"


def download(url: str, path: Path) -> None:
    with requests.get(url, stream=True, timeout=180) as response:
        response.raise_for_status()
        with open(path, "wb") as output:
            for chunk in response.iter_content(8192):
                if chunk:
                    output.write(chunk)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--force", action="store_true", help="오늘 곡이 있어도 다시 생성")
    args = parser.parse_args()

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    today = date.today()
    if not args.force and any(OUT_DIR.glob(f"{today.isoformat()}_*.mp3")):
        log.info("오늘 곡이 이미 있어 건너뜁니다. (--force 로 재생성)")
        return 0

    concept = make_concept(today)
    log.info("계절: %s | 날씨: %s", concept.get("season"), concept.get("weather"))
    log.info("컨셉: %s | %s | %s", concept["title"], concept.get("mood", ""), concept["style"])

    urls = mureka_generate(concept)
    stem = f"{today.isoformat()}_{safe_name(concept['title'])}"
    for index, url in enumerate(urls, 1):
        path = OUT_DIR / (f"{stem}.mp3" if len(urls) == 1 else f"{stem}_{index}.mp3")
        download(url, path)
        log.info("저장: %s", path)

    (OUT_DIR / f"{stem}.json").write_text(
        json.dumps({"date": today.isoformat(), "place": PLACE, "concept": concept},
                   ensure_ascii=False, indent=2),
        encoding="utf-8",
    )
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:  # noqa: BLE001
        log.exception("실패")
        sys.exit(1)
