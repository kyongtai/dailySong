import SwiftUI
import Foundation
import Combine

struct DailySongControlStatus: Decodable {
    var enabled: Bool
    var schedule: String
    var dailyCount: Int
    var nowCount: Int
    var scheduleSource: String? = nil
}

struct DailySongUsage: Decodable {
    var requests: Int = 0
    var promptTokens: Int = 0
    var candidateTokens: Int = 0
    var monthlyMonth: String? = nil
    var monthlyRequests: Int? = 0
    var monthlyPromptTokens: Int? = 0
    var monthlyCandidateTokens: Int? = 0
}

@MainActor
final class DailySongControls: ObservableObject {
    @Published var enabled = true
    @Published var schedule = "09:00"
    @Published var scheduleSource = "DailySong"
    @Published var dailyCount = 1
    @Published var nowCount = 1
    @Published var lastRun = "기록 없음"
    @Published var lastSource = "기록 없음"
    @Published var lastTrigger = "기록 없음"
    @Published var runResult = "기록 없음"
    @Published var usage = DailySongUsage()
    @Published var message = ""
    @Published var isRunning = false

    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong")
    private var timer: Timer?
    private var controlScript: URL { root.appendingPathComponent("macos/client-control.sh") }

    init() {
        _ = command(["studio-claim-schedule"])
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func command(_ arguments: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [controlScript.path] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let result = String(data: data, encoding: .utf8) ?? ""
            if process.terminationStatus != 0 {
                message = result.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return result
        } catch {
            message = "DailySong 명령 실행 실패: \(error.localizedDescription)"
            return ""
        }
    }

    func refresh() {
        guard FileManager.default.fileExists(atPath: controlScript.path) else {
            message = "DailySong 실행 스크립트를 찾을 수 없습니다: \(controlScript.path)"
            return
        }
        let raw = command(["status"])
        if let data = raw.data(using: .utf8),
           let value = try? JSONDecoder().decode(DailySongControlStatus.self, from: data) {
            enabled = value.enabled
            schedule = value.schedule
            scheduleSource = value.scheduleSource ?? "DailySong"
            dailyCount = min(5, max(1, value.dailyCount))
            nowCount = min(5, max(1, value.nowCount))
        }
        let logs = root.appendingPathComponent("logs")
        if let data = try? Data(contentsOf: logs.appendingPathComponent("client-state.json")),
           let state = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            lastRun = state["last_started"] ?? "기록 없음"
            runResult = state["last_result"] ?? "기록 없음"
            lastSource = state["last_source"] ?? "기록 없음"
            lastTrigger = state["last_trigger"] ?? "기록 없음"
        }
        let lock = root.appendingPathComponent(".daily-song.lock")
        isRunning = FileManager.default.fileExists(atPath: lock.path)
        if let data = try? Data(contentsOf: logs.appendingPathComponent("gemini-usage.json")),
           let value = try? JSONDecoder().decode(DailySongUsage.self, from: data) {
            usage = value
        }
    }

    func setEnabled(_ value: Bool) {
        _ = command([value ? "studio-enable" : "studio-disable"])
        refresh()
        message = value ? "매일 음악 생성 예약을 켰습니다." : "매일 음악 생성 예약을 껐습니다."
    }

    func setDailyCount(_ value: Int) {
        _ = command(["studio-set-count", String(value)])
        refresh()
        message = "예약 생성 개수를 저장했습니다."
    }

    func setNowCount(_ value: Int) {
        _ = command(["set-now-count", String(value)])
        refresh()
        message = "지금 생성 개수를 저장했습니다."
    }

    func setSchedule(_ value: String) {
        _ = command(["studio-set-time", value])
        refresh()
        message = "음악 생성 시간을 저장했습니다."
    }

    func runNow() {
        refresh()
        guard !isRunning else {
            message = "이미 음악 생성 작업이 실행 중입니다."
            return
        }
        _ = command(["studio-run"])
        message = "음악 생성 작업을 시작했습니다."
        refresh()
    }

    var scheduleDate: Date {
        let parts = schedule.split(separator: ":").compactMap { Int($0) }
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = parts.count == 2 ? parts[0] : 9
        components.minute = parts.count == 2 ? parts[1] : 0
        return Calendar.current.date(from: components) ?? Date()
    }

    func updateScheduleDate(_ date: Date) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        setSchedule(formatter.string(from: date))
    }

    func openGenerationHistory() {
        let logs = root.appendingPathComponent("logs")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(logs)
    }
}

struct DailySongControlPanel: View {
    @ObservedObject var model: DailySongControls
    @State private var isExpanded = true

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Toggle("매일 자동 생성", isOn: Binding(
                            get: { model.enabled },
                            set: { model.setEnabled($0) }
                        ))
                        Spacer()
                        Text(model.isRunning ? "생성 작업 실행 중" : "예약 출처: \\(model.scheduleSource)")
                            .font(.caption)
                            .foregroundStyle(model.isRunning ? .orange : .secondary)
                    }

                    HStack {
                        DatePicker("예약 시간", selection: Binding(
                            get: { model.scheduleDate },
                            set: { model.updateScheduleDate($0) }
                        ), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        Spacer()
                        Text("매일")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Text("\\(model.dailyCount)곡")
                                .monospacedDigit()
                                .frame(minWidth: 34, alignment: .trailing)
                            Stepper("예약 곡 수", value: Binding(
                                get: { model.dailyCount },
                                set: { model.setDailyCount($0) }
                            ), in: 1...5)
                            .labelsHidden()
                            .fixedSize()
                        }
                    }

                    HStack {
                        Text("지금 생성")
                        HStack(spacing: 6) {
                            Text("\\(model.nowCount)곡")
                                .monospacedDigit()
                                .frame(minWidth: 34, alignment: .trailing)
                            Stepper("지금 생성 곡 수", value: Binding(
                                get: { model.nowCount },
                                set: { model.setNowCount($0) }
                            ), in: 1...5)
                            .labelsHidden()
                            .fixedSize()
                        }
                        Spacer()
                        Button {
                            model.runNow()
                        } label: {
                            Label(model.isRunning ? "생성 중" : "지금 생성", systemImage: "music.note")
                        }
                        .disabled(model.isRunning)
                    }

                    HStack(spacing: 12) {
                        Button("생성 기록 폴더") { model.openGenerationHistory() }
                            .buttonStyle(.link)
                        Spacer()
                        Text("최근 실행: \\(model.lastRun)")
                        Text("출처: \\(model.lastSource) · \\(model.lastTrigger)")
                        Spacer()
                        Text("월간 Gemini 요청: \\(model.usage.monthlyRequests ?? 0)")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    if !model.message.isEmpty {
                        Text(model.message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(4)
            } label: {
                HStack {
                    Text("DailySong 음악 생성")
                    Spacer()
                    if model.isRunning {
                        Text("생성 작업 실행 중")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Text("예약 \\(model.dailyCount)곡 · 월간 Gemini \\(model.usage.monthlyRequests ?? 0)회")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
