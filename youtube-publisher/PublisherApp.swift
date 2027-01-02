import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Network
import Security
import CryptoKit

struct PublishProject: Identifiable {
    let id = UUID()
    let folder: URL
    let video: URL
    let metadata: URL
    let thumbnail: URL?
    var title: String
    var description: String
    var tags: [String]
}

@MainActor final class Publisher: ObservableObject {
    @Published var projects: [PublishProject] = []
    @Published var selectedID: UUID?
    @Published var status = "완성된 Playlist Studio 프로젝트를 검색합니다."
    @Published var connected = false
    @Published var channelName = ""
    @Published var channelID = ""
    @Published var channelThumbnail = ""
    @Published var privacy = "public"
    @Published var progress = 0.0
    @Published var publishAt = ""
    @Published var busy = false
    @Published var startupChecking = true
    @Published var showUpdateProgress = false
    @Published var updateMessage = "업데이트 준비 중..."
    @Published var log = ""
    @Published var diagnostics = ""

    func record(_ message: String) {
        let line = "[\(Date())] \(message)"
        diagnostics = diagnostics.isEmpty ? line : diagnostics + "\n" + line
        if diagnostics.count > 12000 { diagnostics = String(diagnostics.suffix(12000)) }
    }

    func copyLogs() {
        let text = "상태: \(status)\n\n진단 로그:\n\(diagnostics)\n\n업로드 이력:\n\(log)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        status = "로그를 클립보드에 복사했습니다."
    }
    private var updaterProcess: Process?
    private var uploadedProjectPaths = Set<String>()
    private var clientID = ""
    private var clientSecret = ""
    private var accessToken = ""
    private var refreshToken = ""
    private let scope = "https://www.googleapis.com/auth/youtube.upload https://www.googleapis.com/auth/youtube.readonly"
    private let keychainService = "com.moro.youtube-publisher"

    var selected: PublishProject? { projects.first { $0.id == selectedID } }
    var hasOAuthConfiguration: Bool { !clientID.isEmpty && !clientSecret.isEmpty }

    init() {
        loadTokens()
        loadHistory()
        loadUploadedProjects()
        scanProjects()
        status = "GitHub 최신 버전 확인 중..."
        Task { checkForUpdatesAtLaunch() }
        if !refreshToken.isEmpty {
            Task {
                do {
                    let token = try await validAccessToken()
                    try await loadYouTubeChannel(token: token)
                } catch {
                    connected = false
                    channelName = ""
                    channelID = ""
                    if isInsufficientScope(error) {
                        record("저장된 Google 인증에 youtube.readonly 권한이 없습니다. Google 계정을 다시 연결해야 합니다.")
                    } else {
                        record("앱 시작 시 채널 확인 실패: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private func launchUpdater() -> Bool {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong", isDirectory: true)
        let script = root.appendingPathComponent("macos/update_youtube_publisher_client.sh")
        let logFolder = root.appendingPathComponent("logs", isDirectory: true)
        let logURL = logFolder.appendingPathComponent("youtube-publisher-update.log")
        guard FileManager.default.fileExists(atPath: script.path) else {
            status = "업데이트 스크립트를 찾을 수 없습니다: \(script.path)"
            return false
        }
        do {
            try FileManager.default.createDirectory(at: logFolder, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: logURL.path) {
                FileManager.default.createFile(atPath: logURL.path, contents: nil)
            }
            let logHandle = try FileHandle(forWritingTo: logURL)
            try logHandle.seekToEnd()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
            process.arguments = ["/bin/bash", script.path]
            process.currentDirectoryURL = root
            process.standardOutput = logHandle
            process.standardError = logHandle
            process.terminationHandler = { [weak self] finished in
                DispatchQueue.main.async {
                    guard let self, finished.terminationStatus != 0 else { return }
                    self.showUpdateProgress = false
                    self.busy = false
                    self.status = "업데이트에 실패했습니다. 기존 앱으로 계속 실행합니다. 로그를 확인하세요."
                    self.record("업데이트 프로세스 종료 코드: \(finished.terminationStatus)")
                }
            }
            try process.run()
            updaterProcess = process
            try? logHandle.close()
            showUpdateProgress = true
            updateMessage = "GitHub에서 최신 버전을 가져오는 중..."
            status = "업데이트 진행 중..."
            record("업데이트 진행 창을 표시하고 설치를 시작했습니다.")
            Task { @MainActor in
                let stages = [
                    ("현재 커밋:", "현재 버전 확인 중..."),
                    ("최신 커밋:", "GitHub 최신 코드 반영 중..."),
                    ("업데이트된 커밋:", "최신 코드 다운로드 완료. 앱을 빌드하는 중..."),
                    ("빌드", "앱 빌드 중..."),
                    ("설치 완료:", "새 버전 설치 완료. 앱을 다시 실행합니다.")
                ]
                while self.showUpdateProgress {
                    if let data = try? Data(contentsOf: logURL),
                       let contents = String(data: data, encoding: .utf8) {
                        let lines = contents.components(separatedBy: .newlines).suffix(30)
                        if let line = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                            let matched = stages.last(where: { line.localizedCaseInsensitiveContains($0.0) })
                            self.updateMessage = matched?.1 ?? line
                        }
                    }
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            return true
        } catch {
            status = "업데이트 실행 실패: \(error.localizedDescription)"
            record("업데이트 실행 실패: \(error.localizedDescription)")
            return false
        }
    }

    func updateClient() {
        guard !busy else { return }
        busy = true
        guard launchUpdater() else { busy = false; return }
    }

    private func checkForUpdatesAtLaunch() {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong", isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else {
            status = "로컬 저장소를 찾지 못했습니다. 기존 버전으로 실행합니다."
            startupChecking = false
            return
        }
        let fetch = Process()
        fetch.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        fetch.arguments = ["fetch", "--quiet", "origin", "main"]
        fetch.currentDirectoryURL = root
        let fetchError = Pipe()
        fetch.standardError = fetchError
        do {
            try fetch.run()
            fetch.waitUntilExit()
            guard fetch.terminationStatus == 0 else {
                let data = fetchError.fileHandleForReading.readDataToEndOfFile()
                let detail = String(data: data, encoding: .utf8) ?? "GitHub 연결 실패"
                status = "업데이트 확인 실패. 현재 설치된 버전으로 실행합니다. \(detail.trimmingCharacters(in: .whitespacesAndNewlines))"
                record(status)
                startupChecking = false
                return
            }
        } catch {
            status = "업데이트 확인을 실행하지 못했습니다: \(error.localizedDescription)"
            record(status)
            startupChecking = false
            return
        }

        let compare = Process()
        compare.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        compare.arguments = ["rev-list", "--left-right", "--count", "HEAD...origin/main"]
        compare.currentDirectoryURL = root
        let output = Pipe()
        compare.standardOutput = output
        compare.standardError = Pipe()
        do {
            try compare.run()
            compare.waitUntilExit()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let counts = String(data: data, encoding: .utf8)?
                .split(whereSeparator: \.isWhitespace)
                .compactMap { Int($0) } ?? []
            guard compare.terminationStatus == 0, counts.count == 2 else {
                status = "업데이트 버전을 비교하지 못했습니다. 현재 버전으로 실행합니다."
                startupChecking = false
                return
            }
            let remoteCommits = counts[1]
            if remoteCommits > 0 {
                status = "새 버전이 확인되어 자동 업데이트합니다..."
                busy = true
                guard launchUpdater() else { busy = false; startupChecking = false; return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    NSApp.terminate(nil)
                }
            } else {
                status = "최신 버전입니다."
                record("시작 시 업데이트 확인 완료: 최신 버전")
                startupChecking = false
            }
        } catch {
            status = "업데이트 버전 비교 실패: \(error.localizedDescription)"
            record(status)
            startupChecking = false
        }
    }

    func scanProjects() {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/PlaylistStudioData")
        var found: [PublishProject] = []
        guard let folders = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            projects = []; status = "프로젝트 폴더를 찾을 수 없습니다: \(base.path)"; return
        }
        for folder in folders {
            let metadataURL = folder.appendingPathComponent("playlist-metadata.json")
            let output = folder.appendingPathComponent("output")
            guard let files = try? FileManager.default.contentsOfDirectory(at: output, includingPropertiesForKeys: nil),
                  let video = files.first(where: { $0.pathExtension.lowercased() == "mp4" }),
                  !uploadedProjectPaths.contains(video.standardizedFileURL.path),
                  let data = try? Data(contentsOf: metadataURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let title = (json["playlist_title"] as? String) ?? video.deletingPathExtension().lastPathComponent
            let desc = json["description"] as? String ?? ""
            let tags = json["hashtags"] as? [String] ?? []
            let thumb = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first(where: { ["jpg","jpeg","png"].contains($0.pathExtension.lowercased()) })
            found.append(PublishProject(folder: folder, video: video, metadata: metadataURL, thumbnail: thumb, title: title, description: desc, tags: tags))
        }
        projects = found.sorted { $0.folder.lastPathComponent > $1.folder.lastPathComponent }
        if selectedID == nil { selectedID = projects.first?.id }
        status = "\(projects.count)개 완성 프로젝트를 찾았습니다."
    }

    func importManualVideo(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/YouTubePublisherData/Imports", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(url.lastPathComponent)
            if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
            try FileManager.default.copyItem(at: url, to: destination)
            let item = PublishProject(folder: folder, video: destination, metadata: folder.appendingPathComponent(""), thumbnail: nil, title: destination.deletingPathExtension().lastPathComponent, description: "", tags: [])
            projects.insert(item, at: 0); selectedID = item.id
            status = "MP4를 불러왔습니다. 제목과 설명을 직접 입력하세요."
        } catch { status = "MP4 가져오기 실패: \(error.localizedDescription)" }
    }

    func importOAuthJSON(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            guard let config = root["installed"] as? [String: Any],
                  let id = config["client_id"] as? String, id.contains(".apps.googleusercontent.com"),
                  let secret = config["client_secret"] as? String, !secret.isEmpty else {
                throw NSError(domain: "Publisher", code: 1, userInfo: [NSLocalizedDescriptionKey: "OAuth JSON에서 client_id 또는 client_secret을 찾지 못했습니다. Google Cloud에서 데스크톱 앱 유형의 JSON을 다시 다운로드하세요."])
            }
            clientID = id
            clientSecret = secret
            saveSecret(id, account: "client_id")
            saveSecret(secret, account: "client_secret")
            status = "OAuth 클라이언트 등록 완료. Google 계정을 연결하세요."
            record("OAuth JSON 등록 완료: \(url.lastPathComponent)")
        } catch { status = "OAuth 파일 읽기 실패: \(error.localizedDescription)" }
    }

    func connectGoogle() {
        guard !busy else {
            status = "다른 작업이 진행 중입니다. 작업이 끝난 뒤 Google 재인증을 다시 누르세요."
            return
        }
        if clientID.isEmpty { clientID = readSecret(account: "client_id") ?? "" }
        if clientSecret.isEmpty { clientSecret = readSecret(account: "client_secret") ?? "" }
        guard !clientID.isEmpty, !clientSecret.isEmpty else {
            status = "저장된 OAuth Client ID/Secret을 찾지 못했습니다. 기존 OAuth JSON을 다시 불러와야 합니다."
            record(status)
            return
        }
        busy = true
        status = "새 Google 인증 창을 여는 중..."
        record("사용자 요청으로 Google OAuth 재인증 시작")
        Task {
            defer { busy = false }
            do {
                let tokens = try await OAuthLoopback.authorize(clientID: clientID, clientSecret: clientSecret, scope: scope)
                guard !tokens.refresh.isEmpty else {
                    throw NSError(domain:"OAuth",code:6,userInfo:[NSLocalizedDescriptionKey:"Google이 새 refresh token을 반환하지 않았습니다. 기존 토큰은 유지했습니다."])
                }
                // Save only after Google has issued a new refresh token.
                try saveSecretChecked(tokens.refresh, account: "refresh_token")
                accessToken = tokens.access
                refreshToken = tokens.refresh
                connected = true
                channelName = ""
                channelID = ""
                channelThumbnail = ""
                try await loadYouTubeChannel(token: tokens.access)
                status = "Google 계정 및 YouTube 채널 연결 완료."
                record("새 refresh token 저장 및 YouTube 채널 확인 성공: \(channelName) (\(channelID))")
            } catch {
                connected = false
                status = "Google 재인증 실패: \(error.localizedDescription)"
                record("Google OAuth 재인증 실패: \(error.localizedDescription)")
            }
        }
    }

    func uploadSelected() {
        guard let project = selected else { status = "업로드할 프로젝트를 선택하세요."; return }
        guard connected || !refreshToken.isEmpty else { status = "먼저 Google 계정을 연결하세요."; return }
        guard !channelID.isEmpty else { status = "업로드 대상 YouTube 채널을 확인하지 못했습니다. Google 계정을 다시 연결하세요."; return }
        guard !busy else { return }
        let title = project.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { status = "영상 제목을 입력하세요."; return }
        busy = true; progress = 0; status = "인증 및 업로드 대상 채널 확인 중..."
        diagnostics = ""
        record("새 업로드 작업 시작: \(title)")
        let expectedChannelID = channelID
        Task {
            do {
                let token = try await validAccessToken()
                try await loadYouTubeChannel(token: token)
                guard channelID == expectedChannelID else {
                    throw NSError(domain: "YouTubeChannel", code: 3, userInfo: [NSLocalizedDescriptionKey: "업로드 대상 채널이 변경되었습니다. 채널을 확인한 뒤 다시 업로드하세요."])
                }
                connected = true
                record("업로드 전 채널 권한 확인 성공: \(channelName) (\(channelID))")
                status = "YouTube 업로드 준비 중..."
                let videoID = try await YouTubeUploader.upload(project: project, token: token, title: title, description: project.description, tags: project.tags, privacy: privacy, publishAt: publishAt, progress: { value in
                    Task { @MainActor in self.progress = value }
                })
                if let thumb = project.thumbnail { try? await YouTubeUploader.setThumbnail(thumb, videoID: videoID, token: token) }
                status = "업로드 완료: https://www.youtube.com/watch?v=\(videoID)"
                appendHistory(title:title, videoID:videoID)
                markProjectAsUploaded(project)
                projects.removeAll { $0.video.standardizedFileURL.path == project.video.standardizedFileURL.path }
                selectedID = projects.first?.id
                status = "업로드 완료. 해당 프로젝트를 목록에서 제외했습니다: https://www.youtube.com/watch?v=\(videoID)"
            } catch {
                if isInsufficientScope(error) {
                    connected = false
                    channelName = ""
                    channelID = ""
                    status = "YouTube 채널 조회 권한이 없습니다. Google 계정을 다시 연결한 뒤 업로드하세요."
                    record("업로드 중단: youtube.readonly 권한 부족. Google 계정 재연결 필요.")
                } else {
                    status = "업로드 실패: \(error.localizedDescription)"
                    record("업로드 실패: \(error.localizedDescription)")
                }
            }
            busy = false
        }
    }

    private func validAccessToken() async throws -> String {
        guard !refreshToken.isEmpty else { throw NSError(domain:"Publisher", code:2, userInfo:[NSLocalizedDescriptionKey:"Google 계정 연결이 필요합니다."]) }
        var request = URLRequest(url: URL(string:"https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField:"Content-Type")
        request.httpBody = form(["client_id": clientID, "client_secret": clientSecret, "refresh_token": refreshToken, "grant_type":"refresh_token"])
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
        guard let token = json["access_token"] as? String else { throw NSError(domain:"Publisher", code:3, userInfo:[NSLocalizedDescriptionKey:String(data:data,encoding:.utf8) ?? "토큰 갱신 실패"]) }
        accessToken = token
        return token
    }

    private func isInsufficientScope(_ error: Error) -> Bool {
        let message = error.localizedDescription.lowercased()
        return message.contains("access_token_scope_insufficient")
            || message.contains("youtube.readonly")
            || message.contains("insufficient authentication scopes")
            || message.contains("insufficientpermissions")
            || message.contains("insufficient permission")
    }

    private func loadYouTubeChannel(token: String) async throws {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/youtube/v3/channels?part=snippet&mine=true")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "YouTubeChannel", code: 0, userInfo: [NSLocalizedDescriptionKey: "YouTube 채널 조회 응답을 확인할 수 없습니다."])
        }
        if !(200...299).contains(http.statusCode) {
            let responseText = String(data: data, encoding: .utf8) ?? ""
            if http.statusCode == 403 && (responseText.lowercased().contains("access_token_scope_insufficient") || responseText.lowercased().contains("insufficient authentication scopes")) {
                throw NSError(domain: "YouTubeChannel", code: 403, userInfo: [NSLocalizedDescriptionKey: "YouTube 채널 조회 권한 부족: youtube.readonly"])
            }
            throw NSError(domain: "YouTubeChannel", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "YouTube 채널 조회 실패 (HTTP \(http.statusCode)): \(responseText)"])
        }
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let items = json["items"] as? [[String: Any]] ?? []
        guard let item = items.first,
              let id = item["id"] as? String,
              let snippet = item["snippet"] as? [String: Any] else {
            throw NSError(domain: "YouTubeChannel", code: 2, userInfo: [NSLocalizedDescriptionKey: "이 Google 계정에서 관리하는 YouTube 채널을 찾지 못했습니다."])
        }
        channelID = id
        channelName = snippet["title"] as? String ?? "이름 없는 채널"
        let thumbnails = snippet["thumbnails"] as? [String: Any] ?? [:]
        let image = (thumbnails["high"] as? [String: Any]) ?? (thumbnails["medium"] as? [String: Any]) ?? (thumbnails["default"] as? [String: Any])
        channelThumbnail = image?["url"] as? String ?? ""
    }

    private func form(_ values: [String:String]) -> Data {
        let text = values.map { key, value in "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed) ?? value)" }.joined(separator:"&")
        return Data(text.utf8)
    }
    private func saveSecretChecked(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:keychainService, kSecAttrAccount as String:account]
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String:data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw NSError(domain:"PublisherKeychain",code:Int(update),userInfo:[NSLocalizedDescriptionKey:"새 Google 인증 토큰 키체인 갱신 실패 (\(update))"])
        }
        var add = query
        add[kSecValueData as String] = data
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else {
            throw NSError(domain:"PublisherKeychain",code:Int(result),userInfo:[NSLocalizedDescriptionKey:"새 Google 인증 토큰 키체인 저장 실패 (\(result))"])
        }
    }
    private func saveSecret(_ value: String, account: String) {
        try? saveSecretChecked(value, account: account)
    }
    private func readSecret(account: String) -> String? {
        let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:keychainService, kSecAttrAccount as String:account, kSecReturnData as String:true, kSecMatchLimit as String:kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data:data, encoding:.utf8)
    }
    private func loadTokens() {
        refreshToken = readSecret(account:"refresh_token") ?? ""
        connected = !refreshToken.isEmpty
        clientID = readSecret(account:"client_id") ?? ""
        clientSecret = readSecret(account:"client_secret") ?? ""
    }
    private var historyURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/YouTubePublisherData/upload-history.txt")
    }
    private func loadHistory() {
        log = (try? String(contentsOf:historyURL,encoding:.utf8)) ?? ""
    }
    private var uploadedProjectsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/YouTubePublisherData/uploaded-projects.txt")
    }
    private func loadUploadedProjects() {
        let saved = (try? String(contentsOf: uploadedProjectsURL, encoding: .utf8)) ?? ""
        uploadedProjectPaths = Set(saved.split(separator: "\n").map(String.init))
    }
    private func markProjectAsUploaded(_ project: PublishProject) {
        let path = project.video.standardizedFileURL.path
        uploadedProjectPaths.insert(path)
        do {
            try FileManager.default.createDirectory(at: uploadedProjectsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try uploadedProjectPaths.sorted().joined(separator: "\n").write(to: uploadedProjectsURL, atomically: true, encoding: .utf8)
            record("업로드 완료 프로젝트를 목록 제외 대상으로 저장했습니다.")
        } catch {
            record("업로드 완료 프로젝트 목록 저장 실패: \(error.localizedDescription)")
        }
    }
    private func appendHistory(title:String, videoID:String) {
        let entry = "\(Date()) · \(title) · https://youtu.be/\(videoID)"
        log = log.isEmpty ? entry : log + "\n" + entry
        do {
            try FileManager.default.createDirectory(at:historyURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            try log.write(to:historyURL,atomically:true,encoding:.utf8)
        } catch { status = "업로드는 완료됐지만 이력 저장에 실패했습니다: \(error.localizedDescription)" }
    }
}

extension CharacterSet {
    static let urlQueryValueAllowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

struct OAuthTokens { let access: String; let refresh: String }

enum OAuthLoopback {
    static func authorize(clientID: String, clientSecret: String, scope: String) async throws -> OAuthTokens {
        let listener = try NWListener(using: .tcp, on: .any)
        let state = UUID().uuidString
        let verifier = Data((0..<48).map { _ in UInt8.random(in: 0...255) }).base64URLEncoded
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        return try await withCheckedThrowingContinuation { continuation in
            var completed = false
            var redirectURI = ""
            listener.newConnectionHandler = { connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                    guard let data, let request = String(data:data,encoding:.utf8),
                          let first = request.components(separatedBy:"\r\n").first,
                          let path = first.split(separator:" ").dropFirst().first,
                          let components = URLComponents(string:"http://localhost\(path)"),
                          let returnedState = components.queryItems?.first(where:{$0.name=="state"})?.value,
                          returnedState == state else {
                        let body = "HTTP/1.1 400 Bad Request\r\nContent-Length: 23\r\nConnection: close\r\n\r\nAuthentication failed."
                        connection.send(content:Data(body.utf8),completion:.contentProcessed({_ in}))
                        return
                    }
                    if let error = components.queryItems?.first(where:{$0.name=="error"})?.value {
                        let body = "HTTP/1.1 200 OK\r\nContent-Length: 44\r\nConnection: close\r\n\r\nGoogle authorization was not completed."
                        connection.send(content:Data(body.utf8),completion:.contentProcessed({_ in}))
                        guard !completed else { return }; completed = true; listener.cancel()
                        continuation.resume(throwing:NSError(domain:"OAuth",code:5,userInfo:[NSLocalizedDescriptionKey:error]))
                        return
                    }
                    guard let code = components.queryItems?.first(where:{$0.name=="code"})?.value else { return }
                    let html = "<html><body>Google authorization complete. You can close this tab.</body></html>"
                    let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
                    connection.send(content:Data(response.utf8),completion:.contentProcessed({_ in}))
                    guard !completed else { return }; completed = true; listener.cancel()
                    Task {
                        do {
                            let tokens = try await exchange(code:code, clientID:clientID, clientSecret:clientSecret, verifier:verifier, redirect:redirectURI)
                            continuation.resume(returning:tokens)
                        } catch { continuation.resume(throwing:error) }
                    }
                }
            }
            listener.stateUpdateHandler = { stateValue in
                switch stateValue {
                case .ready:
                    guard !completed, let port = listener.port?.rawValue else { return }
                    redirectURI = "http://127.0.0.1:\(port)"
                    var c = URLComponents(string:"https://accounts.google.com/o/oauth2/v2/auth")!
                    c.queryItems = [
                        .init(name:"client_id",value:clientID), .init(name:"redirect_uri",value:redirectURI),
                        .init(name:"response_type",value:"code"), .init(name:"scope",value:scope),
                        .init(name:"access_type",value:"offline"), .init(name:"prompt",value:"select_account consent"),
                        .init(name:"state",value:state), .init(name:"code_challenge",value:challenge),
                        .init(name:"code_challenge_method",value:"S256")
                    ]
                    guard let url = c.url else {
                        if !completed {
                            completed = true
                            listener.cancel()
                            continuation.resume(throwing:NSError(domain:"OAuth",code:7,userInfo:[NSLocalizedDescriptionKey:"Google 로그인 주소를 만들지 못했습니다."]))
                        }
                        return
                    }
                    let opened = NSWorkspace.shared.open(url)
                    if !opened && !completed {
                        completed = true
                        listener.cancel()
                        continuation.resume(throwing:NSError(domain:"OAuth",code:8,userInfo:[NSLocalizedDescriptionKey:"기본 브라우저를 열지 못했습니다. Mac의 기본 브라우저 설정을 확인하세요."]))
                    }
                case .waiting(let error):
                    if !completed {
                        completed = true
                        listener.cancel()
                        continuation.resume(throwing:NSError(domain:"OAuth",code:9,userInfo:[NSLocalizedDescriptionKey:"Google 로그인 대기 서버를 시작하지 못했습니다: \(error.localizedDescription)"]))
                    }
                case .failed(let error):
                    if !completed { completed = true; listener.cancel(); continuation.resume(throwing:error) }
                default: break
                }
            }
            listener.start(queue:.main)
        }
    }

    private static func exchange(code:String, clientID:String, clientSecret:String, verifier:String, redirect:String) async throws -> OAuthTokens {
        var req = URLRequest(url:URL(string:"https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"; req.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        let values = ["client_id":clientID,"client_secret":clientSecret,"code":code,"code_verifier":verifier,"redirect_uri":redirect,"grant_type":"authorization_code"]
        req.httpBody = Data(values.map{"\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters:.urlQueryValueAllowed) ?? $0.value)"}.joined(separator:"&").utf8)
        let (data,_) = try await URLSession.shared.data(for:req)
        let json = try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
        guard let access = json["access_token"] as? String else { throw NSError(domain:"OAuth",code:4,userInfo:[NSLocalizedDescriptionKey:String(data:data,encoding:.utf8) ?? "토큰 교환 실패"]) }
        return OAuthTokens(access:access,refresh:json["refresh_token"] as? String ?? "")
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
}

enum YouTubeUploader {
    static func upload(project:PublishProject, token:String, title:String, description:String, tags:[String], privacy:String, publishAt:String, progress:@escaping(Double)->Void) async throws -> String {
        let fileSize = (try FileManager.default.attributesOfItem(atPath:project.video.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0 else { throw NSError(domain:"Upload",code:1,userInfo:[NSLocalizedDescriptionKey:"MP4 파일이 비어 있습니다."]) }
        var body:[String:Any] = ["snippet":["title":String(title.prefix(100)),"description":String(description.prefix(5000)),"tags":tags.map{$0.trimmingCharacters(in:CharacterSet(charactersIn:"#"))},"categoryId":"10"],"status":["privacyStatus":publishAt.isEmpty ? privacy : "private"]]
        if !publishAt.isEmpty {
            let formatter=ISO8601DateFormatter()
            guard let date=ISO8601DateFormatter().date(from:publishAt) else { throw NSError(domain:"Upload",code:2,userInfo:[NSLocalizedDescriptionKey:"예약 공개 시각은 2026-12-31T09:00:00+09:00 형식으로 입력하세요."]) }
            body["status"]=["privacyStatus":"private","publishAt":formatter.string(from:date)]
        }
        let metadata=try JSONSerialization.data(withJSONObject:body)
        var initReq=URLRequest(url:URL(string:"https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status")!)
        initReq.httpMethod="POST"; initReq.setValue("Bearer \(token)",forHTTPHeaderField:"Authorization")
        initReq.setValue("application/json; charset=UTF-8",forHTTPHeaderField:"Content-Type")
        initReq.setValue("video/mp4",forHTTPHeaderField:"X-Upload-Content-Type")
        initReq.setValue(String(fileSize),forHTTPHeaderField:"X-Upload-Content-Length")
        initReq.httpBody=metadata
        let (_,response)=try await URLSession.shared.data(for:initReq)
        guard let http=response as? HTTPURLResponse, (200...299).contains(http.statusCode), let uploadURL=http.value(forHTTPHeaderField:"Location").flatMap(URL.init(string:)) else {
            throw NSError(domain:"Upload",code:3,userInfo:[NSLocalizedDescriptionKey:"YouTube 업로드 세션을 만들지 못했습니다."])
        }
        let handle=try FileHandle(forReadingFrom:project.video); defer { try? handle.close() }
        let chunkSize=8*1024*1024
        var offset:Int64=0
        while offset < fileSize {
            try handle.seek(toOffset:UInt64(offset))
            let chunk=try handle.read(upToCount:Int(min(Int64(chunkSize),fileSize-offset))) ?? Data()
            guard !chunk.isEmpty else { break }
            var req=URLRequest(url:uploadURL); req.httpMethod="PUT"
            req.setValue("Bearer \(token)",forHTTPHeaderField:"Authorization")
            req.setValue("video/mp4",forHTTPHeaderField:"Content-Type")
            req.setValue("bytes \(offset)-\(offset+Int64(chunk.count)-1)/\(fileSize)",forHTTPHeaderField:"Content-Range")
            req.httpBody=chunk
            let (data,res)=try await URLSession.shared.data(for:req)
            guard let response=res as? HTTPURLResponse else { throw NSError(domain:"Upload",code:4,userInfo:[NSLocalizedDescriptionKey:"업로드 응답이 올바르지 않습니다."]) }
            offset += Int64(chunk.count); progress(Double(offset)/Double(fileSize))
            if response.statusCode == 200 || response.statusCode == 201 {
                let json=try JSONSerialization.jsonObject(with:data) as? [String:Any] ?? [:]
                guard let id=json["id"] as? String else { throw NSError(domain:"Upload",code:5,userInfo:[NSLocalizedDescriptionKey:"업로드 응답에서 영상 ID를 찾지 못했습니다."]) }
                return id
            }
            guard response.statusCode == 308 else { throw NSError(domain:"Upload",code:response.statusCode,userInfo:[NSLocalizedDescriptionKey:String(data:data,encoding:.utf8) ?? "업로드 오류"]) }
        }
        throw NSError(domain:"Upload",code:6,userInfo:[NSLocalizedDescriptionKey:"업로드가 완료되지 않았습니다."])
    }

    static func setThumbnail(_ image:URL,videoID:String,token:String) async throws {
        var req=URLRequest(url:URL(string:"https://www.googleapis.com/upload/youtube/v3/thumbnails/set?uploadType=media&videoId=\(videoID)")!)
        req.httpMethod="POST"; req.setValue("Bearer \(token)",forHTTPHeaderField:"Authorization")
        let data=try Data(contentsOf:image)
        req.setValue(image.pathExtension.lowercased()=="png" ? "image/png":"image/jpeg",forHTTPHeaderField:"Content-Type")
        req.httpBody=data
        let (_,response)=try await URLSession.shared.data(for:req)
        guard let http=response as? HTTPURLResponse,(200...299).contains(http.statusCode) else { throw NSError(domain:"Upload",code:7,userInfo:[NSLocalizedDescriptionKey:"썸네일 업로드에 실패했습니다."]) }
    }
}

struct PublisherView: View {
    @StateObject private var model=Publisher()
    @State private var showOAuthPicker=false
    @State private var showVideoPicker=false
    @State private var importerMode="video"
    @State private var editedTitle=""
    @State private var editedDescription=""
    @State private var privacy="public"
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text("MORO WAVES").font(.system(size:22,weight:.bold,design:.rounded))
                    Text("YOUTUBE PUBLISHER").font(.system(size:10,weight:.semibold)).tracking(3).foregroundStyle(.secondary)
                }
                Spacer()
                Button("업데이트") { model.updateClient() }.disabled(model.busy)
                if !model.hasOAuthConfiguration {
                    Button("OAuth JSON 불러오기") { importerMode="oauth"; showOAuthPicker=true; showVideoPicker=false }
                }
                if model.connected {
                    Label("Google 계정 연결됨", systemImage:"checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                Button(model.connected ? "Google 계정 재인증" : "Google 계정 연결") { model.connectGoogle() }
                    .disabled(model.busy || !model.hasOAuthConfiguration)
            }
            Divider()
            VStack(alignment:.leading,spacing:6) {
                Text("업로드 대상 채널").font(.headline)
                HStack(spacing:10) {
                    if !model.channelThumbnail.isEmpty, let url = URL(string:model.channelThumbnail) {
                        AsyncImage(url:url) { image in image.resizable().scaledToFill() } placeholder: { Circle().fill(.quaternary) }
                            .frame(width:42,height:42).clipShape(Circle())
                    }
                    VStack(alignment:.leading,spacing:2) {
                        Text(model.channelName.isEmpty ? "채널 확인 중..." : model.channelName).font(.subheadline.weight(.semibold))
                        Text(model.channelID.isEmpty ? "채널 ID를 확인하지 못했습니다." : "채널 ID: \(model.channelID)")
                            .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Spacer()
                    if !model.channelID.isEmpty { Label("확인됨",systemImage:"checkmark.seal.fill").foregroundStyle(.secondary).font(.caption) }
                }
                .padding(10).background(.quaternary.opacity(0.35),in:RoundedRectangle(cornerRadius:8))
            }
            HStack {
                Text("완성 프로젝트").font(.headline)
                Spacer()
                Button("새로고침") { model.scanProjects() }
                Button("MP4 직접 선택") { importerMode="video"; showVideoPicker=true; showOAuthPicker=false }
            }
            List(selection:$model.selectedID) {
                ForEach(model.projects) { item in
                    VStack(alignment:.leading,spacing:3) {
                        Text(item.title).font(.headline)
                        Text(item.video.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }.tag(item.id)
                }
            }.frame(minHeight:130,maxHeight:210)
            if let item=model.selected {
                VStack(alignment:.leading,spacing:8) {
                    Text("업로드 정보 검토").font(.headline)
                    TextField("YouTube 제목",text:$editedTitle)
                    Text("설명").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text:$editedDescription).frame(height:120).overlay(RoundedRectangle(cornerRadius:6).stroke(.quaternary))
                    HStack {
                        Picker("공개 설정",selection:$privacy) {
                            Text("비공개").tag("private")
                            Text("일부 공개").tag("unlisted")
                            Text("공개").tag("public")
                        }.frame(width:190)
                        Spacer()
                        if item.thumbnail != nil { Label("썸네일 포함",systemImage:"photo") }
                    }
                    TextField("예약 공개 (선택, 예: 2027-01-05T09:00:00+09:00)", text:$model.publishAt)
                        .textFieldStyle(.roundedBorder)
                    Text("예약 공개 시각을 입력하면 비공개로 업로드한 뒤 지정 시각에 공개하도록 설정합니다.").font(.caption).foregroundStyle(.secondary)
                    Button("검토 완료 · YouTube 업로드") {
                        if let index=model.projects.firstIndex(where:{$0.id==item.id}) {
                            model.projects[index].title=editedTitle
                            model.projects[index].description=editedDescription
                        }
                        model.privacy=privacy
                        model.uploadSelected()
                    }.buttonStyle(.borderedProminent).disabled(model.busy || !model.connected || model.channelID.isEmpty)
                }
                .onAppear { if editedTitle.isEmpty { editedTitle=item.title; editedDescription=item.description } }
            } else {
                Text("완성된 MP4 프로젝트가 없습니다. Playlist Studio에서 먼저 영상을 제작하세요.").foregroundStyle(.secondary)
            }
            if model.busy { ProgressView(value:model.progress).progressViewStyle(.linear) }
            Text(model.status).font(.callout).textSelection(.enabled)
            HStack {
                if !model.log.isEmpty { Text(model.log).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button("로그 복사") { model.copyLogs() }
            }
        }
        .disabled(model.busy && model.status.contains("자동 업데이트"))
        .disabled(model.startupChecking || (model.busy && model.status.contains("자동 업데이트")))
        .overlay {
            if model.showUpdateProgress {
                ZStack {
                    Color.black.opacity(0.32).ignoresSafeArea()
                    VStack(spacing:16) {
                        ProgressView().controlSize(.large)
                        Text("MORO WAVES 업데이트").font(.headline)
                        Text(model.updateMessage).font(.callout).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center).lineLimit(3)
                        Text("최신 버전 설치가 끝나면 창이 닫히고 앱이 다시 실행됩니다.")
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(28).frame(width:360)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
                    .shadow(radius:20)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration:0.2),value:model.showUpdateProgress)
        .padding(20).frame(minWidth:760,minHeight:720,alignment:.topLeading)
        .onChange(of:model.selectedID) { _ in
            if let item=model.selected { editedTitle=item.title; editedDescription=item.description }
        }
        .fileImporter(
            isPresented: Binding(
                get: { showOAuthPicker || showVideoPicker },
                set: { if !$0 { showOAuthPicker = false; showVideoPicker = false } }
            ),
            allowedContentTypes: [.data]
        ) { result in
            // Keep the initiating mode: fileImporter may close its binding before this callback.
            let selectedMode = importerMode
            showOAuthPicker = false
            showVideoPicker = false
            switch result {
            case .success(let url):
                let ext = url.pathExtension.lowercased()
                if selectedMode == "oauth" {
                    guard ext == "json" else {
                        model.status = "선택한 파일이 JSON 파일이 아닙니다. 파일 확장자를 확인하세요."
                        model.record("OAuth 파일 형식 불일치: 확장자 .\(ext)")
                        return
                    }
                    model.importOAuthJSON(url)
                } else if ["mp4", "mov", "m4v"].contains(ext) {
                    model.importManualVideo(url)
                } else {
                    model.status = "MP4 영상 파일을 선택하세요."
                    model.record("지원하지 않는 파일 형식: .\(ext)")
                }
            case .failure(let error):
                model.status = "파일 선택 실패: \(error.localizedDescription)"
                model.record("파일 선택 실패: \(error.localizedDescription)")
            }
        }
    }
}

@main struct PublisherApp: App {
    var body: some Scene { WindowGroup { PublisherView() } }
}
