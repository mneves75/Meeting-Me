import AVFoundation
import CoreAudio

func check(_ status: OSStatus, _ operation: String) throws {
    if status != noErr {
        throw Failure(tr(
            "\(operation)失败（\(status)），请检查设备和系统隐私权限。",
            en: "\(operation) failed (\(status)). Check your device and macOS privacy permissions.",
            fr: "Échec : \(operation) (\(status)). Vérifie le périphérique et les autorisations macOS.",
            es: "Error en \(operation) (\(status)). Revisa el dispositivo y los permisos de privacidad de macOS.",
            pt: "Falha na operação “\(operation)” (\(status)). Verifique o dispositivo e as permissões de privacidade do macOS."))
    }
}
struct Device: Identifiable {
    let id: String, name: String
    let object: AudioObjectID
    static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    static func string(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) -> String? {
        var a = address(key), size = UInt32(MemoryLayout<CFString?>.size)
        var result: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &result) == noErr else { return nil }
        return result?.takeRetainedValue() as String?
    }
    static func list(_ source: Source) -> [Device] {
        var a = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == 0 else { return [] }
        return ids.compactMap { id in
            var stream = address(
                kAudioDevicePropertyStreams,
                source == .mic ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput)
            var n: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &stream, 0, nil, &n) == 0, n > 0,
                let uid = string(id, kAudioDevicePropertyDeviceUID),
                let name = string(id, kAudioObjectPropertyName),
                !uid.hasPrefix("meetingme.")
            else { return nil }
            return Device(id: uid, name: name, object: id)
        }
    }
}
extension Data {
    static func wavHeader(_ count: Int) -> Data {
        var d = Data()
        func number<T: FixedWidthInteger>(_ n: T) {
            Swift.withUnsafeBytes(of: n.littleEndian) { d.append(contentsOf: $0) }
        }
        d.add("RIFF"); number(UInt32(36 + count)); d.add("WAVEfmt "); number(UInt32(16))
        number(UInt16(1)); number(UInt16(1)); number(UInt32(16000)); number(UInt32(32000))
        number(UInt16(2)); number(UInt16(16)); d.add("data"); number(UInt32(count))
        return d
    }
    var level: Double {
        withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let samples = raw.bindMemory(to: Int16.self)
            let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
            return sqrt(power / Double(Swift.max(1, samples.count))) / 32768
        }
    }
}
/// Each track starts at the meeting origin. Fill gaps when the output device
/// stops producing buffers. Refresh the RIFF length so interrupted files play.
final class Track {
    private let file: FileHandle
    private var count = 0, checkpoint = 0
    init(_ url: URL) throws {
        try Data.wavHeader(0).write(to: url, options: .withoutOverwriting)
        file = try FileHandle(forUpdating: url)
        try file.seekToEnd()
    }
    func write(_ pcm: Data, through time: Double) throws {
        let gap = Int(time * 16000) * 2 - count - pcm.count
        if gap > 3200 || (pcm.isEmpty && gap > 0) {
            var left = gap
            while left > 0 {
                let n = min(left, 32000)
                try file.write(contentsOf: Data(count: n)); count += n; left -= n
            }
        }
        try file.write(contentsOf: pcm)
        count += pcm.count
        if count - checkpoint >= 32000 { try update() }
    }
    private func update() throws {
        guard count <= Int(UInt32.max) - 36 else { throw Failure(tr("单轨录音超过 WAV 容量上限", en: "Track recording exceeded WAV size limit", fr: "La piste dépasse la limite de taille WAV", es: "La pista superó el límite de tamaño WAV", pt: "A gravação da faixa excedeu o limite de tamanho do WAV")) }
        try file.seek(toOffset: 0); try file.write(contentsOf: Data.wavHeader(count)); try file.seekToEnd()
        checkpoint = count
    }
    func close(at time: Double) throws {
        defer { try? file.close() }
        try write(Data(), through: time); try update(); try file.synchronize()
    }
}
let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false)!
extension AVAudioPCMBuffer {
    static func pcm(_ data: Data) throws -> AVAudioPCMBuffer {
        guard data.count > 0, data.count.isMultiple(of: 2), let count = UInt32(exactly: data.count / 2),
            let b = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: count)
        else { throw Failure(tr("语音缓冲区长度无效", en: "Invalid audio buffer length", fr: "Taille de tampon audio invalide", es: "Longitud de búfer de audio no válida", pt: "Tamanho inválido do buffer de áudio")) }
        b.frameLength = b.frameCapacity
        data.copyBytes(to: UnsafeMutableRawBufferPointer(start: b.int16ChannelData![0], count: data.count))
        return b
    }
}
final class Resampler {
    private var converter: AVAudioConverter?
    var inputFormat: AVAudioFormat? { converter?.inputFormat }
    // The sample-rate converter retains a filter tail (240 samples at 48 → 16 kHz).
    // Signal end of stream before replacing it or closing the recording.
    func drain() throws -> [AVAudioPCMBuffer] {
        guard let converter else { return [] }
        self.converter = nil
        var result = [AVAudioPCMBuffer]()
        while true {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: 4096) else {
                throw Failure(tr("无法分配音频收尾缓冲区", en: "Could not allocate audio tail buffer", fr: "Impossible d'allouer le tampon de fin audio", es: "No se pudo asignar el búfer final de audio", pt: "Não foi possível alocar o buffer do trecho final do áudio"))
            }
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error) { _, flag in
                flag.pointee = .endOfStream
                return nil
            }
            if let error { throw error }
            if status == .error { throw Failure(tr("音频收尾转换失败", en: "Audio tail conversion failed", fr: "Échec de conversion de fin audio", es: "Error al convertir el cierre de audio", pt: "Falha ao converter o trecho final do áudio")) }
            if buffer.frameLength > 0 { result.append(buffer) }
            if status == .endOfStream || buffer.frameLength == 0 { return result }
        }
    }
    func convert(_ input: AVAudioPCMBuffer, to format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        if input.format == format { return input }
        if converter?.inputFormat != input.format || converter?.outputFormat != format {
            converter = AVAudioConverter(from: input.format, to: format)
            converter?.downmix = true
        }
        let n = ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate) + 256
        guard let count = UInt32(exactly: n), let converter,
            let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)
        else { throw Failure(tr("无法转换设备采样率", en: "Could not convert device sample rate", fr: "Impossible de convertir la fréquence d'échantillonnage", es: "No se pudo convertir la frecuencia de muestreo", pt: "Não foi possível converter a taxa de amostragem do dispositivo")) }
        var used = false, err: NSError?
        let status = converter.convert(to: out, error: &err) { _, flag in
            if used { flag.pointee = .noDataNow; return nil }
            used = true; flag.pointee = .haveData; return input
        }
        if let err { throw err }
        if status == .error { throw Failure(tr("音频格式转换失败", en: "Audio format conversion failed", fr: "Échec de conversion du format audio", es: "Error al convertir el formato de audio", pt: "Falha ao converter o formato do áudio")) }
        return out
    }
}
// A route interruption can deliver a format-less marker. Construct the
// AV format only after Core Media has supplied a complete PCM description.
// Keep the validated stride by value, including on the HAL callback.
struct CapturePCM: @unchecked Sendable {
    let format: AVAudioFormat
    let stride: UInt32
    init?(_ description: AudioStreamBasicDescription) {
        var d = description
        guard d.mFormatID == kAudioFormatLinearPCM, (1000...768000).contains(d.mSampleRate),
            (1...128).contains(d.mChannelsPerFrame), d.mFramesPerPacket == 1,
            d.mBytesPerPacket == d.mBytesPerFrame
        else { return nil }
        let planar = d.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let float = d.mFormatFlags & kAudioFormatFlagIsFloat != 0
        guard
            float
                ? [32, 64].contains(d.mBitsPerChannel)
                : (d.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0 && [16, 32].contains(d.mBitsPerChannel)),
            d.mBytesPerFrame == d.mBitsPerChannel / 8 * (planar ? 1 : d.mChannelsPerFrame),
            let format = AVAudioFormat(streamDescription: &d), format.commonFormat != .otherFormat
        else { return nil }
        self.format = format
        stride = d.mBytesPerFrame
    }
}

/// Only copy samples on the hardware callback. Conversion, metering and
/// disk writes are serialized away from the real-time and UI threads.
final class AudioPipe: @unchecked Sendable {
    let queue = DispatchQueue(label: "meetingme.pcm", qos: .userInitiated)
    private let converter = Resampler()
    private var pending = Data(), track: Track?, closed = false, failed = false
    private var lastTime = 0.0
    private let origin: Double
    private let transform: ((Data, Double) -> Data)?
    private let flush: ((Double) -> Data)?
    let deliver: (Data, Double) -> Void
    let error: (String) -> Void
    init(
        url: URL?, origin: Double,
        transform: ((Data, Double) -> Data)? = nil,
        flush: ((Double) -> Data)? = nil,
        deliver: @escaping (Data, Double) -> Void,
        error: @escaping (String) -> Void
    )
        throws
    {
        self.origin = origin; self.transform = transform; self.flush = flush
        self.deliver = deliver; self.error = error
        track = try url.map(Track.init)
    }
    func accept(_ sample: CMSampleBuffer) {
        guard sample.isValid, CMSampleBufferDataIsReady(sample), sample.numSamples > 0,
            let description = sample.formatDescription,
            CMFormatDescriptionGetMediaType(description) == kCMMediaType_Audio,
            let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description),
            let pcm = CapturePCM(stream.pointee)
        else { return }
        do {
            try sample.withAudioBufferList { buffers, _ in
                accept(buffers.unsafePointer, pcm, expected: sample.numSamples)
            }
        } catch { self.error(tr("读取音频失败 · ", en: "Failed to read audio · ", fr: "Erreur de lecture audio · ", es: "Error al leer audio · ", pt: "Falha ao ler o áudio · ") + error.localizedDescription) }
    }
    func accept(_ buffers: UnsafePointer<AudioBufferList>, _ pcm: CapturePCM, expected: Int? = nil) {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffers))
        let format = pcm.format, stride = pcm.stride
        guard
            list.count == (format.isInterleaved ? 1 : Int(format.channelCount)),
            stride > 0, let first = list.first, first.mDataByteSize >= stride,
            first.mDataByteSize.isMultiple(of: stride), first.mDataByteSize / stride <= 1_048_576,
            expected == nil || expected == Int(first.mDataByteSize / stride),
            UInt64(first.mDataByteSize) * UInt64(list.count) <= 64 * 1024 * 1024,
            list.allSatisfy({ $0.mData != nil && $0.mDataByteSize == first.mDataByteSize }),
            let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: first.mDataByteSize / stride)
        else { return }
        copy.frameLength = copy.frameCapacity
        let dest = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard dest.count == list.count, copy.frameLength > 0 else { return }
        for i in list.indices {
            guard let src = list[i].mData, let dst = dest[i].mData,
                list[i].mNumberChannels == dest[i].mNumberChannels, list[i].mDataByteSize == dest[i].mDataByteSize
            else { return }
            memcpy(dst, src, Int(dest[i].mDataByteSize))
        }
        let time = ProcessInfo.processInfo.systemUptime - origin
        queue.async {
            guard !self.closed else { return }
            do {
                if let old = self.converter.inputFormat, old != copy.format { try self.finishFormat() }
                self.lastTime = time
                try self.write(self.converter.convert(copy, to: pcmFormat), time)
            } catch {
                if !self.failed { self.failed = true; self.error(tr("音频处理或保存失败  ", en: "Audio processing or save failed: ", fr: "Échec du traitement ou de l'enregistrement audio : ", es: "Error al procesar o guardar audio: ", pt: "Falha ao processar ou salvar o áudio: ") + error.localizedDescription) }
            }
        }
    }
    private func write(_ buffer: AVAudioPCMBuffer, _ time: Double) throws {
        guard buffer.frameLength > 0, let samples = buffer.int16ChannelData?[0] else { return }
        let raw = Data(bytes: samples, count: Int(buffer.frameLength) * 2)
        try emitPCM(transform?(raw, time) ?? raw, time: time)
    }
    private func emitPCM(_ data: Data, time: Double) throws {
        guard !data.isEmpty else { return }
        pending.append(data)
        if pending.count >= 3200 {
            deliver(pending, time); pending.removeAll(keepingCapacity: true)
        }
        try track?.write(data, through: time)
    }
    private func finishFormat() throws {
        for tail in try converter.drain() { try write(tail, lastTime) }
        if let extra = flush?(lastTime), !extra.isEmpty { try emitPCM(extra, time: lastTime) }
        if !pending.isEmpty { deliver(pending, lastTime); pending.removeAll(keepingCapacity: true) }
    }
    func close(_ time: Double) throws {
        try queue.sync {
            if closed { return }
            closed = true
            do { try finishFormat() } catch { self.error(tr("音频收尾失败 · ", en: "Audio finalization failed · ", fr: "Échec de finalisation audio · ", es: "Error al finalizar audio · ", pt: "Falha ao finalizar o áudio · ") + error.localizedDescription) }
            try track?.close(at: time)
        }
    }
}
final class Capture: @unchecked Sendable {
    // Core Audio may block while the Bluetooth route is renegotiated. Keep
    // device creation and teardown serialized and off the main thread.
    private static let micQueue = DispatchQueue(label: "meetingme.hardware.input", qos: .userInitiated)
    private static let outputQueue = DispatchQueue(label: "meetingme.hardware.output", qos: .userInitiated)
    private let hardware: DispatchQueue
    private let stateLock = NSLock()
    private var stopped = false
    init(_ src: Source) { hardware = src == .mic ? Self.micQueue : Self.outputQueue }
    private var shared: SharedMicrophone?
    private var direct: DirectMicrophone?
    func start(_ src: Source, uid: String, direct: Bool, pipe: AudioPipe) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            hardware.async {
                do {
                    guard !self.stateLock.withLock({ self.stopped }) else { throw CancellationError() }
                    if src == .system {
                        try self.system(uid, pipe)
                    } else if direct {
                        let mic = DirectMicrophone(); self.direct = mic; try mic.start(uid: uid, pipe: pipe)
                    } else {
                        let mic = SharedMicrophone(pipe: pipe); self.shared = mic; try mic.start(uid: uid)
                    }
                    continuation.resume()
                } catch { self.teardown(); continuation.resume(throwing: error) }
            }
        }
    }
    @MainActor private var alternate: ScreenAudio?
    @MainActor func screenAudio(_ pipe: AudioPipe, onStop: @escaping @MainActor (String) -> Void) async throws {
        guard !stateLock.withLock({ stopped }) else { throw CancellationError() }
        let source = ScreenAudio(pipe, onStop: onStop); alternate = source
        try await source.start()
        if Task.isCancelled || alternate !== source { source.stop(); throw CancellationError() }
    }
    private var tap: AudioObjectID = 0, aggregate: AudioObjectID = 0
    private var io: AudioDeviceIOProcID?
    func system(_ uid: String, _ pipe: AudioPipe) throws {
        let desc =
            uid.isEmpty
            ? CATapDescription(stereoGlobalTapButExcludeProcesses: [])
            : CATapDescription(excludingProcesses: [], deviceUID: uid, stream: 0)
        desc.name = "Meeting Me"; desc.isPrivate = true; desc.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(desc, &tap), tr("创建系统声音采集", en: "Create system audio tap", fr: "Création de la capture système", es: "Crear captura de audio del sistema", pt: "Criar captura de áudio do sistema"))
        var a = Device.address(kAudioTapPropertyFormat), asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: asbd))
        try check(AudioObjectGetPropertyData(tap, &a, 0, nil, &size, &asbd), tr("读取输出格式", en: "Read output format", fr: "Lecture du format de sortie", es: "Leer formato de salida", pt: "Ler formato de saída"))
        guard let format = CapturePCM(asbd) else {
            throw Failure(tr("输出格式不可用", en: "Output audio format unavailable", fr: "Format de sortie audio indisponible", es: "Formato de salida de audio no disponible", pt: "Formato de saída de áudio indisponível"))
        }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Meeting Me",
            kAudioAggregateDeviceUIDKey: "meetingme." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true] as [String: Any]
            ],
        ]
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate), tr("连接系统声音", en: "Connect system audio", fr: "Connexion audio système", es: "Conectar audio del sistema", pt: "Conectar áudio do sistema"))
        try check(
            AudioDeviceCreateIOProcIDWithBlock(&io, aggregate, nil) { _, input, _, _, _ in
                pipe.accept(input, format)
            }, tr("注册系统音频回调", en: "Register system audio callback", fr: "Enregistrement du rappel audio système", es: "Registrar callback de audio del sistema", pt: "Registrar função de captura de áudio do sistema"))
        try check(AudioDeviceStart(aggregate, io), tr("启动系统声音", en: "Start system audio", fr: "Démarrage de l'audio système", es: "Iniciar audio del sistema", pt: "Iniciar áudio do sistema"))
    }
    @MainActor func stop() {
        stateLock.withLock { stopped = true }
        alternate?.stop(); alternate = nil
        hardware.async { self.teardown() }
    }
    private func teardown() {
        shared?.stop(); shared = nil; direct?.stop(); direct = nil
        if let io { AudioDeviceStop(aggregate, io); AudioDeviceDestroyIOProcID(aggregate, io); self.io = nil }
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
}

extension Device {
    /// Bluetooth headsets can change both the device and its sample rate
    /// when their microphone opens. Observe the effective hardware format.
    static func effective(_ source: Source, uid: String) -> AudioObjectID {
        var id: AudioObjectID = 0
        if uid.isEmpty {
            var a = address(
                source == .mic
                    ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
            var size: UInt32 = 4
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == 0
            else { return 0 }
        } else {
            id = list(source).first(where: { $0.id == uid })?.object ?? 0
        }
        return id
    }
    static func signature(_ source: Source, uid: String) -> String {
        let id = effective(source, uid: uid)
        var rate: Double = 0, n: UInt32 = 8, a = address(kAudioDevicePropertyNominalSampleRate)
        _ = AudioObjectGetPropertyData(id, &a, 0, nil, &n, &rate)
        return "\(id)@\(rate)"
    }
}
