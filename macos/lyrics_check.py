#!/usr/bin/env python3
"""Generate a lyrics preview only; never invokes ACE-Step or uploads audio."""
import json
import sys
from datetime import datetime
from zoneinfo import ZoneInfo
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from daily_song import make_concept

today = datetime.now(ZoneInfo("Asia/Seoul")).date()
concept = make_concept(today)
print(json.dumps({
    "date": today.isoformat(),
    "title": concept.get("title", ""),
    "mood": concept.get("mood", ""),
    "style": concept.get("style", ""),
    "lyrics": concept.get("lyrics", ""),
}, ensure_ascii=False))
