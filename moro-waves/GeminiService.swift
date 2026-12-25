import Foundation
import Security

enum GeminiKeychain {
    private static let service = "com.morowaves.playliststudio"
    private static let account = "GEMINI_API_KEY"

    static func save(_ key: String) throws {
        let data = Data(key.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: "GeminiKeychain", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "키체인 저장 실패 (\(status))"])
        }
    }

    static func loadExisting() -> String? {
        if let environmentKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"], !environmentKey.isEmpty {
            return environmentKey
        }
        let envFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/.env")
        if let contents = try? String(contentsOf: envFile, encoding: .utf8) {
            for line in contents.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("GEMINI_API_KEY=") {
                    let value = String(trimmed.dropFirst("GEMINI_API_KEY=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                    if !value.isEmpty { return value }
                }
            }
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["getenv", "GEMINI_API_KEY"]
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
        return load()
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

enum GeminiService {
    static let analysisModel = "gemini-3.5-flash-lite"
    static let imageModel = "gemini-3.1-flash-image"
    private static let base = "https://generativelanguage.googleapis.com/v1beta/models"

    private static func call(model: String, key: String, payload: [String: Any]) async throws -> [String: Any] {
        let url = URL(string: "\(base)/\(model):generateContent")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 240
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        var lastError: Error?
        for attempt in 0..<4 {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                guard (200...299).contains(status) else {
                    let detail = String(data: data, encoding: .utf8) ?? "응답을 읽을 수 없습니다."
                    let message = "Gemini API 오류 (HTTP \(status)): \(String(detail.prefix(1800)))"
                    let error = NSError(domain: "GeminiAPI", code: status, userInfo: [NSLocalizedDescriptionKey: message])
                    if [408, 429, 500, 502, 503, 504].contains(status), attempt < 3 {
                        lastError = error
                        // 429는 분당/일일 할당량일 수 있으므로 5xx보다 길게 대기합니다.
                        let baseDelay: UInt64 = status == 429 ? [15, 30, 45][attempt] : [2, 4, 8][attempt]
                        let jitter = UInt64.random(in: 0...3)
                        try await Task.sleep(nanoseconds: (baseDelay + jitter) * 1_000_000_000)
                        continue
                    }
                    throw error
                }
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw NSError(domain: "GeminiAPI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Gemini 응답 형식이 올바르지 않습니다."])
                }
                return json
            } catch {
                let nsError = error as NSError
                if nsError.domain == NSURLErrorDomain, attempt < 3 {
                    lastError = error
                    let delay = UInt64([2, 4, 8][attempt])
                    try await Task.sleep(nanoseconds: delay * 1_000_000_000)
                    continue
                }
                throw error
            }
        }
        throw lastError ?? NSError(domain: "GeminiAPI", code: 503, userInfo: [NSLocalizedDescriptionKey: "Gemini 서버가 반복해서 응답하지 않습니다. 잠시 후 다시 시도하세요."])
    }

    private static func responseParts(_ json: [String: Any]) -> [[String: Any]] {
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let content = candidates.first?["content"] as? [String: Any] ?? [:]
        return content["parts"] as? [[String: Any]] ?? []
    }

    static func analyzeAudio(url: URL, key: String) async throws -> String {
        let data = try Data(contentsOf: url)
        guard data.count <= 18 * 1024 * 1024 else {
            throw NSError(domain: "GeminiAPI", code: 413, userInfo: [NSLocalizedDescriptionKey: "\(url.lastPathComponent): 파일이 18MB를 초과합니다. MP3 비트레이트를 낮추거나 파일을 줄여주세요."])
        }
        let ext = url.pathExtension.lowercased()
        let mime = ["mp3": "audio/mpeg", "m4a": "audio/mp4", "wav": "audio/wav", "aac": "audio/aac", "flac": "audio/flac"].first { $0.key == ext }?.value ?? "audio/mpeg"
        let prompt = """
        You are a professional music supervisor analyzing a track for a MORO WAVES YouTube playlist.
        Listen to the supplied audio and return concise, evidence-based analysis as JSON only.
        Keys: track_name (infer only if audible/metadata unavailable; otherwise use filename), genre, mood, energy, estimated_bpm, instruments, vocal (instrumental/male/female/group/unclear), vocal_style, rap (yes/no/possible), language, production_texture, playlist_fit, standout_detail.
        Write every descriptive field in natural, concise English for a global YouTube audience. Keep standard genre and production terminology in English. Preserve the original language when identifying the vocals or lyrics language. Do not invent lyrics, artists, or exact BPM if uncertain.
        """
        let payload: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [
                    ["text": "\(prompt)\nFilename: \(url.deletingPathExtension().lastPathComponent)"],
                    ["inline_data": ["mime_type": mime, "data": data.base64EncodedString()]]
                ]
            ]],
            "generationConfig": ["temperature": 0.25, "responseMimeType": "application/json"]
        ]
        let result = try await call(model: analysisModel, key: key, payload: payload)
        let text = responseParts(result).compactMap { $0["text"] as? String }.joined(separator: "\n")
        guard !text.isEmpty else { throw NSError(domain: "GeminiAPI", code: -2, userInfo: [NSLocalizedDescriptionKey: "음원 분석 결과가 비어 있습니다."]) }
        return text
    }

    static func createPlaylistMetadata(analyses: [String], key: String) async throws -> String {
        let prompt = """
        You are the global YouTube channel strategist and copywriter for MORO WAVES.
        Create a cohesive playlist concept from the supplied real audio analyses.
        IMPORTANT: Write ALL output values in fluent, natural English only. This includes playlist_title, hook_title, description, every hashtag, overall_mood, tracklist_summary, and visual_prompt. Never use Korean or mix languages in the metadata.
        Optimize the title for global search and clicks by combining relevant genre/mood keywords with an evocative phrase. Keep it compelling but accurate; base the description on the actual tracks and avoid generic clichés.
        Write a concise, engaging YouTube description. Include relevant listening moments, sound details, and a natural invitation to listen. Hashtags must be relevant English terms, returned as an array of strings beginning with #.
        hook_title must be a punchy 2–6 word English phrase suitable for large thumbnail typography.
        visual_prompt must describe a distinctive 16:9 YouTube playlist background image with no text, letters, logos, or watermarks.
        Return valid JSON only, using these keys: playlist_title, hook_title, description, hashtags, visual_prompt, overall_mood, tracklist_summary.
        Track analyses:
        \(analyses.enumerated().map { "Track \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n"))
        """
        let payload: [String: Any] = [
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": ["temperature": 0.7, "responseMimeType": "application/json"]
        ]
        let result = try await call(model: analysisModel, key: key, payload: payload)
        let text = responseParts(result).compactMap { $0["text"] as? String }.joined(separator: "\n")
        guard !text.isEmpty else { throw NSError(domain: "GeminiAPI", code: -3, userInfo: [NSLocalizedDescriptionKey: "플레이리스트 정보 생성 결과가 비어 있습니다."]) }
        return text
    }

    static func translatePlaylistMetadataToKorean(englishJSON: String, key: String) async throws -> String {
        let prompt = """
        Translate the following MORO WAVES YouTube playlist metadata into natural, polished Korean for review.
        Return valid JSON only, preserving exactly these keys: playlist_title, hook_title, description, hashtags, overall_mood, tracklist_summary.
        Translate all descriptive text and hashtags into Korean. Keep proper nouns, music genre names commonly used in English, and original track titles in English where appropriate.
        Preserve every timestamp exactly as provided. Do not add claims or information. The Korean version is for reference only; do not change the English original.
        English metadata:
        \(englishJSON)
        """
        let payload: [String: Any] = [
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": ["temperature": 0.2, "responseMimeType": "application/json"]
        ]
        let result = try await call(model: analysisModel, key: key, payload: payload)
        let text = responseParts(result).compactMap { $0["text"] as? String }.joined(separator: "\n")
        guard !text.isEmpty else { throw NSError(domain: "GeminiAPI", code: -4, userInfo: [NSLocalizedDescriptionKey: "한글 번역 결과가 비어 있습니다."]) }
        return text
    }

    static func generateImageWithCloudflare(prompt: String, accountID: String, apiToken: String, destination: URL) async throws {
        let model = "@cf/black-forest-labs/flux-1-schnell"
        guard let url = URL(string: "https://api.cloudflare.com/client/v4/accounts/\(accountID)/ai/run/\(model)") else {
            throw NSError(domain: "CloudflareAI", code: -1, userInfo: [NSLocalizedDescriptionKey: "Cloudflare 이미지 API 주소가 올바르지 않습니다."])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("Bearer \(apiToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let styledPrompt = """
        Scene brief: \(prompt)
        Art direction: richly detailed hand-painted Japanese animation background, delicate expressive ink and pencil linework, layered transparent watercolor and gouache textures, visible soft paper grain, subtle brush edges and natural imperfections. Warm cinematic late-afternoon light, gentle amber highlights, muted olive greens, warm cream, honey beige, chestnut brown and soft sepia; nuanced shadows and atmospheric depth. Refined, nostalgic, intimate slice-of-life mood, like a beautifully painted animation film background.
        Composition: edge-to-edge 16:9 landscape illustration. Make the environment fill the entire canvas from top to bottom with a complete, believable scene; use a balanced mix of foreground, middle ground and background details. Avoid huge empty blank sky or empty cream-colored areas, avoid a hard horizontal split, and avoid placing all visual details only in the lower half. Keep the main subject and important scene details in the central 70 percent. Leave only modest, naturally integrated lower-left negative space for later title typography.
        The image itself must contain absolutely no text, letters, typography, logo, waveform, equalizer, audio bars, signature or watermark.
        """ 
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "prompt": styledPrompt,
            "steps": 4
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200...299).contains(status) else {
            let detail = String(data: data, encoding: .utf8) ?? "응답을 읽을 수 없습니다."
            throw NSError(domain: "CloudflareAI", code: status, userInfo: [NSLocalizedDescriptionKey: "Cloudflare 무료 이미지 생성 오류 (HTTP \(status)): \(String(detail.prefix(1600)))"])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [String: Any],
              let encoded = result["image"] as? String,
              let imageData = Data(base64Encoded: encoded) else {
            let detail = String(data: data, encoding: .utf8) ?? "응답을 읽을 수 없습니다."
            throw NSError(domain: "CloudflareAI", code: -2, userInfo: [NSLocalizedDescriptionKey: "Cloudflare 응답에서 이미지 데이터를 찾을 수 없습니다. \(String(detail.prefix(800)))"])
        }
        try imageData.write(to: destination, options: .atomic)
    }

    static func generateImage(prompt: String, key: String, destination: URL) async throws {
        let fullPrompt = """
        Create a richly detailed 16:9 landscape background image for a MORO WAVES Soul, Jazz, Lo-fi Hop and Groove Pop YouTube playlist.
        Scene brief: \(prompt)
        Art direction: hand-painted Japanese animation background with delicate expressive ink and pencil linework, layered transparent watercolor and gouache textures, visible soft paper grain, subtle brush edges and natural imperfections. Warm cinematic late-afternoon light, gentle amber highlights, muted olive greens, warm cream, honey beige, chestnut brown and soft sepia; nuanced shadows and atmospheric depth. Refined, nostalgic, intimate slice-of-life mood, like a beautifully painted animation film background.
        Composition: edge-to-edge 16:9 landscape illustration. Fill the entire canvas from top to bottom with a complete, believable scene and layered foreground, middle ground and background. Avoid huge empty blank sky or empty cream-colored areas, avoid a hard horizontal split, and avoid placing all visual details only in the lower half. Keep important scene details in the central 70 percent; leave only modest, naturally integrated lower-left negative space for later title typography.
        The image itself must contain absolutely no text, letters, typography, logo, waveform, equalizer, audio bars, signature or watermark. Return only the image.
        """
        let payload: [String: Any] = [
            "contents": [["role": "user", "parts": [["text": fullPrompt]]]],
            "generationConfig": ["responseModalities": ["TEXT", "IMAGE"], "imageConfig": ["aspectRatio": "16:9", "imageSize": "1K"]]
        ]
        let result = try await call(model: imageModel, key: key, payload: payload)
        for part in responseParts(result) {
            if let inline = part["inlineData"] as? [String: Any],
               let encoded = inline["data"] as? String,
               let imageData = Data(base64Encoded: encoded) {
                try imageData.write(to: destination, options: .atomic)
                return
            }
        }
        let message = responseParts(result).compactMap { $0["text"] as? String }.joined(separator: "\n")
        throw NSError(domain: "GeminiAPI", code: -4, userInfo: [NSLocalizedDescriptionKey: "Gemini가 이미지를 반환하지 않았습니다. \(message)"])
    }
}
