import AVFoundation
import SwiftUI

enum Peaks {
    static func read(_ urls: [URL], bins: Int = 600) throws -> [Float] {
        var peaks = [Float](repeating: 0, count: bins)
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            let file = try AVAudioFile(forReading: url)
            guard file.length > 0, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 32768)
            else { continue }
            while file.framePosition < file.length {
                try Task.checkCancellation()
                let start = file.framePosition
                try file.read(into: b, frameCount: b.frameCapacity)
                guard b.frameLength > 0, let samples = b.floatChannelData?[0] else { break }
                for i in 0..<Int(b.frameLength) {
                    let j = min(bins - 1, Int((start + Int64(i)) * Int64(bins) / file.length))
                    peaks[j] = max(peaks[j], abs(samples[i]))
                }
            }
        }
        return peaks
    }
}

struct Waveform: View {
    /// Shared horizontal inset so the waveform playhead and progress scrubber thumb
    /// sit on the exact same vertical line from 0% to 100%.
    static let trackInset: CGFloat = 7

    let meeting: Meeting
    @ObservedObject var player: Playback
    var lang: AppLanguage = L10n.current
    var onScrub: ((Double) -> Void)?
    @State private var values = [Float]()

    var body: some View {
        GeometryReader { geo in
            Canvas { ctx, size in
                let inset = Self.trackInset
                let usable = max(1, size.width - inset * 2)
                let mid = size.height / 2
                let progress = min(1, max(0, player.position / max(0.001, player.duration)))
                let playheadX = inset + progress * usable
                let width = usable / CGFloat(max(1, values.count))
                for (i, value) in values.enumerated() {
                    let h = max(1, mid * CGFloat(sqrt(min(1, value))))
                    let x = inset + CGFloat(i) * width
                    ctx.fill(
                        Path(CGRect(x: x, y: mid - h, width: max(1, width * 0.82), height: h * 2)),
                        with: .color(x <= playheadX ? .jade : .secondary.opacity(0.45)))
                }
                ctx.fill(
                    Path(CGRect(x: playheadX - 1, y: 0, width: 2, height: size.height)),
                    with: .color(.primary))
            }.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onChanged { event in
                    let usable = max(1, geo.size.width - Self.trackInset * 2)
                    let fraction = min(1, max(0, (event.location.x - Self.trackInset) / usable))
                    let target = player.duration * fraction
                    if let onScrub { onScrub(target) } else { player.seek(target) }
                })
        }.frame(height: 48).accessibilityLabel(
            tr(
                "录音波形，点击或拖动定位",
                en: "Audio waveform, click or drag to seek",
                fr: "Forme d'onde audio, cliquer ou glisser pour avancer",
                es: "Forma de onda del audio, haz clic o arrastra para buscar",
                pt: "Forma de onda do áudio. Clique ou arraste para ir a outro ponto",
                in: lang)
        )
        .task(id: meeting.id) {
            values = []
            let urls = meeting.mode.sources.map(meeting.audio)
            let task = Task.detached(priority: .utility) { try Peaks.read(urls) }
            let result = await withTaskCancellationHandler {
                try? await task.value
            } onCancel: {
                task.cancel()
            }
            if !Task.isCancelled { values = result ?? [] }
        }
    }
}

struct AudioScrubBar: View {
    @ObservedObject var player: Playback
    var lang: AppLanguage = L10n.current
    var onScrub: (Double) -> Void
    @State private var hovering = false
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let inset = Waveform.trackInset
            let usable = max(1, geo.size.width - inset * 2)
            let progress = min(1, max(0, player.position / max(0.001, player.duration)))
            let thumbX = inset + progress * usable
            let thumbSize: CGFloat = (dragging || hovering) ? 14 : 12

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.24))
                    .frame(width: usable, height: 4)
                    .offset(x: inset)
                Capsule()
                    .fill(Color.jade)
                    .frame(width: max(0, progress * usable), height: 4)
                    .offset(x: inset)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.jade.opacity(0.85), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .frame(width: thumbSize, height: thumbSize)
                    .position(x: thumbX, y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { event in
                        dragging = true
                        let fraction = min(1, max(0, (event.location.x - inset) / usable))
                        onScrub(player.duration * fraction)
                    }
                    .onEnded { _ in
                        dragging = false
                    }
            )
        }
        .frame(height: 18)
        .accessibilityLabel(
            tr(
                "音频播放进度条",
                en: "Audio playback progress bar",
                fr: "Barre de progression audio",
                es: "Barra de progreso de audio",
                pt: "Barra de progresso da reprodução de áudio",
                in: lang)
        )
    }
}
