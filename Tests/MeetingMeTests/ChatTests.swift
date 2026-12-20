import AppKit
import SwiftUI
import XCTest

@testable import MeetingMe

@MainActor final class ChatTests: XCTestCase {
    private func redPNG() throws -> Data {
        let rep = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 2048, pixelsHigh: 64,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep)).cgContext
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2048, height: 64))
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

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
        XCTAssertEqual(chat.image?.preview.width, 240)
        XCTAssertTrue(chat.canSend)
        chat.send(settings: Settings()) { prompt, image, delta in
            XCTAssertEqual(prompt.user, "Olá\nsegunda linha")
            XCTAssertTrue(prompt.prior.isEmpty)
            XCTAssertEqual(NSBitmapImageRep(data: try XCTUnwrap(image))?.pixelsWide, 1600)
            delta("OK")
            XCTAssertEqual(chat.partial, "OK")
            return "OK"
        }
        chat.send(settings: Settings()) { _, _, _ in
            XCTFail("duplicate"); return ""
        }
        try await settle(chat)
        XCTAssertEqual(chat.history.count, 1)
        XCTAssertNil(chat.image)
        XCTAssertTrue(chat.draft.isEmpty)
        chat.draft = "Continue"
        chat.send(settings: Settings()) { prompt, image, _ in
            XCTAssertEqual(prompt.prior.map(\.text), ["Olá\nsegunda linha", "OK"])
            XCTAssertEqual(prompt.prior.map(\.assistant), [false, true])
            XCTAssertNil(image)
            return "Done"
        }
        try await settle(chat)
        XCTAssertEqual(chat.history.last?.answer, "Done")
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
        chat.send(settings: settings) { prompt, image, _ in
            XCTAssertEqual(prompt.user, "Explique esta imagem.")
            XCTAssertNotNil(image)
            throw Failure("Bearer fake-credential")
        }
        try await settle(chat)
        XCTAssertEqual(chat.error, "Bearer [redacted]")
        XCTAssertTrue(chat.canSend)
        chat.send(settings: settings) { _, _, _ in "  " }
        try await settle(chat)
        XCTAssertNotNil(chat.error)
        XCTAssertTrue(chat.history.isEmpty)
        chat.send(settings: settings) { _, _, _ in "Vermelho" }
        try await settle(chat)
        XCTAssertEqual(chat.history.last?.answer, "Vermelho")
        chat.attach(try redPNG(), lang: .ptBR)
        chat.clear()
        await Task.yield()
        XCTAssertTrue(chat.history.isEmpty)
        XCTAssertNil(chat.image)
        XCTAssertFalse(chat.canSend)
    }

    func testLateResultAfterCancellation() async throws {
        let chat = Chat()
        chat.draft = "First"
        let started = expectation(description: "First request started")
        var late: (@MainActor (String) -> Void)?
        var resume: CheckedContinuation<String, Never>?
        chat.send(settings: Settings()) { _, _, delta in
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
        chat.send(settings: Settings()) { _, _, delta in
            delta("fresh")
            late?("stale")
            XCTAssertEqual(chat.partial, "fresh")
            return "fresh"
        }
        continuation.resume(returning: "stale")
        try await settle(chat)
        XCTAssertEqual(chat.history.map(\.answer), ["fresh"])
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
        func findEditor(_ view: NSView) -> ChatTextView? {
            if let editor = view as? ChatTextView { return editor }
            return view.subviews.lazy.compactMap(findEditor).first
        }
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
