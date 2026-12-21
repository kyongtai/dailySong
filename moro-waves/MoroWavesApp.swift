import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Track: Identifiable, Hashable {
    let id = UUID()
    var url: URL
}

@MainActor
final class Studio: ObservableObject {
    @Published var tracks: [Track] = []
    @Published var background: URL?
    @Published var status = "음원을 선택하세요."
    @Published var isRendering = false
    @Published var outputURL: URL?
    @Published var sourceFolder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/songs")
    @Published var projectFolder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/MoroWaves")
    @Published var ffmpegPath: String = ""
    @Published var projectName = "MORO WAVES Playlist"

    init() { locateFFmpeg() }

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
        let staging = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/MoroWaves/Imports/Audio")
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let copy = try importCopy(url, folder: staging)
                tracks.append(Track(url: copy))
            } catch { status = "음원 복사 실패: \(error.localizedDescription)" }
        }
        status = "\(tracks.count)곡 선택됨"
    }

    func chooseBackground(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            background = try importCopy(url, folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("dailySong/MoroWaves/Imports/Background"))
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
                var copied: [URL] = []
                for (i, track) in selected.enumerated() {
                    let ext = track.url.pathExtension.isEmpty ? "audio" : track.url.pathExtension
                    let dest = audioDir.appendingPathComponent(String(format:"%02d-%@.%@", i+1, track.url.deletingPathExtension().lastPathComponent, ext))
                    try fm.copyItem(at: track.url, to: dest)
                    copied.append(dest)
                }
                let bgCopy = project.appendingPathComponent("background.\(bg.pathExtension.isEmpty ? "jpg" : bg.pathExtension)")
                try fm.copyItem(at: bg, to: bgCopy)
                let list = project.appendingPathComponent("audio-list.txt")
                let lines = copied.map { "file '\($0.path.replacingOccurrences(of: "'", with: "'\\''"))'" }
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
                try run(["-loglevel","error","-y","-loop","1","-framerate","30","-i",bgCopy.path,"-i",joined.path,"-c:v","libx264","-tune","stillimage","-pix_fmt","yuv420p","-vf","scale=1920:1080:force_original_aspect_ratio=decrease,pad=1920:1080:(ow-iw)/2:(oh-ih)/2","-r","30","-c:a","aac","-b:a","192k","-shortest","-movflags","+faststart",video.path])
                await MainActor.run {
                    self.outputURL = video
                    self.status = "영상 제작 완료: \(video.path)"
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
    @StateObject private var studio = Studio()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("MORO WAVES").font(.system(size: 25, weight: .bold, design: .rounded))
                    Text("PLAYLIST STUDIO").font(.caption).tracking(3).foregroundStyle(.secondary)
                }
                Spacer()
                Button("업데이트") { studio.updateApp() }
                Text("VIDEO TEST 0.3").font(.caption2).foregroundStyle(.secondary)
            }
            GroupBox("01 · 음원 선택") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(studio.sourceFolder.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button("음원 추가") { studio.openAudioPicker() }
                    }
                    List {
                        ForEach(Array(studio.tracks.enumerated()), id: \.element.id) { i, track in
                            HStack {
                                Text(String(format:"%02d",i+1)).foregroundStyle(.secondary).frame(width:28)
                                Text(track.url.deletingPathExtension().lastPathComponent).lineLimit(1)
                                Spacer()
                                Button { studio.tracks.removeAll{$0.id == track.id} } label: { Image(systemName:"xmark.circle") }.buttonStyle(.plain)
                            }
                        }.onMove { studio.tracks.move(fromOffsets:$0, toOffset:$1) }
                    }.frame(minHeight:150)
                    Text("목록 순서대로 이어 붙입니다. 원본 파일은 변경하지 않습니다.").font(.caption).foregroundStyle(.secondary)
                }.padding(4)
            }
            GroupBox("02 · 영상 배경") {
                HStack {
                    if let bg = studio.background {
                        Image(nsImage:NSImage(contentsOf:bg) ?? NSImage()).resizable().scaledToFill().frame(width:100,height:56).clipped().cornerRadius(6)
                        Text(bg.lastPathComponent).lineLimit(1)
                    } else { Text("배경 이미지가 선택되지 않았습니다.").foregroundStyle(.secondary) }
                    Spacer()
                    Button("이미지 선택") {
                        let panel = NSOpenPanel()
                        panel.title = "영상 배경 이미지 선택"
                        panel.allowedContentTypes = [.image]
                        panel.allowsMultipleSelection = false
                        panel.canChooseDirectories = false
                        if panel.runModal() == .OK, let url = panel.url {
                            studio.chooseBackground(url)
                        }
                    }
                }.padding(4)
            }
            GroupBox("03 · 프로젝트") {
                VStack(alignment:.leading,spacing:8) {
                    TextField("영상 제목", text:$studio.projectName)
                    Text("저장 위치: \(studio.projectFolder.path)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Text("출력: MP4 · 1920×1080 · H.264 / AAC").font(.caption).foregroundStyle(.secondary)
                }.padding(4)
            }
            HStack {
                Button {
                    studio.render()
                } label: {
                    if studio.isRendering { ProgressView().controlSize(.small); Text("영상 제작 중...") }
                    else { Image(systemName:"film"); Text("영상 제작 시작") }
                }.disabled(studio.isRendering || studio.tracks.isEmpty || studio.background == nil)
                Button("완성 영상 재생") { studio.preview() }.disabled(studio.outputURL == nil)
                Button("완성 영상 폴더 열기") { studio.openOutputFolder() }.disabled(studio.outputURL == nil)
                Spacer()
                Button("FFmpeg 확인") { studio.locateFFmpeg() }
            }
            Text(studio.status).font(.caption).foregroundStyle(studio.status.hasPrefix("제작 실패") ? .red : .secondary).textSelection(.enabled).lineLimit(4)
        }
        .padding(20).frame(minWidth:700,minHeight:680)
    }
}

@main
struct MoroWavesApp: App {
    var body: some Scene { WindowGroup { ContentView() }.windowStyle(.titleBar) }
}
