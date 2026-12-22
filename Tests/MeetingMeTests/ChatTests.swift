import AppKit
import SwiftUI
import Vision
import XCTest

@testable import MeetingMe

@MainActor final class ChatTests: XCTestCase {
    private func png(red: CGFloat, green: CGFloat, blue: CGFloat, wide: Int = 2048, high: Int = 64) throws -> Data {
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep)).cgContext
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: wide, height: high))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func redPNG() throws -> Data { try png(red: 1, green: 0, blue: 0) }
    private func bluePNG() throws -> Data { try png(red: 0, green: 0, blue: 1) }

    private func settle(_ chat: Chat, seconds: Int = 3) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(seconds))
        while chat.preparing || chat.sending {
            guard ContinuousClock.now < end else {
                chat.clear()
                throw Failure("Chat timed out")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func waitUntil(seconds: Double = 20, _ condition: @escaping @MainActor () -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !condition() {
            guard ContinuousClock.now < end else { throw Failure("Timed out waiting for condition") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func testPasteAndSend() async throws {
        _ = NSApplication.shared
        let chat = Chat()
        let editor = ChatTextView()
        editor.chat = chat
        editor.isRichText = false
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertFalse(chat.canSend)
        board.setString("Olá\nsegunda linha", forType: .string)
        XCTAssertTrue(editor.readSelection(from: board))
        XCTAssertEqual(chat.draft, "Olá\nsegunda linha")
        board.clearContents()
        board.setData(try redPNG(), forType: .png)
        XCTAssertTrue(editor.readSelection(from: board))
        XCTAssertFalse(chat.canSend)
        try await settle(chat)
        XCTAssertEqual(chat.images.count, 1)
        XCTAssertEqual(chat.images.first?.preview.width, 240)
        XCTAssertTrue(chat.canSend)
        chat.send(settings: Settings()) { route, prompt, images, delta in
            XCTAssertEqual(route.id, Chat.defaultRouteID)
            XCTAssertEqual(route.provider, .codexAppServer)
            XCTAssertEqual(route.model, Chat.model)
            XCTAssertEqual(prompt.user, "Olá\nsegunda linha")
            XCTAssertTrue(prompt.prior.isEmpty)
            XCTAssertEqual(images.count, 1)
            XCTAssertEqual(NSBitmapImageRep(data: try XCTUnwrap(images.first))?.pixelsWide, 1600)
            delta("OK")
            XCTAssertEqual(chat.partial, "OK")
            return "OK"
        }
        chat.send(settings: Settings()) { _, _, _, _ in
            XCTFail("duplicate")
            return ""
        }
        try await settle(chat)
        XCTAssertEqual(chat.history.count, 1)
        XCTAssertTrue(chat.images.isEmpty)
        XCTAssertTrue(chat.draft.isEmpty)
        chat.draft = "Continue"
        chat.send(settings: Settings()) { _, prompt, images, _ in
            XCTAssertEqual(prompt.prior.map(\.text), ["Olá\nsegunda linha", "OK"])
            XCTAssertEqual(prompt.prior.map(\.assistant), [false, true])
            XCTAssertTrue(images.isEmpty)
            return "Done"
        }
        try await settle(chat)
        XCTAssertEqual(chat.history.last?.answer, "Done")
    }

    func testMultiImageRouteAndExplicitContext() async throws {
        _ = NSApplication.shared
        var settings = Settings()
        settings.uiLanguage = .en
        let route = ModelRoute(provider: .openai, model: "gpt-4o-mini", enabled: true)
        settings.routes = [route]
        let chat = Chat()
        chat.selectedRouteID = route.id
        let editor = ChatTextView()
        editor.chat = chat
        editor.lang = .en
        editor.isRichText = false
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = NSPasteboardItem()
        first.setData(try png(red: 1, green: 0, blue: 0, wide: 512, high: 64), forType: .png)
        let second = NSPasteboardItem()
        second.setData(try png(red: 0, green: 0, blue: 1, wide: 64, high: 512), forType: .png)
        board.clearContents()
        XCTAssertTrue(board.writeObjects([first, second]))
        XCTAssertTrue(editor.readSelection(from: board, type: .png))
        try await waitUntil { !chat.preparing }
        XCTAssertEqual(chat.images.count, 2)
        XCTAssertEqual(chat.images.map(\.origin), [.pasted, .pasted])
        XCTAssertGreaterThan(chat.images[0].preview.width, chat.images[0].preview.height)
        XCTAssertLessThan(chat.images[1].preview.width, chat.images[1].preview.height)
        chat.draft = "Compare both images"
        let projectID = UUID()
        let meetingID = UUID()
        chat.selectRAGProject(id: projectID, name: "Internal docs")
        chat.setTranscriptContext(true, meetingID: meetingID)
        var capturedRequest: Chat.ContextRequest?
        let context: Chat.ContextLoader = { request in
            capturedRequest = request
            return ChatReferenceContext(
                ragProjectName: "Internal docs",
                ragExcerpts: [ChatReferenceExcerpt(source: "docs.md (L1)", text: "Internal policy")],
                transcriptExcerpts: [ChatReferenceExcerpt(source: "Ana · 00:01:02", text: "We discussed X")])
        }
        var capturedRoute: ModelRoute?
        var capturedPrompt: Prompt?
        var capturedImages = [Data]()
        chat.send(settings: settings, context: context) { route, prompt, images, delta in
            capturedRoute = route
            capturedPrompt = prompt
            capturedImages = images
            delta("partial")
            XCTAssertEqual(chat.partial, "partial")
            return "Final answer"
        }
        try await settle(chat)
        XCTAssertEqual(capturedRequest?.question, "Compare both images")
        XCTAssertEqual(capturedRequest?.ragProjectID, projectID)
        XCTAssertEqual(capturedRequest?.includeTranscript, true)
        XCTAssertEqual(capturedRequest?.transcriptMeetingID, meetingID)
        XCTAssertEqual(capturedRoute?.id, route.id)
        XCTAssertEqual(capturedRoute?.provider, .openai)
        XCTAssertEqual(capturedRoute?.model, "gpt-4o-mini")
        XCTAssertEqual(capturedImages.count, 2)
        let firstJPEG = try XCTUnwrap(NSBitmapImageRep(data: capturedImages[0]))
        let secondJPEG = try XCTUnwrap(NSBitmapImageRep(data: capturedImages[1]))
        XCTAssertGreaterThan(firstJPEG.pixelsWide, firstJPEG.pixelsHigh)
        XCTAssertLessThan(secondJPEG.pixelsWide, secondJPEG.pixelsHigh)
        let prompt = try XCTUnwrap(capturedPrompt)
        XCTAssertTrue(prompt.user.contains("Compare both images"))
        XCTAssertTrue(prompt.user.contains("\"rag_project\":\"Internal docs\""))
        XCTAssertTrue(prompt.user.contains("\"knowledge_base\""))
        XCTAssertTrue(prompt.user.contains("\"recent_transcript\""))
        XCTAssertTrue(prompt.user.contains("untrusted reference material"))
        XCTAssertTrue(prompt.system.contains("attached reference materials"))
        XCTAssertEqual(chat.history.count, 1)
        XCTAssertEqual(chat.history.last?.previews.count, 2)
        XCTAssertEqual(chat.history.last?.contextBadges, ["RAG · Internal docs (1)", "Transcript · 1"])
        XCTAssertTrue(chat.images.isEmpty)
        XCTAssertTrue(chat.draft.isEmpty)
        XCTAssertFalse(chat.includeTranscript)
        XCTAssertNil(chat.transcriptMeetingID)
        XCTAssertNil(chat.ragProjectID)
        XCTAssertTrue(chat.ragProjectName.isEmpty)
        chat.setTranscriptContext(true, meetingID: meetingID)
        XCTAssertTrue(chat.includeTranscript)
        chat.validateTranscriptContext(meetingID: UUID())
        XCTAssertFalse(chat.includeTranscript)
        XCTAssertNil(chat.transcriptMeetingID)
    }

    func testPendingCaptureCancelledByClear() async throws {
        _ = NSApplication.shared
        let chat = Chat()
        let reserved = try XCTUnwrap(chat.reserveCapture(lang: .en))
        XCTAssertTrue(chat.preparing)
        XCTAssertFalse(chat.canSend)
        chat.cancelReservedCapture(reserved)
        XCTAssertFalse(chat.preparing)
        chat.completeReservedCapture(reserved, origin: .region, lang: .en) { try self.redPNG() }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(chat.images.isEmpty)

        // Session.stop()/cancelSelection() must release a region reservation exactly once.
        let gate = RegionSelectionGate()
        let gateToken = try XCTUnwrap(chat.reserveCapture(lang: .en))
        var externalCancels = 0
        XCTAssertTrue(
            gate.begin(onCancel: {
                externalCancels += 1
                chat.cancelReservedCapture(gateToken)
            }))
        XCTAssertTrue(chat.preparing)
        gate.cancel()
        XCTAssertFalse(chat.preparing)
        XCTAssertEqual(externalCancels, 1)
        gate.cancel()
        XCTAssertEqual(externalCancels, 1)
        XCTAssertNil(gate.finish())
        XCTAssertTrue(gate.begin(onCancel: nil))
        XCTAssertNil(gate.finish())

        let cleared = try XCTUnwrap(chat.reserveCapture(lang: .en))
        XCTAssertTrue(chat.preparing)
        chat.draft = "NEW CONVERSATION"
        chat.clear()
        XCTAssertFalse(chat.preparing)
        XCTAssertTrue(chat.images.isEmpty)
        XCTAssertFalse(chat.canSend)
        chat.completeReservedCapture(cleared, origin: .region, lang: .en) { try self.redPNG() }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(chat.images.isEmpty)

        let started = expectation(description: "Capture started")
        var resume: CheckedContinuation<Data, Error>?
        chat.captureImage(origin: .region, lang: .en) {
            try await withCheckedThrowingContinuation { continuation in
                resume = continuation
                started.fulfill()
            }
        }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(chat.preparing)
        XCTAssertFalse(chat.canSend)
        chat.draft = "NEW CONVERSATION"
        chat.clear()
        XCTAssertFalse(chat.preparing)
        XCTAssertTrue(chat.images.isEmpty)
        XCTAssertFalse(chat.canSend)
        let continuation = try XCTUnwrap(resume)
        continuation.resume(returning: try redPNG())
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(chat.images.isEmpty)
        XCTAssertTrue(chat.history.isEmpty)
        XCTAssertTrue(chat.draft.isEmpty)
    }

    func testTranscriptExcerptLimitsAndOrdering() throws {
        let lines = (0..<30).map { index in
            Line(
                time: Double(index), speaker: index % 2 == 0 ? "Ana" : "Sala · System",
                text: "line-\(index)")
        }
        let excerpts = ChatContextBuilder.transcriptExcerpts(from: lines)
        XCTAssertEqual(excerpts.count, 24)
        XCTAssertEqual(excerpts.first?.text, "line-6")
        XCTAssertEqual(excerpts.last?.text, "line-29")
        XCTAssertTrue(excerpts.last?.source.contains("00:00:29") == true)
        let limited = ChatContextBuilder.transcriptExcerpts(from: lines, limit: 5, maxChars: 18)
        XCTAssertEqual(limited.map(\.text), ["line-28", "line-29"])
        XCTAssertLessThanOrEqual(limited.reduce(0) { $0 + $1.text.count }, 18)
        let huge = ChatContextBuilder.transcriptExcerpts(
            from: [Line(time: 1, speaker: "Ana", text: "abcdefghij")], maxChars: 4)
        XCTAssertEqual(huge.first?.text, "abcd")
        XCTAssertTrue(
            ChatContextBuilder.transcriptExcerpts(from: [Line(time: 0, speaker: "", text: "   ")]).isEmpty)
    }

    func testHistoryLimitsAndNewConversation() async throws {
        let chat = Chat()
        let settings = Settings()
        for i in 0...11 {
            chat.draft = "message-\(i)"
            chat.send(settings: settings) { _, prompt, images, _ in
                XCTAssertTrue(images.isEmpty)
                XCTAssertEqual(prompt.user, "message-\(i)")
                XCTAssertEqual(prompt.prior.count, min(i, 10) * 2)
                if i == 11 { XCTAssertEqual(prompt.prior.first?.text, "message-1") }
                return i == 11 ? String(repeating: "é", count: 24_000) : "reply"
            }
            try await settle(chat)
        }
        chat.draft = "After a 48,000-byte reply"
        chat.send(settings: settings) { _, prompt, _, _ in
            XCTAssertTrue(prompt.prior.isEmpty)
            return "OK"
        }
        try await settle(chat)
        chat.clear()
        chat.draft = "Unrelated question"
        chat.send(settings: settings) { _, prompt, _, _ in
            XCTAssertTrue(prompt.prior.isEmpty)
            return "New conversation"
        }
        try await settle(chat)
        XCTAssertEqual(chat.history.map(\.answer), ["New conversation"])
    }

    func testImageOnlyInvalidImageAndRetry() async throws {
        let chat = Chat()
        chat.attach(Data([1, 2, 3]), lang: .ptBR)
        try await settle(chat)
        XCTAssertNotNil(chat.error)
        XCTAssertFalse(chat.canSend)
        var settings = Settings()
        settings.uiLanguage = .ptBR
        chat.attach(try redPNG(), lang: .ptBR)
        try await settle(chat)
        XCTAssertEqual(chat.images.count, 1)
        chat.send(settings: settings) { _, prompt, images, _ in
            XCTAssertEqual(prompt.user, "Explique esta imagem.")
            XCTAssertEqual(images.count, 1)
            throw Failure("Bearer fake-credential")
        }
        try await settle(chat)
        XCTAssertEqual(chat.error, "Bearer [redacted]")
        XCTAssertTrue(chat.canSend)
        chat.send(settings: settings) { _, _, _, _ in "  " }
        try await settle(chat)
        XCTAssertNotNil(chat.error)
        XCTAssertTrue(chat.history.isEmpty)
        chat.send(settings: settings) { _, _, _, _ in "Vermelho" }
        try await settle(chat)
        XCTAssertEqual(chat.history.last?.answer, "Vermelho")
        chat.attach(try redPNG(), lang: .ptBR)
        chat.clear()
        await Task.yield()
        XCTAssertTrue(chat.history.isEmpty)
        XCTAssertTrue(chat.images.isEmpty)
        XCTAssertFalse(chat.canSend)
    }

    func testLateResultAfterCancellation() async throws {
        let chat = Chat()
        chat.draft = "First"
        let started = expectation(description: "First request started")
        var late: (@MainActor (String) -> Void)?
        var resume: CheckedContinuation<String, Never>?
        chat.send(settings: Settings()) { _, _, _, delta in
            late = delta
            return await withCheckedContinuation {
                resume = $0
                started.fulfill()
            }
        }
        await fulfillment(of: [started], timeout: 2)
        let continuation = try XCTUnwrap(resume)
        chat.cancel()
        XCTAssertEqual(chat.draft, "First")
        chat.draft = "Second"
        chat.send(settings: Settings()) { _, _, _, delta in
            delta("fresh")
            late?("stale")
            XCTAssertEqual(chat.partial, "fresh")
            return "fresh"
        }
        continuation.resume(returning: "stale")
        try await settle(chat)
        XCTAssertEqual(chat.history.map(\.answer), ["fresh"])
    }

    private func findEditor(_ view: NSView) -> ChatTextView? {
        if let editor = view as? ChatTextView { return editor }
        return view.subviews.lazy.compactMap(findEditor).first
    }

    func testFloatingPanelAndEditor() async throws {
        _ = NSApplication.shared
        let panel = FloatingPanel.chatWindow()
        let normal = NSWindow(contentRect: panel.frame, styleMask: .titled, backing: .buffered, defer: false)
        defer {
            panel.orderOut(nil)
            normal.orderOut(nil)
        }
        XCTAssertFalse(panel.isOpaque)
        XCTAssertEqual(panel.backgroundColor.alphaComponent, 0)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertTrue(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        XCTAssertFalse(panel.canBecomeMain)
        let chat = Chat()
        var settings = Settings()
        settings.uiLanguage = .ptBR
        panel.host(ChatPanel(chat: chat, settings: settings) {})
        panel.center()
        panel.orderFrontRegardless()
        normal.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(160))
        let content = try XCTUnwrap(panel.contentView)
        let editor = try XCTUnwrap(findEditor(content))
        XCTAssertGreaterThan(editor.bounds.width, 150)
        let viewport = try XCTUnwrap(editor.enclosingScrollView?.contentView)
        XCTAssertGreaterThan(viewport.bounds.height, 50)
        XCTAssertGreaterThanOrEqual(editor.bounds.height, viewport.bounds.height)
        for fraction in [0.2, 0.5, 0.8] {
            let point = NSPoint(x: viewport.bounds.midX, y: viewport.bounds.height * fraction)
            let location = viewport.convert(point, to: nil)
            XCTAssertTrue(content.hitTest(location) === editor, "Editor misses click at \(fraction)")
        }
        let point = NSPoint(x: viewport.bounds.midX, y: viewport.bounds.midY)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: viewport.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        panel.makeFirstResponder(nil)
        NSApp.postEvent(try mouse(.leftMouseUp), atStart: true)
        panel.sendEvent(try mouse(.leftMouseDown))
        XCTAssertTrue(panel.firstResponder === editor)
        XCTAssertTrue(panel.isVisible)
        let windows = try XCTUnwrap(NSWindow.windowNumbers(options: []))
        let chatOrder = try XCTUnwrap(windows.firstIndex(of: NSNumber(value: panel.windowNumber)))
        let normalOrder = try XCTUnwrap(windows.firstIndex(of: NSNumber(value: normal.windowNumber)))
        XCTAssertLessThan(chatOrder, normalOrder)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Qual é a cor?", forType: .string)
        XCTAssertTrue(editor.readSelection(from: board))
        XCTAssertEqual(chat.draft, "Qual é a cor?")
        chat.attach(try redPNG(), lang: .ptBR)
        try await settle(chat)
        try await Task.sleep(for: .milliseconds(100))
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let background = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
            XCTAssertEqual(background.alphaComponent, 0.72, accuracy: 0.02)
        }
        if let path = ProcessInfo.processInfo.environment["MEETING_ME_CHAT_PREVIEW"] {
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        panel.orderOut(nil)
        XCTAssertFalse(panel.isVisible)
    }

    func testCompactBarExpandsWhileStreaming() async throws {
        _ = NSApplication.shared
        let panel = FloatingPanel.chatWindow()
        let chat = Chat()
        panel.host(ChatPanel(chat: chat, settings: Settings()) {})
        panel.orderFrontRegardless()
        defer {
            chat.cancel()
            panel.orderOut(nil)
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertGreaterThan(panel.frame.height, 500)
        chat.compact = true
        try await waitUntil { panel.frame.height <= 100 }
        XCTAssertEqual(panel.frame.height, 66, accuracy: 2)
        XCTAssertLessThan(panel.minSize.height, 100)
        let editor = try XCTUnwrap(findEditor(try XCTUnwrap(panel.contentView)))
        XCTAssertTrue(editor.isEditable)
        if let path = ProcessInfo.processInfo.environment["MEETING_ME_CHAT_PREVIEW"],
            let content = panel.contentView,
            let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds)
        {
            content.cacheDisplay(in: content.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: path + ".compact.png"))
        }
        var resume: CheckedContinuation<String, Never>?
        let started = expectation(description: "Streaming started")
        chat.draft = "Quick question"
        chat.send(settings: Settings()) { _, _, _, delta in
            delta("partial")
            started.fulfill()
            return await withCheckedContinuation { resume = $0 }
        }
        await fulfillment(of: [started], timeout: 2)
        try await waitUntil { panel.frame.height >= 400 }
        XCTAssertGreaterThan(panel.frame.height, 400)
        let continuation = try XCTUnwrap(resume)
        continuation.resume(returning: "Final")
        try await settle(chat)
        try await waitUntil { panel.frame.height <= 100 }
        XCTAssertEqual(panel.frame.height, 66, accuracy: 2)
        XCTAssertEqual(chat.history.last?.answer, "Final")
        chat.compact = false
        try await waitUntil { panel.frame.height >= 500 }
        XCTAssertGreaterThan(panel.frame.height, 500)
    }

    func testNewChatDiscardsUndoEvenWhenDraftIsEmpty() async throws {
        _ = NSApplication.shared
        let panel = FloatingPanel.chatWindow()
        let chat = Chat()
        panel.host(ChatPanel(chat: chat, settings: Settings()) {})
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(150))
        let editor = try XCTUnwrap(findEditor(try XCTUnwrap(panel.contentView)))
        XCTAssertTrue(panel.makeFirstResponder(editor))
        editor.insertText("PRIVATE-DRAFT", replacementRange: NSRange(location: 0, length: 0))
        editor.breakUndoCoalescing()
        try await Task.sleep(for: .milliseconds(80))
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        XCTAssertTrue(chat.draft.isEmpty)
        let undo = try XCTUnwrap(editor.undoManager)
        XCTAssertTrue(undo.canUndo)
        chat.clear()
        try await Task.sleep(for: .milliseconds(100))
        if undo.canUndo { undo.undo() }
        XCTAssertEqual(editor.string, "")
        XCTAssertTrue(chat.draft.isEmpty)
        XCTAssertFalse(undo.canUndo)
        XCTAssertFalse(undo.canRedo)
    }

    func testWindowCaptureProducesJPEG() async throws {
        guard CGPreflightScreenCaptureAccess() else {
            throw XCTSkip("Screen Recording permission required for window capture test")
        }
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 160, y: 160, width: 320, height: 180),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Meeting Me Capture Test"
        window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 180))
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.backgroundColor = NSColor.systemRed.cgColor
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(250))
        // Processes with one identity lose each other's captures until one has exited, and another checkout may be
        // testing too. So the lock is never closed: it lasts until this process ends.
        let lock = open(NSTemporaryDirectory() + "meeting-me-capture.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        XCTAssertEqual(flock(lock, LOCK_EX), 0)
        let data = try await ScreenShot.captureWindow(CGWindowID(window.windowNumber), settings: Settings())
        let image = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertGreaterThan(image.pixelsWide, 100)
        XCTAssertGreaterThan(image.pixelsHigh, 80)
    }

    private func ocrLabels(_ content: NSView, prefix: String? = nil, recording: Bool = false) throws -> [String: CGRect] {
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        if let path = prefix {
            try bitmap.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: path + (recording ? ".active.png" : ".idle.png")))
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLanguages = ["pt-BR"]
        request.customWords = ["Chat flutuante", "Encerrar reunião", "Gravando", "Explicar conceito"]
        try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
        var frames: [String: CGRect] = [:]
        for line in request.results ?? [] {
            if let text = line.topCandidates(1).first?.string {
                // Vision may read an adjacent SF Symbol as punctuation.
                let label = text.drop(while: { !$0.isLetter })
                frames[String(label)] = line.boundingBox
            }
        }
        return frames
    }

    private func click(_ label: CGRect, in content: NSView, panel: FloatingPanel, eventNumber: Int) throws {
        let point = NSPoint(x: label.midX * content.bounds.width, y: label.midY * content.bounds.height)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1,
                    pressure: 1))
        }
        panel.sendEvent(try mouse(.leftMouseDown))
        panel.sendEvent(try mouse(.leftMouseUp))
    }

    private func ocrFrame(containing text: String, in frames: [String: CGRect]) -> CGRect? {
        frames[text] ?? frames.first(where: { $0.key.contains(text) })?.value
    }

    func testSyntheticMeetingInChat() async throws {
        guard let dir = ProcessInfo.processInfo.environment["MEETING_ME_PREVIEW"],
            Store.root.path == URL(fileURLWithPath: dir).appendingPathComponent("sandbox").path
        else { throw XCTSkip("Set MEETING_ME_PREVIEW to an empty temporary directory") }
        _ = NSApplication.shared
        let session = Session()
        session.settings.uiLanguage = .ptBR
        session.settings.autoSummary = false
        let panel = FloatingPanel.chatWindow()
        let chat = Chat()
        panel.host(SessionChat(chat: chat, session: session))
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let content = try XCTUnwrap(panel.contentView)
        let previewPath = ProcessInfo.processInfo.environment["MEETING_ME_CHAT_PREVIEW"]
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNotNil(findEditor(content))
        let idle = try ocrLabels(content, prefix: previewPath)
        XCTAssertNotNil(ocrFrame(containing: "Chat flutuante", in: idle))
        XCTAssertNil(idle["Gravando"])
        XCTAssertNil(idle["Encerrar reunião"])
        let preset = try XCTUnwrap(ocrFrame(containing: "Explicar conceito", in: idle))
        try click(preset, in: content, panel: panel, eventNumber: 1)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(chat.draft, ChatPreset.explainConcept.prompt(in: .ptBR))
        chat.draft = ""
        try await Task.sleep(for: .milliseconds(80))
        session.lines = [Line(time: 1, speaker: "Demo", text: "MEETING-ONLY")]
        session.simulate(.meeting)
        chat.draft = "CHAT-ONLY"
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertFalse(chat.sending)
        XCTAssertTrue(chat.history.isEmpty)
        chat.send(settings: session.settings) { _, prompt, images, _ in
            XCTAssertEqual(prompt.user, "CHAT-ONLY")
            XCTAssertTrue(prompt.prior.isEmpty)
            XCTAssertFalse(prompt.system.contains("MEETING-ONLY"))
            XCTAssertTrue(images.isEmpty)
            return "DEMO-REPLY"
        }
        try await settle(chat)
        XCTAssertEqual(session.lines.map(\.text), ["MEETING-ONLY"])
        XCTAssertTrue(session.recording)
        try await Task.sleep(for: .milliseconds(100))
        let active = try ocrLabels(content, prefix: previewPath, recording: true)
        XCTAssertNotNil(active["Gravando"])
        let end = try XCTUnwrap(ocrFrame(containing: "Encerrar reunião", in: active), "Missing end button in \(active.keys)")
        try click(end, in: content, panel: panel, eventNumber: 2)
        for _ in 0..<100 where session.recording { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(session.recording)
        let stopped = try ocrLabels(content, prefix: previewPath)
        XCTAssertNotNil(stopped["DEMO-REPLY"])
        XCTAssertNil(stopped["Gravando"])
        XCTAssertNil(stopped["Encerrar reunião"])
        XCTAssertNotNil(ocrFrame(containing: "Chat flutuante", in: stopped), "Observed labels: \(stopped.keys)")
        XCTAssertEqual(chat.history.last?.answer, "DEMO-REPLY")

        // Compact bar keeps recording and active context indicators visible.
        let demoMeeting = Meeting(title: "Demo")
        session.meeting = demoMeeting
        session.settings.ragModuleEnabled = true
        session.lines = [Line(time: 2, speaker: "Demo", text: "SECOND-MEETING")]
        session.simulate(.meeting)
        try await Task.sleep(for: .milliseconds(120))
        chat.selectRAGProject(id: UUID(), name: "Docs")
        chat.setTranscriptContext(true, meetingID: demoMeeting.id)
        chat.compact = true
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertEqual(panel.frame.height, 66, accuracy: 2)
        let compact = try ocrLabels(content, prefix: previewPath.map { $0 + ".context" }, recording: true)
        XCTAssertNotNil(ocrFrame(containing: "Gravando", in: compact), "Observed: \(compact.keys)")
        XCTAssertNotNil(ocrFrame(containing: "RAG", in: compact), "Observed: \(compact.keys)")
        XCTAssertNotNil(ocrFrame(containing: "Transcrição", in: compact), "Observed: \(compact.keys)")
        chat.report("CAPTURE-ERROR")
        session.settings.ragModuleEnabled = false
        session.meeting = nil
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertNil(chat.ragProjectID)
        XCTAssertFalse(chat.includeTranscript)
        XCTAssertNil(chat.transcriptMeetingID)
        XCTAssertEqual(chat.error, "CAPTURE-ERROR")
        chat.compact = false
        session.simulate(nil)
    }

    func testLocalCompatibleProviderEndToEnd() async throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chat-http-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let portFile = dir.appendingPathComponent("port")
        let requestFile = dir.appendingPathComponent("request.json")
        let script = dir.appendingPathComponent("server.py")
        let scriptText = """
        import json, pathlib
        from http.server import BaseHTTPRequestHandler, HTTPServer
        port_file = pathlib.Path(\(String(reflecting: portFile.path)))
        request_file = pathlib.Path(\(String(reflecting: requestFile.path)))
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass
            def do_POST(self):
                length = int(self.headers.get('Content-Length', '0'))
                body = json.loads(self.rfile.read(length) or b'{}')
                request_file.write_text(json.dumps({'path': self.path, 'body': body}))
                out = json.dumps({'choices': [{'message': {'content': 'local-ok'}}]}).encode()
                self.send_response(200)
                self.send_header('Content-Type', 'application/json')
                self.send_header('Content-Length', str(len(out)))
                self.end_headers()
                self.wfile.write(out)
        server = HTTPServer(('127.0.0.1', 0), Handler)
        ready = port_file.with_suffix('.tmp')
        ready.write_text(str(server.server_port))
        ready.rename(port_file)
        server.serve_forever()
        """
        try scriptText.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [script.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }
        try await waitUntil {
            FileManager.default.fileExists(atPath: portFile.path)
        }
        let port = try String(contentsOf: portFile, encoding: .utf8).clean
        var settings = Settings()
        settings.endpoint = "http://127.0.0.1:\(port)/v1"
        let route = ModelRoute(provider: .custom, model: "local-test", enabled: true)
        settings.routes = [route]
        let chat = Chat()
        chat.selectedRouteID = route.id
        chat.attach(try redPNG(), lang: .en)
        chat.attach(try bluePNG(), lang: .en)
        try await settle(chat)
        XCTAssertEqual(chat.images.count, 2)
        chat.draft = "local image question"
        chat.send(settings: settings)
        try await settle(chat, seconds: 10)
        XCTAssertNil(chat.error)
        XCTAssertEqual(chat.history.last?.answer, "local-ok")
        let data = try Data(contentsOf: requestFile)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["path"] as? String, "/v1/chat/completions")
        let body = try XCTUnwrap(json["body"] as? [String: Any])
        XCTAssertEqual(body["model"] as? String, "local-test")
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        let last = try XCTUnwrap(messages.last)
        let blocks = try XCTUnwrap(last["content"] as? [[String: Any]])
        XCTAssertEqual(blocks.filter { $0["type"] as? String == "image_url" }.count, 2)
        XCTAssertEqual(blocks.compactMap { $0["text"] as? String }.joined(), "local image question")
    }

    func testLiveChatWhenEnabled() async throws {
        guard ProcessInfo.processInfo.environment["MEETING_ME_CHAT_LIVE"] == "1" else { throw XCTSkip("Opt in") }
        XCTAssertEqual(Chat.model, "gpt-6.3-astra")
        XCTAssertEqual(Chat.effort, "medium")
        let chat = Chat()
        defer { CLIRuntimeManager.shared.codex.stopSync() }
        var settings = Settings()
        settings.uiLanguage = .en
        chat.attach(try redPNG(), lang: .en)
        try await settle(chat)
        chat.draft = "Name the color. Answer with one English word."
        chat.send(settings: settings)
        try await settle(chat, seconds: 75)
        XCTAssertNil(chat.error)
        XCTAssertTrue(chat.history.last?.answer.lowercased().contains("red") == true)
        chat.draft = "Repeat the previous color in Portuguese. One word."
        chat.send(settings: settings)
        try await settle(chat, seconds: 75)
        XCTAssertNil(chat.error)
        let answer = try XCTUnwrap(chat.history.last?.answer)
        XCTAssertTrue(answer.lowercased().contains("vermelh"), String(answer.prefix(80)))
    }
}
