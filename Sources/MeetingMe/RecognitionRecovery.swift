import Foundation

/// Only one outstanding read owns the iterator. A disconnected websocket may
/// leave its sender waiting for audio. The next recognizer inherits that read.
private final class FrameReader {
    var iterator: AsyncStream<Frame>.Iterator
    init(_ stream: AsyncStream<Frame>) { iterator = stream.makeAsyncIterator() }
    func read() async -> Frame? { await iterator.next() }
}

@MainActor private final class RecognitionBuffer {
    private let reader: FrameReader
    private var pending: Task<Frame?, Never>?
    private var recent = [Frame]()
    private var replay: ArraySlice<Frame> = []
    private(set) var generation = 0
    private(set) var lastEnd = 0.0
    private(set) var ended = false

    init(_ input: AsyncStream<Frame>) { reader = FrameReader(input) }

    func begin() -> AsyncStream<Frame> {
        generation += 1
        let token = generation
        replay = recent[...]
        return AsyncStream(unfolding: { await self.next(token) })
    }

    private func next(_ token: Int) async -> Frame? {
        guard token == generation, !Task.isCancelled else { return nil }
        if let frame = replay.popFirst() {
            lastEnd = frame.end
            return frame
        }
        guard !ended else { return nil }
        let task = pending ?? Task { [reader] in await reader.read() }
        pending = task
        let value = await task.value
        guard token == generation, !Task.isCancelled else { return nil }
        pending = nil
        guard let frame = value else { ended = true; return nil }
        lastEnd = frame.end
        recent.append(frame)
        // Bound memory even when a provider accepts audio indefinitely without
        // emitting text. Only an explicit failure can initiate replay.
        recent.removeAll { $0.end < frame.end - 60 }
        return frame
    }

    func commit(through end: Double) {
        recent.removeAll { $0.end <= end + 0.00001 }
    }

    func invalidate() { generation += 1 }
    func finish() { invalidate(); pending?.cancel(); pending = nil }
}

extension Recognition {
    typealias Attempt = (
        AsyncStream<Frame>, Settings, Source, @escaping Emit, @escaping @MainActor (Double) -> Void
    ) async throws -> Void

    @MainActor static func run(
        _ frames: AsyncStream<Frame>, _ settings: Settings, _ src: Source, _ emit: @escaping Emit,
        _ warn: @escaping Notice, selected: @escaping @MainActor (ASR) -> Void = { _ in },
        attempt: Attempt = recognizeOnce
    ) async throws {
        let buffer = RecognitionBuffer(frames)
        defer { buffer.finish() }
        let order = settings.recognitionOrder
        for (index, backend) in order.enumerated() {
            try Task.checkCancellation()
            var options = settings
            options.asr = backend
            if backend == .apple && index > 0 {
                let choice = settings.appleBackupLanguage
                let original = settings.language(src)
                let code = choice.isEmpty ? (original == "auto" ? "en-US" : original) : choice
                options.speech = code
                options.micSpeech = code
            }
            selected(backend)
            let input = buffer.begin()
            let token = buffer.generation
            do {
                try await attempt(
                    input, options, src,
                    { text, time, final in
                        guard buffer.generation == token else { return }
                        if final && backend != .soniox && backend != .deepgram { buffer.commit(through: buffer.lastEnd) }
                        emit(text, time, final)
                    },
                    { end in
                        if buffer.generation == token { buffer.commit(through: end) }
                    })
                if (backend == .soniox || backend == .deepgram) && !buffer.ended {
                    let name = backend.title(in: settings.resolvedLanguage)
                    throw Failure(tr("\(name) 提前结束了连接", en: "\(name) closed the connection early", fr: "\(name) a fermé la connexion trop tôt", es: "\(name) cerró la conexión antes de tiempo", pt: "\(name) encerrou a conexão antes do previsto", in: settings.resolvedLanguage))
                }
                return
            } catch {
                buffer.invalidate()
                try Task.checkCancellation()
                let l = settings.resolvedLanguage
                let reason =
                    backend == .whisper
                    ? whisperFailure(settings, error) : backend.title(in: l) + " · " + error.localizedDescription
                guard order.indices.contains(index + 1) else { throw Failure(reason) }
                warn(
                    tr("转录切换至 ", en: "Transcription switched to ", fr: "Transcription basculée vers ", es: "Transcripción cambiada a ", pt: "A transcrição mudou para ", in: l)
                        + order[index + 1].title(in: l) + " · " + reason)
            }
        }
    }
}
