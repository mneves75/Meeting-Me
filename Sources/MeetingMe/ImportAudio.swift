import AVFoundation
import AppKit
import UniformTypeIdentifiers

enum TranscriptExport {
    static func text(_ lines: [Line]) -> String {
        ordered(lines).map { line in
            "[\(clockText(line.time)).\(String(format:"%03d",Int(line.time*1000)%1000))] \(SpeakerLabel.display(line.speaker))  \(line.text)"
        }.joined(separator: "\n")
    }
}

/// Decode into the same mono recording format used by live meetings.
/// A pull-based stream lets slow local models and cloud APIs apply backpressure.
private actor FileFrames {
    let file: FileHandle
    let length: Int
    let progress: @MainActor (Double) -> Void
    var offset = 0
    var error: Error?
    init(url: URL, progress: @escaping @MainActor (Double) -> Void) throws {
        let f = try FileHandle(forReadingFrom: url)
        length = Int(try f.seekToEnd()) - 44
        try f.seek(toOffset: 44)
        file = f; self.progress = progress
    }
    func next() async -> Frame? {
        guard !Task.isCancelled else { return nil }
        do {
            guard let data = try file.read(upToCount: 16000), !data.isEmpty else { return nil }
            offset += data.count
            await progress(Double(offset) / Double(max(1, length)))
            return Frame(data: data, end: Double(offset) / 32000)
        } catch { self.error = error; return nil }
    }
}
enum AudioImport {
    static func normalize(_ source: URL, to url: URL, progress: @escaping @MainActor (Double) -> Void) async throws
        -> Double
    {
        let input = try AVAudioFile(forReading: source)
        guard input.length > 0, input.processingFormat.sampleRate > 0,
            let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 32768)
        else { throw Failure(tr("文件没有可解码的音频", en: "File contains no decodable audio", fr: "Le fichier ne contient aucun audio décodable", es: "El archivo no contiene audio decodificable", pt: "O arquivo não contém áudio que possa ser decodificado")) }
        let output = try Track(url), converter = Resampler()
        var seconds = 0.0, last = -1
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer, frameCount: buffer.frameCapacity)
            if buffer.frameLength == 0 { break }
            let b = try converter.convert(buffer, to: pcmFormat)
            let data = Data(bytes: b.int16ChannelData![0], count: Int(b.frameLength) * 2)
            seconds += Double(b.frameLength) / 16000
            try output.write(data, through: seconds)
            let percent = Int(Double(input.framePosition) / Double(input.length) * 100)
            if percent != last { last = percent; await progress(Double(percent) / 100) }
        }
        for tail in try converter.drain() {
            guard let samples = tail.int16ChannelData?[0] else { throw Failure(tr("音频收尾格式不可用", en: "Audio tail format unavailable", fr: "Format de fin audio indisponible", es: "Formato de cierre de audio no disponible", pt: "Formato do trecho final do áudio indisponível")) }
            seconds += Double(tail.frameLength) / 16000
            try output.write(Data(bytes: samples, count: Int(tail.frameLength) * 2), through: seconds)
        }
        try output.close(at: seconds)
        guard seconds > 0 else { throw Failure(tr("音频为空", en: "Audio file is empty", fr: "Le fichier audio est vide", es: "El archivo de audio está vacío", pt: "O arquivo de áudio está vazio")) }
        return seconds
    }
    static func transcribe(
        _ url: URL, settings: Settings, progress: @escaping @MainActor (Double) -> Void, emit: @escaping Emit,
        warn: @escaping Notice
    ) async throws {
        let reader = try FileFrames(url: url, progress: progress)
        if settings.asr == .apple {
            // SpeechAnalyzer accepts input faster than it decodes. Bound its
            // backlog for hour-long files and keep the original file clock.
            var batch = [Frame]()
            func submit() async throws {
                guard let first = batch.first else { return }
                let offset = first.start
                let (frames, feed) = AsyncStream<Frame>.makeStream()
                for item in batch { feed.yield(Frame(data: item.data, end: item.end - offset)) }
                feed.finish(); batch.removeAll(keepingCapacity: true)
                try await Recognition.run(
                    frames, settings, .system, { text, time, final in emit(text, offset + time, final) }, warn)
            }
            while let frame = await reader.next() {
                batch.append(frame)
                if batch.count >= 120 || (batch.count >= 60 && frame.data.level < 0.001) { try await submit() }
            }
            try await submit()
        } else {
            let frames = AsyncStream<Frame>(unfolding: { await reader.next() })
            try await Recognition.run(frames, settings, .system, emit, warn)
        }
        if let error = await reader.error { throw error }
        try Task.checkCancellation()
    }
}
@MainActor extension Session {
    func chooseImport() {
        let l = lang
        guard !managingAnyModel else {
            warn(tr("请等待模型操作完成", en: "Please wait for the model operation to finish", fr: "Attends la fin de l'opération sur le modèle", es: "Espera a que termine la operación del modelo", pt: "Aguarde a conclusão da operação do modelo", in: l))
            return
        }
        guard !active, !changing, !importing else { return }
        let panel = NSOpenPanel()
        if settings.stealth { panel.sharingType = .none }
        panel.allowedContentTypes = [.audio, .mpeg4Movie, .quickTimeMovie]
        panel.message = tr(
            "使用当前转录设置处理文件并保存为会议。选择云端转录时，音频会发送至该服务。",
            en: "Transcribe the file with current settings and save it as a meeting. Cloud engines will receive the audio.",
            fr: "Transcrit le fichier avec les réglages actuels et l'enregistre en réunion. Les services cloud recevront l'audio.",
            es: "Transcribe el archivo con los ajustes actuales y lo guarda como reunión. Los servicios en la nube recibirán el audio.",
            pt: "Transcreva o arquivo com os ajustes atuais e salve como reunião. Os serviços de transcrição em nuvem receberão o áudio.",
            in: l)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let options = settings
        importing = true; importProgress = 0
        importJob = Task {
            defer { importing = false; importJob = nil; refresh() }
            var m = Meeting(title: url.deletingPathExtension().lastPathComponent, mode: .listen)
            m.imported = true
            var created = false, ready = false, partial: Line?, saved = 0, failed = false
            do {
                try Store.create(&m); created = true
                let duration = try await AudioImport.normalize(url, to: m.audio(.system)) {
                    self.importProgress = $0 * 0.25
                }
                ready = true; m.end = m.start.addingTimeInterval(duration); try Store.save(m)
                @MainActor func append(_ line: Line) {
                    do { try Store.append(line, "transcript", m); saved += 1 } catch {
                        failed = true; self.warn(error.localizedDescription)
                    }
                }
                let importedSpeaker = tr("导入音频", en: "Imported Audio", fr: "Audio importé", es: "Audio importado", pt: "Áudio importado", in: l)
                try await AudioImport.transcribe(
                    m.audio(.system), settings: options, progress: { self.importProgress = 0.25 + 0.75 * $0 },
                    emit: { text, time, final in
                        let line = Line(time: time, speaker: importedSpeaker, text: text.clean, partial: !final)
                        partial = final ? nil : line
                        if final && !line.text.isEmpty { append(line) }
                    },
                    warn: {
                        self.warn($0)
                    })
                if let partial, !partial.text.isEmpty { append(partial) }
                if saved == 0 {
                    warn(tr("已保存音频，未识别到文字。请检查转录语言和服务配置。", en: "Audio saved, but no speech was transcribed. Check language and ASR settings.", fr: "Audio enregistré, mais aucun texte reconnu. Vérifie la langue et le moteur.", es: "Audio guardado, pero no se reconoció texto. Revisa el idioma y el motor.", pt: "O áudio foi salvo, mas nenhuma fala foi transcrita. Verifique o idioma e os ajustes de reconhecimento de fala.", in: l))
                }
                let text = TranscriptExport.text(Store.transcript(m))
                try text.write(
                    to: m.folder.appendingPathComponent("transcript.txt"), atomically: true, encoding: .utf8)
                importing = false; refresh(); open(m)
                if options.autoSummary && saved > 0 && !failed && !options.enabledRoutes.isEmpty { ask(.summary) }
            } catch {
                if created && !ready { try? FileManager.default.removeItem(at: m.folder) }
                warn(
                    (ready
                        ? tr("已保留音频和收到的转录。", en: "Audio and received transcript were kept. ", fr: "L'audio et la transcription reçue ont été conservés. ", es: "Se conservaron el audio y la transcripción recibida. ", pt: "O áudio e a transcrição recebida foram mantidos. ", in: l)
                        : tr("导入未完成。", en: "Import did not finish. ", fr: "Importation incomplète. ", es: "La importación no se completó. ", pt: "A importação não foi concluída. ", in: l))
                        + error.localizedDescription)
            }
        }
    }
    func exportTranscript(copy: Bool) {
        let l = lang
        let text = TranscriptExport.text(lines)
        if copy {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            flash(tr("已复制带时间和说话人的转录", en: "Copied transcript with timestamps and speakers", fr: "Transcription copiée avec horodatages et locuteurs", es: "Transcripción copiada con marcas de tiempo y hablantes", pt: "Transcrição copiada com horários e identificação de quem falou", in: l))
        } else {
            let panel = NSSavePanel(); panel.allowedContentTypes = [.plainText]
            if settings.stealth { panel.sharingType = .none }
            panel.nameFieldStringValue = tr("会议转录 ", en: "Transcript ", fr: "Transcription ", es: "Transcripción ", pt: "Transcrição ", in: l) + Meeting.folderName(meeting?.start ?? Date()) + ".txt"
            if panel.runModal() == .OK, let url = panel.url {
                persist { try text.write(to: url, atomically: true, encoding: .utf8) }
            }
        }
    }
}
