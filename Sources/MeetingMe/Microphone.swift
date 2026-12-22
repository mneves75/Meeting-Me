import AVFoundation
import CoreAudio

/// AVCapture supplies the format on every sample, including after a Bluetooth
/// profile change. It does not bind the input format to an AVAudioEngine graph.
final class SharedMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "meetingme.microphone.samples")
    private let pipe: AudioPipe
    init(pipe: AudioPipe) { self.pipe = pipe }
    func start(uid: String) throws {
        let inputID =
            uid.isEmpty ? Device.string(Device.effective(.mic, uid: ""), kAudioDevicePropertyDeviceUID) : uid
        let device =
            inputID.flatMap { AVCaptureDevice(uniqueID: $0) }
            ?? (uid.isEmpty ? AVCaptureDevice.default(for: .audio) : nil)
        guard let device, device.isConnected else { throw Failure(tr("选中的麦克风未连接，请重新选择输入设备", en: "Selected microphone is disconnected. Choose another input device.", fr: "Le micro sélectionné est déconnecté. Choisis une autre entrée.", es: "El micrófono seleccionado está desconectado. Elige otra entrada.", pt: "O microfone selecionado está desconectado. Escolha outro dispositivo de entrada.")) }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw Failure(tr("麦克风暂不可用", en: "Microphone temporarily unavailable", fr: "Micro temporairement indisponible", es: "Micrófono temporalmente no disponible", pt: "Microfone temporariamente indisponível")) }
        session.addInput(input)
        guard session.canAddOutput(output) else { throw Failure(tr("无法接收麦克风音频", en: "Could not receive microphone audio", fr: "Impossible de recevoir l'audio du micro", es: "No se pudo recibir audio del micrófono", pt: "Não foi possível receber áudio do microfone")) }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        session.startRunning()
        guard session.isRunning else { throw Failure(tr("系统未能启动麦克风", en: "macOS failed to start the microphone", fr: "macOS n'a pas pu démarrer le micro", es: "macOS no pudo iniciar el micrófono", pt: "O macOS não conseguiu iniciar o microfone")) }
    }
    func stop() { output.setSampleBufferDelegate(nil, queue: nil); session.stopRunning() }
    func captureOutput(
        _ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        pipe.accept(buffer)
    }
}

/// An independent HAL input path for conferencing clients that reconfigure
/// the shared capture session. Never change system defaults or hog the device.
final class DirectMicrophone {
    private var device: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?
    func start(uid: String, pipe: AudioPipe) throws {
        device = Device.effective(.mic, uid: uid)
        guard device != 0 else { throw Failure(tr("没有可用的输入设备", en: "No input device available", fr: "Aucun périphérique d'entrée disponible", es: "No hay dispositivo de entrada disponible", pt: "Nenhum dispositivo de entrada disponível")) }
        var address = Device.address(kAudioDevicePropertyStreamFormat, kAudioObjectPropertyScopeInput)
        var desc = AudioStreamBasicDescription(), size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(AudioObjectGetPropertyData(device, &address, 0, nil, &size, &desc), tr("查询麦克风格式", en: "Query microphone format", fr: "Lecture du format du micro", es: "Consultar formato del micrófono", pt: "Consultar formato do microfone"))
        guard let format = CapturePCM(desc)
        else { throw Failure(tr("麦克风格式不受支持", en: "Unsupported microphone format", fr: "Format de micro non pris en charge", es: "Formato de micrófono no compatible", pt: "Formato do microfone incompatível")) }
        try check(
            AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { _, input, _, _, _ in pipe.accept(input, format)
            }, tr("连接麦克风", en: "Connect microphone", fr: "Connexion du micro", es: "Conectar micrófono", pt: "Conectar microfone"))
        try check(AudioDeviceStart(device, proc), tr("启动共享输入", en: "Start microphone input", fr: "Démarrage de l'entrée micro", es: "Iniciar entrada de micrófono", pt: "Iniciar entrada do microfone"))
    }
    func stop() {
        if let proc { AudioDeviceStop(device, proc); AudioDeviceDestroyIOProcID(device, proc); self.proc = nil }
    }
    deinit { stop() }
}
