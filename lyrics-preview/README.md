# MORO Lyrics Check (Vercel)

Separate mobile-friendly lyrics preview. It does not generate MP3 files, upload releases, or modify the macOS client.

## Deploy
1. In Vercel, import GitHub repository: kyongtai/dailySong.
2. Set Root Directory to lyrics-preview.
3. Add Environment Variables:
   - GEMINI_API_KEY: the Gemini API key used by dailySong.
   - LYRICS_CHECK_PASSWORD: choose a private access code.
   - Optional: GEMINI_MODEL (defaults to gemini-3.5-flash-lite), SONG_PLACE (defaults to 부산), SONG_LANG (defaults to 영어).
4. Deploy and open the assigned Vercel URL on iPhone Safari.

The API key is only read by the server function and is never sent to the browser. The access code is checked by the server.
