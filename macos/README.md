# macOS 자동 실행 (Apple Silicon)

GitHub Actions의 Ubuntu 러너에는 사용 가능한 GPU가 없어 ACE-Step 생성이 600초 제한에 걸렸습니다. 음악 생성은 Apple Silicon 맥의 MLX 백엔드에서 실행하도록 전환합니다.

## 동작 방식

- 현재 macOS 사용자로 로그인하면 작업을 1회 시작합니다.
- 맥이 켜져 있고 로그인 상태라면 매일 한국시간 오전 9시에 실행합니다.
- 화면 보호기, 화면 잠금, 디스플레이 꺼짐 상태는 괜찮습니다.
- 작업 중에는 `caffeinate`가 맥의 자동 잠자기를 막고, 작업이 끝나면 해제됩니다.
- 맥이 완전히 꺼져 있으면 실행할 수 없습니다. 잠자기 중인 시간대 실행은 맥이 깨어나는 시점에 지연될 수 있으므로 매일 정시 실행이 중요하면 시스템 잠자기를 피하세요.
- 오늘 MP3가 이미 있으면 중복 생성을 건너뜁니다.
- 생성된 MP3는 `song-YYYY-MM-DD` GitHub Release에 업로드합니다. JSON은 저장하지 않습니다.

## 설치

저장소 루트에서 터미널을 열고:

```bash
chmod +x macos/install.sh macos/run_daily.sh
./macos/install.sh
```

설치가 끝나면 `.env` 파일에 Gemini API 키를 입력합니다.

```bash
open -e .env
```

GitHub CLI가 없다면 설치하고 한 번 로그인합니다.

```bash
brew install gh
gh auth login
```

GitHub 계정은 `kyongtai`, 저장소는 `kyongtai/dailySong`에 로그인하고, 브라우저 인증을 완료하세요.

## 확인 및 관리

로그 확인:

```bash
tail -f logs/launchd.log
tail -f logs/acestep-api.log
```

LaunchAgent 상태:

```bash
launchctl print gui/$(id -u)/com.moro.daily-song
```

수동으로 즉시 실행:

```bash
./macos/run_daily.sh
```

자동 실행 해제:

```bash
launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.moro.daily-song.plist
```

다시 등록하려면 `./macos/install.sh`를 실행하세요.
