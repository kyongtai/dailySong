# MORO WAVES Auto Publisher

독립 실행형 macOS 앱입니다.

- DailySong의 `~/dailySong/Songs`에서 사용하지 않은 음원 10곡을 무작위 선택합니다.
- 10곡이 모이지 않으면 해당 회차는 건너뜁니다.
- 3일 주기로 플레이리스트 영상을 제작하고 YouTube에 공개 업로드합니다.
- 렌더링 성공 후 사용한 원본 음원은 프로젝트의 UsedAudio로 이동합니다.
- 업로드 실패 시 대기 상태를 보존해 다음 실행에서 재시도합니다.
- YouTube 인증은 기존 MORO WAVES YouTube Publisher의 macOS 키체인 항목을 재사용합니다.
- Gemini API 키는 기존 Playlist Studio의 키체인 항목을 재사용합니다.

## 설치

저장소 루트에서 실행:

```bash
bash macos/install_moro_waves_auto_publisher.sh
```

앱은 `~/Applications/MORO WAVES Auto Publisher.app`에 설치됩니다. LaunchAgent를 등록해 로그인 시 자동 실행합니다.

Playlist Studio의 빌드와 설치 스크립트는 자동화 기능을 넣기 전 상태로 유지됩니다.
