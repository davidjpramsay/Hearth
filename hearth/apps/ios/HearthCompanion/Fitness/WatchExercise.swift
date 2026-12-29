import AVFoundation
import Combine
import SwiftUI

/// AVPlayer never receives an authenticated address. Only the current local clip
/// exists while its sheet is visible. There is no streaming cache or autoplay.
enum PrivateClip {
    static let limit = 25 * 1024 * 1024
    private static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("HearthExercise", isDirectory: true)
    }

    static func cleanup() { try? FileManager.default.removeItem(at: directory) }

    nonisolated static func read(_ url: URL) async throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: limit + 1), !data.isEmpty else {
            throw HouseholdError.invalidInput
        }
        guard data.count <= limit else { throw HouseholdError.tooLarge }
        return data
    }

    nonisolated static func store(_ data: Data) async throws -> URL {
        guard !data.isEmpty, data.count <= limit else { throw HouseholdError.tooLarge }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}

struct WatchExercise: View {
    let id: String
    var instructions: String = ""
    @State private var show = false
    var body: some View {
        Button("Watch demonstration", systemImage: "play.circle") { show = true }
            .buttonStyle(.borderless).frame(minHeight: 44)
            .sheet(isPresented: $show) {
                SheetFrame(title: "Demonstration", cancel: "Back") {
                    ExerciseVideo(id: id, instructions: instructions)
                }
            }
    }
}

private struct ExerciseVideo: View {
    let id: String
    let instructions: String
    @Environment(Household.self) private var home
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var file: URL?
    @State private var problem: HouseholdError?
    @State private var attempt = 0

    var body: some View {
        HomePage {
            if let problem = problem ?? home.problem {
                ContentUnavailableView(
                    "Can’t show this clip", systemImage: "video.slash",
                    description: Text(problem.localizedDescription))
                Button("Retry") {
                    Task {
                        if !home.ready { await home.refresh() } else { attempt += 1 }
                    }
                }.buttonStyle(.bordered)
            } else if let player, let item = player.currentItem {
                VideoControls(player: player, item: item)
            } else {
                ProgressView("Loading demonstration…")
            }
            if !instructions.isEmpty { Panel { Text(instructions) } }
        }
        .task(id: "\(attempt):\(phase == .active):\(home.ready):\(home.enabled.fitness)") {
            guard phase == .active else { return }
            guard home.enabled.fitness, id.isHearthID else {
                problem = .disabled
                return
            }
            guard home.ready else { return }
            if player != nil { return }
            problem = nil
            do {
                let bytes = try await home.media(home.base + "/fitness/demonstrations/" + id, video: true)
                try Task.checkCancellation()
                let url = try await PrivateClip.store(bytes)
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: url)
                    return
                }
                file = url
                let next = AVPlayer(url: url)
                next.isMuted = true
                next.allowsExternalPlayback = false
                player = next
            } catch {
                if !Task.isCancelled { problem = HouseholdError.safe(error) }
            }
        }
        .onDisappear { clear() }
        .onChange(of: phase) { if phase != .active { clear() } }
        .onChange(of: home.enabled.fitness) {
            if !home.enabled.fitness {
                clear()
                dismiss()
            }
        }
    }
    private func clear() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }
}

private struct VideoControls: View {
    let player: AVPlayer
    let item: AVPlayerItem
    @State private var paused = true
    @State private var failed = false
    @State private var ended = false
    @State private var ratio = 16.0 / 9
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        if failed {
            Quiet(
                "This video couldn’t play. The exercise instructions are still available.",
                icon: "video.slash")
        } else {
            VideoCanvas(player: player)
                .aspectRatio(ratio, contentMode: .fit).frame(maxWidth: .infinity, maxHeight: 450)
                .background(.black, in: .rect(cornerRadius: 16)).clipShape(.rect(cornerRadius: 16))
                .accessibilityLabel("Exercise demonstration, silent")
            let controls =
                typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
            controls {
                Button(paused ? "Play" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                    if ended { replay() } else if paused { player.play() } else { player.pause() }
                }.buttonStyle(.borderedProminent)
                Button("Replay", systemImage: "arrow.counterclockwise", action: replay).buttonStyle(.bordered)
            }.frame(maxWidth: .infinity).controlSize(.large)
                .onReceive(item.publisher(for: \.presentationSize)) { size in
                    if size.width > 0, size.height > 0 { ratio = size.width / size.height }
                }
                .onReceive(player.publisher(for: \.timeControlStatus)) { paused = $0 == .paused }
                .onReceive(item.publisher(for: \.status)) { failed = $0 == .failed }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
                ) { _ in ended = true }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
                ) { _ in failed = true }
        }
    }
    private func replay() {
        ended = false
        player.seek(to: .zero)
        player.play()
    }
}

private struct VideoCanvas: UIViewRepresentable {
    let player: AVPlayer
    final class Canvas: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }
    func makeUIView(context: Context) -> Canvas { Canvas() }
    func updateUIView(_ view: Canvas, context: Context) { (view.layer as? AVPlayerLayer)?.player = player }
    static func dismantleUIView(_ view: Canvas, coordinator: ()) {
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}
