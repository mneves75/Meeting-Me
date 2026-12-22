#if DEBUG
    import AppKit
    import AVFoundation

    /// Explicit developer smoke test. Use the production capture, recognition,
    /// translation and archive lifecycle with isolated storage and no cloud routes.
    enum AudioCheck {
        static var enabled: Bool { CommandLine.arguments.contains("--local-audio-check") }
        static let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MeetingMe-check-" + UUID().uuidString)
        @MainActor static func run(_ session: Session) async {
            guard let i = CommandLine.arguments.firstIndex(of: "--local-audio-check"),
                CommandLine.arguments.indices.contains(i + 1)
            else { return }
            let report = URL(fileURLWithPath: CommandLine.arguments[i + 1])
            defer { try? FileManager.default.removeItem(at: scratch) }
            var log = [String]()
            func record(_ text: String) {
                log.append(text)
                try? log.joined(separator: "\n").write(to: report, atomically: true, encoding: .utf8)
            }
            var s = Settings()
            s.autoSummary = false
            s.speech = CommandLine.arguments.contains("--english") ? "en-US" : "fr-FR"
            s.source = s.speech.baseLanguage
            s.micSpeech = "zh-CN"
            s.useScreenAudio = CommandLine.arguments.contains("--screen-audio")
            if CommandLine.arguments.contains("--mlx") {
                s.asr = .mlx
                s.speech = "en-US"
                s.micSpeech = "auto"
                s.translator = .off
            }
            s.translateMic = true
            s.directMic = CommandLine.arguments.contains("--direct")
            session.settings = s
            record(
                "Starting local check. asr=\(s.asr.rawValue) system=\(s.speech) mic=\(s.micSpeech) alternate=\(s.useScreenAudio)"
            )
            await session.start(test: false)
            guard session.recording else { record("Start failed " + session.notices.joined()); return }
            var peak = [Source: Double](), audible = [Source: Int](), interim = [Source: Int]()
            let duration = CommandLine.arguments.contains("--switch") ? 60 : 30
            var previous = ""
            for i in 1...duration {
                try? await Task.sleep(for: .seconds(1))
                let route = Device.signature(.mic, uid: "") + " / " + Device.signature(.system, uid: "")
                if previous != route { record("t=\(i) input/output \(route)"); previous = route }
                if i == 30 && CommandLine.arguments.contains("--compare-mics") {
                    session.settings.directMic.toggle()
                }
                for src in Source.allCases {
                    let level = session.meters.levels[src] ?? 0
                    peak[src] = max(peak[src] ?? 0, level)
                    if level > 0.03 { audible[src, default: 0] += 1 }
                    if session.pending[src] != nil { interim[src, default: 0] += 1 }
                }
                if i.isMultiple(of: 5) {
                    record(
                        "levels=\(session.meters.levels) notice=\(session.banner) t=\(i) peak=\(peak) audible=\(audible) interim=\(interim) final=\(session.lines.count) captions=\(session.translations.count)"
                    )
                }
            }
            await session.stop()
            guard let m = session.meeting else { record("No archive"); return }
            let saved = Store.rows(Line.self, "transcript", m)
            for src in Source.allCases {
                let lines = saved.filter { $0.speaker == m.mode.speaker(src) }
                let file = try? AVAudioFile(forReading: m.audio(src))
                let seconds = Double(file?.length ?? 0) / 16000
                record(
                    "\(src.rawValue) duration=\(seconds) segments=\(lines.count) chars=\(lines.reduce(0){$0+$1.text.count}) timestamps=\(lines.map{Int($0.time)})"
                )
            }
            record("translations=\(session.translations.count) errors=\(session.notices.joined(separator:" / "))")
            record("Finished")
        }
    }
#endif
