import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Security
import AVFoundation

struct Track: Identifiable, Hashable, Sendable {
    let id = UUID()
    var url: URL
    var originalURL: URL? = nil
    var analysis: String? = nil
}

@MainActor
final class Studio: ObservableObject {
    @Published var automation = AutomationRunStore()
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
    @Published var sourceFolder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/Songs")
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

    init() {
        migrateProjectDataFolder()
        locateFFmpeg()
        Task { await schedulerLoop() }
    }

    private func schedulerLoop() async {
        while !Task.isCancelled {
            if automation.isDue && !automation.isRunning {
                await runAutomationCycle(trigger: automation.needsRecovery ? "중단 작업 복구" : "정기 실행")
            }
            try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
        }
    }

    func runAutomationCycle(trigger: String = "수동 실행") async {
        do { try automation.begin(trigger: trigger) }
        catch { status = error.localizedDescription; return }
        status = "자동 플레이리스트 실행을 시작합니다."
        do {
            let pendingURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/AutomationData/pending-upload.txt")
            if let pendingPath = try? String(contentsOf: pendingURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
               !pendingPath.isEmpty, FileManager.default.fileExists(atPath: pendingPath) {
                let video = URL(fileURLWithPath: pendingPath)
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

            let source = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/Songs", isDirectory: true)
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
            guard candidates.count >= 10 else {
                automation.record("건너뜀", "미사용 음원이 10곡 미만입니다. 현재 \(candidates.count)곡이며 다음 주기에 재확인합니다.")
                automation.finish(success: true, detail: "음원 부족으로 제작 건너뜀")
                status = "미사용 음원이 10곡 미만이라 이번 실행은 건너뜁니다."
                return
            }

            let selectedURLs = Array(candidates.shuffled().prefix(10))
            tracks = selectedURLs.map { Track(url: $0, originalURL: $0) }
            automation.record("음원 선정", selectedURLs.map(\.lastPathComponent).joined(separator: " | "))
            let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                throw NSError(domain: "Automation", code: 10, userInfo: [NSLocalizedDescriptionKey: "Gemini API 키가 없습니다. Playlist Studio에서 키를 저장하세요."])
            }

            var analyses: [String] = []
            for (index, url) in selectedURLs.enumerated() {
                status = "자동 분석 중 \(index + 1)/10: \(url.lastPathComponent)"
                automation.record("트랙 분석", "\(index + 1)/10 \(url.lastPathComponent)")
                let result = try await GeminiService.analyzeAudio(url: url, key: key)
                tracks[index].analysis = result
                analyses.append(result)
            }

            status = "플레이리스트 제목·설명 생성 중..."
            automation.record("메타데이터", "10곡 분석 결과로 YouTube 메타데이터 생성")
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

            status = "플레이리스트 배경 이미지 생성 중..."
            automation.record("배경 이미지", "Cloudflare 무료 이미지 생성 우선, 실패 시 Gemini 사용")
            let image = try await createAutomationBackground(key: key)
            background = image
            status = "영상 렌더링 중..."
            automation.record("영상 제작", "FFmpeg MP4 및 오디오 비주얼라이저 생성")
            let result = try await renderAutomationVideo(background: image)
            try FileManager.default.createDirectory(at: pendingURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try result.video.path.write(to: pendingURL, atomically: true, encoding: .utf8)
            automation.record("영상 제작 완료", result.video.path)
            if !result.moveFailures.isEmpty { automation.record("원본 이동 경고", result.moveFailures.joined(separator: " / ")) }
            try await uploadAutomationProject(video: result.video, project: result.project)
            try FileManager.default.removeItem(at: pendingURL)
            automation.finish(success: true, detail: "영상 제작 및 YouTube 공개 업로드 완료")
            status = "자동 플레이리스트 제작 및 공개 업로드 완료."
        } catch {
            automation.record("오류 상세", String(reflecting: error))
            automation.finish(success: false, detail: error.localizedDescription)
            status = "자동화 실패: \(error.localizedDescription)"
        }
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
            videoID = try await AutomaticYouTubePublisher.upload(video: video, project: project, title: title, description: description, tags: tags, thumbnail: thumbURL)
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

    func updateApp() {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong")
        let script = root.appendingPathComponent("macos/update_moro_waves_client.sh")
        guard FileManager.default.fileExists(atPath: script.path) else {
            status = "업데이트 파일을 찾을 수 없습니다. ~/dailySong 저장소 위치를 확인하세요."
            return
        }
        do {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script.path]
            process.currentDirectoryURL = root
            try process.run()
            status = "업데이트를 시작했습니다. 앱이 종료된 뒤 최신 버전으로 다시 실행됩니다."
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                NSApp.terminate(nil)
            }
        } catch {
            status = "업데이트 시작 실패: \(error.localizedDescription)"
        }
    }
}

struct ContentView: View {
    @StateObject private var studio: Studio
    @ObservedObject private var automation: AutomationRunStore
    @State private var isAudioExpanded = true
    @State private var isYouTubeExpanded = true
    @State private var isProjectExpanded = true

    init() {
        let model = Studio()
        _studio = StateObject(wrappedValue: model)
        _automation = ObservedObject(wrappedValue: model.automation)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MORO WAVES").font(.system(size: 25, weight: .bold, design: .rounded))
                    Text("PLAYLIST STUDIO").font(.caption).tracking(3).foregroundStyle(.secondary)
                }
                Spacer()
                Button("업데이트") { studio.updateApp() }
                Text("GEMINI AI 0.2.0").font(.caption2).foregroundStyle(.secondary)
            }

            GroupBox {
                if isAudioExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(studio.sourceFolder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button("음원 추가") { studio.openAudioPicker() }.disabled(studio.isAnalyzing || automation.isRunning)
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(studio.tracks.enumerated()), id: \.element.id) { i, track in
                                HStack {
                                    Text(String(format: "%02d", i + 1)).foregroundStyle(.secondary).frame(width: 28)
                                    Text(track.url.deletingPathExtension().lastPathComponent).lineLimit(1)
                                    Spacer()
                                    Button { studio.tracks.removeAll { $0.id == track.id } } label: {
                                        Image(systemName: "xmark.circle")
                                    }.buttonStyle(.plain)
                                }
                            }
                            .onMove { studio.tracks.move(fromOffsets: $0, toOffset: $1) }
                            .disabled(studio.isAnalyzing || automation.isRunning)
                        }
                    }
                    .frame(height: 170)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
                    Text("목록 순서대로 이어 붙입니다. 원본 파일은 변경하지 않습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(4)
            }            } label: {
                HStack {
                    Text("01 · 음원 선택")
                    Spacer()
                    Button(isAudioExpanded ? "접기" : "펼치기") {
                        withAnimation(.easeInOut(duration: 0.2)) { isAudioExpanded.toggle() }
                    }
                    .buttonStyle(.borderless)
                }
            }

            GroupBox {
                if isYouTubeExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        if let bg = studio.background {
                            Image(nsImage: NSImage(contentsOf: bg) ?? NSImage())
                                .resizable().scaledToFill().frame(width: 120, height: 68).clipped().cornerRadius(6)
                            Text(bg.lastPathComponent).lineLimit(1)
                            Button("미리보기") { NSWorkspace.shared.open(bg) }
                        } else {
                            Text(studio.isGeneratingImage ? "AI 배경 이미지 생성 중..." : "음원 분석 후 배경 이미지가 자동 생성됩니다.")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("이미지 다시 생성") { studio.generateAIBackground() }
                            .disabled(studio.metadataJSON.isEmpty || studio.isAnalyzing || studio.isGeneratingImage || studio.apiKey.isEmpty || automation.isRunning)
                    }

                    if !studio.metadataJSON.isEmpty {
                        Picker("언어", selection: $studio.metadataLanguage) {
                            Text("English · Upload").tag("English")
                            Text("한국어 · 번역 확인").tag("Korean")
                        }
                        .pickerStyle(.segmented)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                if studio.metadataLanguage == "English" {
                                    TextField("YouTube Title", text: $studio.projectName)
                                    TextField("Thumbnail Hook", text: $studio.hookTitle)
                                    Text("Description").font(.caption.bold())
                                    Text(studio.playlistDescription).font(.caption).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("Hashtags").font(.caption.bold())
                                    Text(studio.hashtagsText).font(.caption).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if !studio.tracklistSummary.isEmpty {
                                        Text("Track Summary").font(.caption.bold())
                                        Text(studio.tracklistSummary).font(.caption).foregroundStyle(.secondary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                } else {
                                    Text("한글 번역 미리보기 · 업로드용은 영어 탭을 사용하세요.")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text("제목").font(.caption.bold())
                                    Text(studio.koreanTitle).font(.caption).textSelection(.enabled)
                                    Text("이미지 후킹 문구").font(.caption.bold())
                                    Text(studio.koreanHookTitle).font(.caption).textSelection(.enabled)
                                    Text("설명").font(.caption.bold())
                                    Text(studio.koreanDescription).font(.caption).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("해시태그").font(.caption.bold())
                                    Text(studio.koreanHashtagsText).font(.caption).textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if !studio.koreanTracklistSummary.isEmpty {
                                        Text("트랙 특징").font(.caption.bold())
                                        Text(studio.koreanTracklistSummary).font(.caption).foregroundStyle(.secondary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }.padding(.trailing, 4)
                        }
                        .frame(height: 185)
                        Button("유튜브 정보 다시 생성") { studio.analyzeTracksAndCreatePlaylist(generateImageAfter: false) }
                            .disabled(studio.tracks.isEmpty || studio.isAnalyzing || studio.isGeneratingImage || studio.apiKey.isEmpty || automation.isRunning)
                    } else {
                        Text("음원을 추가하면 Gemini가 트랙을 분석하고 유튜브 정보를 만든 뒤 이미지를 자동 생성합니다.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(4)
            }            } label: {
                HStack {
                    Text("02 · 유튜브 정보 및 배경 이미지")
                    Spacer()
                    Button(isYouTubeExpanded ? "접기" : "펼치기") {
                        withAnimation(.easeInOut(duration: 0.2)) { isYouTubeExpanded.toggle() }
                    }
                    .buttonStyle(.borderless)
                }
            }

            GroupBox {
                if isProjectExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("영상 제목", text: $studio.projectName)
                    Text("저장 위치: \(studio.projectFolder.path)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Text("출력: MP4 · 1920×1080 · H.264 / AAC").font(.caption).foregroundStyle(.secondary)
                }.padding(4)
            }            } label: {
                HStack {
                    Text("03 · 프로젝트")
                    Spacer()
                    Button(isProjectExpanded ? "접기" : "펼치기") {
                        withAnimation(.easeInOut(duration: 0.2)) { isProjectExpanded.toggle() }
                    }
                    .buttonStyle(.borderless)
                }
            }

            GroupBox("04 · 자동 플레이리스트") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("10곡 무작위 선정 · 영상 제작 · YouTube 공개 업로드").font(.caption)
                            Text("최근 실행: \(automation.lastRunAt.map(AutomationRunStore.dateText) ?? "기록 없음")").font(.caption2).foregroundStyle(.secondary)
                            Text("다음 실행: \(automation.nextRunAt.map(AutomationRunStore.dateText) ?? "앱 첫 실행 시 시작")").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            Task { await studio.runAutomationCycle(trigger: "수동 실행") }
                        } label: {
                            if automation.isRunning { ProgressView().controlSize(.small); Text("실행 중") }
                            else { Image(systemName: "play.fill"); Text("지금 실행") }
                        }.disabled(automation.isRunning)
                    }
                    ScrollView {
                        Text(automation.logText.isEmpty ? "실행 로그가 여기에 표시됩니다." : automation.logText)
                            .font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 105)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.2)))
                    HStack {
                        Text("로그 파일: ~/dailySong/AutomationData/run-history.log").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Button("로그 복사") { automation.copyLogs() }.font(.caption)
                    }
                }.padding(4)
            }

            HStack {
                Button {
                    studio.render()
                } label: {
                    if studio.isRendering { ProgressView().controlSize(.small); Text("영상 제작 중...") }
                    else { Image(systemName: "film"); Text("영상 제작 시작") }
                }.disabled(studio.isRendering || studio.isAnalyzing || studio.isGeneratingImage || studio.tracks.isEmpty || studio.background == nil || automation.isRunning)
                Button("완성 영상 재생") { studio.preview() }.disabled(studio.outputURL == nil)
                Button("완성 영상 폴더 열기") { studio.openOutputFolder() }.disabled(studio.outputURL == nil)
                Spacer()
                if studio.ffmpegPath.isEmpty {
                    Button("FFmpeg 확인") { studio.locateFFmpeg() }
                }
            }

            HStack(alignment: .top) {
                Text(studio.status).font(.caption)
                    .foregroundStyle(studio.status.contains("실패") ? .red : .secondary)
                    .textSelection(.enabled).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("로그 복사") { studio.copyLogs() }.font(.caption)
            }
        }
        .padding(16)
        .frame(minWidth: 760, maxWidth: 1100, minHeight: 760, maxHeight: 1000, alignment: .topLeading)
        .onChange(of: studio.audioAddRevision) { _ in
            withAnimation(.easeInOut(duration: 0.2)) { isAudioExpanded = false }
        }
    }
}

@main
struct MoroWavesAutoPublisherApp: App {
    var body: some Scene { WindowGroup { ContentView() }.windowStyle(.titleBar) }
}
