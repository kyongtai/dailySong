import SwiftUI
import Foundation
import AppKit
import Combine

struct ControlStatus: Decodable {
    var enabled: Bool
    var schedule: String
    var dailyCount: Int = 1
    var nowCount: Int = 1
}

struct UsageStats: Decodable {
    var requests: Int = 0
    var promptTokens: Int = 0
    var candidateTokens: Int = 0
    var lastRequest: String = "기록 없음"
}

@MainActor
final class Dashboard: ObservableObject {
    @Published var enabled = true
    @Published var schedule = "09:00"
    @Published var dailyCount = 1
    @Published var nowCount = 1
    @Published var lastRun = "기록 없음"
    @Published var usage = UsageStats()
    @Published var message = ""
    @Published var isRunning = false
    @Published var runResult = "기록 없음"
    private var timer: Timer?

    private var root: String {
        let config = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dailysong/repo_path")
        return (try? String(contentsOf: config, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
            ?? FileManager.default.homeDirectoryForCurrentUser.path + "/Documents/dailySong"
    }
    private var control: String { root + "/macos/client-control.sh" }

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    @discardableResult
    func command(_ args: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [control] + args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            message = error.localizedDescription
            return ""
        }
    }

    func refresh() {
        let raw = command(["status"])
        if let data = raw.data(using: .utf8), let value = try? JSONDecoder().decode(ControlStatus.self, from: data) {
            enabled = value.enabled
            schedule = value.schedule
            dailyCount = min(5, max(1, value.dailyCount))
            nowCount = min(5, max(1, value.nowCount))
        }
        let base = URL(fileURLWithPath: root).appendingPathComponent("logs")
        if let data = try? Data(contentsOf: base.appendingPathComponent("client-state.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            lastRun = obj["last_started"] ?? "기록 없음"
            runResult = obj["last_result"] ?? "기록 없음"
        }
        let lockPath = URL(fileURLWithPath: root).appendingPathComponent(".daily-song.lock").path
        isRunning = FileManager.default.fileExists(atPath: lockPath)
        if !isRunning && runResult == "실행 중" {
            runResult = "상태 확인 필요"
        }
        if let data = try? Data(contentsOf: base.appendingPathComponent("gemini-usage.json")),
           let value = try? JSONDecoder().decode(UsageStats.self, from: data) { usage = value }
    }

    func setEnabled(_ value: Bool) {
        _ = command([value ? "enable" : "disable"])
        refresh()
    }
    func setDailyCount(_ value: Int) {
        _ = command(["set-count", String(value)])
        refresh()
        message = "예약 생성 개수가 저장되었습니다."
    }
    func setNowCount(_ value: Int) {
        _ = command(["set-now-count", String(value)])
        refresh()
        message = "지금 생성 개수가 저장되었습니다."
    }
    func setSchedule(_ value: String) {
        _ = command(["set-time", value])
        refresh()
        message = "예약 시간이 저장되었습니다."
    }
    func runNow() {
        refresh()
        guard !isRunning else {
            message = "이미 음악을 생성하고 있습니다."
            return
        }
        _ = command(["run"])
        message = "수동 생성 작업을 시작했습니다."
        refresh()
    }
}

struct ContentView: View {
    @StateObject private var model = Dashboard()
    @State private var selectedTime = Calendar.current.date(from: DateComponents(hour: 9, minute: 0)) ?? .now

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MORO dailySong").font(.title2.bold())
                    Text(model.enabled ? "자동 실행 켜짐" : "자동 실행 꺼짐")
                        .foregroundStyle(model.enabled ? .green : .secondary)
                }
                Spacer()
                Toggle("자동 실행", isOn: Binding(get: { model.enabled }, set: { model.setEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            Divider()
            HStack {
                Text("예약 시간").font(.headline)
                Spacer()
                DatePicker("", selection: $selectedTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .onChange(of: selectedTime) { _, value in
                        let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
                        model.setSchedule(String(format: "%02d:%02d", parts.hour ?? 9, parts.minute ?? 0))
                    }
            }
            HStack {
                Text("예약 생성 개수").font(.headline)
                Spacer()
                Stepper("\(model.dailyCount)곡", value: Binding(get: { model.dailyCount }, set: { model.setDailyCount($0) }), in: 1...5)
                    .frame(width: 130)
            }
            HStack {
                Text("지금 생성 개수").font(.headline)
                Spacer()
                Stepper("\(model.nowCount)곡", value: Binding(get: { model.nowCount }, set: { model.setNowCount($0) }), in: 1...5)
                    .frame(width: 130)
            }
            Text("2곡 이상이면 곡 생성이 끝날 때마다 다음 곡까지 10분 대기합니다.").font(.caption).foregroundStyle(.secondary)
            infoRow("최근 작업 실행", model.lastRun)
            HStack {
                Text("생성 상태").foregroundStyle(.secondary)
                Spacer()
                if model.isRunning {
                    ProgressView().controlSize(.small)
                    Text("생성 중").foregroundStyle(.orange).fontWeight(.semibold)
                } else {
                    Text(model.runResult)
                        .foregroundStyle(model.runResult == "완료" ? .green : .secondary)
                        .fontWeight(.medium)
                }
            }.font(.system(size: 13))
            infoRow("Gemini API 요청 횟수", "\(model.usage.requests)회")
            infoRow("누적 토큰 사용량", "입력 \(model.usage.promptTokens) / 출력 \(model.usage.candidateTokens)")
            infoRow("마지막 API 요청", model.usage.lastRequest)
            Button(action: model.runNow) {
                if model.isRunning {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("음악 생성 중...")
                    }.frame(maxWidth: .infinity)
                } else {
                    Label("지금 생성", systemImage: "music.note")
                        .frame(maxWidth: .infinity)
                }
            }
            .disabled(model.isRunning)
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            if !model.message.isEmpty {
                Text(model.message).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("사용량 페이지 열기") {
                    NSWorkspace.shared.open(URL(string: "https://aistudio.google.com/usage")!)
                }.buttonStyle(.link)
            }
        }
        .padding(22)
        .frame(width: 430)
        .onAppear {
            let parts = model.schedule.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 {
                selectedTime = Calendar.current.date(from: DateComponents(hour: parts[0], minute: parts[1])) ?? selectedTime
            }
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).lineLimit(2)
        }.font(.system(size: 13))
    }
}


struct LyricsPreview: Decodable {
    var date: String = ""
    var title: String = ""
    var mood: String = ""
    var style: String = ""
    var lyrics: String = ""
}

@MainActor
final class LyricsPreviewModel: ObservableObject {
    @Published var preview: LyricsPreview?
    @Published var isGenerating = false
    @Published var message = ""

    private var root: String {
        let config = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dailysong/repo_path")
        return (try? String(contentsOf: config, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
            ?? FileManager.default.homeDirectoryForCurrentUser.path + "/Documents/dailySong"
    }

    func generate() {
        guard !isGenerating else { return }
        isGenerating = true
        message = "Gemini가 새 제목과 가사를 만드는 중입니다..."
        preview = nil
        let script = root + "/macos/lyrics-check.sh"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [script]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let output = String(data: data, encoding: .utf8) ?? ""
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isGenerating = false
                    if process.terminationStatus == 0,
                       let jsonStart = output.firstIndex(of: "{"),
                       let jsonData = String(output[jsonStart...]).data(using: .utf8),
                       let value = try? JSONDecoder().decode(LyricsPreview.self, from: jsonData) {
                        self.preview = value
                        self.message = "가사 생성 완료 · MP3는 생성하지 않았습니다."
                    } else {
                        self.message = output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "생성에 실패했습니다. .env와 Gemini API 할당량을 확인하세요."
                            : output.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isGenerating = false
                    self.message = error.localizedDescription
                }
            }
        }
    }

    func copyLyrics() {
        guard let lyrics = preview?.lyrics, !lyrics.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lyrics, forType: .string)
        message = "가사를 클립보드에 복사했습니다."
    }
}

struct LyricsCheckView: View {
    @StateObject private var model = LyricsPreviewModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("가사 확인").font(.title2.bold())
                    Text("Gemini 제목·가사 테스트 · 음악 파일 생성 없음")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    model.generate()
                } label: {
                    if model.isGenerating {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("새 가사 생성", systemImage: "sparkles")
                    }
                }
                .disabled(model.isGenerating)
                .buttonStyle(.borderedProminent)
            }

            if let item = model.preview {
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.title).font(.title3.bold()).textSelection(.enabled)
                    Text("\(item.date) · \(item.mood)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(item.style)
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Divider()
                HStack {
                    Text("LYRICS").font(.caption.bold()).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        model.copyLyrics()
                    } label: {
                        Label("가사 복사", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }
                ScrollView {
                    Text(item.lyrics)
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(12)
                }
                .background(Color.primary.opacity(0.035))
                .clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                Spacer()
                ContentUnavailableView(
                    "확인할 가사가 없습니다",
                    systemImage: "text.alignleft",
                    description: Text("새 가사 생성을 누르면 dailySong과 같은 Gemini 프롬프트로 제목과 가사를 만듭니다.")
                )
                Spacer()
            }

            Text(model.message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(22)
        .frame(minWidth: 650, idealWidth: 720, minHeight: 600)
    }
}

@main
struct DailySongClientApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                ContentView()
                    .tabItem { Label("자동 생성", systemImage: "music.note.list") }
                LyricsCheckView()
                    .tabItem { Label("가사 확인", systemImage: "text.alignleft") }
            }
        }.windowResizability(.contentSize)
    }
}
