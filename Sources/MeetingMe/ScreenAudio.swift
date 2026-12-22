import AVFoundation
import ScreenCaptureKit

/// Alternate system mix for devices whose Core Audio process tap goes silent.
/// Register only an audio output. No video frames are consumed or saved.
final class ScreenAudio: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private let pipe: AudioPipe
    private let queue = DispatchQueue(label: "meetingme.screen-audio")
    private let onStop: @MainActor (String) -> Void
    init(_ pipe: AudioPipe, onStop: @escaping @MainActor (String) -> Void) {
        self.pipe = pipe; self.onStop = onStop
    }
    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw Failure(tr("没有可用显示器", en: "No display available", fr: "Aucun écran disponible", es: "No hay pantallas disponibles", pt: "Nenhuma tela disponível")) }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = 2; config.height = 2; config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        config.capturesAudio = true; config.excludesCurrentProcessAudio = true; config.sampleRate = 48000;
        config.channelCount = 2
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
    }
    func stop() { stream?.stopCapture(completionHandler: nil); stream = nil }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            self.onStop(
                tr("备用系统采集中断，尝试 Core Audio · ", en: "Alternate system capture stopped, trying Core Audio · ", fr: "Capture système alternative interrompue, passage à Core Audio · ", es: "Captura alternativa detenida, probando Core Audio · ", pt: "A captura alternativa do sistema parou. Tentando usar o Core Audio · ") + error.localizedDescription)
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType)
    {
        if type == .audio { pipe.accept(sampleBuffer) }
    }
}
