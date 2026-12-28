# MORO WAVES STUDIO

DailySong 음악 생성, 플레이리스트 제작, YouTube 자동 배포를 하나의 macOS 앱에서 제어하는 통합 스튜디오입니다.

## 통합 기능

- DailySong: Apple Silicon의 ACE-Step MLX 엔진으로 음악 생성, 매일 예약 및 수동 생성 제어
- 음악 파일 기준 경로: `~/dailySong/songs/`
- Playlist Studio: 트랙별 AI 분석, 글로벌 YouTube 제목·설명·해시태그 생성, 한국어 검수 번역
- 이미지: Cloudflare FLUX.1 schnell 우선 사용, 실패 시 기존 Gemini 이미지 경로 사용
- 영상: FFmpeg 1080p 렌더링과 오디오 사운드 스펙트럼 포함
- YouTube: Google 채널 확인, 3일 주기 자동 업로드, 미완료 업로드 복구
- 운영: 기존 모바일 대시보드, 작업 로그, 업데이트 기능 유지

## 보존 정책

- 기존 Gemini 및 YouTube OAuth 키체인 서비스/항목을 그대로 사용합니다.
- 기존 `~/dailySong/AutomationData`, `PlaylistStudioData`, `YouTubePublisherData`, 로그 및 음원은 삭제하거나 초기화하지 않습니다.
- 기존 MORO WAVES Auto Publisher 앱의 Keychain Bridge를 새 앱 빌드에 재사용합니다.
- 기존 단독 앱은 통합 앱 설치와 기능 검증이 끝날 때까지 제거하지 않습니다.

## 설치 및 업데이트

저장소 루트에서 실행:

```bash
bash macos/install_moro_waves_auto_publisher.sh
```

새 앱은 `~/Applications/MORO WAVES STUDIO.app`에 설치됩니다. 기존 앱의 Bundle Identifier `com.moro.waves-auto-publisher`는 유지해 macOS 키체인 접근 권한을 보존합니다.

## 음악 생성 출처 기록\n\n- `logs/generation-history.jsonl`: 실행별 출처, 예약/수동 구분, 시작·종료 시각, 결과\n- `logs/song-origin-history.jsonl`: MP3 파일별 생성 출처와 실행 방식\n- `MORO WAVES STUDIO`에서 예약 설정·수동 실행을 시작하면 해당 실행은 통합앱 출처로 기록됩니다. 기존 DailySong 클라이언트에서 실행하면 DailySong 출처로 기록됩니다.\n\n## 다음 통합 단계

1. 통합 앱에서 DailySong 제어와 실제 생성 상태/사용량 표시 검증
2. DailySong 단독 클라이언트 및 별도 Publisher 앱의 자동 실행을 중단하고 통합 앱 하나로 전환
3. YouTube Analytics 수집과 곡별 성과 데이터 저장
4. 성과 기반 AI 음악 전략 에이전트 연결 (추천 → 사용자 승인 → 자동 적용 단계)
