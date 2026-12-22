import AVFoundation
import Carbon.HIToolbox
import MeetingMeRAG
import XCTest

@testable import MeetingMe

final class CoreTests: XCTestCase {
    func testCustomShortcutsPreserveLegacyAndDetectDuplicates() throws {
        var s = Settings()
        s.hotkeys[Action.question.rawValue] = 9
        s.shortcutStyle = 2
        XCTAssertEqual(Shortcut.label(.question, s), "⌃⌘0")
        XCTAssertEqual(Shortcut.binding(5, s).label, "⇧Esc")
        let grave = KeyBinding(key: kVK_ANSI_Grave, modifiers: shiftKey, name: "`")
        s.bindings["5"] = grave
        XCTAssertEqual(Shortcut.duplicate(.init(key: grave.key, modifiers: shiftKey, name: "~"), for: 10, in: s), 5)
        XCTAssertNil(Shortcut.duplicate(grave, for: 5, in: s))
        s.bindings["10"] = .disabled
        let saved = try Settings.decode(JSONEncoder().encode(s))
        XCTAssertEqual(Shortcut.binding(5, saved), grave)
        XCTAssertFalse(Shortcut.binding(10, saved).enabled)
        XCTAssertEqual(Shortcut.label(.answer, saved), "⌃⌘2")
    }
    func testSpeechPacksOnlyShowCommonAndSelectedLanguages() {
        var s = Settings()
        s.speech = "auto"; s.micSpeech = ""; s.appleBackupLanguage = "en-GB"
        XCTAssertEqual(s.speechPacks, ["fr-FR", "en-US", "en-GB", "zh-CN"])
        s.micSpeech = "de-DE"; s.appleBackupLanguage = "de-DE"
        XCTAssertEqual(s.speechPacks, SpeechLanguages.common + ["de-DE"])
        s.appleBackupLanguage = "es-ES"
        XCTAssertEqual(s.speechPacks, SpeechLanguages.common + ["de-DE", "es-ES"])
        s.micSpeech = ""
        XCTAssertEqual(s.speechPacks, SpeechLanguages.common + ["es-ES"])
    }
    func testCompleteChronologyAndContext() throws {
        var s = Settings()
        s.uiLanguage = .zh
        s.prompts[Action.recap.rawValue] = "解释指代"
        let m = Meeting(context: "背景资料", files: [Attachment(name: "agenda.txt", text: "预算上限")])
        let lines = [
            Line(time: 1807.312, speaker: "我", text: "追问", partial: true),
            Line(time: 0, speaker: "对方", text: "最早的问题"),
        ]
        let prompt = try Prompt(.recap, settings: s, meeting: m, lines: lines, history: [], question: "")
        let data = try object(Data(prompt.user.utf8))
        let transcript = try XCTUnwrap(data["完整转录"] as? [String])
        XCTAssertEqual(transcript.count, 2)
        XCTAssertTrue(transcript[0].contains("对方  最早的问题"))
        XCTAssertTrue(transcript[1].contains("00:30:07.312] 我（转录中）"))
        XCTAssertTrue(prompt.user.contains("预算上限") && prompt.user.contains("背景资料"))
        XCTAssertTrue(prompt.user.contains("解释指代") && prompt.system.contains("简体中文"))
        let bilingual = try Prompt(.bilingual, settings: s, meeting: m, lines: [], history: [], question: "")
        XCTAssertTrue(bilingual.user.contains("英文版") && bilingual.system.contains("双语"))
    }
    func testMultilingualPromptsAndDefaults() throws {
        let m = Meeting(context: "Context note")
        let lines = [Line(time: 12, speaker: "Other · System", text: "What is the timeline?", partial: true)]
        let expectations: [(AppLanguage, String, String, String, String)] = [
            (.zh, "简体中文", "完整转录", "## 会议总结", "将输入忠实翻译成"),
            (.en, "answer and explain in english", "full_transcript", "## Meeting Summary", "Translate the input faithfully"),
            (.fr, "en français", "transcription_complete", "## Compte rendu", "Traduis fidèlement"),
            (.es, "en español", "transcripcion_completa", "## Resumen detallado", "Traduce fielmente"),
        ]
        for (lang, policyToken, transcriptKey, summaryHeading, translatePrefix) in expectations {
            var s = Settings()
            s.uiLanguage = lang
            let prompt = try Prompt(.answer, settings: s, meeting: m, lines: lines, history: [], question: "")
            XCTAssertTrue(prompt.system.lowercased().contains(policyToken), lang.rawValue)
            XCTAssertTrue(prompt.user.lowercased().contains(lang.nativeName.lowercased()), lang.rawValue)
            XCTAssertFalse(prompt.user.contains(ReplyLanguages.token), lang.rawValue)
            let data = try object(Data(prompt.user.utf8))
            XCTAssertNotNil(data[transcriptKey] as? [String], lang.rawValue)
            let summary = try Prompt(.summary, settings: s, meeting: m, lines: lines, history: [], question: "")
            XCTAssertTrue(summary.system.contains(summaryHeading), lang.rawValue)
            XCTAssertTrue(summary.system.contains(lang.nativeName), lang.rawValue)
            XCTAssertTrue(s.effectiveTranslationPrompt.contains(translatePrefix), lang.rawValue)
            for action in Action.allCases {
                XCTAssertFalse(action.title(in: lang).isEmpty)
                XCTAssertFalse(action.instruction(in: lang).isEmpty)
            }
            // Custom prompt WITH {targetlanguage} expands the variable dynamically;
            // custom prompt WITHOUT {targetlanguage} overrides the language freely without forced prefix injection.
            s.prompts[Action.chat.rawValue] = "List key risks in {targetlanguage}."
            s.prompts[Action.summary.rawValue] = "Summarize briefly in Japanese."
            let customChat = try Prompt(.chat, settings: s, meeting: m, lines: lines, history: [], question: "Risks?")
            let customSummary = try Prompt(.summary, settings: s, meeting: m, lines: lines, history: [], question: "")
            XCTAssertTrue(customChat.user.contains("List key risks in \(lang.nativeName)."), lang.rawValue)
            XCTAssertTrue(customSummary.system.contains("Summarize briefly in Japanese."), lang.rawValue)
            XCTAssertFalse(customSummary.system.contains(summaryHeading), lang.rawValue)
        }
        // Decoupled replyLanguage overrides UI language via {targetlanguage}, including custom text.
        var decoupled = Settings()
        decoupled.uiLanguage = .zh
        decoupled.replyLanguage = "English"
        XCTAssertEqual(decoupled.effectiveReplyLanguage, "English")
        let decoupledPrompt = try Prompt(.answer, settings: decoupled, meeting: m, lines: lines, history: [], question: "")
        XCTAssertTrue(decoupledPrompt.system.contains("默认使用 English 回答"))
        XCTAssertTrue(decoupledPrompt.user.contains("请使用 English 回答"))
        decoupled.replyLanguage = "中英双语（保留专业术语）"
        decoupled.prompts[Action.custom.rawValue] = "请用 {targetLanguage} 列出3个要点。"
        XCTAssertEqual(decoupled.prompt(.custom), "请用 中英双语（保留专业术语） 列出3个要点。")

        // Manual prompt without {targetlanguage} overrides default language without injecting forced prefix.
        decoupled.prompts[Action.custom.rawValue] = "Reply strictly in French."
        let overridePrompt = try Prompt(.custom, settings: decoupled, meeting: m, lines: lines, history: [], question: "")
        let overrideBody = try object(Data(overridePrompt.user.utf8))
        XCTAssertEqual(overrideBody["任务"] as? String, "Reply strictly in French.")

        // Stored built-in default from another language or blank draft does not block switching UI language.
        var switched = Settings()
        switched.uiLanguage = .en
        switched.prompts[Action.answer.rawValue] = Action.answer.instruction(in: .zh)
        XCTAssertEqual(switched.prompt(.answer), switched.renderTargetLanguage(Action.answer.instruction(in: .en)))
        switched.prompts[Action.custom.rawValue] = "   "
        XCTAssertEqual(switched.prompt(.custom), switched.renderTargetLanguage(Action.custom.instruction(in: .en)))
        var custom = Settings()
        custom.uiLanguage = .fr
        custom.translationPrompt = "Custom prompt {target}"
        XCTAssertEqual(custom.effectiveTranslationPrompt, "Custom prompt {target}")
        XCTAssertTrue(L10n.isSwitchMessage("Switched to Apple offline translation"))
        XCTAssertTrue(L10n.isSwitchMessage("Basculé vers la traduction hors ligne Apple"))
        XCTAssertTrue(L10n.isSwitchMessage("Cambiado a traducción sin conexión de Apple"))
        XCTAssertTrue(L10n.isSwitchMessage("已切换至 Apple 离线翻译"))
    }
    func testCodeIsCopyable() {
        let blocks = Block.parse("解释\n```python\n    return x\n```\n英文版\n```text\nBuild it.")
        XCTAssertEqual(blocks.count, 4); XCTAssertEqual(blocks[1].text, "    return x")
        XCTAssertEqual(blocks[1].language, "python"); XCTAssertEqual(blocks[3].text, "Build it.")
    }
    func testWavGapAndTail() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try Track(url)
        try writer.write(Data(repeating: 48, count: 3200), through: 1.1)
        try writer.close(at: 2)
        let audio = try AVAudioFile(forReading: url)
        XCTAssertEqual(audio.length, 32000)
        let file = try Data(contentsOf: url)
        XCTAssertEqual(file.count, 64044); XCTAssertEqual(file[44], 0); XCTAssertEqual(file[32044], 48)
    }
    func testStereoInputAndMeter() throws {
        let fmt = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let b = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4800))
        b.frameLength = 4800
        for i in 0..<4800 { b.floatChannelData![0][i] = 0.25; b.floatChannelData![1][i] = 0.25 }
        let mono = try Resampler().convert(b, to: pcmFormat)
        let data = Data(bytes: mono.int16ChannelData![0], count: Int(mono.frameLength) * 2)
        XCTAssertGreaterThan(data.level, 0.2); XCTAssertLessThan(data.level, 0.3)
        XCTAssertEqual(Data(count: 3200).level, 0)
    }
    func testBatchKeepsShortLastUtterance() {
        var u = Utterance()
        XCTAssertNil(u.push(Frame(data: Data(count: 3200), end: 0.1)))
        XCTAssertNil(u.flush())
        _ = u.push(Frame(data: Data(repeating: 25, count: 3200), end: 2))
        XCTAssertEqual(u.flush()?.data.count, 3200)
    }
    func testSonioxRevisions() {
        var parser = SonioxText()
        let first: [JSON] = [
            ["text": "hello ", "is_final": true, "start_ms": 1200], ["text": "there", "is_final": false],
        ]
        XCTAssertEqual(parser.receive(first, finished: false).first?.0, "hello there")
        let end = parser.receive([["text": "world", "is_final": true], ["text": "<end>"]], finished: false)
        XCTAssertEqual(end.first?.0, "hello world"); XCTAssertEqual(end.first?.1, 1.2);
        XCTAssertEqual(end.first?.2, true)
    }
    @MainActor func testTranslationFallbackReplaysAndStaysOffline() async {
        var s = Settings(); s.translator = .deepl
        var output = [String](), calls = 0, alerts = [String]()
        let captions = Captions(
            s, output: { text, _, _ in output.append(text) }, notice: { alerts.append($0) },
            local: { text, _ in "离线" + text },
            remote: { _, _ in
                calls += 1; throw Failure("断线")
            })
        for i in 1...3 { captions.accept(Line(time: Double(i), speaker: "系统", text: String(i))) }
        await captions.finish()
        XCTAssertEqual(calls, 1); XCTAssertEqual(output, ["离线1", "离线2", "离线3"]); XCTAssertEqual(alerts.count, 1)
    }
    @MainActor func testHiddenTranslationCancelsWithoutStartingFallback() async {
        var settings = Settings(); settings.translator = .deepl
        var requests = 0
        let started = expectation(description: "已开始翻译")
        let captions = Captions(
            settings, output: { _, _, _ in XCTFail("关闭后不应输出译文") },
            notice: { XCTFail($0) },
            local: { _, _ in
                XCTFail("取消不应触发离线请求"); return ""
            },
            remote: { _, _ in
                requests += 1; started.fulfill()
                try await Task.sleep(for: .seconds(2))
                return "迟到的译文"
            })
        captions.accept(Line(time: 0, speaker: "系统", text: "one"))
        captions.accept(Line(time: 1, speaker: "系统", text: "two"))
        await fulfillment(of: [started], timeout: 1)
        captions.cancel()
        await captions.finish()
        XCTAssertEqual(requests, 1)
    }
    func testModelFallbackPreservesImageAndEvidence() async throws {
        var s = Settings()
        s.routes = [
            .init(provider: .groq, model: "skip"), .init(provider: .gemini, model: "first", enabled: true),
            .init(provider: .custom, model: "second", enabled: true),
        ]
        let p = try Prompt(.solve, settings: s, meeting: Meeting(), lines: [], history: [], question: "")
        var tried = [String]()
        let result = try await Models.answer(
            s, p, Data([42]),
            call: { r, _, prompt, image in
                tried.append(r.model); XCTAssertEqual(prompt.user, p.user); XCTAssertEqual(image, Data([42]))
                if r.model == "first" { throw Failure("503") }
                return "成功"
            }, progress: { _ in })
        XCTAssertEqual(tried, ["first", "second"]); XCTAssertEqual(result.0, "成功")
    }
    func testLocalSpeechIntegration() async throws {
        guard let path = ProcessInfo.processInfo.environment["MEETING_TEST_PCM"] else {
            throw XCTSkip("需要本机语音包和测试 PCM")
        }
        var s = Settings()
        if ProcessInfo.processInfo.environment["MEETING_TEST_NEMO"] == "1" {
            s.asr = .nemo
            try await Nemo.install()
        }
        let pcm = try Data(contentsOf: URL(fileURLWithPath: path)) + Data(count: 40000)
        let (stream, feed) = AsyncStream<Frame>.makeStream()
        for i in stride(from: 0, to: pcm.count, by: 3200) {
            let stop = min(i + 3200, pcm.count)
            feed.yield(Frame(data: pcm.subdata(in: i..<stop), end: Double(stop) / 32000))
        }
        feed.finish()
        var final = ""
        try await Recognition.run(stream, s, .system, { text, _, done in if done { final += text } }, { _ in })
        print("Recognized", final)
        XCTAssertTrue(final.lowercased().contains("project"))
    }
    func testOfflineTranslationIntegration() async throws {
        guard ProcessInfo.processInfo.environment["MEETING_TEST_PCM"] != nil else { throw XCTSkip("需要英中离线包") }
        let result = try await Offline.shared.translate("Good morning. What is the next step?", Settings())
        print("Translated", result)
        XCTAssertTrue(result.unicodeScalars.contains { (0x4e00...0x9fff).contains($0.value) })
    }
}

final class RevisionTests: XCTestCase {
    func testDeltaCarriesStableHistoryAndCorrectedInterim() throws {
        var s = Settings()
        s.uiLanguage = .zh
        let m = Meeting(context: "PRIVATE_CONTEXT")
        let old = Line(time: 1, speaker: "我", text: "OLD")
        var interim = Line(time: 2, speaker: "对方", text: "DRAFT", partial: true)
        let first = try Prompt(
            .question, settings: s, meeting: m, lines: [old, interim], history: [], question: "")
        let reply = Reply(question: "问题", answer: "回答", model: "mock", turn: first.turn)
        interim.partial = false; interim.text = "CORRECTION"
        let late = Line(time: 0.5, speaker: "我", text: "LATE")
        let second = try Prompt(
            .answer, settings: s, meeting: m, lines: [old, interim, late], history: [reply], question: "")
        XCTAssertEqual(first.system, second.system)
        XCTAssertEqual(second.prior.first?.text, first.user)
        XCTAssertFalse(second.user.contains("PRIVATE_CONTEXT")); XCTAssertFalse(second.user.contains("OLD"))
        XCTAssertTrue(second.user.contains("CORRECTION")); XCTAssertTrue(second.user.contains("LATE"))
        XCTAssertTrue(second.user.contains("当前时间"))
        XCTAssertEqual(
            second.openAI(nil).compactMap { $0["role"] as? String }, ["system", "user", "assistant", "user"])
        XCTAssertEqual(second.gemini(nil).compactMap { $0["role"] as? String }, ["user", "model", "user"])
    }
    func testSummaryIsTranscriptOnlyAndExtractsTitle() throws {
        var m = Meeting(context: "PRIVATE_CONTEXT", files: [Attachment(name: "secret", text: "PRIVATE_FILE")])
        let reply = Reply(
            question: "PRIVATE_QUESTION", answer: "PRIVATE_ANSWER", model: "mock", image: "missing.jpg")
        let p = try Prompt(
            .summary, settings: Settings(), meeting: m, lines: [Line(time: 3, speaker: "我", text: "事实")],
            history: [reply], question: "PRIVATE_QUESTION")
        XCTAssertFalse(p.user.contains("PRIVATE")); XCTAssertTrue(p.user.contains("事实"))
        XCTAssertEqual(p.openAI(nil).count, 2)
        m.applySummary("# 项目计划\n\n## 摘要\n讨论里程碑")
        XCTAssertEqual(m.generatedTitle, "项目计划"); XCTAssertTrue(m.displayTitle.hasPrefix("项目计划"))
        XCTAssertEqual(Meeting.folderName(m.start).count, 23)
    }
    func testImageHistoryPreservesPrefix() throws {
        var m = Meeting()
        m.directory = "test-" + UUID().uuidString
        try Store.prepare(m.folder)
        defer { try? FileManager.default.removeItem(at: m.folder) }
        let first = try Prompt(.image, settings: Settings(), meeting: m, lines: [], history: [], question: "")
        let data = Data([0, 1, 2])
        try data.write(to: m.folder.appendingPathComponent("image.jpg"))
        let reply = Reply(question: "图", answer: "答", model: "mock", turn: first.turn, image: "image.jpg")
        let next = try Prompt(.chat, settings: Settings(), meeting: m, lines: [], history: [reply], question: "继续")
        XCTAssertEqual(
            try JSONSerialization.data(withJSONObject: first.openAI(data), options: .sortedKeys),
            try JSONSerialization.data(withJSONObject: Array(next.openAI(nil).prefix(2)), options: .sortedKeys))
        XCTAssertEqual(next.prior.first?.image, data)
    }
    func testGoogleLanguageConfig() {
        let config = Recognition.googleConfig("auto")
        XCTAssertEqual(config["alternativeLanguageCodes"] as? [String], ["fr-FR", "cmn-Hans-CN"])
        XCTAssertEqual(Recognition.googleConfig("zh-CN")["languageCode"] as? String, "cmn-Hans-CN")
        XCTAssertEqual(GoogleAuth.order(1), [1, 0])
    }
    func testCropRetinaAndEdges() {
        XCTAssertEqual(
            ScreenShot.crop(
                CGRect(x: 10, y: 20, width: 100, height: 80), screen: CGSize(width: 1000, height: 800),
                pixels: CGSize(width: 2000, height: 1600)), CGRect(x: 20, y: 1400, width: 200, height: 160))
    }
    @MainActor func testDrainDeadlineIsBounded() async {
        let task = Task {
            try? await Task.sleep(for: .seconds(5)); return ()
        }
        let complete = await waitForDrain(task, seconds: 0.03)
        XCTAssertFalse(complete); task.cancel()
    }
    func testDualAppleStreamsWithFormatChanges() async throws {
        guard let path = ProcessInfo.processInfo.environment["MEETING_TEST_PCM"] else { throw XCTSkip("需要测试 PCM") }
        let input = try Data(contentsOf: URL(fileURLWithPath: path))
        @Sendable func feed(_ src: Source) async throws -> String {
            let (stream, pipe) = AsyncStream<Frame>.makeStream()
            let back = Resampler(), forward = Resampler()
            for i in stride(from: 0, to: input.count, by: 3200) {
                let stop = min(i + 3200, input.count)
                let format = AVAudioFormat(
                    standardFormatWithSampleRate: i < input.count / 2 ? 48000 : 24000,
                    channels: i < input.count / 2 ? 2 : 1)!
                let original = try AVAudioPCMBuffer.pcm(input.subdata(in: i..<stop))
                let device = try forward.convert(original, to: format)
                let normalized = try back.convert(device, to: pcmFormat)
                let data = Data(bytes: normalized.int16ChannelData![0], count: Int(normalized.frameLength) * 2)
                pipe.yield(Frame(data: data, end: Double(stop) / 32000))
            }
            pipe.finish()
            var result = ""
            try await Recognition.run(
                stream, Settings(), src, { text, _, done in if done { result += text } }, { _ in })
            return result
        }
        async let system = feed(.system)
        async let mic = feed(.mic)
        let results = try await [system, mic]
        XCTAssertTrue(results.allSatisfy { $0.lowercased().contains("project") }, results.joined(separator: " / "))
    }
}

final class PerformanceTests: XCTestCase {
    func testCoreMLBenchmark() async throws { try await benchmark(mlx: false) }
    func testMLXBenchmark() async throws { try await benchmark(mlx: true) }
    private func benchmark(mlx: Bool) async throws {
        guard let file = ProcessInfo.processInfo.environment["MEETING_BENCH_PCM"] else {
            throw XCTSkip("本机推理性能测试")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: file))
        let load = Date()
        let name = mlx ? "MLX" : "CoreML"
        if mlx {
            guard MLXSpeech.installed else { throw XCTSkip("MLX 未安装") }
            _ = try await MLXSpeech.shared.call("benchmark", "open", "en-US")
            _ = try await MLXSpeech.shared.call("benchmark", "discard")
        } else {
            try await Nemo.warm()
        }
        print(name, "load", -load.timeIntervalSinceNow)
        for i in 0..<4 {
            let (frames, input) = AsyncStream<Frame>.makeStream()
            for start in stride(from: 0, to: data.count, by: 3200) {
                let end = min(start + 3200, data.count)
                input.yield(Frame(data: data.subdata(in: start..<end), end: Double(end) / 32000))
            }
            input.finish()
            let t = Date()
            var first: Double?, chars = 0
            let collect: Emit = { text, _, _ in
                if first == nil && !text.isEmpty { first = -t.timeIntervalSinceNow }
                chars = text.count
            }
            if mlx {
                try await MLXSpeech.run(frames, "en-US", collect)
            } else {
                try await Nemo.run(frames, "en-US", collect)
            }
            print(name, "run", i, -t.timeIntervalSinceNow, first ?? -1, chars)
            XCTAssertGreaterThan(chars, 0)
        }
    }
}

final class ReliabilityTests: XCTestCase {
    func testTranslationPolicyAndRouteSelection() {
        var s = Settings()
        XCTAssertNil(s.translation(for: .mic))
        s.mode = .room; s.translator = .live
        XCTAssertEqual(s.translation(for: .mic)?.translator, .apple)
        XCTAssertNil(s.translation(for: .system))
        s.translatedLines = 0; XCTAssertNil(s.translation(for: .mic))
        s.translatedLines = 2; s.windowTranslation = false; XCTAssertNil(s.translation(for: .mic))
        s.routes = [
            .init(provider: .groq, model: "A", enabled: true), .init(provider: .custom, model: "B", enabled: true),
        ]
        s.preferredRoute = s.routes[1].id
        XCTAssertEqual(s.prioritized.enabledRoutes.map(\.model), ["B", "A"])
        XCTAssertEqual(s.routes.map(\.model), ["A", "B"])
    }
    func testCallInterruptionMarkersBetweenRealSamples() throws {
        var delivered = Data()
        let pipe = try AudioPipe(
            url: nil, origin: ProcessInfo.processInfo.systemUptime,
            deliver: { data, _ in delivered.append(data) }, error: { XCTFail($0) })
        var d = pcmFormat.streamDescription.pointee
        d.mSampleRate = .nan
        XCTAssertNil(CapturePCM(d))
        d = pcmFormat.streamDescription.pointee
        d.mBytesPerFrame = 0
        XCTAssertNil(CapturePCM(d))
        XCTAssertNil(CapturePCM(AudioStreamBasicDescription()))
        var marker: CMSampleBuffer?
        XCTAssertEqual(
            CMSampleBufferCreateReady(
                allocator: nil, dataBuffer: nil, formatDescription: nil,
                sampleCount: 0, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 0,
                sampleSizeArray: nil, sampleBufferOut: &marker), noErr)
        let interruption = try XCTUnwrap(marker)
        // A nonempty marker with a description also passed the old validation.
        var metadata: CMFormatDescription?
        XCTAssertEqual(
            CMFormatDescriptionCreate(
                allocator: nil, mediaType: kCMMediaType_Metadata,
                mediaSubType: 0, extensions: nil, formatDescriptionOut: &metadata), noErr)
        var nonAudio: CMSampleBuffer?
        XCTAssertEqual(
            CMSampleBufferCreateReady(
                allocator: nil, dataBuffer: nil, formatDescription: metadata,
                sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 0,
                sampleSizeArray: nil, sampleBufferOut: &nonAudio), noErr)
        let event = try XCTUnwrap(nonAudio)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: 1600))
        buffer.frameLength = 1600
        buffer.int16ChannelData![0].update(repeating: 8192, count: 1600)
        for i in 0..<20 {
            var sample: CMSampleBuffer?
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 16000),
                presentationTimeStamp: CMTime(value: Int64(i * 1600), timescale: 16000), decodeTimeStamp: .invalid)
            var size = 2
            XCTAssertEqual(
                CMSampleBufferCreate(
                    allocator: nil, dataBuffer: nil, dataReady: false,
                    makeDataReadyCallback: nil, refcon: nil, formatDescription: pcmFormat.formatDescription,
                    sampleCount: 1600, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                    sampleSizeEntryCount: 1,
                    sampleSizeArray: &size, sampleBufferOut: &sample), noErr)
            let valid = try XCTUnwrap(sample)
            pipe.accept(valid)  // not ready
            XCTAssertEqual(
                CMSampleBufferSetDataBufferFromAudioBufferList(
                    valid, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
                    bufferList: buffer.audioBufferList), noErr)
            XCTAssertEqual(CMSampleBufferSetDataReady(valid), noErr)
            pipe.accept(valid)
            pipe.accept(interruption)
            pipe.accept(event)
            CMSampleBufferInvalidate(valid)
            pipe.accept(valid)
        }
        try pipe.close(2)
        XCTAssertEqual(delivered.count, 64000)
        XCTAssertGreaterThan(delivered.level, 0.2)
    }
    func testHardwareBuffersAcrossRepeatedRouteChanges() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        var delivered = Data()
        let pipe = try AudioPipe(
            url: url, origin: ProcessInfo.processInfo.systemUptime,
            deliver: { samples, _ in delivered.append(samples) }, error: { XCTFail($0) })
        for i in 0..<80 {
            let stereo = i.isMultiple(of: 2)
            let rate = stereo ? 48000 : 16000
            let fmt = try XCTUnwrap(
                AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: stereo ? 2 : 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: UInt32(rate / 10)))
            buffer.frameLength = buffer.frameCapacity
            for c in 0..<Int(fmt.channelCount) {
                buffer.floatChannelData![c].update(repeating: 0.25, count: Int(buffer.frameLength))
            }
            // A late buffer carrying the old layout must be rejected safely.
            let wrong = try XCTUnwrap(
                AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: stereo ? 1 : 2))
            pipe.accept(buffer.audioBufferList, try XCTUnwrap(CapturePCM(wrong.streamDescription.pointee)))
            pipe.accept(buffer.audioBufferList, try XCTUnwrap(CapturePCM(fmt.streamDescription.pointee)))
        }
        try pipe.close(8)
        XCTAssertGreaterThan(delivered.level, 0.2)
        XCTAssertEqual(delivered.count, 8 * 32000)
        XCTAssertEqual(try AVAudioFile(forReading: url).length, 128000)
    }
    func testDeviceDeadlineAndLateCompletion() async throws {
        let t = Date()
        do {
            try await connectWithDeadline(seconds: 0.04) { try await Task.sleep(for: .seconds(2)) }
            XCTFail("Expected timeout")
        } catch { XCTAssertLessThan(-t.timeIntervalSinceNow, 1) }
        try await connectWithDeadline(seconds: 1) {}
    }
    func testImportWaveformAndExport() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Store.prepare(dir); defer { try? FileManager.default.removeItem(at: dir) }
        let src = dir.appendingPathComponent("input.wav"), dest = dir.appendingPathComponent("output.wav")
        let track = try Track(src)
        try track.write(Data(repeating: 45, count: 16000), through: 1)
        try track.close(at: 2)
        let duration = try await AudioImport.normalize(src, to: dest) { _ in }
        XCTAssertEqual(duration, 2, accuracy: 0.02)
        let peaks = try Peaks.read([dest], bins: 8)
        XCTAssertEqual(peaks.count, 8); XCTAssertEqual(peaks[0], 0); XCTAssertGreaterThan(peaks[3], 0)
        let export = TranscriptExport.text([
            .init(time: 61.25, speaker: "我", text: "后"), .init(time: 0, speaker: "对方", text: "前"),
        ])
        XCTAssertEqual(export, "[00:00:00.000] 对方  前\n[00:01:01.250] 我  后")
    }
    func testLyricsActiveLineSelectionAndAutoScrollRules() {
        let l1 = Line(time: 5.0, speaker: "Other", text: "First")
        let l2 = Line(time: 12.5, speaker: "Me", text: "Second")
        let l3 = Line(time: 20.0, speaker: "Other", text: "Third")
        let l4 = Line(time: 30.0, speaker: "Me", text: "Fourth")
        let lines = [l1, l2, l3, l4]

        XCTAssertNil(LyricsSync.activeLineID(in: [], at: 10))
        XCTAssertNil(LyricsSync.activeLineID(in: lines, at: 0))
        XCTAssertEqual(LyricsSync.activeLineID(in: lines, at: 5.0), l1.id)
        XCTAssertEqual(LyricsSync.activeLineID(in: lines, at: 12.46), l2.id)
        XCTAssertEqual(LyricsSync.activeLineID(in: lines, at: 19.0), l2.id)
        XCTAssertEqual(LyricsSync.activeLineID(in: lines, at: 20.0), l3.id)
        XCTAssertEqual(LyricsSync.activeLineID(in: lines, at: 99.0), l4.id)

        // Viewport height 300: l1 (0..80), l2 (90..170), l3 (220..295 = last visible row), l4 off-screen.
        let frames: [UUID: CGRect] = [
            l1.id: CGRect(x: 0, y: 10, width: 500, height: 70),
            l2.id: CGRect(x: 0, y: 90, width: 500, height: 70),
            l3.id: CGRect(x: 0, y: 220, width: 500, height: 75),
        ]
        // Inside viewport and above last visible row -> stay still (no scroll).
        XCTAssertFalse(LyricsSync.shouldAutoScroll(activeID: l1.id, lines: lines, rowFrames: frames, viewportHeight: 300))
        XCTAssertFalse(LyricsSync.shouldAutoScroll(activeID: l2.id, lines: lines, rowFrames: frames, viewportHeight: 300))
        // On last visible row with more lines below (l4) -> auto-scroll!
        XCTAssertTrue(LyricsSync.shouldAutoScroll(activeID: l3.id, lines: lines, rowFrames: frames, viewportHeight: 300))
        // Off-screen row -> auto-scroll!
        XCTAssertTrue(LyricsSync.shouldAutoScroll(activeID: l4.id, lines: lines, rowFrames: frames, viewportHeight: 300))

        // If l4 is the final line of the transcript and fully visible at bottom -> no need to scroll further.
        let bottomFrames: [UUID: CGRect] = [
            l3.id: CGRect(x: 0, y: 120, width: 500, height: 70),
            l4.id: CGRect(x: 0, y: 210, width: 500, height: 70),
        ]
        XCTAssertFalse(
            LyricsSync.shouldAutoScroll(activeID: l4.id, lines: lines, rowFrames: bottomFrames, viewportHeight: 300))

        // Clipped row at top or bottom -> auto-scroll!
        let clippedFrames: [UUID: CGRect] = [
            l1.id: CGRect(x: 0, y: -20, width: 500, height: 70),
            l2.id: CGRect(x: 0, y: 60, width: 500, height: 70),
        ]
        XCTAssertTrue(
            LyricsSync.shouldAutoScroll(activeID: l1.id, lines: lines, rowFrames: clippedFrames, viewportHeight: 300))
    }
    func testOnlyLiveTranslateCanDisableHistorySaving() {
        var s = Settings()
        XCTAssertTrue(s.saveListenHistory)
        XCTAssertTrue(s.shouldSaveCurrentMeeting)
        s.saveListenHistory = false
        s.mode = .both
        XCTAssertTrue(s.shouldSaveCurrentMeeting)
        s.mode = .room
        XCTAssertTrue(s.shouldSaveCurrentMeeting)
        s.mode = .listen
        XCTAssertFalse(s.shouldSaveCurrentMeeting)
        s.saveListenHistory = true
        XCTAssertTrue(s.shouldSaveCurrentMeeting)
    }
    func testInactivityAutoStopCountdownCancelBusyAndDisable() {
        var guardState = InactivityAutoStop()
        guardState.start(at: 100)

        // Still within 5-minute inactivity window.
        var res = guardState.evaluate(at: 399, timeoutMinutes: 5, busy: false)
        XCTAssertNil(res.remaining); XCTAssertFalse(res.shouldStop)

        // Exactly 5 minutes of inactivity -> starts 60-second countdown.
        res = guardState.evaluate(at: 400, timeoutMinutes: 5, busy: false)
        XCTAssertEqual(res.remaining, 60); XCTAssertFalse(res.shouldStop)

        res = guardState.evaluate(at: 430, timeoutMinutes: 5, busy: false)
        XCTAssertEqual(res.remaining, 30); XCTAssertFalse(res.shouldStop)

        // User cancels / activity occurs -> clears countdown and resets 5-minute clock.
        guardState.noteActivity(at: 435)
        res = guardState.evaluate(at: 734, timeoutMinutes: 5, busy: false)
        XCTAssertNil(res.remaining); XCTAssertFalse(res.shouldStop)

        // Busy waiting on LLM keeps meeting alive and prevents countdown.
        res = guardState.evaluate(at: 750, timeoutMinutes: 5, busy: true)
        XCTAssertNil(res.remaining); XCTAssertFalse(res.shouldStop)

        // Custom 2-minute timeout reaches countdown and completes after 60s.
        res = guardState.evaluate(at: 870, timeoutMinutes: 2, busy: false)
        XCTAssertEqual(res.remaining, 60); XCTAssertFalse(res.shouldStop)
        res = guardState.evaluate(at: 929.5, timeoutMinutes: 2, busy: false)
        XCTAssertEqual(res.remaining, 1); XCTAssertFalse(res.shouldStop)
        res = guardState.evaluate(at: 930, timeoutMinutes: 2, busy: false)
        XCTAssertNil(res.remaining); XCTAssertTrue(res.shouldStop)

        // Setting timeoutMinutes = 0 disables auto-stop even mid-countdown.
        guardState.start(at: 1000)
        res = guardState.evaluate(at: 1300, timeoutMinutes: 5, busy: false)
        XCTAssertEqual(res.remaining, 60)
        res = guardState.evaluate(at: 1310, timeoutMinutes: 0, busy: false)
        XCTAssertNil(res.remaining); XCTAssertFalse(res.shouldStop)
    }
    func testEchoCancellerSuppressesDelayedEchoAndPreservesNearEndSpeech() throws {
        guard EchoCanceller.available else { throw XCTSkip("MeetingMeAEC3 not linked in this build") }
        let aec = EchoCanceller(enableNoiseSuppression: true)
        let sampleRate = 16_000
        let totalSeconds = 4
        let totalSamples = sampleRate * totalSeconds
        let delaySamples = 640  // 40 ms acoustic speaker-to-mic delay

        // Deterministic speech-band broadband signal for far-end speaker playback.
        var rng: UInt64 = 0x1234_5678_9ABC_DEF0
        func nextUnit() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let val = Double((rng >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
            return val * 2.0 - 1.0
        }
        var farEnd = [Int16](repeating: 0, count: totalSamples)
        var lp = 0.0
        for i in 0..<totalSamples {
            let t = Double(i) / Double(sampleRate)
            // Speech-like amplitude envelope + filtered broadband excitation.
            let env = 0.55 + 0.45 * sin(2.0 * .pi * 3.2 * t)
            lp = 0.72 * lp + 0.28 * nextUnit()
            let sample = (lp * 18_000.0 + sin(2.0 * .pi * 410.0 * t) * 4_000.0) * env
            farEnd[i] = Int16(max(-32767.0, min(32767.0, sample)))
        }

        // Mic captures 55% delayed echo for 0..4s, plus strong near-end speech during 3..4s.
        var micRaw = [Int16](repeating: 0, count: totalSamples)
        var nearLp = 0.0
        for i in 0..<totalSamples {
            let echo = i >= delaySamples ? Double(farEnd[i - delaySamples]) * 0.55 : 0.0
            var near = 0.0
            if i >= sampleRate * 3 {
                let t = Double(i) / Double(sampleRate)
                nearLp = 0.65 * nearLp + 0.35 * nextUnit()
                near = nearLp * 14_000.0 + sin(2.0 * .pi * 260.0 * t) * 8_000.0
            }
            micRaw[i] = Int16(max(-32767.0, min(32767.0, echo + near)))
        }

        // Stream in 20 ms chunks (320 samples) matching real Core Audio callbacks.
        let chunkSamples = 320
        var cleaned = [Int16]()
        cleaned.reserveCapacity(totalSamples)
        for start in stride(from: 0, to: totalSamples, by: chunkSamples) {
            let end = min(start + chunkSamples, totalSamples)
            let time = Double(end) / Double(sampleRate)
            let renderData = farEnd[start..<end].withUnsafeBytes { Data($0) }
            let micData = micRaw[start..<end].withUnsafeBytes { Data($0) }
            aec.feedRender(renderData, endTime: time)
            let out = aec.processCapture(micData, endTime: time)
            out.withUnsafeBytes { raw in
                cleaned.append(contentsOf: raw.bindMemory(to: Int16.self))
            }
        }
        let tail = aec.flushCapture(endTime: Double(totalSeconds))
        tail.withUnsafeBytes { raw in
            cleaned.append(contentsOf: raw.bindMemory(to: Int16.self))
        }
        XCTAssertEqual(cleaned.count, totalSamples)

        func rms(_ slice: ArraySlice<Int16>) -> Double {
            let sum = slice.reduce(0.0) { $0 + Double($1) * Double($1) }
            return sqrt(sum / Double(max(1, slice.count)))
        }
        // Converged pure-echo segment (1.5s .. 2.9s): echo must be heavily suppressed (>12 dB).
        let rawEchoRMS = rms(micRaw[(sampleRate * 3 / 2)..<(sampleRate * 29 / 10)])
        let cleanEchoRMS = rms(cleaned[(sampleRate * 3 / 2)..<(sampleRate * 29 / 10)])
        XCTAssertLessThan(cleanEchoRMS, rawEchoRMS * 0.25, "Expected >12 dB AEC3 echo suppression; raw=\(rawEchoRMS), clean=\(cleanEchoRMS)")

        // Double-talk segment (3.1s .. 3.9s): near-end speech must remain clearly audible.
        let doubleTalkRMS = rms(cleaned[(sampleRate * 31 / 10)..<(sampleRate * 39 / 10)])
        XCTAssertGreaterThan(doubleTalkRMS, cleanEchoRMS * 3.0, "Expected near-end speech preserved during double-talk")
    }
    func testWebSearchRoutingPriorityAndRequestPayloads() throws {
        var s = Settings()
        let groq = ModelRoute(provider: .groq, model: "llama-3.3-70b", enabled: true)
        let gemini = ModelRoute(provider: .gemini, model: "gemini-2.5-flash", enabled: true)
        let deepseek = ModelRoute(provider: .deepseek, model: "deepseek-flash", enabled: true)
        let custom = ModelRoute(provider: .custom, model: "qwen3", enabled: true)
        s.routes = [groq, gemini, deepseek, custom]

        // When current route is Groq (no web search), DeepSeek is prioritized over Gemini.
        s.preferredRoute = groq.id
        XCTAssertEqual(s.webSearchPreferredRoute?.id, deepseek.id)
        XCTAssertEqual(s.prioritized(webSearch: true).routes.map(\.provider), [.deepseek, .gemini])

        // When current route is already Gemini, keep Gemini first and fall back to DeepSeek.
        s.preferredRoute = gemini.id
        XCTAssertEqual(s.webSearchPreferredRoute?.id, gemini.id)
        XCTAssertEqual(s.prioritized(webSearch: true).routes.map(\.provider), [.gemini, .deepseek])

        // When neither DeepSeek nor Gemini is enabled, no web-search route exists.
        s.routes = [groq, custom]
        XCTAssertNil(s.webSearchPreferredRoute)
        XCTAssertTrue(s.prioritized(webSearch: true).enabledRoutes.isEmpty)

        // Verify official REST payload schemas for Gemini and DeepSeek.
        let prompt = try Prompt(.chat, settings: s, meeting: Meeting(), lines: [], history: [], question: "Latest news?")
        let geminiOff = Models.requestBody(gemini, prompt, nil, webSearch: false)
        XCTAssertNil(geminiOff["tools"])
        let geminiOn = Models.requestBody(gemini, prompt, nil, webSearch: true)
        let geminiTools = try XCTUnwrap(geminiOn["tools"] as? [JSON])
        XCTAssertEqual(geminiTools.count, 1)
        XCTAssertNotNil(geminiTools[0]["google_search"] as? JSON)

        let deepseekOff = Models.requestBody(deepseek, prompt, nil, webSearch: false)
        XCTAssertNil(deepseekOff["tools"])
        let deepseekOn = Models.requestBody(deepseek, prompt, nil, webSearch: true)
        let deepseekTools = try XCTUnwrap(deepseekOn["tools"] as? [JSON])
        XCTAssertEqual(deepseekTools.compactMap { $0["type"] as? String }, ["deepseek_web_search", "deepseek_read_url"])

        // Verify OpenAI native (Responses API for web search, Chat Completions otherwise), Anthropic, and OpenRouter.
        let openai = ModelRoute(provider: .openai, model: "gpt-5", enabled: true)
        let anthropic = ModelRoute(provider: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let openrouter = ModelRoute(provider: .openrouter, model: "openai/gpt-4o", enabled: true)
        s.routes = [groq, openrouter, anthropic, openai]
        s.preferredRoute = groq.id
        XCTAssertEqual(s.webSearchPreferredRoute?.id, openai.id)
        XCTAssertEqual(s.prioritized(webSearch: true).routes.map(\.provider), [.openai, .anthropic, .openrouter])

        XCTAssertEqual(Models.endpointPath(.openai, model: "gpt-5", webSearch: false), "/chat/completions")
        XCTAssertEqual(Models.endpointPath(.openai, model: "gpt-5", webSearch: true), "/responses")
        let openaiOn = Models.requestBody(openai, prompt, Data([1, 2]), webSearch: true)
        XCTAssertEqual((openaiOn["tools"] as? [JSON])?.first?["type"] as? String, "web_search")
        XCTAssertNotNil(openaiOn["instructions"] as? String)
        let openaiExtracted = try Models.extractResponse(
            .openai,
            ["output": [["type": "message", "content": [["type": "output_text", "text": "Grounded answer"]]]]],
            webSearch: true)
        XCTAssertEqual(openaiExtracted, "Grounded answer")

        XCTAssertEqual(Models.endpointPath(.anthropic, model: "claude-sonnet-4-6", webSearch: true), "/messages")
        let anthropicOn = Models.requestBody(anthropic, prompt, Data([1, 2]), webSearch: true)
        XCTAssertEqual((anthropicOn["tools"] as? [JSON])?.first?["type"] as? String, "web_search_20250305")
        XCTAssertEqual(anthropicOn["max_tokens"] as? Int, 8192)
        let anthropicExtracted = try Models.extractResponse(
            .anthropic,
            [
                "content": [
                    ["type": "thinking", "thinking": "internal"],
                    ["type": "server_tool_use", "name": "web_search"],
                    ["type": "text", "text": "Part 1 "],
                    ["type": "text", "text": "Part 2"],
                ]
            ],
            webSearch: true)
        XCTAssertEqual(anthropicExtracted, "Part 1 Part 2")

        let orOn = Models.requestBody(openrouter, prompt, nil, webSearch: true)
        XCTAssertEqual((orOn["plugins"] as? [JSON])?.first?["id"] as? String, "web")

        let imageA = Data([0xAA]), imageB = Data([0xBB])
        let geminiMulti = Models.requestBody(gemini, prompt, images: [imageA, imageB], webSearch: false)
        let geminiContents = try XCTUnwrap(geminiMulti["contents"] as? [JSON])
        let geminiParts = try XCTUnwrap(geminiContents.last?["parts"] as? [JSON])
        XCTAssertEqual(geminiParts.filter { $0["inlineData"] != nil }.count, 2)
        let openaiMulti = Models.requestBody(openai, prompt, images: [imageA, imageB], webSearch: false)
        let openaiMessages = try XCTUnwrap(openaiMulti["messages"] as? [JSON])
        let openaiBlocks = try XCTUnwrap(openaiMessages.last?["content"] as? [JSON])
        XCTAssertEqual(openaiBlocks.filter { $0["type"] as? String == "image_url" }.count, 2)
        let responsesMulti = Models.requestBody(openai, prompt, images: [imageA, imageB], webSearch: true)
        let responsesInput = try XCTUnwrap(responsesMulti["input"] as? [JSON])
        let responseBlocks = try XCTUnwrap(responsesInput.last?["content"] as? [JSON])
        XCTAssertEqual(responseBlocks.filter { $0["type"] as? String == "input_image" }.count, 2)
        let anthropicMulti = Models.requestBody(anthropic, prompt, images: [imageA, imageB], webSearch: false)
        let anthropicMessages = try XCTUnwrap(anthropicMulti["messages"] as? [JSON])
        let anthropicBlocks = try XCTUnwrap(anthropicMessages.last?["content"] as? [JSON])
        XCTAssertEqual(anthropicBlocks.filter { $0["type"] as? String == "image" }.count, 2)
    }
    func testExpandedProvidersAndSTTFormatting() throws {
        var s = Settings()
        // Custom endpoints & headers for routers and native providers.
        XCTAssertEqual(s.baseURL(for: .openai), "https://api.openai.com/v1")
        XCTAssertEqual(s.baseURL(for: .anthropic), "https://api.anthropic.com/v1")
        XCTAssertEqual(s.baseURL(for: .nvidia), "https://integrate.api.nvidia.com/v1")
        XCTAssertEqual(s.baseURL(for: .litellm), "http://127.0.0.1:4000/v1")
        XCTAssertEqual(s.baseURL(for: .sidrune), "https://global.sidrune.ai/v1")
        XCTAssertEqual(s.baseURL(for: .nineRouter), "http://localhost:20128/v1")
        XCTAssertEqual(s.baseURL(for: .agentRouter), "https://agentrouter.org/v1")
        s.setBaseURL("https://cn.sidrune.ai/v1", for: .sidrune)
        XCTAssertEqual(s.baseURL(for: .sidrune), "https://cn.sidrune.ai/v1")
        let anthropicHeaders = try Models.headers(.anthropic, candidate: "sk-ant-test")
        XCTAssertEqual(anthropicHeaders["x-api-key"], "sk-ant-test")
        XCTAssertEqual(anthropicHeaders["anthropic-version"], Models.anthropicVersion)
        XCTAssertTrue(Provider.litellm.allowsOptionalKey)
        XCTAssertTrue(Provider.nineRouter.allowsOptionalKey)
        XCTAssertFalse(Provider.openai.allowsOptionalKey)

        // Deepgram streaming parser & URL builder.
        let dgURL = Sockets.deepgramURL(s, "auto")
        XCTAssertTrue(dgURL.contains("model=nova-3"))
        XCTAssertTrue(dgURL.contains("language=multi"))
        XCTAssertTrue(dgURL.contains("encoding=linear16"))
        var dg = DeepgramText()
        let interim = dg.receive(
            ["type": "Results", "start": 1.0, "duration": 0.5, "is_final": false, "speech_final": false,
             "channel": ["alternatives": [["transcript": "hello"]]]],
            finished: false)
        XCTAssertEqual(interim.first?.0, "hello")
        XCTAssertEqual(interim.first?.2, false)
        let part1 = dg.receive(
            ["type": "Results", "start": 1.0, "duration": 0.8, "is_final": true, "speech_final": false,
             "channel": ["alternatives": [["transcript": "hello"]]]],
            finished: false)
        XCTAssertEqual(part1.first?.0, "hello")
        XCTAssertEqual(part1.first?.2, false)
        let part2 = dg.receive(
            ["type": "Results", "start": 1.8, "duration": 0.6, "is_final": true, "speech_final": true,
             "channel": ["alternatives": [["transcript": "world"]]]],
            finished: false)
        XCTAssertEqual(part2.first?.0, "hello world")
        XCTAssertEqual(part2.first?.1, 1.0)
        XCTAssertEqual(part2.first?.2, true)
        XCTAssertEqual(dg.committedEnd, 2.4, accuracy: 0.001)

        // Azure locale & IBM Watson model helpers + cloud classification for all 6 new STT engines.
        XCTAssertEqual(Recognition.azureLocale("zh-Hans"), "zh-CN")
        XCTAssertEqual(Recognition.azureLocale("en"), "en-US")
        XCTAssertEqual(Recognition.ibmModel(for: "fr-FR", override: ""), "fr-FR_BroadbandModel")
        XCTAssertEqual(Recognition.ibmModel(for: "en-US", override: "en-US_Telephony"), "en-US_Telephony")
        for stt in [ASR.deepgram, .openai, .elevenlabs, .azure, .ibmWatson, .nvidiaRiva] {
            XCTAssertFalse(stt.isLocal)
        }

        // Online STT engines appear in selectableASRChoices ONLY when BOTH configured and enabled.
        var sttSettings = Settings()
        sttSettings.asr = .nemo
        let noKeys: (String) -> Bool = { _ in false }
        let onlyLocal = sttSettings.selectableASRChoices(
            supportsAppleSpeech: true, hasSecret: noKeys, hasGoogleServiceAccount: false)
        XCTAssertTrue(onlyLocal.allSatisfy(\.isLocal))

        // Configured (has Deepgram & OpenAI keys) but NOT enabled -> still hidden from picker.
        let someKeys: (String) -> Bool = { $0 == "Deepgram" || $0 == "OpenAI" }
        let hiddenUntilEnabled = sttSettings.selectableASRChoices(
            supportsAppleSpeech: true, hasSecret: someKeys, hasGoogleServiceAccount: false)
        XCTAssertFalse(hiddenUntilEnabled.contains(.deepgram))
        XCTAssertFalse(hiddenUntilEnabled.contains(.openai))

        // Enabled AND configured -> appears; enabled WITHOUT key -> stays hidden.
        sttSettings.setOnlineASR(.deepgram, enabled: true)
        sttSettings.setOnlineASR(.soniox, enabled: true)
        let filtered = sttSettings.selectableASRChoices(
            supportsAppleSpeech: true, hasSecret: someKeys, hasGoogleServiceAccount: false)
        XCTAssertTrue(filtered.contains(.deepgram))
        XCTAssertFalse(filtered.contains(.soniox))
        XCTAssertFalse(filtered.contains(.openai))

        // Turning off the currently active online ASR falls back cleanly to default local engine.
        sttSettings.asr = .deepgram
        sttSettings.setOnlineASR(.deepgram, enabled: false)
        XCTAssertEqual(sttSettings.asr, ASR.defaultEngine())
    }
    func testMultiModelTogglePerProvider() {
        var s = Settings()
        // Default routes have one empty placeholder per provider.
        s.toggleModel("gemini-2.5-flash", for: .gemini)
        XCTAssertEqual(s.selectedModels(for: .gemini), ["gemini-2.5-flash"])
        XCTAssertEqual(s.routes.filter { $0.provider == .gemini }.count, 1)
        XCTAssertTrue(s.routes.first { $0.provider == .gemini }?.enabled == true)

        // Adding a second and third model for the same provider creates enabled routes without overwriting.
        s.toggleModel("gemini-2.5-pro", for: .gemini)
        s.toggleModel("gemini-2.0-flash", for: .gemini)
        XCTAssertEqual(s.selectedModels(for: .gemini), ["gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash"])
        XCTAssertEqual(s.routes.filter { $0.provider == .gemini }.count, 3)

        // Unchecking one removes only that route.
        s.toggleModel("gemini-2.5-pro", for: .gemini)
        XCTAssertEqual(s.selectedModels(for: .gemini), ["gemini-2.5-flash", "gemini-2.0-flash"])
        XCTAssertEqual(s.routes.filter { $0.provider == .gemini }.count, 2)

        // Unchecking down to zero leaves one disabled placeholder row for that provider.
        s.toggleModel("gemini-2.5-flash", for: .gemini)
        s.toggleModel("gemini-2.0-flash", for: .gemini)
        XCTAssertTrue(s.selectedModels(for: .gemini).isEmpty)
        XCTAssertEqual(s.routes.filter { $0.provider == .gemini }.count, 1)
        XCTAssertEqual(s.routes.first { $0.provider == .gemini }?.enabled, false)

        // Drag-and-drop reorder moves a route cleanly to the target index in both directions.
        let r1 = ModelRoute(provider: .openai, model: "gpt-5", enabled: true)
        let r2 = ModelRoute(provider: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let r3 = ModelRoute(provider: .gemini, model: "gemini-2.5-flash", enabled: true)
        s.routes = [r1, r2, r3]
        s.reorderRoute(id: r3.id, to: r1.id)
        XCTAssertEqual(s.routes.map(\.id), [r3.id, r1.id, r2.id])
        s.reorderRoute(id: r3.id, to: r2.id)
        XCTAssertEqual(s.routes.map(\.id), [r1.id, r2.id, r3.id])
    }
    func testIndependentFontSizesAndProportionalCodeSize() {
        var s = Settings()
        s.fontSize = 15
        s.subtitleFontSize = 24
        XCTAssertEqual(s.effectiveFontSize(subtitles: false), 15)
        XCTAssertEqual(s.effectiveFontSize(subtitles: true), 24)
        XCTAssertGreaterThan(
            CaptionMetrics.height(s, subtitles: true),
            CaptionMetrics.height(s, subtitles: false))
        XCTAssertEqual(RichAnswer.codeFontSize(for: 15), 12)
        XCTAssertEqual(RichAnswer.codeFontSize(for: 20), 16)
        XCTAssertEqual(RichAnswer.codeFontSize(for: 12), 10)
        XCTAssertLessThan(RichAnswer.codeFontSize(for: 15), 15)
    }
    func testVaultUpgradeNoticeOnlyTriggersOnceForAdHocUpdatesWithExistingKeys() {
        // Brand-new user with no stored keys -> never warn.
        XCTAssertFalse(
            Vault.shouldWarnBeforeKeychainRead(
                hasStoredItems: false, isAdHoc: true, savedBuild: nil, currentBuild: "1.6|7|100|200",
                alreadyWarnedThisLaunch: false))
        // Updated ad-hoc build with existing keys -> warn once before reading.
        XCTAssertTrue(
            Vault.shouldWarnBeforeKeychainRead(
                hasStoredItems: true, isAdHoc: true, savedBuild: "1.5|6|99|100", currentBuild: "1.6|7|100|200",
                alreadyWarnedThisLaunch: false))
        // Same build launched again -> never warn again.
        XCTAssertFalse(
            Vault.shouldWarnBeforeKeychainRead(
                hasStoredItems: true, isAdHoc: true, savedBuild: "1.6|7|100|200", currentBuild: "1.6|7|100|200",
                alreadyWarnedThisLaunch: false))
        // Already warned in this launch -> never warn a second time.
        XCTAssertFalse(
            Vault.shouldWarnBeforeKeychainRead(
                hasStoredItems: true, isAdHoc: true, savedBuild: "1.5|6|99|100", currentBuild: "1.6|7|100|200",
                alreadyWarnedThisLaunch: true))
        // Certificate-signed build (Developer ID / Apple Development / local cert) -> macOS preserves ACL across updates.
        XCTAssertFalse(
            Vault.shouldWarnBeforeKeychainRead(
                hasStoredItems: true, isAdHoc: false, savedBuild: "1.5|6|99|100", currentBuild: "1.6|7|100|200",
                alreadyWarnedThisLaunch: false))
    }
    func testPlatformCapabilitiesAndMacOS15Normalization() {
        XCTAssertEqual(ASR.defaultEngine(supportsAppleSpeech: true, nemoAvailable: true), .apple)
        XCTAssertEqual(ASR.defaultEngine(supportsAppleSpeech: false, nemoAvailable: true), .nemo)
        XCTAssertEqual(ASR.defaultEngine(supportsAppleSpeech: false, nemoAvailable: false), .mlx)
        XCTAssertEqual(Translator.defaultEngine(supportsHeadlessTranslation: true), .apple)
        XCTAssertEqual(Translator.defaultEngine(supportsHeadlessTranslation: false), .off)
        XCTAssertEqual(Translator.defaultMicEngine(supportsHeadlessTranslation: true), .apple)
        XCTAssertEqual(Translator.defaultMicEngine(supportsHeadlessTranslation: false), .google)

        // macOS 26+ must leave Apple engines completely untouched.
        var mac26 = Settings()
        mac26.asr = .apple
        mac26.backupASR = .apple
        mac26.translator = .apple
        mac26.micTranslator = .apple
        mac26.normalizeForPlatform(supportsAppleSpeech: true, supportsHeadlessTranslation: true, nemoAvailable: true)
        XCTAssertEqual(mac26.asr, .apple)
        XCTAssertEqual(mac26.backupASR, .apple)
        XCTAssertEqual(mac26.translator, .apple)
        XCTAssertEqual(mac26.micTranslator, .apple)

        // macOS 15 normalizes imported macOS 26 Apple-only selections without touching other engines.
        var mac15 = mac26
        mac15.normalizeForPlatform(supportsAppleSpeech: false, supportsHeadlessTranslation: false, nemoAvailable: true)
        XCTAssertEqual(mac15.asr, .nemo)
        XCTAssertEqual(mac15.backupASR, .mlx)
        XCTAssertEqual(mac15.translator, .off)
        XCTAssertEqual(mac15.micTranslator, .google)

        var mac15Custom = Settings()
        mac15Custom.asr = .soniox
        mac15Custom.backupASR = .qwenSmall
        mac15Custom.translator = .deepl
        mac15Custom.micTranslator = .ollama
        mac15Custom.normalizeForPlatform(supportsAppleSpeech: false, supportsHeadlessTranslation: false, nemoAvailable: true)
        XCTAssertEqual(mac15Custom.asr, .soniox)
        XCTAssertEqual(mac15Custom.backupASR, .qwenSmall)
        XCTAssertEqual(mac15Custom.translator, .deepl)
        XCTAssertEqual(mac15Custom.micTranslator, .ollama)
    }
    @MainActor func testCaptionsWithoutAppleOfflineFallbackRetriesRemoteAndReportsHonestly() async {
        var s = Settings()
        s.uiLanguage = .zh
        s.translator = .deepl
        var output = [String](), calls = 0, alerts = [String]()
        let captions = Captions(
            s, output: { text, _, _ in output.append(text) }, notice: { alerts.append($0) },
            local: { _, _ in
                XCTFail("macOS 15 must not invoke headless Apple offline fallback")
                return ""
            },
            remote: { text, _ in
                calls += 1
                if calls == 1 { throw Failure("临时断线") }
                return "译:" + text
            },
            allowOfflineFallback: false)
        captions.accept(Line(time: 1, speaker: "系统", text: "one"))
        captions.accept(Line(time: 2, speaker: "系统", text: "two"))
        await captions.finish()
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(output, ["译:two"])
        XCTAssertEqual(alerts.count, 1)
        XCTAssertFalse(alerts[0].contains("Apple 离线"))
        XCTAssertTrue(alerts[0].contains("临时断线"))
    }
    func testRealFileRecognitionAndMLX() async throws {
        guard let path = ProcessInfo.processInfo.environment["MEETING_TEST_PCM"] else { throw XCTSkip("需要测试 PCM") }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try (Data.wavHeader(data.count) + data).write(to: url)
        for backend in MLXSpeech.installed ? [ASR.apple, .mlx] : [.apple] {
            var s = Settings(); s.asr = backend
            var output = ""
            try await AudioImport.transcribe(
                url, settings: s, progress: { _ in }, emit: { text, _, done in if done { output += text } },
                warn: { XCTFail($0) })
            XCTAssertTrue(output.lowercased().contains("project"), backend.rawValue)
        }
    }
    @MainActor func testAppUpdaterVersionComparisonReleaseParsingAndBundleGuard() throws {
        XCTAssertEqual(AppUpdater.compareVersions("2.0", "1.7"), .orderedDescending)
        XCTAssertEqual(AppUpdater.compareVersions("v2.10", "v2.2"), .orderedDescending)
        XCTAssertEqual(AppUpdater.compareVersions("v2.0.0", "2.0"), .orderedSame)
        XCTAssertEqual(AppUpdater.compareVersions("1.7.5", "2.0"), .orderedAscending)

        let payload = Data("""
        {
          "tag_name": "v2.1",
          "name": "Meeting Me 2.1",
          "body": "- Improved RAG",
          "html_url": "https://github.com/Zonghang-FU/Meeting-Me/releases/tag/v2.1",
          "assets": [
            {
              "name": "Meeting-Me-v2.1-macOS-arm64.dmg",
              "size": 15000000,
              "browser_download_url": "https://example.com/app.dmg"
            },
            {
              "name": "Meeting-Me-v2.1-macOS-arm64.zip",
              "size": 14000000,
              "digest": "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
              "browser_download_url": "https://example.com/app.zip"
            }
          ]
        }
        """.utf8)
        // The original project publishes newer versions under another license. Updates must never come from there.
        XCTAssertEqual(AppUpdater.repo, "mneves75/Meeting-Me")
        let release = try AppUpdater.parseRelease(data: payload)
        XCTAssertEqual(release.version, "2.1")
        XCTAssertEqual(release.zipAssetName, "Meeting-Me-v2.1-macOS-arm64.zip")
        XCTAssertEqual(release.zipDigestSHA256?.count, 64)

        XCTAssertFalse(AppUpdater.isWritableAppBundle(bundleURL: URL(fileURLWithPath: "/Volumes/Meeting Me/Meeting Me.app")))
        XCTAssertFalse(AppUpdater.isWritableAppBundle(bundleURL: URL(fileURLWithPath: "/tmp/project/.build/debug/MeetingMe")))
        XCTAssertFalse(AppUpdater.isWritableAppBundle(bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/abc/d/Meeting Me.app")))
    }
    /// A release's ZIP and its checksum come from the same place, so only the signature says who made the app.
    /// Set MEETING_ME_RELEASE_APP to a signed release to check that the real one is accepted.
    func testUpdaterRefusesAnAppSignedBySomeoneElse() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let program = app.appendingPathComponent("Contents/MacOS/MeetingMe")
        try FileManager.default.createDirectory(
            at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: program)
        let info = [
            "CFBundleIdentifier": AppUpdater.expectedBundleID, "CFBundleExecutable": "MeetingMe",
            "CFBundleShortVersionString": "9.9",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        try AppUpdater.runTool("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        try AppUpdater.runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])

        XCTAssertThrowsError(try AppUpdater.validateAppBundle(app, expectedMinVersion: "9.9")) {
            XCTAssertTrue($0.localizedDescription.contains("failed to satisfy"), $0.localizedDescription)
        }
        if let release = ProcessInfo.processInfo.environment["MEETING_ME_RELEASE_APP"] {
            try AppUpdater.validateAppBundle(URL(fileURLWithPath: release), expectedMinVersion: "2.7.1")
        }
    }
    func testMLXInstallFailureClassificationNeverMentionsRepoScript() {
        let uvErr = MLXSpeech.classifyInstallFailure(status: 2, stderr: "[UV_DOWNLOAD_FAILED] timeout", in: .zh)
        XCTAssertTrue(uvErr.contains("uv"))
        XCTAssertFalse(uvErr.contains("scripts/install-mlx.sh"))

        let envErr = MLXSpeech.classifyInstallFailure(status: 4, stderr: "[MLX_ENV_FAILED] pip failed", in: .en)
        XCTAssertTrue(envErr.contains("Python/MLX"))
        XCTAssertFalse(envErr.contains("scripts/install-mlx.sh"))

        let guideZH = MLXSpeech.guideURL(in: .zh).absoluteString
        let guideEN = MLXSpeech.guideURL(in: .en).absoluteString
        XCTAssertTrue(guideZH.contains("GUIDE.md#mlx-uv-troubleshooting"))
        XCTAssertTrue(guideEN.contains("GUIDE.en.md#mlx-uv-troubleshooting"))
    }
    func testPromptInjectsRAGSnippetsWithoutMutatingPriorTurns() throws {
        var s = Settings()
        s.uiLanguage = .en
        let m = Meeting(title: "Design Sync")
        let lines = [Line(time: 10, speaker: "Them", text: "What is our SLA target?")]
        let snippet = RAGSnippet(
            sourceName: "sla.md",
            locator: "Latency",
            sourceKind: .document,
            text: "Webhook p99 latency must remain below 120ms.",
            score: 0.92
        )
        let prompt = try Prompt(.chat, settings: s, meeting: m, lines: lines, history: [], question: "What is our SLA?", ragSnippets: [snippet])
        XCTAssertTrue(prompt.user.contains("rag_context"))
        XCTAssertTrue(prompt.user.contains("sla.md (Latency)"))
        XCTAssertTrue(prompt.user.contains("120ms"))
        XCTAssertFalse(prompt.system.contains("120ms"))

        let plain = try Prompt(.chat, settings: s, meeting: m, lines: lines, history: [], question: "What is our SLA?")
        XCTAssertFalse(plain.user.contains("rag_context"))
    }
    func testSystemLanguageDefaultsToEnglishWhenUnsupported() {
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["zh-Hans-CN", "en-US"]), .zh)
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["en-GB"]), .en)
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["fr-FR", "en-US"]), .fr)
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["es-ES", "en-US"]), .es)
        // Unsupported primary languages must default to English, even if a secondary supported language exists.
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["ja-JP", "zh-Hans-JP"]), .en)
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["de-DE", "fr-FR"]), .en)
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: ["ko-KR"]), .en)
        XCTAssertEqual(AppLanguage.resolveSystem(preferredLanguages: []), .en)
    }
    func testAppUpdaterRejectsNonHTTPSURLs() {
        let insecureHTML = Data("""
        {"tag_name":"v2.1","html_url":"http://example.com/release","assets":[]}
        """.utf8)
        XCTAssertThrowsError(try AppUpdater.parseRelease(data: insecureHTML))

        let insecureAsset = Data("""
        {
          "tag_name": "v2.1",
          "html_url": "https://github.com/Zonghang-FU/Meeting-Me/releases/tag/v2.1",
          "assets": [
            {"name": "Meeting-Me-v2.1-macOS-arm64.zip", "size": 1000, "browser_download_url": "http://evil.example/app.zip"}
          ]
        }
        """.utf8)
        let parsed = try? AppUpdater.parseRelease(data: insecureAsset)
        XCTAssertNotNil(parsed)
        XCTAssertNil(parsed?.zipAssetURL)
    }
    func testSpeakerLabelDisplayStripsCaptureSourceInExportAndLLMOnly() throws {
        XCTAssertEqual(SpeakerLabel.display("对方 · 系统"), "对方")
        XCTAssertEqual(SpeakerLabel.display("我 · 麦克风"), "我")
        XCTAssertEqual(SpeakerLabel.display("现场 · 麦克风"), "现场")
        XCTAssertEqual(SpeakerLabel.display("Other · System"), "Other")
        XCTAssertEqual(SpeakerLabel.display("Me · Mic"), "Me")
        XCTAssertEqual(SpeakerLabel.display("Interlocuteur · Système"), "Interlocuteur")
        XCTAssertEqual(SpeakerLabel.display("对方"), "对方")

        // Stored raw speaker format stays intact for backward compatibility.
        XCTAssertEqual(Mode.both.speaker(.system, in: .zh), "对方 · 系统")
        XCTAssertEqual(Mode.both.speaker(.mic, in: .zh), "我 · 麦克风")

        // Export strips " · 系统" / " · 麦克风".
        let lines = [
            Line(time: 1.0, speaker: "对方 · 系统", text: "Hello there."),
            Line(time: 3.5, speaker: "我 · 麦克风", text: "Hi, let's begin."),
        ]
        let exported = TranscriptExport.text(lines)
        XCTAssertTrue(exported.contains("] 对方  Hello there."))
        XCTAssertTrue(exported.contains("] 我  Hi, let's begin."))
        XCTAssertFalse(exported.contains("· 系统"))
        XCTAssertFalse(exported.contains("· 麦克风"))

        // LLM prompt strips " · 系统" / " · 麦克风" as well.
        var s = Settings()
        s.uiLanguage = .zh
        let prompt = try Prompt(.chat, settings: s, meeting: Meeting(title: "Sync"), lines: lines, history: [], question: "总结一下")
        XCTAssertTrue(prompt.user.contains("对方  Hello there."))
        XCTAssertTrue(prompt.user.contains("我  Hi, let's begin."))
        XCTAssertFalse(prompt.user.contains("· 系统"))
        XCTAssertFalse(prompt.user.contains("· 麦克风"))
    }
    func testLocalTranslationSentenceStitcherHandlesPunctuationAbbreviationsAndShortMerges() {
        // Abbreviations in EN & FR plus versions/decimals do not split sentences.
        let s1 = TranslationSentenceStitcher.splitSentences(
            "So in v2.0, Dr. Chen said we hit 120ms p99. Can we also test e.g. Redis?"
        )
        XCTAssertEqual(s1, [
            "So in v2.0, Dr. Chen said we hit 120ms p99.",
            "Can we also test e.g. Redis?",
        ])

        let fr = TranslationSentenceStitcher.splitSentences(
            "Bonjour M. Dupont et Mme. Martin ! Pouvez-vous vérifier la latence ?"
        )
        XCTAssertEqual(fr, [
            "Bonjour M. Dupont et Mme. Martin !",
            "Pouvez-vous vérifier la latence ?",
        ])
        XCTAssertEqual(
            TranslationSentenceStitcher.join("On a déjà", "vérifié la latence."),
            "On a déjà vérifié la latence."
        )

        // Chinese terminators (。！？): longer sentences split cleanly, very short segments (<20 chars) glue together.
        let zhLong = TranslationSentenceStitcher.splitSentences(
            "今天我们重点讨论一下微服务架构下的故障切换方案。明天上午十点之前能完成所有压测并上线吗？"
        )
        XCTAssertEqual(zhLong.count, 2)
        XCTAssertTrue(zhLong[0].hasSuffix("。"))
        XCTAssertTrue(zhLong[1].hasSuffix("？"))

        let shortGlued = TranslationSentenceStitcher.splitSentences("Wait... Okay. Let's move on to Q4 pricing.")
        XCTAssertEqual(shortGlued, ["Wait... Okay. Let's move on to Q4 pricing."])

        let newlineNormalized = TranslationSentenceStitcher.splitSentences("Today we review the new local architecture\nwithout any period yet")
        XCTAssertEqual(newlineNormalized, ["Today we review the new local architecture without any period yet"])

        // Streaming state machine: mid-sentence chunk stays partial, then commits as one complete sentence on `.` / `?` / `!`.
        var stitcher = TranslationSentenceStitcher()
        let out1 = stitcher.ingest(Line(time: 1.0, speaker: "对方 · 系统", text: "When we deploy v2.0 to production,", partial: false))
        XCTAssertEqual(out1.count, 1)
        XCTAssertTrue(out1[0].partial)
        XCTAssertTrue(stitcher.hasOpenSentence)

        // Live partial update stitches onto the open prefix.
        let out2 = stitcher.ingest(Line(time: 2.0, speaker: "对方 · 系统", text: "failover stays under", partial: true))
        XCTAssertEqual(out2.count, 1)
        XCTAssertTrue(out2[0].partial)
        XCTAssertEqual(out2[0].text, "When we deploy v2.0 to production, failover stays under")

        // Final chunk finishes sentence 1 and leaves trailing incomplete clause open for sentence 2.
        let out3 = stitcher.ingest(Line(time: 2.5, speaker: "对方 · 系统", text: "failover stays under 120ms! What about retries", partial: false))
        XCTAssertEqual(out3.count, 2)
        XCTAssertFalse(out3[0].partial)
        XCTAssertEqual(out3[0].text, "When we deploy v2.0 to production, failover stays under 120ms!")
        XCTAssertTrue(out3[1].partial)
        XCTAssertEqual(out3[1].text, "What about retries")

        // Flush commits any unpunctuated trailing utterance cleanly.
        let flushed = stitcher.flush()
        XCTAssertEqual(flushed?.text, "What about retries")
        XCTAssertEqual(flushed?.partial, false)
        XCTAssertFalse(stitcher.hasOpenSentence)
    }
    @MainActor func testCaptionsLocalStitchingTranslatesOneCompleteSentence() async {
        var s = Settings()
        s.translator = .apple
        var seenInputs = [String]()
        var outputs = [(String, Bool)]()
        let captions = Captions(
            s,
            output: { text, _, final in outputs.append((text, final)) },
            notice: { XCTFail($0) },
            local: { text, _ in
                seenInputs.append(text)
                return "译:" + text
            },
            stitchSentences: true,
            stitchFlushSeconds: 10
        )
        captions.accept(Line(time: 1.0, speaker: "对方 · 系统", text: "When we deploy v2.0 to production,", partial: false))
        captions.accept(Line(time: 2.0, speaker: "对方 · 系统", text: "latency stays under 120ms.", partial: false))
        await captions.finish()

        XCTAssertTrue(seenInputs.contains("When we deploy v2.0 to production, latency stays under 120ms."))
        let finals = outputs.filter { $0.1 }.map(\.0)
        XCTAssertEqual(finals, ["译:When we deploy v2.0 to production, latency stays under 120ms."])
    }
    func testStreamingMultiSentencePartialsCommitLiveAndNeverSendMultiSentenceBlobs() {
        // Mirrors real Nemotron 25s streaming partials: multiple complete sentences accumulate while partial == true,
        // and the 25s cutoff can end mid-sentence before continuing in the next chunk.
        var stitcher = TranslationSentenceStitcher()

        // Partial 1: sentence 1 still in progress -> 1 live preview sentence.
        let p1 = stitcher.ingest(Line(
            time: 0.12, speaker: "对方 · 系统",
            text: "Des femmes ont pris la parole avec beaucoup de courage", partial: true
        ))
        XCTAssertEqual(p1.count, 1)
        XCTAssertTrue(p1[0].partial)
        XCTAssertEqual(p1[0].text, "Des femmes ont pris la parole avec beaucoup de courage")

        // Partial 2: sentence 1 finishes with `.` and sentence 2 starts -> sentence 1 commits IMMEDIATELY while
        // partial == true, and live preview ONLY sends sentence 2 (never both sentences together).
        let p2 = stitcher.ingest(Line(
            time: 0.12, speaker: "对方 · 系统",
            text: "Des femmes ont pris la parole avec beaucoup de courage. Certaines affaires nous ont touchés", partial: true
        ))
        XCTAssertEqual(p2.count, 2)
        XCTAssertFalse(p2[0].partial)
        XCTAssertEqual(p2[0].text, "Des femmes ont pris la parole avec beaucoup de courage.")
        XCTAssertTrue(p2[1].partial)
        XCTAssertEqual(p2[1].text, "Certaines affaires nous ont touchés")
        XCTAssertGreaterThan(p2[1].time, p2[0].time)

        // Partial 3: sentence 2 continues, short "Pourquoi?" glues with following sentence 3.
        let p3 = stitcher.ingest(Line(
            time: 0.12, speaker: "对方 · 系统",
            text: "Des femmes ont pris la parole avec beaucoup de courage. Certaines affaires nous ont touchés profondément. Pourquoi? Parce que", partial: true
        ))
        XCTAssertEqual(p3.count, 2)
        XCTAssertFalse(p3[0].partial)
        XCTAssertEqual(p3[0].text, "Certaines affaires nous ont touchés profondément.")
        XCTAssertTrue(p3[1].partial)
        XCTAssertEqual(p3[1].text, "Pourquoi? Parce que")

        // Final of chunk 1 ends mid-sentence ("Pourquoi? Parce que les associations ont fait pour"):
        // sentences 1 and 2 must NOT be re-emitted, and the incomplete tail stays open for chunk 2.
        let f1 = stitcher.ingest(Line(
            time: 0.12, speaker: "对方 · 系统",
            text: "Des femmes ont pris la parole avec beaucoup de courage. Certaines affaires nous ont touchés profondément. Pourquoi? Parce que les associations ont fait pour", partial: false
        ))
        XCTAssertEqual(f1.count, 1)
        XCTAssertTrue(f1[0].partial)
        XCTAssertEqual(f1[0].text, "Pourquoi? Parce que les associations ont fait pour")
        XCTAssertTrue(stitcher.hasOpenSentence)

        // Chunk 2 partial stitches onto open tail, commits the stitched sentence as soon as sentence 4 begins,
        // and previews only sentence 4.
        let p4 = stitcher.ingest(Line(
            time: 25.18, speaker: "对方 · 系统",
            text: "que cette parole soit entendue partout en France. Elles nous ont dit", partial: true
        ))
        XCTAssertEqual(p4.count, 2)
        XCTAssertFalse(p4[0].partial)
        XCTAssertEqual(
            p4[0].text,
            "Pourquoi? Parce que les associations ont fait pour que cette parole soit entendue partout en France."
        )
        XCTAssertTrue(p4[1].partial)
        XCTAssertEqual(p4[1].text, "Elles nous ont dit")
        XCTAssertFalse(stitcher.hasOpenSentence)

        // Chunk 2 finalizes cleanly with monotonic timestamp >= 25.18 and zero duplicate re-emits.
        let f2 = stitcher.ingest(Line(
            time: 25.18, speaker: "对方 · 系统",
            text: "que cette parole soit entendue partout en France. Elles nous ont dit ce qui manquait pour être protégées.", partial: false
        ))
        XCTAssertEqual(f2.count, 1)
        XCTAssertFalse(f2[0].partial)
        XCTAssertEqual(f2[0].text, "Elles nous ont dit ce qui manquait pour être protégées.")
        XCTAssertGreaterThanOrEqual(f2[0].time, 25.18)
        XCTAssertFalse(stitcher.hasOpenSentence)
    }
    func testOverlongUnpunctuatedClauseSplitsAtCommaAndStitchesTailAcrossChunks() {
        // Real 389-char French run-on chunk without periods ending mid-clause ("nous avons") + next chunk.
        var stitcher = TranslationSentenceStitcher(softClauseLimit: 280)
        let chunk3 = "Nos valeurs en Europe demeurent celles d'humanisme, de progrès, de respect, d'unité d'universelle, alors si j'avais un seul message aujourd'hui, c'est bien celui là nous n'avons pas le droit de nous résigner, nous n'avons pas le droit d'avoir moins d'énergie, moins d'ambition, moins de volonté, il y a huit ans, nous posions une vision claire, nous avons agi, nous avons rassemblé, nous avons"
        let chunk4 = "des coalitions et de l'unité et cette Europe unie souveraine, démocratique a progressé durant ces huit années. Elle a su nous aider collectivement."

        // Mid-stream partial crossing 280 chars commits the clause up to the comma inside [0..<280] immediately.
        let mid = String(chunk3.prefix(295))
        let p1 = stitcher.ingest(Line(time: 32.5, speaker: "对方 · 系统", text: mid, partial: true))
        XCTAssertEqual(p1.count, 2)
        XCTAssertFalse(p1[0].partial)
        XCTAssertTrue(p1[0].text.hasSuffix(","))
        XCTAssertLessThanOrEqual(p1[0].text.count, 280)
        XCTAssertTrue(p1[1].partial)

        // Chunk 3 finalizes: the already-committed prefix is NOT re-emitted, and the unfinished tail
        // ending with "nous avons" stays in openText instead of being force-dumped.
        let f3 = stitcher.ingest(Line(time: 32.5, speaker: "对方 · 系统", text: chunk3, partial: false))
        XCTAssertEqual(f3.count, 1)
        XCTAssertTrue(f3[0].partial)
        XCTAssertTrue(f3[0].text.hasSuffix("nous avons"))
        XCTAssertTrue(stitcher.hasOpenSentence)

        // Chunk 4 stitches seamlessly onto "nous avons" and splits at the period cleanly.
        let f4 = stitcher.ingest(Line(time: 57.6, speaker: "对方 · 系统", text: chunk4, partial: false))
        XCTAssertEqual(f4.count, 2)
        XCTAssertFalse(f4[0].partial)
        XCTAssertTrue(f4[0].text.contains("nous avons des coalitions et de l'unité"))
        XCTAssertTrue(f4[0].text.hasSuffix("durant ces huit années."))
        XCTAssertFalse(f4[1].partial)
        XCTAssertEqual(f4[1].text, "Elle a su nous aider collectivement.")
        XCTAssertFalse(stitcher.hasOpenSentence)

        // Decimal/numeric commas ("12,9%") are NOT treated as clause breakers, while Chinese "，" / "；" ARE.
        let withDecimal = String(repeating: "a", count: 80) + " 12,9% " + String(repeating: "b", count: 30) + "; " + String(repeating: "c", count: 40)
        let splitDec = TranslationSentenceStitcher.splitLongClause(withDecimal, softLimit: 100)
        XCTAssertEqual(splitDec.count, 2)
        XCTAssertTrue(splitDec[0].contains("12,9%"))
        XCTAssertTrue(splitDec[0].hasSuffix(";"))

        let zhClause = "我们在过去几年里持续投入基础设施建设，完成了多地多活灾备切换与自动化压测流程；接下来将重点优化本地模型的推理延迟与内存占用，并在下个月启动全面灰度发布"
        let splitZh = TranslationSentenceStitcher.splitLongClause(zhClause, softLimit: 45)
        XCTAssertGreaterThanOrEqual(splitZh.count, 2)
        XCTAssertTrue(splitZh[0].hasSuffix("，") || splitZh[0].hasSuffix("；"))
    }
    @MainActor func testIndependentModeLinesContinuousTranslationNoOverlaySpeakerAndFrameClamping() {
        // 1. Meeting mode and Captions mode keep independent font sizes and transcript/translation line counts.
        var s = Settings()
        s.translator = .apple
        s.windowTranslation = true
        s.fontSize = 15
        s.lines = 4
        s.translatedLines = 0
        s.subtitleFontSize = 26
        s.subtitleLines = 1
        s.subtitleTranslatedLines = 3

        s.subtitles = false
        XCTAssertFalse(s.translationVisible)
        XCTAssertEqual(s.effectiveLines(subtitles: false), 4)
        XCTAssertEqual(s.effectiveTranslatedLines(subtitles: false), 0)

        s.subtitles = true
        XCTAssertTrue(s.translationVisible)
        XCTAssertEqual(s.effectiveLines(subtitles: true), 1)
        XCTAssertEqual(s.effectiveTranslatedLines(subtitles: true), 3)
        XCTAssertNotEqual(CaptionMetrics.height(s, subtitles: true), CaptionMetrics.height(s, subtitles: false))

        // 2. Floating overlay sourceText & targetText omit speaker labels, and translationLineBreaks toggles "\n" vs "    ".
        let session = Session()
        session.settings = s
        session.lines = [
            Line(time: 1.0, speaker: "对方 · 系统", text: "Bonjour tout le monde."),
            Line(time: 2.0, speaker: "我 · 麦克风", text: "Hello everyone."),
        ]
        session.translations = [
            Line(time: 1.0, speaker: "系统译文", text: "大家好。"),
            Line(time: 2.0, speaker: "麦克风译文", text: "各位好。"),
        ]
        XCTAssertEqual(session.sourceText, "Bonjour tout le monde.\nHello everyone.")
        XCTAssertFalse(session.sourceText.contains("对方"))
        XCTAssertFalse(session.sourceText.contains("系统"))
        XCTAssertEqual(session.targetText, "大家好。\n各位好。")
        XCTAssertFalse(session.targetText.contains("麦克风"))

        session.settings.translationLineBreaks = false
        XCTAssertEqual(session.targetText, "大家好。    各位好。")

        // 3. Clamped window frame prevents negative-Y off-screen disappearance on resize & disconnected displays.
        let screen = NSRect(x: 0, y: 0, width: 1728, height: 1040)
        let lowSubtitles = NSRect(x: 387, y: 40, width: 1154, height: 190)
        let resized = CaptionMetrics.clampedFrame(lowSubtitles, targetHeight: 725, minWidth: 330, visibleFrame: screen)
        XCTAssertGreaterThanOrEqual(resized.minY, screen.minY + 8)
        XCTAssertLessThanOrEqual(resized.maxY, screen.maxY - 8)
        XCTAssertEqual(resized.height, 725)

        let disconnected = NSRect(x: 3200, y: -400, width: 760, height: 220)
        let recovered = CaptionMetrics.clampedFrame(disconnected, targetHeight: 220, minWidth: 330, visibleFrame: screen)
        XCTAssertTrue(screen.contains(recovered))
    }
    @MainActor func testBuiltInTranslatorPromptsStitchingAndModelStorage() async throws {
        // Settings store this raw value.
        XCTAssertEqual(try JSONDecoder().decode(Translator.self, from: Data("\"内置 Hy-MT3 1.8B\"".utf8)), .hyMT)

        // The prompt follows the source text because Hy-MT is not told the source language.
        XCTAssertTrue(HyMTLocal.systemPrompt(for: "zh-Hans", sourceText: "Bonjour").contains("简体中文"))
        XCTAssertTrue(HyMTLocal.systemPrompt(for: "en", sourceText: "Bonjour").contains("English"))
        XCTAssertTrue(HyMTLocal.systemPrompt(for: "en", sourceText: "今天天气真好。").contains("将以下文本翻译为英语"))
        XCTAssertTrue(HyMTLocal.systemPrompt(for: "en", sourceText: "今日はいい天気ですね。").contains("English"))
        XCTAssertEqual(HyMTLocal.cleanOutput("你好世界<｜hy_place▁holder▁no▁2｜>"), "你好世界")

        // LocalServerHost .translation slot detects & removes model file cleanly.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mm-hymt-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let host = LocalServerHost(baseRoot: tmp)
        let installedBefore = await host.isTranslationModelInstalled(HyMTLocal.spec)
        XCTAssertFalse(installedBefore)
        let dummyURL = await host.translationModelURL(for: HyMTLocal.spec)
        try FileManager.default.createDirectory(at: dummyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 1_100_000).write(to: dummyURL)
        let installedAfter = await host.isTranslationModelInstalled(HyMTLocal.spec)
        XCTAssertTrue(installedAfter)
        try await host.removeTranslationModel(HyMTLocal.spec)
        let installedAfterRemove = await host.isTranslationModelInstalled(HyMTLocal.spec)
        XCTAssertFalse(installedAfterRemove)

        // Captions with .hyMT + stitchSentences stitches mid-sentence chunks into one sentence.
        var s = Settings()
        s.translator = .hyMT
        var seen = [String]()
        var finals = [String]()
        let captions = Captions(
            s,
            output: { text, _, final in if final { finals.append(text) } },
            notice: { XCTFail($0) },
            remote: { text, _ in
                seen.append(text)
                return "译:" + text
            },
            allowOfflineFallback: false,
            stitchSentences: true,
            stitchFlushSeconds: 10
        )
        captions.accept(Line(time: 1.0, speaker: "对方 · 系统", text: "Nous avons déployé davantage", partial: false))
        captions.accept(Line(time: 2.0, speaker: "对方 · 系统", text: "de places d'hébergement.", partial: false))
        await captions.finish()
        XCTAssertEqual(seen, ["Nous avons déployé davantage de places d'hébergement."])
        XCTAssertEqual(finals, ["译:Nous avons déployé davantage de places d'hébergement."])
    }

    func testRAGSidebarVisibilityWhenDisabled() throws {
        var s = Settings()
        XCTAssertFalse(s.ragModuleEnabled)
        XCTAssertTrue(s.showDocumentsWhenRAGDisabled)
        XCTAssertTrue(s.showsDocumentsTab)

        s.showDocumentsWhenRAGDisabled = false
        XCTAssertFalse(s.showsDocumentsTab)

        // Turning RAG back on always restores the Documents tab regardless of the disabled-state preference.
        s.ragModuleEnabled = true
        XCTAssertTrue(s.showsDocumentsTab)

        s.ragModuleEnabled = false
        XCTAssertFalse(s.showsDocumentsTab)
    }
}
