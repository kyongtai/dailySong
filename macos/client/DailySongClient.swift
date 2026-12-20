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
    var monthlyMonth: String? = nil
    var monthlyRequests: Int? = 0
    var monthlyPromptTokens: Int? = 0
    var monthlyCandidateTokens: Int? = 0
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
    @Published var currentVersion = "확인 불가"
    @Published var latestVersion = "확인 전"
    @Published var updateMessage = ""
    @Published var updateAvailable = false
    @Published var isCheckingUpdate = false
    private var timer: Timer?

    private var root: String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let preferred = home.appendingPathComponent("dailySong")
        // 새 기본 위치를 우선 사용한다. 이전 설정 파일에 Documents 경로가 남아 있어도
        // 새 프로젝트 폴더가 있으면 항상 새 위치를 선택한다.
        if FileManager.default.fileExists(atPath: preferred.appendingPathComponent(".git").path) {
            return preferred.path
        }
        let config = home.appendingPathComponent(".config/dailysong/repo_path")
        if let configured = try? String(contentsOf: config, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !configured.isEmpty,
           FileManager.default.fileExists(atPath: configured + "/.git") {
            return configured
        }
        return preferred.path
    }
    private var currentMonthKey: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: Date())
    }

    private var control: String { root + "/macos/client-control.sh" }
    private var versionFile: String { root + "/VERSION" }

    private func readLocalVersion() {
        let value = (try? String(contentsOfFile: versionFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        currentVersion = value?.isEmpty == false ? value! : "확인 불가"
    }

    func checkForUpdates() {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        updateMessage = "GitHub에서 버전 확인 중..."
        readLocalVersion()
        let repoRoot = root
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", repoRoot, "fetch", "origin", "main"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    let detail = String(data: data, encoding: .utf8) ?? ""
                    DispatchQueue.main.async {
                        self.updateMessage = "업데이트 확인 실패: \(detail.trimmingCharacters(in: .whitespacesAndNewlines))"
                        self.isCheckingUpdate = false
                    }
                    return
                }
                let show = Process()
                show.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                show.arguments = ["-C", repoRoot, "show", "origin/main:VERSION"]
                let out = Pipe()
                show.standardOutput = out
                show.standardError = Pipe()
                try show.run()
                let versionData = out.fileHandleForReading.readDataToEndOfFile()
                show.waitUntilExit()
                let remote = String(data: versionData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                DispatchQueue.main.async {
                    self.latestVersion = remote.isEmpty ? "확인 불가" : remote
                    self.updateAvailable = !remote.isEmpty && remote != self.currentVersion
                    self.updateMessage = remote.isEmpty ? "원격 버전을 읽지 못했습니다." :
                        (self.updateAvailable ? "새 버전이 있습니다." : "최신 버전을 사용 중입니다.")
                    self.isCheckingUpdate = false
                }
            } catch {
                DispatchQueue.main.async {
                    self.updateMessage = "업데이트 확인 실패: \(error.localizedDescription)"
                    self.isCheckingUpdate = false
                }
            }
        }
    }

    func installUpdate() {
        let script = root + "/macos/update_client.sh"
        let escaped = "'" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let command = "bash \(escaped)"
        let appleScript = "tell application \"Terminal\" to do script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", appleScript]
        do {
            try process.run()
            updateMessage = "터미널에서 업데이트를 시작했습니다. 안내에 따라 진행하세요."
        } catch {
            updateMessage = "업데이트 실행 실패: \(error.localizedDescription)"
        }
    }

    init() {
        readLocalVersion()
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
           let value = try? JSONDecoder().decode(UsageStats.self, from: data) {
            usage = value
        }
        // Show zero immediately at a Korea-time month boundary, even before the next API call.
        if usage.monthlyMonth != currentMonthKey {
            usage.monthlyMonth = currentMonthKey
            usage.monthlyRequests = 0
            usage.monthlyPromptTokens = 0
            usage.monthlyCandidateTokens = 0
        }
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
                    Text("버전 v\(model.currentVersion)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("자동 실행", isOn: Binding(get: { model.enabled }, set: { model.setEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
            HStack(spacing: 10) {
                Button(action: model.checkForUpdates) {
                    if model.isCheckingUpdate {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("업데이트 확인", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(model.isCheckingUpdate)
                if model.updateAvailable {
                    Button("v\(model.latestVersion) 업데이트") {
                        model.installUpdate()
                    }.buttonStyle(.borderedProminent)
                } else {
                    Text("최신: v\(model.latestVersion)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !model.updateMessage.isEmpty {
                Text(model.updateMessage).font(.caption).foregroundStyle(.secondary)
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
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("지금 생성 개수").font(.headline)
                        Spacer()
                        Stepper("\(model.nowCount)곡", value: Binding(get: { model.nowCount }, set: { model.setNowCount($0) }), in: 1...5)
                            .frame(width: 130)
                    }
                    Text("2곡 이상이면 곡 생성이 끝날 때마다 다음 곡까지 10분 대기합니다.")
                        .font(.caption).foregroundStyle(.secondary)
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
                }
            } label: {
                Text("즉시 생성")
                    .font(.headline)
            }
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
            Divider()
            Text("이번 달 사용량").font(.headline)
            infoRow("이번 달 API 요청", "\(model.usage.monthlyRequests ?? 0)회")
            infoRow("이번 달 토큰 사용량", "입력 \(model.usage.monthlyPromptTokens ?? 0) / 출력 \(model.usage.monthlyCandidateTokens ?? 0)")
            infoRow("마지막 API 요청", model.usage.lastRequest)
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

@main
struct DailySongClientApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }.windowResizability(.contentSize)
    }
}
