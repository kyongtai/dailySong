import Foundation
import AppKit
import Combine
import Security

@MainActor
final class AutomationRunStore: ObservableObject {
    // 앱 화면/모델이 재생성되어도 자동화 상태 저장소는 프로세스 내 하나만 사용합니다.
    static let shared = AutomationRunStore()
    @Published private(set) var lastRunAt: Date?
    @Published private(set) var nextRunAt: Date?
    @Published private(set) var isRunning = false
    @Published private(set) var needsRecovery = false
    @Published private(set) var logText = ""

    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/AutomationData", isDirectory: true)
    private var stateURL: URL { root.appendingPathComponent("schedule-state.json") }
    private var logURL: URL { root.appendingPathComponent("run-history.log") }
    private let interval: TimeInterval = 3 * 24 * 60 * 60

    init() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        logText = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        if let data = try? Data(contentsOf: stateURL),
           let state = try? JSONDecoder().decode(SavedState.self, from: data) {
            lastRunAt = state.lastRunAt
            nextRunAt = state.nextRunAt
            // 기존 저장 일정에 남아 있는 시·분·초를 오전 9시로 보정합니다.
            if let savedNextRun = nextRunAt {
                var parts = Calendar.current.dateComponents([.year, .month, .day], from: savedNextRun)
                parts.hour = 9
                parts.minute = 0
                parts.second = 0
                var corrected = Calendar.current.date(from: parts) ?? savedNextRun
                while corrected <= Date() {
                    corrected = Calendar.current.date(byAdding: .day, value: 3, to: corrected) ?? corrected.addingTimeInterval(interval)
                    var nextParts = Calendar.current.dateComponents([.year, .month, .day], from: corrected)
                    nextParts.hour = 9
                    nextParts.minute = 0
                    nextParts.second = 0
                    corrected = Calendar.current.date(from: nextParts) ?? corrected
                }
                nextRunAt = corrected
                if corrected != savedNextRun { saveState() }
            }
            needsRecovery = state.runInProgress
            if state.runInProgress {
                append("[복구 대기] 이전 실행이 정상 종료되지 않았습니다. 앱 시작 후 미완료 작업을 복구합니다.")
            }
        }
    }

    var isDue: Bool { nextRunAt == nil || nextRunAt! <= Date() }

    func begin(trigger: String) throws {
        guard !isRunning else {
            throw NSError(domain: "Automation", code: 1, userInfo: [NSLocalizedDescriptionKey: "이미 자동화 작업이 실행 중입니다."])
        }
        isRunning = true
        needsRecovery = false
        let now = Date()
        lastRunAt = now
        // 정기 실행은 기존 일정에서 3일 간격으로 오전 9시에 고정합니다.
        // 수동 실행과 복구 실행은 다음 정기 실행 시각을 변경하지 않습니다.
        if trigger == "정기 실행" {
            let base = nextRunAt ?? now
            let advanced = Calendar.current.date(byAdding: .day, value: 3, to: base) ?? now.addingTimeInterval(interval)
            var parts = Calendar.current.dateComponents([.year, .month, .day], from: advanced)
            parts.hour = 9; parts.minute = 0; parts.second = 0
            var next = Calendar.current.date(from: parts) ?? advanced
            while next <= now {
                let later = Calendar.current.date(byAdding: .day, value: 3, to: next) ?? next.addingTimeInterval(interval)
                parts = Calendar.current.dateComponents([.year, .month, .day], from: later)
                parts.hour = 9; parts.minute = 0; parts.second = 0
                next = Calendar.current.date(from: parts) ?? later
            }
            nextRunAt = next
        } else if nextRunAt == nil {
            let afterInterval = now.addingTimeInterval(interval)
            var parts = Calendar.current.dateComponents([.year, .month, .day], from: afterInterval)
            parts.hour = 9; parts.minute = 0; parts.second = 0
            nextRunAt = Calendar.current.date(from: parts) ?? afterInterval
        }
        saveState()
        append("[시작] 실행 유형: \\(trigger)")
        if let nextRunAt { append("[일정] 다음 정기 실행 예정: \\(Self.dateText(nextRunAt))") }
    }

    func finish(success: Bool, detail: String) {
        append(success ? "[완료] \(detail)" : "[실패] \(detail)")
        isRunning = false
        needsRecovery = false
        saveState()
    }

    func record(_ stage: String, _ detail: String) {
        append("[\(stage)] \(detail)")
    }

    func copyLogs() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logText, forType: .string)
    }

    private func append(_ line: String) {
        let formatter = ISO8601DateFormatter()
        let entry = "[\(formatter.string(from: Date()))] \(line)"
        logText += entry + "\n"
        if logText.count > 500_000 { logText = String(logText.suffix(400_000)) }
        try? logText.write(to: logURL, atomically: true, encoding: .utf8)
    }

    private func saveState() {
        let state = SavedState(lastRunAt: lastRunAt, nextRunAt: nextRunAt, runInProgress: isRunning)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    static func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }

    private struct SavedState: Codable {
        let lastRunAt: Date?
        let nextRunAt: Date?
        let runInProgress: Bool
    }
}

enum AutomaticYouTubePublisher {
    private static let service = "com.moro.youtube-publisher"

    private static func secret(_ account: String) throws -> String {
        guard let value = StableKeychainAccess.read(service: service, account: account), !value.isEmpty else {
            throw NSError(domain: "AutoYouTube", code: 1, userInfo: [NSLocalizedDescriptionKey: "YouTube Publisher 키체인 항목을 찾을 수 없습니다: \(account). Publisher 앱에서 Google 계정을 먼저 연결하세요."])
        }
        return value
    }
    private static func form(_ values: [String: String]) -> Data {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return Data(values.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&").utf8)
    }

    private static func accessToken() async throws -> String {
        let clientID = try secret("client_id")
        let clientSecret = try secret("client_secret")
        let refreshToken = try secret("refresh_token")
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form(["client_id": clientID, "client_secret": clientSecret, "refresh_token": refreshToken, "grant_type": "refresh_token"])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200...299).contains(status), let token = json["access_token"] as? String else {
            let oauthError = (json["error"] as? String) ?? "unknown_error"
            let description = (json["error_description"] as? String) ?? "Google에서 상세 오류 설명을 반환하지 않았습니다."
            let safeDescription = String(description.prefix(1200))
            let detail = "Google OAuth 토큰 갱신 실패 (HTTP \(status))\nerror: \(oauthError)\nerror_description: \(safeDescription)"
            throw NSError(domain: "AutoYouTube", code: status, userInfo: [NSLocalizedDescriptionKey: detail])
        }
        return token
    }

    struct ChannelInfo: Sendable {
        let id: String
        let name: String
        let thumbnail: String
    }

    static func accountInfo() async throws -> ChannelInfo {
        let token = try await accessToken()
        return try await fetchChannel(token: token)
    }

    private static func fetchChannel(token: String) async throws -> ChannelInfo {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/youtube/v3/channels?part=snippet&mine=true")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200...299).contains(status) else {
            throw NSError(domain: "AutoYouTube", code: status, userInfo: [NSLocalizedDescriptionKey: "YouTube 채널 권한 확인 실패 (HTTP \(status)): \(String(data: data, encoding: .utf8) ?? "")"])
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let item = (json["items"] as? [[String: Any]])?.first,
              let id = item["id"] as? String,
              let snippet = item["snippet"] as? [String: Any] else {
            throw NSError(domain: "AutoYouTube", code: 404, userInfo: [NSLocalizedDescriptionKey: "인증된 Google 계정에서 YouTube 채널을 찾지 못했습니다."])
        }
        let thumbnails = snippet["thumbnails"] as? [String: Any] ?? [:]
        let image = (thumbnails["default"] as? [String: Any]) ?? (thumbnails["medium"] as? [String: Any])
        return ChannelInfo(
            id: id,
            name: snippet["title"] as? String ?? "이름 없는 채널",
            thumbnail: image?["url"] as? String ?? ""
        )
    }

    static func upload(video: URL, project: URL, title: String, description: String, tags: [String], thumbnail: URL?, progress: @MainActor @escaping (Double) -> Void = { _ in }) async throws -> String {
        let token = try await accessToken()
        _ = try await fetchChannel(token: token)
        let size = (try FileManager.default.attributesOfItem(atPath: video.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            throw NSError(domain: "AutoYouTube", code: 1, userInfo: [NSLocalizedDescriptionKey: "업로드할 MP4 파일이 비어 있습니다."])
        }
        let metadata: [String: Any] = [
            "snippet": [
                "title": String(title.prefix(100)),
                "description": String(description.prefix(5000)),
                "tags": tags.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#")) },
                "categoryId": "10"
            ],
            "status": ["privacyStatus": "public"]
        ]
        let sessionFile = project.appendingPathComponent("youtube-upload-session.txt")
        var uploadURL: URL?
        var offset: Int64 = 0

        if let saved = try? String(contentsOf: sessionFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let existingURL = URL(string: saved) {
            var probe = URLRequest(url: existingURL)
            probe.httpMethod = "PUT"
            probe.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            probe.setValue("0", forHTTPHeaderField: "Content-Length")
            probe.setValue("bytes */\(size)", forHTTPHeaderField: "Content-Range")
            let (data, response) = try await URLSession.shared.data(for: probe)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            if status == 200 || status == 201 {
                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                if let videoID = json["id"] as? String {
                    try videoID.write(to: project.appendingPathComponent("youtube-video-id.txt"), atomically: true, encoding: .utf8)
                    try? FileManager.default.removeItem(at: sessionFile)
                    if let thumbnail { try? await setThumbnail(thumbnail, videoID: videoID, token: token) }
                    return videoID
                }
            } else if status == 308 {
                uploadURL = existingURL
                offset = Self.confirmedOffset((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Range")) ?? 0
            } else if status == 404 || status == 410 {
                try? FileManager.default.removeItem(at: sessionFile)
            } else {
                throw NSError(domain: "AutoYouTube", code: status, userInfo: [NSLocalizedDescriptionKey: "기존 YouTube 업로드 세션 확인 실패 (HTTP \(status)): \(String(data: data, encoding: .utf8) ?? "")"])
            }
        }

        if uploadURL == nil {
            var initRequest = URLRequest(url: URL(string: "https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status")!)
            initRequest.httpMethod = "POST"
            initRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            initRequest.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            initRequest.setValue("video/mp4", forHTTPHeaderField: "X-Upload-Content-Type")
            initRequest.setValue(String(size), forHTTPHeaderField: "X-Upload-Content-Length")
            initRequest.httpBody = try JSONSerialization.data(withJSONObject: metadata)
            let (sessionData, sessionResponse) = try await URLSession.shared.data(for: initRequest)
            let sessionStatus = (sessionResponse as? HTTPURLResponse)?.statusCode ?? -1
            guard (200...299).contains(sessionStatus),
                  let location = (sessionResponse as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location"),
                  let createdURL = URL(string: location) else {
                throw NSError(domain: "AutoYouTube", code: sessionStatus, userInfo: [NSLocalizedDescriptionKey: "YouTube 업로드 세션 생성 실패 (HTTP \(sessionStatus)): \(String(data: sessionData, encoding: .utf8) ?? "")"])
            }
            uploadURL = createdURL
            offset = 0
            try location.write(to: sessionFile, atomically: true, encoding: .utf8)
        }

        guard let destinationURL = uploadURL else {
            throw NSError(domain: "AutoYouTube", code: 4, userInfo: [NSLocalizedDescriptionKey: "YouTube 업로드 세션 주소를 확인하지 못했습니다."])
        }
        let handle = try FileHandle(forReadingFrom: video)
        defer { try? handle.close() }
        let chunkSize = 8 * 1024 * 1024
        while offset < size {
            try handle.seek(toOffset: UInt64(offset))
            let chunk = try handle.read(upToCount: Int(min(Int64(chunkSize), size - offset))) ?? Data()
            guard !chunk.isEmpty else { break }
            var request = URLRequest(url: destinationURL)
            request.httpMethod = "PUT"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
            request.setValue("bytes \(offset)-\(offset + Int64(chunk.count) - 1)/\(size)", forHTTPHeaderField: "Content-Range")
            request.httpBody = chunk
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            if status == 200 || status == 201 {
                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                guard let videoID = json["id"] as? String else {
                    throw NSError(domain: "AutoYouTube", code: 2, userInfo: [NSLocalizedDescriptionKey: "업로드 응답에서 YouTube 영상 ID를 찾지 못했습니다."])
                }
                try videoID.write(to: project.appendingPathComponent("youtube-video-id.txt"), atomically: true, encoding: .utf8)
                try? FileManager.default.removeItem(at: sessionFile)
                if let thumbnail { try? await setThumbnail(thumbnail, videoID: videoID, token: token) }
                return videoID
            }
            guard status == 308 else {
                throw NSError(domain: "AutoYouTube", code: status, userInfo: [NSLocalizedDescriptionKey: "YouTube 영상 업로드 실패 (HTTP \(status)): \(String(data: data, encoding: .utf8) ?? "")"])
            }
            offset = Self.confirmedOffset((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Range")) ?? (offset + Int64(chunk.count))
            await progress(min(1, Double(offset) / Double(size)))
        }
        throw NSError(domain: "AutoYouTube", code: 3, userInfo: [NSLocalizedDescriptionKey: "YouTube 업로드가 완료되지 않았습니다. 다음 실행에서 저장된 업로드 세션을 이어서 시도합니다."])
    }

    private static func confirmedOffset(_ range: String?) -> Int64? {
        guard let range, let dash = range.lastIndex(of: "-"),
              let lastByte = Int64(range[range.index(after: dash)...]) else { return nil }
        return lastByte + 1
    }

    private static func setThumbnail(_ image: URL, videoID: String, token: String) async throws {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/upload/youtube/v3/thumbnails/set?uploadType=media&videoId=\(videoID)")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(image.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Data(contentsOf: image)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200...299).contains(status) else {
            throw NSError(domain: "AutoYouTube", code: status, userInfo: [NSLocalizedDescriptionKey: "YouTube 썸네일 업로드 실패 (HTTP \(status)): \(String(data: data, encoding: .utf8) ?? "")"])
        }
    }
}
