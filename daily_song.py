#!/usr/bin/env python3
"""
매일 Claude가 오늘의 계절·날씨를 직접 조사해 노래를 만들고 mp3로 저장

흐름: Claude(웹 검색으로 날씨 확인 + 계절 판단 + 컨셉/가사) -> Mureka(곡 생성) -> mp3 다운로드

필수 환경변수
  ANTHROPIC_API_KEY   Claude API 키 (웹 검색 도구 사용 가능해야 함)
  MUREKA_API_KEY      Mureka API 키

선택 환경변수 (기본값)
  SONG_PLACE=부산  SONG_LANG=한국어  SONG_OUT_DIR=songs
  CLAUDE_MODEL=claude-sonnet-5-5
  MUREKA_API_BASE=https://api.mureka.ai  MUREKA_MODEL=auto

실행
  pip install anthropic requests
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

import anthropic
import requests

# ---------- 설정 ----------
PLACE = os.getenv("SONG_PLACE", "부산")
LANG = os.getenv("SONG_LANG", "한국어")
OUT_DIR = Path(os.getenv("SONG_OUT_DIR", "songs"))
CLAUDE_MODEL = os.getenv("CLAUDE_MODEL", "claude-sonnet-5-5")

# ⚠️ Mureka 엔드포인트: 공식 문서(platform.mureka.ai)와 꼭 대조하세요.
MUREKA_BASE = os.getenv("MUREKA_API_BASE", "https://api.mureka.ai")
MUREKA_MODEL = os.getenv("MUREKA_MODEL", "auto")
GENERATE_PATH = "/v1/song/generate"
QUERY_PATH = "/v1/song/query/{task_id}"
POLL_INTERVAL = 10          # 초
POLL_MAX = 60               # 최대 약 10분

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("daily_song")


# ---------- 1. Claude: 날씨 조사 + 컨셉 + 가사 ----------
def make_concept(today: date) -> dict:
    client = anthropic.Anthropic()
    prompt = f"""오늘 날짜는 {today.isoformat()} ({today.strftime('%A')}), 장소는 {PLACE}야.

1단계: 웹 검색으로 오늘 {PLACE}의 실제 날씨(현재 기온, 체감, 하늘 상태, 최고/최저 기온, 강수 확률, 바람 등)를 찾아.
2단계: 날짜와 장소를 기준으로 지금이 어떤 계절의 어느 즈음인지(초/한가운데/끝자락 등) 네가 직접 판단해.
3단계: 그 계절과 날씨를 담은 완전히 새로운 오리지널 노래를 기획해.

조건:
- 가사 언어: {LANG}. 기온, 하늘, 빛, 공기, 소리 같은 감각 묘사를 자연스럽게 녹여줘.
- 날씨를 그대로 나열하지 말고 하나의 감정/이야기로 풀어줘. 매일 다른 곡이 나오도록 장르와 분위기도 날씨에 맞춰 달리해.
- 구조 태그 사용: [Verse 1] [Pre-Chorus] [Chorus] [Verse 2] [Chorus] [Bridge] [Chorus] 등. 2~3분 분량.
- 기존 곡의 가사나 실존 아티스트 이름은 쓰지 마.
- style은 영어 태그를 쉼표로 나열 (장르, 분위기, 템포/BPM, 주요 악기, 보컬 스타일). 200자 이내.
- 검색으로 날씨를 확인하지 못하면 weather에 "확인 실패"라고 쓰고, 계절감만으로 곡을 만들어.

마지막 응답은 JSON만 출력하고 코드블록은 쓰지 마:
{{"season": "가을의 끝자락", "weather": "찾아낸 날씨 요약 한두 문장", "title": "곡 제목", "mood": "한 줄 분위기 설명", "style": "english, style, tags", "lyrics": "[Verse 1]\\n...\\n[Chorus]\\n..."}}"""

    tools = [{"type": "web_search_20250305", "name": "web_search", "max_uses": 3}]

    last_err = None
    for attempt in range(2):
        messages = [{"role": "user", "content": prompt}]
        # 서버 측 웹 검색이 길어지면 pause_turn 으로 끊길 수 있어 이어서 호출
        for _ in range(5):
            resp = client.messages.create(
                model=CLAUDE_MODEL, max_tokens=4000, tools=tools, messages=messages,
            )
            if resp.stop_reason != "pause_turn":
                break
            messages.append({"role": "assistant", "content": resp.content})

        text = "".join(b.text for b in resp.content if b.type == "text")
        try:
            m = re.search(r"\{.*\}", text, re.DOTALL)
            data = json.loads(m.group(0))
            for k in ("title", "style", "lyrics"):
                if not str(data.get(k, "")).strip():
                    raise ValueError(f"'{k}' 누락")
            return data
        except Exception as e:  # noqa: BLE001
            last_err = e
            log.warning("컨셉 JSON 파싱 실패(%d/2): %s", attempt + 1, e)
    raise RuntimeError(f"컨셉 생성 실패: {last_err}")


# ---------- 2. Mureka: 곡 생성 ----------
def _headers() -> dict:
    return {"Authorization": f"Bearer {os.environ['MUREKA_API_KEY']}",
            "Content-Type": "application/json"}


def _audio_urls(data: dict) -> list[str]:
    urls = []
    for c in data.get("choices") or []:
        u = c.get("url") or c.get("mp3_url") or c.get("audio_url")
        if u:
            urls.append(u)
    return urls


def mureka_generate(concept: dict) -> list[str]:
    payload = {
        "lyrics": concept["lyrics"],
        "model": MUREKA_MODEL,
        "prompt": concept["style"],
    }
    r = requests.post(MUREKA_BASE + GENERATE_PATH, headers=_headers(), json=payload, timeout=60)
    if not r.ok:
        raise RuntimeError(f"Mureka 요청 실패 {r.status_code}: {r.text[:500]}")
    data = r.json()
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
        time.sleep(POLL_INTERVAL)
        q = requests.get(MUREKA_BASE + QUERY_PATH.format(task_id=task_id),
                         headers=_headers(), timeout=30)
        if not q.ok:
            raise RuntimeError(f"Mureka 조회 실패 {q.status_code}: {q.text[:500]}")
        data = q.json()
    raise TimeoutError("Mureka 생성 시간 초과")


# ---------- 3. 저장 ----------
def safe_name(s: str) -> str:
    return re.sub(r"[\\/:*?\"<>|\s]+", "_", s).strip("_")[:50] or "song"


def download(url: str, path: Path) -> None:
    with requests.get(url, stream=True, timeout=180) as r:
        r.raise_for_status()
        with open(path, "wb") as f:
            for chunk in r.iter_content(8192):
                f.write(chunk)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--force", action="store_true", help="오늘 곡이 있어도 다시 생성")
    args = ap.parse_args()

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
    for i, url in enumerate(urls, 1):
        path = OUT_DIR / (f"{stem}.mp3" if len(urls) == 1 else f"{stem}_{i}.mp3")
        download(url, path)
        log.info("저장: %s", path)

    # 가사/컨셉/Claude가 찾은 날씨를 같이 보관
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
