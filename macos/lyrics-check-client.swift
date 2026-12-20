import SwiftUI
import AppKit

struct LyricsResult: Decodable {
    let date: String
    let title: String
    let mood: String
    let style: String
    let lyrics: String
}

@MainActor
final class LyricsModel: ObservableObject {
    @Published var result: LyricsResult?
    @Published var loading = false
    @Published var status = "새 가사 생성을 눌러 제목과 가사를 확인하세요."

    private var root: String {
        let config = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dailysong/repo_path")
        return (try? String(contentsOf: config, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines))
            ?? FileManager.default.homeDirectoryForCurrentUser.path + "/Documents/dailySong"
    }

    func generate() {
        guard !loading else { return }
        loading = true
        result = nil
        status = "Gemini가 제목과 가사를 생성하고 있습니다..."
        let launcher = root + "/macos/lyrics-check.sh"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/bash")
            task.arguments = [launcher]
            let outputPipe = Pipe()
            task.standardOutput = outputPipe
            task.standardError = FileHandle.nullDevice
            do {
                try task.run()
                let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                let output = String(data: data, encoding: .utf8) ?? ""
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loading = false
                    if task.terminationStatus == 0,
                       let json = output.data(using: .utf8),
                       let value = try? JSONDecoder().decode(LyricsResult.self, from: json) {
                        self.result = value
                        self.status = "완료 · MP3 생성 및 업로드는 하지 않았습니다."
                    } else {
                        self.status = output.isEmpty
                            ? "실패했습니다. .env, 가상환경, Gemini API 할당량을 확인하세요."
                            : output
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loading = false
                    self.status = error.localizedDescription
                }
            }
        }
    }

    func copyLyrics() {
        guard let lyrics = result?.lyrics else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lyrics, forType: .string)
        status = "가사를 복사했습니다."
    }
}

struct LyricsWindow: View {
    @StateObject private var model = LyricsModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MORO Lyrics Check").font(.title2.bold())
                    Text("제목 · 가사 확인 전용").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    model.generate()
                } label: {
                    if model.loading {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("새 가사 생성", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.loading)
            }

            if let item = model.result {
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.title).font(.title3.bold()).textSelection(.enabled)
                    Text("\(item.date)  ·  \(item.mood)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(item.style).font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Divider()
                HStack {
                    Text("LYRICS").font(.caption.bold()).foregroundStyle(.secondary)
                    Spacer()
                    Button("가사 복사", systemImage: "doc.on.doc") {
                        model.copyLyrics()
                    }
                }
                ScrollView {
                    Text(item.lyrics)
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(14)
                }
                .background(Color.primary.opacity(0.045))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                Spacer()
                ContentUnavailableView("아직 생성된 가사가 없습니다",
                    systemImage: "text.alignleft",
                    description: Text("새 가사 생성을 누르면 Gemini가 제목과 가사를 만듭니다."))
                Spacer()
            }

            Text(model.status).font(.caption).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(22)
        .frame(minWidth: 620, idealWidth: 700, minHeight: 620)
    }
}

@main
struct LyricsCheckApp: App {
    var body: some Scene {
        WindowGroup {
            LyricsWindow()
        }
        .windowResizability(.contentSize)
    }
}
