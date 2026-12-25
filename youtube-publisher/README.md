# MORO WAVES YouTube Publisher

Standalone macOS app for reviewing and uploading completed MORO WAVES Playlist Studio videos.

## Requirements
- macOS 13 or later
- Xcode Command Line Tools (Swift compiler)
- Google Cloud project with YouTube Data API v3 enabled
- OAuth 2.0 client configured as **Desktop app**

## Install
From the repository checkout at `~/dailySong`:

```bash
bash macos/install_youtube_publisher.sh
```

The app is installed at `~/Applications/MORO WAVES YouTube Publisher.app`.

## First run
1. Choose **OAuth JSON 불러오기** and select the downloaded Desktop app OAuth JSON.
2. Choose **Google 계정 연결** and approve the `youtube.upload` permission in the browser.
3. Select a completed Playlist Studio project, or import an MP4 manually.
4. Review/edit the title and description, choose visibility, and optionally enter an ISO-8601 scheduled publication time.
5. Press the upload button to begin. The app never uploads automatically.

OAuth client ID and refresh token are stored in macOS Keychain. The OAuth JSON file is read locally; it is not copied into the repository. Desktop OAuth uses PKCE; a client secret is not embedded in this app.

## Project discovery
The app scans:
`~/dailySong/PlaylistStudioData/<project>/output/*.mp4`
and reads the adjacent `playlist-metadata.json`. A background image in the project folder is used as the thumbnail when YouTube accepts it.

Manual MP4 imports are copied to:
`~/dailySong/YouTubePublisherData/Imports/`

## Notes
- Initial uploads require an explicit user click and default visibility is private.
- Scheduled publication requires a future ISO-8601 date/time and is uploaded as private.
- YouTube may reject custom thumbnails due to format, size, or channel eligibility; video upload remains successful if thumbnail upload fails.
- Google OAuth consent-screen testing mode may require adding the Google account as a test user.
- YouTube API project verification and upload restrictions are controlled by Google, not this app.

## OAuth testing-mode note
If the OAuth consent screen is External and remains in Testing, Google limits access to listed test users and expires the authorization (including refresh tokens) after 7 days for YouTube upload scope. Add the Google account that owns the target channel under Google Auth Platform → Audience → Test users. For longer-term use, review Google's production publishing and verification requirements.
