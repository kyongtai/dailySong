# MORO Lyrics Check (Vercel)

Separate mobile-friendly lyrics preview. It does not generate MP3 files, upload releases, or modify the macOS client.

## Deploy
1. Vercel project Root Directory: `lyrics-preview`.
2. Add Environment Variable:
   - `GEMINI_API_KEY`: the Gemini API key used by dailySong.
   - Optional: `GEMINI_MODEL` (defaults to `gemini-3.5-flash-lite`), `SONG_PLACE` (defaults to 부산), `SONG_LANG` (defaults to 영어).
3. Deploy and open the assigned Vercel URL on iPhone Safari.

No access code is required. Anyone with the URL can request lyric generation, so Gemini usage may be consumed by other visitors. The API key is only read by the server function and is never sent to the browser.

The API includes a lightweight per-instance limit of 5 requests per IP in 10 minutes. This is only an accidental-use guard, not strong public abuse protection.
