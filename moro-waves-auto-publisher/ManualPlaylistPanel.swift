import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ManualPlaylistPanel: View {
    @ObservedObject var studio: Studio

    var body: some View {
        GroupBox {
            DisclosureGroup("수동 플레이리스트 제작") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button {
                            studio.openAudioPicker()
                        } label: {
                            Label("음원 추가", systemImage: "plus")
                        }
                        .disabled(studio.isAnalyzing || studio.isRendering)

                        Button("분석·정보 다시 생성") {
                            studio.analyzeTracksAndCreatePlaylist()
                        }
                        .disabled(studio.tracks.isEmpty || studio.isAnalyzing || studio.isRendering)

                        Spacer()
                        Text("\(studio.tracks.count)곡 선택")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if !studio.tracks.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(Array(studio.tracks.enumerated()), id: \.element.id) { item in
                                    ManualTrackRow(index: item.offset + 1, track: item.element)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 92)
                        .padding(6)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }

                    TextField("YouTube 플레이리스트 제목", text: $studio.projectName)
                    TextField("썸네일 후킹 문구", text: $studio.hookTitle)
                    TextField("해시태그", text: $studio.hashtagsText)

                    VStack(alignment: .leading, spacing: 4) {
                        Text("YouTube 설명")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $studio.playlistDescription)
                            .font(.system(size: 12))
                            .frame(height: 72)
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.secondary.opacity(0.2)))
                    }

                    HStack {
                        Button("배경 이미지 선택") {
                            let panel = NSOpenPanel()
                            panel.title = "플레이리스트 배경 이미지 선택"
                            panel.allowedContentTypes = [.image]
                            panel.allowsMultipleSelection = false
                            panel.canChooseDirectories = false
                            if panel.runModal() == .OK, let url = panel.url {
                                studio.chooseBackground(url)
                            }
                        }
                        Button("AI 배경 다시 생성") {
                            studio.generateAIBackground()
                        }
                        .disabled(studio.metadataJSON.isEmpty || studio.isGeneratingImage || studio.isAnalyzing)
                        Spacer()
                        if let background = studio.background {
                            Text(background.lastPathComponent)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text("배경 이미지 없음")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        Button {
                            studio.render()
                        } label: {
                            Label(studio.isRendering ? "영상 제작 중" : "영상 만들기", systemImage: "film")
                        }
                        .disabled(studio.tracks.isEmpty || studio.background == nil || studio.isRendering || studio.isAnalyzing)

                        Button("미리보기") { studio.preview() }
                            .disabled(studio.outputURL == nil)

                        Button("결과 폴더") { studio.openOutputFolder() }
                            .disabled(studio.outputURL == nil)

                        Spacer()
                        if studio.isAnalyzing { ProgressView().controlSize(.small) }
                        if studio.isGeneratingImage { ProgressView().controlSize(.small) }
                        if studio.isRendering { ProgressView().controlSize(.small) }
                    }

                    Text(studio.status)
                        .font(.caption)
                        .foregroundStyle(studio.status.contains("실패") ? .red : .secondary)
                        .textSelection(.enabled)
                }
                .padding(.top, 8)
            }
        } label: {
            Text("Playlist Studio")
                .font(.headline)
        }
    }
}


private struct ManualTrackRow: View {
    let index: Int
    let track: Track

    private var fileName: String {
        let url: URL = track.url
        let name: String = url.lastPathComponent
        let result: String = (name as NSString).deletingPathExtension
        return result
    }

    private var displayIndex: String {
        String(format: "%02d", index)
    }

    private var analysisLabel: String {
        track.analysis == nil ? "분석 대기" : "분석 완료"
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: displayIndex)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)

            Text(verbatim: fileName)
                .font(.caption)
                .lineLimit(1)

            Spacer()

            Text(verbatim: analysisLabel)
                .font(.caption2)
                .foregroundStyle(track.analysis == nil ? Color.secondary : Color.green)
        }
    }
}
