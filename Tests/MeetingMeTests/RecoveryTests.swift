import XCTest

@testable import MeetingMe

final class RecoveryTests: XCTestCase {
    /// A crash right after a paste must not lose it, even when a setting was saved a moment before.
    @MainActor func testDraftIsOnDiskAtOnceAfterASettingChange() throws {
        let session = Session()
        session.settings.opacity = 0.5
        session.draft.context = "Pasted"
        XCTAssertEqual(try Store.load(Meeting.self, Store.draft).context, "Pasted")
        XCTAssertEqual(try Store.settings().opacity, 0.5)
    }

    /// `Session()` persists on every settings change. Before v2.8 that rewrote the developer's real settings.
    func testStorageNeverTouchesTheUsersDocuments() {
        XCTAssertFalse(Store.root.path.hasPrefix(URL.documentsDirectory.path), Store.root.path)
    }

    @MainActor func testRemovingMeetingsFromHistoryTouchesOnlyThoseMeetings() throws {
        let session = Session()
        var kept = Meeting(), removed = Meeting()
        try Store.create(&kept)
        try Store.create(&removed)
        var mismatched = kept
        mismatched.id = UUID()
        session.open(removed)
        session.lines = [Line(time: 1, speaker: "S", text: "shown")]

        session.removeMeetings([removed, mismatched], trashFiles: false)

        let listed = Set(session.archives.map(\.id))
        XCTAssertTrue(listed.contains(kept.id))
        XCTAssertFalse(listed.contains(removed.id))
        XCTAssertNil(session.meeting)
        XCTAssertTrue(session.lines.isEmpty)
        XCTAssertEqual(session.notices.count, 1, "A folder that belongs to another meeting must be reported")
        for item in [kept, removed] {
            XCTAssertEqual(try Store.load(Meeting.self, item.folder.appendingPathComponent("meeting.json")).id, item.id)
        }
    }

    func testConfiguredOrderAlwaysEndsAtApple() {
        var s = Settings()
        for provider in [ASR.google, .groq, .whisper, .soniox] {
            s.asr = provider
            s.backupASR = .qwenLarge
            XCTAssertEqual(s.recognitionOrder, [provider, .qwenLarge, .apple])
            s.backupASR = .apple
            XCTAssertEqual(s.recognitionOrder, [provider, .apple])
        }
        for provider in [ASR.mlx, .nemo, .qwenSmall, .qwenLarge] {
            s.asr = provider
            XCTAssertEqual(s.recognitionOrder, [provider, .apple])
        }
        s.asr = .apple
        XCTAssertEqual(s.recognitionOrder, [.apple])
    }

    func testConfiguredOrderOnMacOS15OmitsAppleSpeech() {
        var s = Settings()
        for provider in [ASR.google, .groq, .whisper, .soniox] {
            s.asr = provider
            s.backupASR = .qwenLarge
            XCTAssertEqual(s.recognitionOrder(supportsAppleSpeech: false), [provider, .qwenLarge])
            s.backupASR = .apple
            XCTAssertEqual(s.recognitionOrder(supportsAppleSpeech: false), [provider])
        }
        for provider in [ASR.mlx, .nemo, .qwenSmall, .qwenLarge] {
            s.asr = provider
            XCTAssertEqual(s.recognitionOrder(supportsAppleSpeech: false), [provider])
        }
    }

    @MainActor func testOnlyErrorsSwitchAndUnfinishedAudioIsReplayed() async throws {
        var s = Settings()
        s.asr = .google
        s.backupASR = .qwenLarge
        s.appleBackupLanguage = "fr-FR"
        let (frames, feed) = AsyncStream<Frame>.makeStream()
        for i in 1...4 { feed.yield(Frame(data: Data(count: 3200), end: Double(i))) }
        feed.finish()
        var results = [String](), warnings = [String]()
        try await Recognition.run(
            frames, s, .mic, { text, _, _ in results.append(text) }, { warnings.append($0) },
            attempt: {
                input, options, source, emit, _ in
                for await frame in input {
                    if options.asr == .google {
                        if frame.end == 1 { emit("first", frame.start, true) }
                        if frame.end == 2 { throw Failure("offline") }
                    } else if options.asr == .qwenLarge {
                        XCTAssertEqual(frame.end, 2)
                        throw Failure("model unavailable")
                    } else {
                        XCTAssertEqual(options.asr, .apple)
                        XCTAssertEqual(options.language(source), "fr-FR")
                        emit(String(Int(frame.end)), frame.start, true)
                    }
                }
            })
        XCTAssertEqual(results, ["first", "2", "3", "4"])
        XCTAssertEqual(warnings.count, 2)
    }

    @MainActor func testSilenceAndSuccessfulEmptyResultsDoNotSwitch() async throws {
        var s = Settings()
        s.asr = .groq
        let (frames, feed) = AsyncStream<Frame>.makeStream()
        feed.yield(Frame(data: Data(count: 3200), end: 90))
        feed.finish()
        try await Recognition.run(
            frames, s, .mic, { _, _, _ in XCTFail() }, { XCTFail($0) },
            attempt: {
                input, options, _, _, committed in
                XCTAssertEqual(options.asr, .groq)
                for await frame in input { committed(frame.end) }
            })
    }

    @MainActor func testDisconnectedSocketHandsOffPendingRead() async throws {
        var s = Settings()
        s.asr = .soniox
        s.backupASR = .apple
        let (frames, feed) = AsyncStream<Frame>.makeStream()
        let listening = expectation(description: "socket started")
        var received = [Double]()
        let task = Task {
            try await Recognition.run(
                frames, s, .mic, { _, time, _ in received.append(time) }, { _ in },
                attempt: {
                    stream, options, _, emit, _ in
                    if options.asr == .soniox {
                        let sender = Task { for await _ in stream {} }
                        try await Task.sleep(for: .milliseconds(30))
                        sender.cancel()
                        listening.fulfill()
                        throw Failure("connection reset")
                    }
                    for await frame in stream { emit("ok", frame.end, true) }
                })
        }
        await fulfillment(of: [listening], timeout: 2)
        feed.yield(Frame(data: Data(count: 3200), end: 1))
        feed.finish()
        try await task.value
        XCTAssertEqual(received, [1])
    }

    @MainActor func testRealQwenAndAppleAutomaticAndRefusedWhisper() async throws {
        guard let path = ProcessInfo.processInfo.environment["MEETING_TEST_PCM"],
            LocalModel.small.installed, LocalModel.large.installed
        else { throw XCTSkip("需要两种 Qwen 和测试语音") }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        for backend in [ASR.qwenSmall, .qwenLarge, .apple, .whisper] {
            var s = Settings()
            s.asr = backend
            s.speech = "auto"
            s.whisper = "http://127.0.0.1:1/inference"
            s.backupASR = .qwenSmall
            let (frames, feed) = AsyncStream<Frame>.makeStream()
            for offset in stride(from: 0, to: data.count, by: 3200) {
                let end = min(data.count, offset + 3200)
                feed.yield(Frame(data: data.subdata(in: offset..<end), end: Double(end) / 32000))
            }
            feed.finish()
            var words = "", errors = [String]()
            try await Recognition.run(
                frames, s, .system, { text, _, final in if final { words += text } }, { errors.append($0) })
            XCTAssertTrue(words.lowercased().contains("project"), backend.rawValue)
            XCTAssertEqual(errors.count, backend == .whisper ? 1 : 0, errors.joined())
            if backend == .whisper { XCTAssertTrue(errors.first?.contains("127.0.0.1:1") == true) }
        }
    }
    @MainActor func testRealWhisperToFailedMLXToApple() async throws {
        guard let path = ProcessInfo.processInfo.environment["MEETING_TEST_PCM"], MLXSpeech.installed else {
            throw XCTSkip("需要本机模型和测试语音")
        }
        var s = Settings()
        s.asr = .whisper
        s.whisper = "http://127.0.0.1:1/inference"
        s.backupASR = .mlx
        s.speech = "invalid-language"
        s.appleBackupLanguage = "en-US"
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let (frames, feed) = AsyncStream<Frame>.makeStream()
        for offset in stride(from: 0, to: data.count, by: 3200) {
            let end = min(data.count, offset + 3200)
            feed.yield(Frame(data: data.subdata(in: offset..<end), end: Double(end) / 32000))
        }
        feed.finish()
        var order = [ASR](), words = ""
        try await Recognition.run(
            frames, s, .mic,
            { text, _, final in
                if final { words += text }
            }, { _ in }, selected: { order.append($0) })
        XCTAssertEqual(order, [.whisper, .mlx, .apple])
        XCTAssertTrue(words.lowercased().contains("project"))
    }
    func testRegionUsesDedicatedPromptAndImage() throws {
        var s = Settings()
        s.prompts[Action.region.rawValue] = "区域任务"
        let prompt = try Prompt(.region, settings: s, meeting: Meeting(), lines: [], history: [], question: "")
        XCTAssertTrue(prompt.user.contains("区域任务"))
        XCTAssertEqual(prompt.messages(Data([42])).last?.image, Data([42]))
    }
}
