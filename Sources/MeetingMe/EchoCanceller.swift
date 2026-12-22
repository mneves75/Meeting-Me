import Foundation

#if canImport(MeetingMeAEC3)
    import MeetingMeAEC3
#endif

/// In-process WebRTC AEC3 echo canceller + noise suppression operating strictly on
/// Meeting Me's own 16 kHz mono Int16 PCM streams (system audio as far-end render,
/// microphone audio as near-end capture). Touches zero macOS audio routing and never
/// affects other conferencing apps.
final class EchoCanceller: @unchecked Sendable {
    static let sampleRate = 16_000
    static let frameSamples = 160  // 10 ms at 16 kHz

    #if canImport(MeetingMeAEC3)
        static let available = true
    #else
        static let available = false
    #endif

    private let lock = NSLock()
    /// Hold a small 30 ms causal cushion on capture frames so system render callbacks
    /// (including ScreenCaptureKit's slightly buffered delivery) arrive before the
    /// corresponding microphone frame is processed.
    private let causalCushionFrames: Int
    private var renderRemainder = [Int16]()
    private var captureRemainder = [Int16]()
    private var captureQueue = [[Int16]]()
    private var lastRenderEndTime: Double = -Double.infinity
    private let silenceFrame = [Int16](repeating: 0, count: frameSamples)

    #if canImport(MeetingMeAEC3)
        private var handle: OpaquePointer?
    #endif

    init(enableNoiseSuppression: Bool = true, causalCushionFrames: Int = 3) {
        self.causalCushionFrames = max(0, causalCushionFrames)
        #if canImport(MeetingMeAEC3)
            self.handle = mm_aec3_create(Int32(Self.sampleRate), enableNoiseSuppression ? 1 : 0)
        #endif
    }

    deinit {
        #if canImport(MeetingMeAEC3)
            if let handle { mm_aec3_destroy(handle) }
        #endif
    }

    private static func decodeSamples(_ pcm: Data) -> [Int16] {
        let count = pcm.count / MemoryLayout<Int16>.size
        guard count > 0 else { return [] }
        var samples = [Int16](repeating: 0, count: count)
        _ = samples.withUnsafeMutableBytes { dst in
            pcm.copyBytes(to: dst, count: count * MemoryLayout<Int16>.size)
        }
        return samples
    }

    private static func encodeSamples(_ samples: [Int16]) -> Data {
        guard !samples.isEmpty else { return Data() }
        return samples.withUnsafeBytes { Data($0) }
    }

    /// Analyze far-end (system speaker) 16 kHz mono Int16 PCM. Never modifies or delays system audio.
    func feedRender(_ pcm: Data, endTime: Double) {
        #if canImport(MeetingMeAEC3)
            let samples = Self.decodeSamples(pcm)
            guard !samples.isEmpty else { return }
            lock.lock()
            defer { lock.unlock() }
            guard let handle else { return }
            renderRemainder.append(contentsOf: samples)
            var offset = 0
            while renderRemainder.count - offset >= Self.frameSamples {
                renderRemainder.withUnsafeBufferPointer { buf in
                    _ = mm_aec3_analyze_render(handle, buf.baseAddress!.advanced(by: offset), Self.frameSamples)
                }
                offset += Self.frameSamples
            }
            if offset > 0 {
                renderRemainder.removeFirst(offset)
            }
            lastRenderEndTime = endTime
        #endif
    }

    /// Cancel speaker echo from near-end (microphone) 16 kHz mono Int16 PCM.
    func processCapture(_ pcm: Data, endTime: Double) -> Data {
        #if canImport(MeetingMeAEC3)
            let samples = Self.decodeSamples(pcm)
            guard !samples.isEmpty else { return Data() }
            lock.lock()
            defer { lock.unlock() }
            guard let handle else { return pcm }
            captureRemainder.append(contentsOf: samples)
            var offset = 0
            while captureRemainder.count - offset >= Self.frameSamples {
                captureQueue.append(Array(captureRemainder[offset..<(offset + Self.frameSamples)]))
                offset += Self.frameSamples
            }
            if offset > 0 {
                captureRemainder.removeFirst(offset)
            }
            guard captureQueue.count > causalCushionFrames else { return Data() }
            let toProcess = captureQueue.count - causalCushionFrames
            var out = [Int16]()
            out.reserveCapacity(toProcess * Self.frameSamples)
            for _ in 0..<toProcess {
                let frame = captureQueue.removeFirst()
                out.append(contentsOf: runCaptureFrame(handle: handle, frame: frame, captureEndTime: endTime))
            }
            return Self.encodeSamples(out)
        #else
            return pcm
        #endif
    }

    /// Drain any remaining buffered microphone frames when recording stops.
    func flushCapture(endTime: Double) -> Data {
        #if canImport(MeetingMeAEC3)
            lock.lock()
            defer { lock.unlock() }
            guard let handle else { return Data() }
            var out = [Int16]()
            out.reserveCapacity(captureQueue.count * Self.frameSamples + captureRemainder.count)
            while !captureQueue.isEmpty {
                let frame = captureQueue.removeFirst()
                out.append(contentsOf: runCaptureFrame(handle: handle, frame: frame, captureEndTime: endTime))
            }
            if !captureRemainder.isEmpty {
                out.append(contentsOf: captureRemainder)
                captureRemainder.removeAll(keepingCapacity: false)
            }
            renderRemainder.removeAll(keepingCapacity: false)
            return Self.encodeSamples(out)
        #else
            return Data()
        #endif
    }

    #if canImport(MeetingMeAEC3)
        private func runCaptureFrame(handle: OpaquePointer, frame: [Int16], captureEndTime: Double) -> [Int16] {
            // If macOS paused system audio callbacks during idle silence, feed a zero render frame
            // so AEC3 stays clock-synced and transparent mode passes near-end voice cleanly.
            let renderAge = captureEndTime - lastRenderEndTime
            if !renderAge.isFinite || renderAge > 0.08 {
                silenceFrame.withUnsafeBufferPointer { buf in
                    _ = mm_aec3_analyze_render(handle, buf.baseAddress!, Self.frameSamples)
                }
            }
            let delayMs = Int32(causalCushionFrames * 10)
            var processed = [Int16](repeating: 0, count: Self.frameSamples)
            let status = frame.withUnsafeBufferPointer { inBuf in
                processed.withUnsafeMutableBufferPointer { outBuf in
                    mm_aec3_process_capture(
                        handle, inBuf.baseAddress!, outBuf.baseAddress!, Self.frameSamples, delayMs)
                }
            }
            return status == 0 ? processed : frame
        }
    #endif
}
