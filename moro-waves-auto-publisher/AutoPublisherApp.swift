import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Security
import AVFoundation
import Combine


enum DashboardKeychain {
    private static let service = "com.moro.waves-dashboard"
    private static let account = "agent-secret"
    static func load() -> String? {
        StableKeychainAccess.read(service: service, account: account)
    }
    static func save(_ value: String) throws {
        guard !value.isEmpty else { throw NSError(domain:"DashboardKeychain",code:1,userInfo:[NSLocalizedDescriptionKey:"연결 키를 입력하세요."]) }
        let query: [String: Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account]
        let data = Data(value.utf8)
        let status = SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status == errSecItemNotFound {
            var create = query
            create[kSecValueData as String] = data
            let added = SecItemAdd(create as CFDictionary,nil)
            guard added == errSecSuccess else { throw NSError(domain:"DashboardKeychain",code:Int(added),userInfo:[NSLocalizedDescriptionKey:"키체인 저장 실패"]) }
        } else if status != errSecSuccess {
            throw NSError(domain:"DashboardKeychain",code:Int(status),userInfo:[NSLocalizedDescriptionKey:"키체인 갱신 실패"])
        }
    }
}

struct AutoPublisherSettings: Codable { var playlistSelectionCount: Int = 10 }

struct Track: Identifiable, Hashable, Sendable {
    let id = UUID()
    var url: URL
    var originalURL: URL? = nil
    var analysis: String? = nil
}

@MainActor
final class Studio: ObservableObject {
    static let shared = Studio()
    @Published var automation = AutomationRunStore.shared
    @Published var tracks: [Track] = []
    @Published var audioAddRevision = 0
    @Published var background: URL?
    @Published var status = "음원을 선택하세요." {
        didSet {
            let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
            logHistory += "[\(stamp)] \(status)\n"
        }
    }
    @Published var logHistory = ""
    @Published var isRendering = false
    @Published var outputURL: URL?
    @Published var sourceFolder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/songs")
    @Published var projectFolder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/PlaylistStudioData")
    @Published var ffmpegPath: String = ""
    @Published var projectName = "MORO WAVES Playlist"
    @Published var apiKey = GeminiKeychain.loadExisting() ?? ""
    @Published var keySaved = GeminiKeychain.load() != nil
    @Published var metadataJSON = ""
    @Published var hookTitle = ""
    @Published var playlistDescription = ""
    @Published var hashtagsText = ""
    @Published var tracklistSummary = ""
    @Published var koreanTitle = ""
    @Published var koreanHookTitle = ""
    @Published var koreanDescription = ""
    @Published var koreanHashtagsText = ""
    @Published var koreanTracklistSummary = ""
    @Published var metadataLanguage = "English"
    @Published var isAnalyzing = false
    @Published var isGeneratingImage = false
    @Published var playlistSelectionCount = 10
    @Published var playlistProgress = 0.0
    @Published var isVideoRendering = false
    @Published var videoProgress = 0.0
    @Published var videoStatus = "대기 중"
    @Published var videoProgressLabel = "대기 중"
    @Published var isUploading = false
    @Published var uploadProgress = 0.0
    @Published var uploadStatus = "대기 중"
    @Published var isUpdating = false
    @Published var updateMessage = "업데이트 준비 중..."
    @Published var updateLogText = ""
    @Published var googleConnectionStatus = "Google 연결 확인 중..."
    @Published var googleDiagnosticLog = ""
    @Published var isGoogleConnected = false
    @Published var isCheckingGoogleConnection = false
    @Published var youtubeChannelName = ""
    @Published var youtubeChannelID = ""
    @Published var youtubeChannelThumbnail = ""
    @Published var dashboardSecret = DashboardKeychain.load() ?? ""
    @Published var dashboardConnectionStatus = "대시보드 연결 설정 필요"
    private var lastDashboardPayloadSignature = ""
    private var isSendingDashboardHeartbeat = false
    private var dashboardChangeTask: Task<Void, Never>?
    private var dashboardSubscriptions = Set<AnyCancellable>()
    private var updateProcess: Process?
    private var progressTimer: Timer?
    private var videoStartedAt: Date?
    private var estimatedVideoSeconds: Double = 20 * 60
    private var settingsURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/AutomationData/settings.json") }
    private var insufficientAudioRetryURL: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/AutomationData/insufficient-audio-retry-date.txt") }

    init() {
        migrateProjectDataFolder()
        locateFFmpeg()
        loadSettings()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in
            self?.refreshVideoProgress()
            self?.refreshUpdateStatus()
        } }
        objectWillChange
            .sink { [weak self] _ in self?.scheduleDashboardHeartbeat() }
            .store(in: &dashboardSubscriptions)
        automation.objectWillChange
            .sink { [weak self] _ in self?.scheduleDashboardHeartbeat() }
            .store(in: &dashboardSubscriptions)
        dashboardConnectionStatus = dashboardSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "대시보드 연결 키 설정 필요"
            : "서버 연결 확인 중..."
        Task { await sendDashboardHeartbeat(force: true) }
        Task { await refreshGoogleConnection() }
        Task { await schedulerLoop() }
    }

    func refreshConnections() async {
        async let google: Void = refreshGoogleConnection()
        async let dashboard: Void = sendDashboardHeartbeat(force: true)
        _ = await (google, dashboard)
    }

    func refreshGoogleConnection() async {
        guard !isCheckingGoogleConnection else { return }
        isCheckingGoogleConnection = true
        googleConnectionStatus = "Google 계정 및 YouTube 채널 확인 중..."
        defer { isCheckingGoogleConnection = false }
        do {
            let channel = try await AutomaticYouTubePublisher.accountInfo()
            isGoogleConnected = true
            googleConnectionStatus = "Google 계정 연결됨"
            youtubeChannelName = channel.name
            youtubeChannelID = channel.id
            youtubeChannelThumbnail = channel.thumbnail
        } catch {
            isGoogleConnected = false
            let detail = error.localizedDescription
            googleConnectionStatus = "Google 연결 확인 실패: \(detail)"
            let stamp = ISO8601DateFormatter().string(from: Date())
            googleDiagnosticLog = "[\(stamp)] Google 연결 실패\n\(detail)"
            youtubeChannelName = ""
            youtubeChannelID = ""
            youtubeChannelThumbnail = ""
        }
    }

    func copyGoogleDiagnosticLog() {
        let content = googleDiagnosticLog.isEmpty ? googleConnectionStatus : googleDiagnosticLog
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        googleConnectionStatus = isGoogleConnected ? "Google 계정 연결됨" : "진단 로그 복사 완료"
    }


    func saveDashboardSecret() {
        do {
            try DashboardKeychain.save(dashboardSecret.trimmingCharacters(in: .whitespacesAndNewlines))
            dashboardConnectionStatus = "서버 연결 확인 중..."
            lastDashboardPayloadSignature = ""
            Task { await sendDashboardHeartbeat(force: true) }
        } catch {
            dashboardConnectionStatus = "키 저장 실패: \(error.localizedDescription)"
        }
    }

    private func scheduleDashboardHeartbeat() {
        dashboardChangeTask?.cancel()
        dashboardChangeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled, let self else { return }
            // Keep the debounce task separate from the network task.
            // Cancelling a newer debounce must not cancel an in-flight URLSession request.
            Task { @MainActor [weak self] in
                await self?.sendDashboardHeartbeat()
            }
        }
    }

    private func sendDashboardHeartbeat(force: Bool = false) async {
        guard !isSendingDashboardHeartbeat else { return }
        isSendingDashboardHeartbeat = true
        defer { isSendingDashboardHeartbeat = false }
        let secret = dashboardSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { dashboardConnectionStatus = "연결 키를 입력하세요."; return }
        let endpoint = URL(string: "https://moro-waves-dashboard.vercel.app/api/heartbeat")!
        let isRunning = automation.isRunning
        let rawProgress = isVideoRendering ? videoProgress : (isUploading ? uploadProgress : playlistProgress)
        let progress = floor(rawProgress * 20) / 20 * 100
        let stage: String
        if isUploading { stage = "YouTube 업로드" }
        else if isVideoRendering { stage = "영상 렌더링" }
        else if isAnalyzing { stage = "트랙 분석" }
        else if isGeneratingImage { stage = "배경 이미지 생성" }
        else if isRunning { stage = "플레이리스트 제작" }
        else { stage = "대기 중" }
        let stepNames = ["음원 선정", "트랙 분석 및 메타데이터", "영상 렌더링", "YouTube 업로드", "원본 음원 정리"]
        let steps: [[String: String]] = stepNames.enumerated().map { index, name in
            let state: String
            if index == 0 { state = tracks.isEmpty ? "대기" : "완료" }
            else if index == 1 { state = !metadataJSON.isEmpty ? "완료" : (isAnalyzing ? "진행 중" : "대기") }
            else if index == 2 { state = videoProgress >= 1 ? "완료" : (isVideoRendering ? "진행 중" : (videoStatus == "영상 제작 완료" ? "완료" : "대기")) }
            else if index == 3 { state = uploadProgress >= 1 ? "완료" : (isUploading ? "진행 중" : (uploadStatus.contains("완료") ? "완료" : "대기")) }
            else { state = automation.logText.contains("원본 이동") || automation.logText.contains("업로드 완료") ? "완료" : "대기" }
            let detail = index == 2 ? "영상 렌더링 중" : (index == 3 ? uploadStatus : (index == 1 ? status : ""))
            return ["state": state, "detail": detail]
        }
        let logLines = automation.logText.split(separator: "\n").suffix(40).map { line -> [String: String] in
            let value = String(line)
            return ["message": value, "time": String(value.prefix(26))]
        }
        let payload: [String: Any] = [
            "status": status,
            "stage": stage,
            "detail": isVideoRendering ? "영상 렌더링 중" : (isUploading ? uploadStatus : status),
            "jobTitle": projectName,
            "progress": progress,
            "progressLabel": isVideoRendering ? "영상 렌더링 진행률" : (isUploading ? "YouTube 업로드 진행률" : "플레이리스트 제작 진행률"),
            "elapsed": "",
            "isRunning": isRunning,
            "googleConnected": isGoogleConnected,
            "channelName": youtubeChannelName,
            "lastRunAt": automation.lastRunAt.map { ISO8601DateFormatter().string(from: $0) } as Any? ?? NSNull(),
            "nextRunAt": automation.nextRunAt.map { ISO8601DateFormatter().string(from: $0) } as Any? ?? NSNull(),
            "tracks": tracks.map { ["title": trackTitle(from: $0.url), "state": $0.analysis == nil ? "선정 완료" : "분석 완료"] },
            "steps": steps,
            "logs": logLines
        ]
        let signatureData = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
        let signature = signatureData.base64EncodedString()
        guard force || signature != lastDashboardPayloadSignature else { return }

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 12
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed])
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            if (200...299).contains(code) {
                lastDashboardPayloadSignature = signature
                dashboardConnectionStatus = "연결됨"
            } else {
                dashboardConnectionStatus = code == 401 || code == 403
                    ? "연결 끊김 · 연결 키 인증 실패"
                    : "연결 끊김 · HTTP \(code)"
            }
        } catch {
            dashboardConnectionStatus = "연결 끊김 · \(error.localizedDescription)"
        }
    }

    private func loadSettings() {
        if let data = try? Data(contentsOf: settingsURL), let value = try? JSONDecoder().decode(AutoPublisherSettings.self, from: data) { playlistSelectionCount = min(30, max(1, value.playlistSelectionCount)) }
    }
    func setPlaylistSelectionCount(_ value: Int) {
        playlistSelectionCount = min(30, max(1, value))
        try? FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(AutoPublisherSettings(playlistSelectionCount: playlistSelectionCount)) { try? data.write(to: settingsURL, options: .atomic) }
    }
    private func refreshVideoProgress() {
        guard isVideoRendering, let started = videoStartedAt else { return }
        let elapsed = Date().timeIntervalSince(started)
        let estimate = max(1, estimatedVideoSeconds)
        videoProgress = min(0.95, elapsed / estimate)
        let elapsedText = Self.durationText(elapsed)
        let estimateText = Self.durationText(estimate)
        videoProgressLabel = elapsed >= estimate
            ? "예상 시간 초과 · \(elapsedText) 경과"
            : "\(Int(videoProgress * 100))% · \(elapsedText) / 약 \(estimateText)"
    }

    private static func durationText(_ seconds: Double) -> String {
        let value = max(0, Int(seconds))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    func refreshUpdateStatus() {
        guard isUpdating else { return }
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("dailySong/AutomationData/auto-publisher-update.log")
        if let content = try? String(contentsOf: logURL, encoding: .utf8) {
            updateLogText = String(content.suffix(24000))
            if let lastLine = content.split(separator: "\n").last, updateProcess?.isRunning == true {
                updateMessage = String(lastLine)
            }
        }
        if let process = updateProcess, !process.isRunning {
            isUpdating = false
            updateMessage = process.terminationStatus == 0
                ? "업데이트 완료. 새 버전이 실행됩니다."
                : "업데이트 실패. 로그를 확인하세요."
            updateProcess = nil
        }
    }

    private func isInsufficientAudioRetryDue() -> Bool {
        guard let raw = try? String(contentsOf: insufficientAudioRetryURL, encoding: .utf8),
              let retryDate = ISO8601DateFormatter().date(from: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return Date() >= retryDate
    }

    private func scheduleInsufficientAudioRetryForTomorrow() throws {
        try FileManager.default.createDirectory(
            at: insufficientAudioRetryURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) else {
            throw NSError(domain: "Automation", code: 20, userInfo: [NSLocalizedDescriptionKey: "다음 날 재확인 날짜를 계산하지 못했습니다."])
        }
        try ISO8601DateFormatter().string(from: tomorrow).write(
            to: insufficientAudioRetryURL,
            atomically: true,
            encoding: .utf8
        )
    }

    private func schedulerLoop() async {
        while !Task.isCancelled {
            let retryDue = isInsufficientAudioRetryDue()
            if (automation.needsRecovery || automation.isDue || retryDue) && !automation.isRunning {
                let trigger = automation.needsRecovery
                    ? "중단 작업 복구"
                    : (retryDue ? "음원 부족 다음 날 재확인" : "정기 실행")
                await runAutomationCycle(trigger: trigger)
            }
            try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
        }
    }

    func runAutomationCycle(trigger: String = "수동 실행") async {
        let isRecoveryRun = automation.needsRecovery
        do { try automation.begin(trigger: trigger) }
        catch { status = error.localizedDescription; return }
        status = "자동 플레이리스트 실행을 시작합니다."
        isUploading = false
        uploadProgress = 0
        uploadStatus = "대기 중"
        isVideoRendering = false
        videoStartedAt = nil
        videoProgress = 0
        videoProgressLabel = "대기 중"
        videoStatus = "대기 중"
        do {
            let pendingURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/AutomationData/pending-upload.txt")
            if let pendingPath = try? String(contentsOf: pendingURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
               !pendingPath.isEmpty, FileManager.default.fileExists(atPath: pendingPath) {
                let video = URL(fileURLWithPath: pendingPath)
                videoProgress = 1; videoStatus = "영상 제작 완료"; videoProgressLabel = "완료"
                let project = video.deletingLastPathComponent().deletingLastPathComponent()
                let usedSources = project.appendingPathComponent("used-source-paths.txt")
                if !FileManager.default.fileExists(atPath: usedSources.path),
                   let reportData = try? Data(contentsOf: project.appendingPathComponent("track-analyses.json")),
                   let reports = try? JSONSerialization.jsonObject(with: reportData) as? [[String: Any]] {
                    let paths = reports.compactMap { $0["source_path"] as? String }
                    try? paths.joined(separator: "\n").write(to: usedSources, atomically: true, encoding: .utf8)
                }
                automation.record("업로드 재시도", "이전 영상 업로드 재시도: \(video.lastPathComponent)")
                try await uploadAutomationProject(video: video, project: project)
                try? FileManager.default.removeItem(at: pendingURL)
                automation.finish(success: true, detail: "보류 중이던 영상 업로드 완료")
                status = "보류 중이던 영상 업로드를 완료했습니다."
                return
            }

            if let ready = findReadyProject() {
                videoProgress = 1; videoStatus = "영상 제작 완료"; videoProgressLabel = "완료"
                automation.record("기존 프로젝트 우선", "완성된 미업로드 프로젝트를 먼저 업로드합니다.")
                try await uploadAutomationProject(video: ready.video, project: ready.project)
                try? FileManager.default.removeItem(at: pendingURL)
                automation.finish(success: true, detail: "기존 프로젝트 업로드 완료")
                status = "기존 프로젝트 업로드를 완료했습니다."
                return
            }
            let source = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/songs", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            let supported = Set(["mp3", "m4a", "wav", "aac", "flac"])
            let projectRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/PlaylistStudioData", isDirectory: true)
            let priorUsedPaths = (try? FileManager.default.contentsOfDirectory(at: projectRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]))?
                .compactMap { try? String(contentsOf: $0.appendingPathComponent("used-source-paths.txt"), encoding: .utf8) }
                .flatMap { $0.split(separator: "\n").map(String.init) } ?? []
            let usedPathSet = Set(priorUsedPaths)
            let candidates = try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
                .filter { supported.contains($0.pathExtension.lowercased()) }
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .filter { !usedPathSet.contains($0.standardizedFileURL.path) }
            automation.record("음원 검색", "Songs 폴더에서 사용 가능한 음원 \(candidates.count)곡 확인")
            let requiredCount = playlistSelectionCount
            let automationData = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/AutomationData", isDirectory: true)
            let selectionCheckpoint = automationData.appendingPathComponent("in-progress-selected-paths.txt")
            let analysisCheckpoint = automationData.appendingPathComponent("in-progress-analyses.json")
            let savedSelection = isRecoveryRun
                ? ((try? String(contentsOf: selectionCheckpoint, encoding: .utf8)) ?? "").split(separator: "\n").map { URL(fileURLWithPath: String($0)) }.filter { FileManager.default.fileExists(atPath: $0.path) }
                : []
            let selectedURLs: [URL]
            if savedSelection.count == requiredCount {
                selectedURLs = savedSelection
                automation.record("복구", "기존에 선정한 음원 \(requiredCount)곡을 그대로 이어서 사용합니다.")
            } else {
                guard candidates.count >= requiredCount else {
                    let isScheduledAttempt = trigger == "정기 실행" || trigger == "음원 부족 다음 날 재확인"
                    if isScheduledAttempt {
                        do {
                            try scheduleInsufficientAudioRetryForTomorrow()
                            automation.record("다음 날 재예약", "미사용 음원이 \(requiredCount)곡보다 적습니다. 현재 \(candidates.count)곡이며 내일 같은 시간에 다시 확인합니다.")
                        } catch {
                            automation.record("재예약 실패", "다음 날 재확인 예약을 저장하지 못했습니다: \(error.localizedDescription)")
                        }
                    } else {
                        automation.record("건너뜀", "미사용 음원이 \(requiredCount)곡 미만입니다. 현재 \(candidates.count)곡입니다.")
                    }
                    automation.finish(success: true, detail: isScheduledAttempt ? "음원 부족으로 건너뜀 · 다음 날 재확인" : "음원 부족으로 제작 건너뜀")
                    status = isScheduledAttempt
                        ? "미사용 음원이 \(requiredCount)곡보다 적어 제작을 건너뛰었습니다. 내일 같은 시간에 다시 확인합니다."
                        : "미사용 음원이 \(requiredCount)곡 미만이라 이번 실행은 건너뜁니다."
                    return
                }
                try? FileManager.default.removeItem(at: insufficientAudioRetryURL)
                selectedURLs = Array(candidates.shuffled().prefix(requiredCount))
                try FileManager.default.createDirectory(at: automationData, withIntermediateDirectories: true)
                try selectedURLs.map { $0.standardizedFileURL.path }.joined(separator: "\n").write(to: selectionCheckpoint, atomically: true, encoding: .utf8)
                try? FileManager.default.removeItem(at: analysisCheckpoint)
                automation.record("음원 선정", "미사용 음원 \(requiredCount)곡 무작위 선정 완료")
            }
            playlistProgress = 0.05
            tracks = selectedURLs.map { Track(url: $0, originalURL: $0) }
            let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                throw NSError(domain: "Automation", code: 10, userInfo: [NSLocalizedDescriptionKey: "Gemini API 키가 없습니다. Playlist Studio에서 키를 저장하세요."])
            }

            var analyses: [String] = []
            var cachedAnalyses = (try? Data(contentsOf: analysisCheckpoint)).flatMap { try? JSONDecoder().decode([String?].self, from: $0) } ?? []
            if cachedAnalyses.count < requiredCount { cachedAnalyses += Array(repeating: nil, count: requiredCount - cachedAnalyses.count) }
            for (index, url) in selectedURLs.enumerated() {
                status = "자동 분석 중 \(index + 1)/\(requiredCount)"
                playlistProgress = 0.05 + 0.65 * Double(index) / Double(requiredCount)
                if let cached = cachedAnalyses[index], !cached.isEmpty {
                    tracks[index].analysis = cached
                    analyses.append(cached)
                    automation.record("복구", "\(index + 1)/\(requiredCount) 기존 분석 결과 재사용")
                    continue
                }
                automation.record("트랙 분석", "\(index + 1)/\(requiredCount) 트랙 분석")
                let result = try await GeminiService.analyzeAudio(url: url, key: key)
                tracks[index].analysis = result
                analyses.append(result)
                cachedAnalyses[index] = result
                if let data = try? JSONEncoder().encode(cachedAnalyses) { try? data.write(to: analysisCheckpoint, options: .atomic) }
            }

            status = "플레이리스트 제목·설명 생성 중..."
            playlistProgress = 0.78
            automation.record("메타데이터", "\(requiredCount)곡 분석 결과로 YouTube 메타데이터 생성")
            metadataJSON = try await GeminiService.createPlaylistMetadata(analyses: analyses, key: key)
            guard let metadataData = metadataJSON.data(using: .utf8),
                  let metadata = try JSONSerialization.jsonObject(with: metadataData) as? [String: Any] else {
                throw NSError(domain: "Automation", code: 11, userInfo: [NSLocalizedDescriptionKey: "Gemini 메타데이터 JSON을 해석하지 못했습니다."])
            }
            projectName = metadata["playlist_title"] as? String ?? "MORO WAVES Playlist"
            hookTitle = metadata["hook_title"] as? String ?? projectName
            let tracklist = formattedTracklist()
            playlistDescription = (metadata["description"] as? String ?? "") + (tracklist.isEmpty ? "" : "\n\nTracklist\n" + tracklist)
            hashtagsText = (metadata["hashtags"] as? [String] ?? []).joined(separator: " ")
            var metadataObject = metadata
            metadataObject["description"] = playlistDescription
            metadataObject["hashtags"] = hashtagsText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if let updated = try? JSONSerialization.data(withJSONObject: metadataObject, options: [.prettyPrinted, .sortedKeys]) {
                metadataJSON = String(data: updated, encoding: .utf8) ?? metadataJSON
            }
            do {
                let korean = try await GeminiService.translatePlaylistMetadataToKorean(englishJSON: metadataJSON, key: key)
                if let data = korean.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    koreanTitle = object["playlist_title"] as? String ?? ""
                    koreanHookTitle = object["hook_title"] as? String ?? ""
                    koreanDescription = object["description"] as? String ?? ""
                    koreanHashtagsText = (object["hashtags"] as? [String] ?? []).joined(separator: " ")
                    automation.record("번역", "한국어 확인용 번역 완료")
                }
            } catch { automation.record("번역 경고", "한국어 번역 실패, 영어 메타데이터로 계속 진행: \(error.localizedDescription)") }

            playlistProgress = 0.88
            videoStatus = "배경 이미지 생성 중"
            status = "플레이리스트 배경 이미지 생성 중..."
            automation.record("배경 이미지", "Cloudflare 무료 이미지 생성 우선, 실패 시 Gemini 사용")
            let image = try await createAutomationBackground(key: key)
            background = image
            playlistProgress = 0.93
            videoStatus = "렌더링 준비 중"
            status = "영상 렌더링 중..."
            let totalAudioSeconds = tracks.reduce(0.0) { total, track in
                let seconds = AVURLAsset(url: track.url).duration.seconds
                return total + (seconds.isFinite && seconds > 0 ? seconds : 0)
            }
            estimatedVideoSeconds = max(120, totalAudioSeconds * 0.45)
            videoStartedAt = Date()
            videoProgress = 0
            videoProgressLabel = "0% · 00:00 / 약 \(Self.durationText(estimatedVideoSeconds))"
            videoStatus = "렌더링 중"
            isVideoRendering = true
            automation.record("영상 제작", "FFmpeg MP4 및 오디오 비주얼라이저 생성")
            let result = try await renderAutomationVideo(background: image)
            isVideoRendering = false
            videoStartedAt = nil
            videoProgress = 1
            videoProgressLabel = "완료"
            videoStatus = "영상 제작 완료"
            playlistProgress = 1.0
            try FileManager.default.createDirectory(at: pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try result.video.path.write(to: pendingURL, atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: selectionCheckpoint)
            try? FileManager.default.removeItem(at: analysisCheckpoint)
            automation.record("영상 제작 완료", result.video.path)
            if !result.moveFailures.isEmpty { automation.record("원본 이동 경고", result.moveFailures.joined(separator: " / ")) }
            try await uploadAutomationProject(video: result.video, project: result.project)
            try FileManager.default.removeItem(at: pendingURL)
            automation.finish(success: true, detail: "영상 제작 및 YouTube 공개 업로드 완료")
            status = "자동 플레이리스트 제작 및 공개 업로드 완료."
        } catch {
            isVideoRendering = false
            videoStartedAt = nil
            if videoStatus == "렌더링 중" || videoStatus == "렌더링 준비 중" || videoStatus == "배경 이미지 생성 중" { videoStatus = "제작 실패" }
            if uploadStatus == "업로드 준비 중" || uploadStatus.hasPrefix("업로드 중") { uploadStatus = "업로드 실패" }
            automation.record("오류 상세", String(reflecting: error))
            automation.finish(success: false, detail: error.localizedDescription)
            status = "자동화 실패: \(error.localizedDescription)"
        }
    }

    private func findReadyProject() -> (project: URL, video: URL)? {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/PlaylistStudioData", isDirectory: true)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for project in folders.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
            let marker = project.appendingPathComponent("youtube-video-id.txt")
            if let id = try? String(contentsOf: marker, encoding: .utf8), !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let metadata = project.appendingPathComponent("playlist-metadata.json")
            let output = project.appendingPathComponent("output")
            guard FileManager.default.fileExists(atPath: metadata.path), let videos = try? FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil), let video = videos.first(where: { $0.pathExtension.lowercased() == "mp4" }), ((try? FileManager.default.attributesOfItem(atPath: video.path)[.size] as? NSNumber)?.intValue ?? 0) > 0 else { continue }
            return (project, video)
        }
        return nil
    }

    private func createAutomationBackground(key: String) async throws -> URL {
        guard let data = metadataJSON.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let prompt = object["visual_prompt"] as? String, !prompt.isEmpty else {
            throw NSError(domain: "Automation", code: 12, userInfo: [NSLocalizedDescriptionKey: "이미지 생성 프롬프트가 없습니다."])
        }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/PlaylistStudioData/Imports/Background")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let raw = folder.appendingPathComponent("AUTO-\(stamp).jpg")
        if let credentials = loadCloudflareCredentials() {
            do {
                try await GeminiService.generateImageWithCloudflare(prompt: prompt, accountID: credentials.accountID, apiToken: credentials.apiToken, destination: raw)
                automation.record("배경 이미지", "Cloudflare FLUX.1 schnell 생성 성공")
            } catch {
                automation.record("배경 이미지 대체", "Cloudflare 실패: \(error.localizedDescription). Gemini로 재시도")
                try await GeminiService.generateImage(prompt: prompt, key: key, destination: raw)
            }
        } else {
            automation.record("배경 이미지", "Cloudflare 설정이 없어 Gemini 이미지 생성 사용")
            try await GeminiService.generateImage(prompt: prompt, key: key, destination: raw)
        }
        let titled = folder.appendingPathComponent("AUTO-TITLE-\(stamp).png")
        try makeHookImage(source: raw, title: hookTitle, destination: titled)
        return titled
    }

    private func renderAutomationVideo(background: URL) async throws -> (project: URL, video: URL, moveFailures: [String]) {
        guard !ffmpegPath.isEmpty else {
            throw NSError(domain: "Automation", code: 13, userInfo: [NSLocalizedDescriptionKey: "FFmpeg를 찾을 수 없습니다."])
        }
        let selected = tracks
        let base = projectFolder
        let ffmpeg = ffmpegPath
        let name = projectName.isEmpty ? "MORO WAVES Playlist" : projectName
        let savedMetadata = metadataJSON
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            let safe = name.replacingOccurrences(of: "/", with: "-")
            let project = base.appendingPathComponent("\(safe)-\(Int(Date().timeIntervalSince1970))")
            let audioDir = project.appendingPathComponent("UsedAudio")
            let outputDir = project.appendingPathComponent("output")
            try fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
            let bgCopy = project.appendingPathComponent("background.\(background.pathExtension.isEmpty ? "jpg" : background.pathExtension)")
            try fm.copyItem(at: background, to: bgCopy)
            try savedMetadata.write(to: project.appendingPathComponent("playlist-metadata.json"), atomically: true, encoding: .utf8)
            let reports = selected.enumerated().map { index, track in
                ["track_number": index + 1, "filename": track.url.lastPathComponent, "source_path": track.originalURL?.standardizedFileURL.path ?? track.url.standardizedFileURL.path, "analysis": track.analysis ?? "미분석"] as [String: Any]
            }
            let reportData = try JSONSerialization.data(withJSONObject: reports, options: [.prettyPrinted, .sortedKeys])
            try reportData.write(to: project.appendingPathComponent("track-analyses.json"), options: .atomic)
            let list = project.appendingPathComponent("audio-list.txt")
            let lines = selected.map { "file '\($0.url.path.replacingOccurrences(of: "'", with: "'\\''"))'" }
            try lines.joined(separator: "\n").write(to: list, atomically: true, encoding: .utf8)
            let joined = project.appendingPathComponent("playlist-audio.m4a")
            let video = outputDir.appendingPathComponent("\(safe).mp4")
            func run(_ args: [String]) throws {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: ffmpeg)
                process.arguments = args
                let pipe = Pipe()
                process.standardError = pipe
                process.standardOutput = Pipe()
                try process.run()
                let errorData = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    let detail = String(data: errorData, encoding: .utf8) ?? "FFmpeg 오류"
                    throw NSError(domain: "FFmpeg", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: String(detail.suffix(2500))])
                }
            }
            try run(["-loglevel","error","-y","-f","concat","-safe","0","-i",list.path,"-vn","-c:a","aac","-b:a","192k",joined.path])
            try run(["-loglevel","error","-y","-loop","1","-framerate","30","-i",bgCopy.path,"-i",joined.path,"-filter_complex","[0:v]scale=1920:1080:force_original_aspect_ratio=decrease,pad=1920:1080:(ow-iw)/2:(oh-ih)/2[bg];[1:a]showfreqs=s=24x35:mode=bar:ascale=log:fscale=log:win_size=2048:colors=0xD8B77A:rate=30,scale=408x35:flags=neighbor,drawgrid=w=17:h=1000:t=5:c=black@1,format=rgba,colorkey=black:0.08:0.0[eq];[bg][eq]overlay=(W-w)/2:980:shortest=1[v]","-map","[v]","-map","1:a","-c:v","libx264","-tune","stillimage","-pix_fmt","yuv420p","-r","30","-c:a","aac","-b:a","192k","-shortest","-movflags","+faststart",video.path])
            let usedPaths = selected.compactMap { $0.originalURL?.standardizedFileURL.path }
            let pendingURL = fm.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/AutomationData/pending-upload.txt")
            try fm.createDirectory(at: pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try video.path.write(to: pendingURL, atomically: true, encoding: .utf8)
            try usedPaths.joined(separator: "\n").write(to: project.appendingPathComponent("used-source-paths.txt"), atomically: true, encoding: .utf8)
            var failures: [String] = []
            for track in selected {
                guard let original = track.originalURL, fm.fileExists(atPath: original.path) else { continue }
                do {
                    let destination = audioDir.appendingPathComponent(original.lastPathComponent)
                    if fm.fileExists(atPath: destination.path) {
                        throw NSError(domain: "Automation", code: 14, userInfo: [NSLocalizedDescriptionKey: "UsedAudio에 같은 파일명이 이미 있습니다: \(original.lastPathComponent)"])
                    }
                    do { try fm.moveItem(at: original, to: destination) }
                    catch { try fm.copyItem(at: original, to: destination); try fm.removeItem(at: original) }
                } catch { failures.append("\(original.lastPathComponent): \(error.localizedDescription)") }
            }
            return (project, video, failures)
        }.value
    }

    private func uploadAutomationProject(video: URL, project: URL) async throws {
        isUploading = true
        uploadProgress = 0
        uploadStatus = "업로드 준비 중"
        defer { isUploading = false }
        let metadataURL = project.appendingPathComponent("playlist-metadata.json")
        let data = try Data(contentsOf: metadataURL)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Automation", code: 15, userInfo: [NSLocalizedDescriptionKey: "업로드 메타데이터를 읽을 수 없습니다."])
        }
        let title = object["playlist_title"] as? String ?? video.deletingPathExtension().lastPathComponent
        let description = object["description"] as? String ?? ""
        let tags = object["hashtags"] as? [String] ?? []
        let thumbnail = project.appendingPathComponent("background.jpg")
        let thumbnailPNG = project.appendingPathComponent("background.png")
        let thumbURL = FileManager.default.fileExists(atPath: thumbnailPNG.path) ? thumbnailPNG : (FileManager.default.fileExists(atPath: thumbnail.path) ? thumbnail : nil)
        let uploadMarker = project.appendingPathComponent("youtube-video-id.txt")
        let videoID: String
        if let savedID = try? String(contentsOf: uploadMarker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !savedID.isEmpty {
            videoID = savedID
            automation.record("업로드 중복 방지", "이미 업로드된 영상 ID를 확인했습니다: \(videoID). 재업로드하지 않고 이력만 복구합니다.")
        } else {
            automation.record("YouTube 인증", "기존 Publisher 앱의 macOS 키체인 OAuth 토큰으로 채널 권한 확인")
            videoID = try await AutomaticYouTubePublisher.upload(video: video, project: project, title: title, description: description, tags: tags, thumbnail: thumbURL, progress: { [weak self] value in
                self?.uploadProgress = value
                self?.uploadStatus = "업로드 중 · \(Int(value * 100))%"
            })
            // 업로드 성공 직후 영상 ID를 프로젝트에 기록해, 이력 저장 오류가 나도 중복 업로드하지 않습니다.
            try videoID.write(to: uploadMarker, atomically: true, encoding: .utf8)
        }
        let historyFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/YouTubePublisherData")
        try FileManager.default.createDirectory(at: historyFolder, withIntermediateDirectories: true)
        let historyURL = historyFolder.appendingPathComponent("upload-history.txt")
        let old = (try? String(contentsOf: historyURL, encoding: .utf8)) ?? ""
        let entry = "\(Date()) · \(title) · https://youtu.be/\(videoID)"
        if !old.contains("https://youtu.be/\(videoID)") {
            try (old.isEmpty ? entry : old + "\n" + entry).write(to: historyURL, atomically: true, encoding: .utf8)
        }
        let uploadedURL = historyFolder.appendingPathComponent("uploaded-projects.txt")
        let existing = (try? String(contentsOf: uploadedURL, encoding: .utf8)) ?? ""
        let paths = Set(existing.split(separator: "\n").map(String.init)).union([video.standardizedFileURL.path])
        try paths.sorted().joined(separator: "\n").write(to: uploadedURL, atomically: true, encoding: .utf8)
        uploadProgress = 1
        uploadStatus = "업로드 완료"
        automation.record("YouTube 업로드 완료", "공개 업로드 성공: https://www.youtube.com/watch?v=\(videoID)")
    }

    private func migrateProjectDataFolder() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let oldFolder = home.appendingPathComponent("dailySong/MoroWaves")
        let newFolder = home.appendingPathComponent("dailySong/PlaylistStudioData")
        guard !fm.fileExists(atPath: newFolder.path),
              fm.fileExists(atPath: oldFolder.path) else { return }
        do {
            try fm.moveItem(at: oldFolder, to: newFolder)
        } catch {
            status = "기존 프로젝트 폴더 이전 실패: \(error.localizedDescription)"
        }
    }

    func copyLogs() {
        let content = logHistory.isEmpty ? status : logHistory
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        status = "로그를 클립보드에 복사했습니다."
    }

    func saveGeminiKey() {
        do { try GeminiKeychain.save(apiKey.trimmingCharacters(in: .whitespacesAndNewlines)); keySaved = true; status = "Gemini API 키를 macOS 키체인에 저장했습니다." }
        catch { status = "키 저장 실패: \(error.localizedDescription)" }
    }

    private func trackTitle(from url: URL) -> String {
        let filename = url.deletingPathExtension().lastPathComponent
        let pattern = #"\d{4}-\d{2}-\d{2}_(.+)$"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: filename, range: NSRange(filename.startIndex..., in: filename)),
           let range = Range(match.range(at: 1), in: filename) {
            return String(filename[range]).replacingOccurrences(of: "_", with: " ")
        }
        return filename
    }

    private func formattedTracklist() -> String {
        var elapsed: Double = 0
        return tracks.map { track in
            let seconds = max(0, AVURLAsset(url: track.url).duration.seconds)
            let timestamp = Int(elapsed.rounded(.down))
            let hours = timestamp / 3600
            let minutes = (timestamp % 3600) / 60
            let secs = timestamp % 60
            let line = String(format: "%02d:%02d:%02d %@", hours, minutes, secs, trackTitle(from: track.url))
            if seconds.isFinite && seconds > 0 { elapsed += seconds }
            return line
        }.joined(separator: "\n")
    }

    func analyzeTracksAndCreatePlaylist(generateImageAfter: Bool = true) {
        guard !isAnalyzing else { return }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { status = "Gemini API 키를 입력하고 저장하세요."; return }
        guard !tracks.isEmpty else { status = "먼저 음원을 선택하세요."; return }
        isAnalyzing = true
        status = "Gemini가 트랙을 분석하고 있습니다..."
        Task {
            do {
                var results: [String] = []
                for index in tracks.indices {
                    status = "트랙 분석 중 \(index + 1)/\(tracks.count): \(tracks[index].url.lastPathComponent)"
                    let result = try await GeminiService.analyzeAudio(url: tracks[index].url, key: key)
                    tracks[index].analysis = result
                    results.append(result)
                }
                status = "전체 플레이리스트 제목과 설명을 생성하고 있습니다..."
                let metadata = try await GeminiService.createPlaylistMetadata(analyses: results, key: key)
                metadataJSON = metadata
                if let data = metadata.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    projectName = object["playlist_title"] as? String ?? projectName
                    hookTitle = object["hook_title"] as? String ?? projectName
                    let generatedDescription = object["description"] as? String ?? ""
                    let timestampList = formattedTracklist()
                    playlistDescription = generatedDescription + (timestampList.isEmpty ? "" : "\n\nTracklist\n" + timestampList)
                    hashtagsText = (object["hashtags"] as? [String] ?? []).joined(separator: " ")
                    tracklistSummary = object["tracklist_summary"] as? String ?? ""
                }
                do {
                    let koreanJSON = try await GeminiService.translatePlaylistMetadataToKorean(englishJSON: metadata, key: key)
                    if let data = koreanJSON.data(using: .utf8),
                       let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        koreanTitle = object["playlist_title"] as? String ?? ""
                        koreanHookTitle = object["hook_title"] as? String ?? ""
                        let translatedDescription = object["description"] as? String ?? ""
                        let timestampList = formattedTracklist()
                        koreanDescription = translatedDescription + (timestampList.isEmpty ? "" : "\n\n트랙 목록\n" + timestampList)
                        koreanHashtagsText = (object["hashtags"] as? [String] ?? []).joined(separator: " ")
                        koreanTracklistSummary = object["tracklist_summary"] as? String ?? ""
                    }
                } catch {
                    koreanTitle = "번역 실패"
                    koreanDescription = error.localizedDescription
                    koreanHashtagsText = ""
                    koreanTracklistSummary = ""
                }
                if generateImageAfter {
                    status = "유튜브 정보 생성 완료. AI 배경 이미지를 생성합니다..."
                    generateAIBackground()
                } else {
                    status = "유튜브 정보 다시 생성 완료."
                }
            } catch { status = "Gemini 분석 실패: \(error.localizedDescription)" }
            isAnalyzing = false
        }
    }

    private func loadCloudflareCredentials() -> (accountID: String, apiToken: String)? {
        func readValue(_ name: String) -> String? {
            if let value = ProcessInfo.processInfo.environment[name],
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let envFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/.env")
            if let contents = try? String(contentsOf: envFile, encoding: .utf8) {
                for line in contents.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix(name + "=") {
                        let value = String(trimmed.dropFirst(name.count + 1))
                            .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                        if !value.isEmpty { return value }
                    }
                }
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            process.arguments = ["getenv", name]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0,
                   let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty { return value }
            } catch { }
            return nil
        }
        guard let accountID = readValue("CLOUDFLARE_ACCOUNT_ID"),
              let apiToken = readValue("CLOUDFLARE_API_TOKEN") else { return nil }
        return (accountID, apiToken)
    }

    func generateAIBackground() {
        guard !isGeneratingImage else { return }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { status = "Gemini API 키를 입력하고 저장하세요."; return }
        guard !metadataJSON.isEmpty else { status = "먼저 음원 분석을 완료하세요."; return }
        guard let data = metadataJSON.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let prompt = object["visual_prompt"] as? String else { status = "이미지 프롬프트를 찾을 수 없습니다."; return }
        isGeneratingImage = true
        status = "Gemini가 플레이리스트 배경 이미지를 생성하고 있습니다..."
        Task {
            do {
                let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/PlaylistStudioData/Imports/Background")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let destination = folder.appendingPathComponent("MORO-WAVES-\(Int(Date().timeIntervalSince1970)).jpg")
                if let credentials = loadCloudflareCredentials() {
                    status = "무료 AI 우선 사용: Cloudflare FLUX.1 schnell 이미지 생성 중..."
                    do {
                        try await GeminiService.generateImageWithCloudflare(prompt: prompt, accountID: credentials.accountID, apiToken: credentials.apiToken, destination: destination)
                        status = "무료 AI(Cloudflare FLUX.1 schnell) 이미지 생성 완료. 후킹 타이틀을 적용합니다..."
                    } catch let cloudflareError {
                        status = "Cloudflare 무료 AI 사용 불가. Gemini 이미지 생성으로 전환합니다..."
                        do {
                            try await GeminiService.generateImage(prompt: prompt, key: key, destination: destination)
                        } catch let geminiError {
                            let detail = "Cloudflare: \(cloudflareError.localizedDescription)\\nGemini: \(geminiError.localizedDescription)"
                            throw NSError(domain: "MOROWAVES", code: (geminiError as NSError).code, userInfo: [NSLocalizedDescriptionKey: "무료 AI와 Gemini 이미지 생성이 모두 실패했습니다. \(detail)"])
                        }
                    }
                } else {
                    status = "Cloudflare 무료 AI 설정이 없어 Gemini 이미지 생성으로 진행합니다..."
                    try await GeminiService.generateImage(prompt: prompt, key: key, destination: destination)
                }
                let titled = folder.appendingPathComponent("MORO-WAVES-TITLE-\(Int(Date().timeIntervalSince1970)).png")
                let title = hookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    try makeHookImage(source: destination, title: title, destination: titled)
                    background = titled
                } else {
                    background = destination
                }
                status = "AI 배경 이미지와 후킹 타이틀 생성 완료. 영상 제작을 시작할 수 있습니다."
            } catch { status = "이미지 생성 실패: \(error.localizedDescription)" }
            isGeneratingImage = false
        }
    }

    func makeHookImage(source: URL, title: String, destination: URL) throws {
        guard let original = NSImage(contentsOf: source) else {
            throw NSError(domain: "MOROWAVES", code: -20, userInfo: [NSLocalizedDescriptionKey: "생성된 배경 이미지를 열 수 없습니다."])
        }
        let size = NSSize(width: 1920, height: 1080)
        let canvas = NSImage(size: size)
        canvas.lockFocus()
        let sourceSize = original.size
        let targetAspect = size.width / size.height
        let sourceAspect = sourceSize.width / sourceSize.height
        var sourceRect = NSRect(origin: .zero, size: sourceSize)
        if sourceAspect > targetAspect {
            let cropWidth = sourceSize.height * targetAspect
            sourceRect.origin.x = (sourceSize.width - cropWidth) / 2
            sourceRect.size.width = cropWidth
        } else if sourceAspect < targetAspect {
            let cropHeight = sourceSize.width / targetAspect
            sourceRect.origin.y = (sourceSize.height - cropHeight) / 2
            sourceRect.size.height = cropHeight
        }
        original.draw(in: NSRect(origin: .zero, size: size), from: sourceRect, operation: .sourceOver, fraction: 1)
        let left: CGFloat = 118
        let labelParagraph = NSMutableParagraphStyle()
        labelParagraph.alignment = .left
        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "AvenirNext-DemiBold", size: 19) ?? NSFont.systemFont(ofSize: 19, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.88),
            .paragraphStyle: labelParagraph,
            .kern: 6.0
        ]
        NSAttributedString(string: "M O R O   W A V E S   /   PLAYLIST", attributes: labelAttributes)
            .draw(in: NSRect(x: left, y: 282, width: 1500, height: 38))

        NSColor(calibratedRed: 0.88, green: 0.72, blue: 0.48, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: left, y: 254, width: 78, height: 4), xRadius: 2, yRadius: 2).fill()

        let titleParagraph = NSMutableParagraphStyle()
        titleParagraph.alignment = .left
        titleParagraph.lineBreakMode = .byWordWrapping
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 16
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont(name: "AvenirNext-Bold", size: 70) ?? NSFont.systemFont(ofSize: 70, weight: .bold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: titleParagraph,
            .shadow: shadow,
            .kern: 0.8
        ]
        NSAttributedString(string: title.uppercased(), attributes: titleAttributes)
            .draw(in: NSRect(x: left, y: 88, width: 1580, height: 150))
        canvas.unlockFocus()
        guard let tiff = canvas.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "MOROWAVES", code: -21, userInfo: [NSLocalizedDescriptionKey: "후킹 타이틀 이미지 저장에 실패했습니다."])
        }
        try png.write(to: destination, options: .atomic)
    }

    func locateFFmpeg() {
        let candidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
        ffmpegPath = candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? ""
        status = ffmpegPath.isEmpty ? "FFmpeg가 필요합니다. 터미널에서 brew install ffmpeg 실행 후 앱을 다시 여세요." : "준비 완료 · \(tracks.count)곡 선택됨"
    }

    func importCopy(_ url: URL, folder: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "dat" : url.pathExtension
        let dest = folder.appendingPathComponent("\(UUID().uuidString)-\(url.deletingPathExtension().lastPathComponent).\(ext)")
        try fm.copyItem(at: url, to: dest)
        return dest
    }

    func add(_ urls: [URL]) {
        let staging = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/PlaylistStudioData/Imports/Audio")
        let previousCount = tracks.count
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let copy = try importCopy(url, folder: staging)
                tracks.append(Track(url: copy, originalURL: url))
            } catch { status = "음원 복사 실패: \(error.localizedDescription)" }
        }
        if tracks.count > previousCount { audioAddRevision += 1 }
        status = "\(tracks.count)곡 추가됨. 음원 분석을 시작합니다..."
        if !tracks.isEmpty { analyzeTracksAndCreatePlaylist() }
    }

    func chooseBackground(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            background = try importCopy(url, folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/PlaylistStudioData/Imports/Background"))
        } catch { status = "배경 이미지 복사 실패: \(error.localizedDescription)" }
    }

    func render() {
        guard !isRendering else { return }
        guard !ffmpegPath.isEmpty else { status = "FFmpeg를 찾을 수 없습니다. brew install ffmpeg 후 다시 실행하세요."; return }
        guard !tracks.isEmpty else { status = "먼저 음원을 선택하세요."; return }
        guard let bg = background else { status = "배경 이미지를 선택하세요."; return }
        isRendering = true
        status = "영상 제작 준비 중..."
        let selected = tracks
        let ffmpeg = ffmpegPath
        let base = projectFolder
        let name = projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Playlist" : projectName
        var savedMetadata = metadataJSON
        if let data = metadataJSON.data(using: .utf8),
           var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            object["playlist_title"] = projectName
            object["hook_title"] = hookTitle
            object["description"] = playlistDescription
            object["hashtags"] = hashtagsText.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if let updated = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: updated, encoding: .utf8) { savedMetadata = text }
        }
        Task.detached(priority: .userInitiated) {
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: base, withIntermediateDirectories: true)
                let safe = name.replacingOccurrences(of: "/", with: "-")
                let project = base.appendingPathComponent("\(safe)-\(Int(Date().timeIntervalSince1970))")
                let audioDir = project.appendingPathComponent("UsedAudio")
                let outputDir = project.appendingPathComponent("output")
                try fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
                try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)
                let bgCopy = project.appendingPathComponent("background.\(bg.pathExtension.isEmpty ? "jpg" : bg.pathExtension)")
                try fm.copyItem(at: bg, to: bgCopy)
                if !savedMetadata.isEmpty {
                    try savedMetadata.write(to: project.appendingPathComponent("playlist-metadata.json"), atomically: true, encoding: .utf8)
                }
                let trackReports = selected.enumerated().map { index, track in
                    ["track_number": index + 1, "filename": track.url.lastPathComponent, "analysis": track.analysis ?? "미분석"] as [String: Any]
                }
                let reportData = try JSONSerialization.data(withJSONObject: trackReports, options: [.prettyPrinted, .sortedKeys])
                try reportData.write(to: project.appendingPathComponent("track-analyses.json"), options: .atomic)
                let list = project.appendingPathComponent("audio-list.txt")
                let lines = selected.map { "file '\($0.url.path.replacingOccurrences(of: "'", with: "'\\''"))'" }
                try lines.joined(separator: "\n").write(to: list, atomically: true, encoding: .utf8)
                let joined = project.appendingPathComponent("playlist-audio.m4a")
                let video = outputDir.appendingPathComponent("\(safe).mp4")
                func run(_ args: [String]) throws {
                    let p = Process(); p.executableURL = URL(fileURLWithPath: ffmpeg); p.arguments = args
                    let pipe = Pipe(); p.standardError = pipe; p.standardOutput = Pipe()
                    try p.run(); p.waitUntilExit()
                    if p.terminationStatus != 0 {
                        let data = pipe.fileHandleForReading.readDataToEndOfFile()
                        let msg = String(data: data, encoding: .utf8) ?? "FFmpeg 오류"
                        throw NSError(domain:"MOROWAVES", code:Int(p.terminationStatus), userInfo:[NSLocalizedDescriptionKey:String(msg.suffix(1800))])
                    }
                }
                try run(["-loglevel","error","-y","-f","concat","-safe","0","-i",list.path,"-vn","-c:a","aac","-b:a","192k",joined.path])
                try run(["-loglevel","error","-y","-loop","1","-framerate","30","-i",bgCopy.path,"-i",joined.path,"-filter_complex","[0:v]scale=1920:1080:force_original_aspect_ratio=decrease,pad=1920:1080:(ow-iw)/2:(oh-ih)/2[bg];[1:a]showfreqs=s=24x35:mode=bar:ascale=log:fscale=log:win_size=2048:colors=0xD8B77A:rate=30,scale=408x35:flags=neighbor,drawgrid=w=17:h=1000:t=5:c=black@1,format=rgba,colorkey=black:0.08:0.0[eq];[bg][eq]overlay=(W-w)/2:980:shortest=1[v]","-map","[v]","-map","1:a","-c:v","libx264","-tune","stillimage","-pix_fmt","yuv420p","-r","30","-c:a","aac","-b:a","192k","-shortest","-movflags","+faststart",video.path])
                // 영상 제작이 완료된 경우에만 원본 음원을 UsedAudio로 이동합니다.
                // 원본 이동에 실패하면 원본은 보존합니다. UsedAudio에는 원본만 보관합니다.
                var moveFailures: [String] = []
                for track in selected {
                    guard let original = track.originalURL, fm.fileExists(atPath: original.path) else { continue }
                    let access = original.startAccessingSecurityScopedResource()
                    defer { if access { original.stopAccessingSecurityScopedResource() } }
                    let ext = original.pathExtension.isEmpty ? "audio" : original.pathExtension
                    let baseName = original.deletingPathExtension().lastPathComponent
                    var destination = audioDir.appendingPathComponent(original.lastPathComponent)
                    if fm.fileExists(atPath: destination.path) {
                        destination = audioDir.appendingPathComponent("\(baseName)-\(UUID().uuidString).\(ext)")
                    }
                    do {
                        do { try fm.moveItem(at: original, to: destination) }
                        catch {
                            // 다른 볼륨 간 이동은 복사 후 원본 삭제 방식으로 처리합니다.
                            try fm.copyItem(at: original, to: destination)
                            try fm.removeItem(at: original)
                        }
                    } catch { moveFailures.append(original.lastPathComponent + ": " + error.localizedDescription) }
                }
                for track in selected where track.url.deletingLastPathComponent().lastPathComponent == "Audio" {
                    try? fm.removeItem(at: track.url)
                }
                await MainActor.run {
                    self.outputURL = video
                    self.status = moveFailures.isEmpty
                        ? "영상 제작 완료. 사용한 원본 음원을 UsedAudio로 이동했습니다: \(video.path)"
                        : "영상 제작 완료. 일부 원본 음원을 이동하지 못했습니다. 원본은 보존했고 프로젝트 복사본을 확인하세요. " + moveFailures.joined(separator: " / ")
                    self.isRendering = false
                }
            } catch {
                await MainActor.run { self.status = "제작 실패: \(error.localizedDescription)"; self.isRendering = false }
            }
        }
    }

    func preview() {
        if let outputURL { NSWorkspace.shared.open(outputURL) }
    }

    func openOutputFolder() {
        guard let outputURL else {
            status = "먼저 영상을 제작하세요."
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([outputURL])
    }

    func openAudioPicker() {
        let panel = NSOpenPanel()
        panel.title = "플레이리스트에 추가할 음원 선택"
        panel.message = "MP3, M4A, WAV 등 음원 파일을 선택하세요."
        try? FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        panel.directoryURL = sourceFolder
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    func copyUpdateLog() {
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("dailySong/AutomationData/auto-publisher-update.log")
        let content = (try? String(contentsOf: logURL, encoding: .utf8)) ?? updateLogText
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        updateMessage = "업데이트 로그를 클립보드에 복사했습니다."
    }

    func openUpdateLog() {
        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("dailySong/AutomationData/auto-publisher-update.log")
        NSWorkspace.shared.activateFileViewerSelecting([logURL])
    }

    func updateApp() {
        guard !automation.isRunning && !automation.needsRecovery else {
            status = "자동화 실행 또는 복구 대기 중에는 업데이트할 수 없습니다."
            return
        }
        guard !isUpdating else { return }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong")
        let script = root.appendingPathComponent("macos/update_moro_waves_auto_publisher.sh")
        guard FileManager.default.fileExists(atPath: root.path), FileManager.default.fileExists(atPath: script.path) else {
            status = "업데이트 스크립트를 찾을 수 없습니다. ~/dailySong 저장소 위치를 확인하세요."
            return
        }
        do {
            let logFolder = root.appendingPathComponent("AutomationData")
            try FileManager.default.createDirectory(at: logFolder, withIntermediateDirectories: true)
            let logURL = logFolder.appendingPathComponent("auto-publisher-update.log")
            try "업데이트를 준비합니다...\n".write(to: logURL, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script.path]
            process.currentDirectoryURL = root
            updateLogText = "업데이트를 준비합니다...\\n"
            let nullOutput = FileHandle.nullDevice
            process.standardOutput = nullOutput
            process.standardError = nullOutput
            isUpdating = true
            updateMessage = "GitHub에서 최신 버전을 확인하고 있습니다..."
            try process.run()
            updateProcess = process
            refreshUpdateStatus()
        } catch {
            isUpdating = false
            status = "업데이트 시작 실패: \(error.localizedDescription)"
        }
    }
}

struct StatusProgressBar: View {
    var value: Double

    var body: some View {
        GeometryReader { geometry in
            let progress = min(1, max(0, value))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.20))
                if progress > 0 {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: geometry.size.width * progress)
                }
            }
        }
        .frame(height: 8)
    }
}

struct ContentView: View {
    @StateObject private var dailySong = DailySongControls()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @StateObject private var studio: Studio
    @ObservedObject private var automation: AutomationRunStore

    init() {
        let model = Studio.shared
        _studio = StateObject(wrappedValue: model)
        _automation = ObservedObject(wrappedValue: model.automation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MORO WAVES").font(.system(size: 25, weight: .bold, design: .rounded))
                    HStack(spacing: 8) {
                        Text("STUDIO").font(.caption).tracking(3).foregroundStyle(.secondary)
                        Text("v1.2.3").font(.caption2.monospaced()).foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Button("업데이트") {
                    openWindow(id: "update-progress")
                    studio.updateApp()
                    if studio.isUpdating { dismiss() }
                }.disabled(automation.isRunning || automation.needsRecovery || studio.isUpdating)
            }

            GroupBox("Google 연결 및 업로드 채널") {
                HStack(alignment: .center, spacing: 10) {
                    if !studio.youtubeChannelThumbnail.isEmpty, let url = URL(string: studio.youtubeChannelThumbnail) {
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Circle().fill(.quaternary)
                        }
                        .frame(width: 42, height: 42)
                        .clipShape(Circle())
                    } else {
                        Image(systemName: studio.isGoogleConnected ? "checkmark.circle.fill" : "person.crop.circle")
                            .font(.system(size: 34))
                            .foregroundStyle(studio.isGoogleConnected ? .green : .secondary)
                            .frame(width: 42, height: 42)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(studio.googleConnectionStatus)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            if studio.isGoogleConnected {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                        }
                        Text(studio.youtubeChannelName.isEmpty ? "업로드 채널을 확인할 수 없습니다." : studio.youtubeChannelName)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Text(studio.youtubeChannelID.isEmpty ? "채널 ID 없음" : "채널 ID: \(studio.youtubeChannelID)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Divider().frame(height: 36)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("모바일 대시보드")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(studio.dashboardConnectionStatus)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: 150, alignment: .leading)

                    Button("새로고침") {
                        Task { await studio.refreshConnections() }
                    }
                    .controlSize(.small)
                    .disabled(studio.isCheckingGoogleConnection || automation.isRunning)

                    Link(destination: URL(string: "https://moro-waves-dashboard.vercel.app")!) {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .help("모바일 대시보드 열기")
                }
                .padding(.vertical, 2)

                if !studio.googleDiagnosticLog.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Google 연결 진단 로그")
                                .font(.caption.weight(.semibold))
                            Text(studio.googleDiagnosticLog)
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Button("로그 복사") { studio.copyGoogleDiagnosticLog() }
                            .font(.caption)
                            .controlSize(.small)
                    }
                    .padding(.top, 6)
                }

                if !studio.dashboardConnectionStatus.hasPrefix("연결됨") {
                    HStack(spacing: 8) {
                        SecureField("대시보드 연결 키", text: $studio.dashboardSecret)
                            .textFieldStyle(.roundedBorder)
                        Button("저장") { studio.saveDashboardSecret() }
                            .controlSize(.small)
                    }
                }
            }

            DailySongControlPanel(model: dailySong)
            ManualPlaylistPanel(studio: studio)

            GroupBox("자동 플레이리스트") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack { Text("플레이리스트 선곡 수"); Spacer(); Stepper("\(studio.playlistSelectionCount)곡", value: Binding(get: { studio.playlistSelectionCount }, set: { studio.setPlaylistSelectionCount($0) }), in: 1...30).frame(width: 130) }
                    Text("미사용 음원을 무작위로 골라 영상으로 제작해 YouTube에 공개합니다.")
                        .font(.callout)
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("실행 주기: 3일")
                            Text("최근 실행: \(automation.lastRunAt.map(AutomationRunStore.dateText) ?? "기록 없음")")
                            Text("다음 실행: \(automation.nextRunAt.map(AutomationRunStore.dateText) ?? "앱 첫 실행 시 시작")")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            Task { await studio.runAutomationCycle(trigger: "수동 실행") }
                        } label: {
                            if automation.isRunning {
                                ProgressView().controlSize(.small)
                                Text("실행 중")
                            } else {
                                Image(systemName: "play.fill")
                                Text("지금 실행")
                            }
                        }
                        .disabled(automation.isRunning)
                    }
                }
                .padding(4)
            }

            GroupBox("현재 상태") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(studio.status)
                        .font(.callout)
                        .foregroundStyle(studio.status.contains("실패") ? .red : .primary)
                        .textSelection(.enabled)
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text("플레이리스트 제작"); Spacer(minLength: 4); Text("\(Int(studio.playlistProgress * 100))%").foregroundStyle(.secondary) }.font(.caption)
                            StatusProgressBar(value: studio.playlistProgress)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text("영상 제작"); Spacer(minLength: 4); Text(studio.videoStatus).foregroundStyle(.secondary) }.font(.caption)
                            StatusProgressBar(value: studio.videoProgress)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack { Text("YouTube 업로드"); Spacer(minLength: 4); Text(studio.uploadStatus).foregroundStyle(.secondary) }.font(.caption)
                            StatusProgressBar(value: studio.uploadProgress)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }

            GroupBox("실행 로그") {
                VStack(alignment: .trailing, spacing: 8) {
                    ScrollView {
                        Text(automation.logText.isEmpty ? "실행 로그가 여기에 표시됩니다." : automation.logText)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 90)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
                    HStack {
                        Text("~/dailySong/AutomationData/run-history.log")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("로그 복사") { automation.copyLogs() }
                            .font(.caption)
                    }
                }
                .padding(4)
            }
        }
        .padding(18)
        .frame(minWidth: 620, idealWidth: 760, minHeight: 600, idealHeight: 700, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct UpdateProgressView: View {
    @ObservedObject private var studio = Studio.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if studio.isUpdating { ProgressView().controlSize(.regular) }
                else { Image(systemName: studio.updateMessage.contains("완료") ? "checkmark.circle.fill" : "exclamationmark.triangle.fill") }
                Text("MORO WAVES STUDIO 업데이트").font(.headline)
                Spacer()
                Text(studio.isUpdating ? "진행 중" : "종료")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(studio.updateMessage)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .textSelection(.enabled)
            ProgressView()
                .progressViewStyle(.linear)
                .opacity(studio.isUpdating ? 1 : 0)
            HStack {
                Text("업데이트 상세 로그")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("로그 복사") { studio.copyUpdateLog() }
                Button("로그 파일 열기") { studio.openUpdateLog() }
            }
            ScrollView {
                Text(studio.updateLogText.isEmpty ? "로그를 불러오는 중입니다..." : studio.updateLogText)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
            Text("업데이트가 끝나면 새 버전이 자동으로 실행됩니다.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 560, idealWidth: 680, minHeight: 360, idealHeight: 460)
    }
}

@main
struct MoroWavesAutoPublisherApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
            .defaultSize(width: 760, height: 700)
            .windowStyle(.titleBar)
        Window("업데이트 진행", id: "update-progress") {
            UpdateProgressView()
        }
        .defaultSize(width: 680, height: 460)
        .windowResizability(.contentSize)
    }
}
