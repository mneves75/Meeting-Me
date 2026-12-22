import AppKit
import SwiftUI
import XCTest

@testable import MeetingMe

@MainActor
final class PanelWindowTests: XCTestCase {
    func testPanelBackgroundAlphaLeavesForegroundIntact() throws {
        _ = NSApplication.shared
        var settings = Settings()
        // Offscreen rendering can differ from the host's NSWorkspace accessibility preferences.
        let environment = EnvironmentValues()
        func render(chat: Double? = nil) throws -> NSBitmapImageRep {
            let surface = Color.red.frame(width: 12, height: 12)
                .modifier(PanelSurface(settings: settings, backgroundOpacity: chat))
                .frame(width: 100, height: 80)
                .environment(\.self, environment)
            let renderer = ImageRenderer(content: surface)
            renderer.scale = 2
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        func alpha(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> CGFloat {
            try XCTUnwrap(image.colorAt(x: x, y: y)).alphaComponent
        }
        let reduced = environment.accessibilityReduceTransparency
        XCTAssertEqual(try alpha(render(), 100, 80), reduced ? 1 : 0.84, accuracy: 0.01)
        for light in [false, true] {
            settings.light = light
            settings.opacity = 0.84
            let chat = try render(chat: 0)
            settings.opacity = 0
            for image in [chat, try render()] {
                if !reduced { XCTAssertEqual(try alpha(image, 0, 80), 0) }
                XCTAssertEqual(try alpha(image, 100, 80), reduced ? 1 : 0)
                XCTAssertEqual(try alpha(image, 100, 36), 1)
            }
        }
    }

    func testActivationAndPanelChromeAcrossWindowTransitions() throws {
        try requireIsolatedStore()
        let app = NSApplication.shared
        let originalPolicy = app.activationPolicy()
        let originalMenu = app.mainMenu
        let windows = Windows()
        let session = windows.session
        let original = session.settings
        defer {
            session.simulate(nil)
            session.settings = original
            app.mainMenu = originalMenu
            app.setActivationPolicy(originalPolicy)
        }
        session.settings.stealth = true
        session.settings.hideDockIcon = true
        session.settings.zeroFocus = true
        session.settings.opacity = 0
        session.settings.subtitles = false
        windows.configureWindows()
        windows.showMain()
        XCTAssertEqual(app.activationPolicy(), .accessory)
        windows.showChat()
        XCTAssertEqual(app.activationPolicy(), .accessory)
        let chat = try visiblePanel()
        XCTAssertTrue(chat.canBecomeKey)
        windows.toggleHidden()
        XCTAssertFalse(chat.isVisible)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        windows.toggleHidden()
        XCTAssertTrue(chat.isVisible)
        windows.closeChat()
        XCTAssertEqual(app.activationPolicy(), .accessory)
        session.simulate(.meeting)
        windows.showOverlay()
        let meeting = try visiblePanel()
        XCTAssertFalse(meeting.canBecomeKey)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        session.settings.subtitles = true
        windows.switchOverlay()
        let captions = try visiblePanel()
        XCTAssertFalse(captions === meeting)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        windows.showChat()
        XCTAssertEqual(app.activationPolicy(), .accessory)
        windows.closeChat()
        XCTAssertTrue(captions.isVisible)
        windows.toggleHidden()
        XCTAssertEqual(app.activationPolicy(), .accessory)
        session.settings.hideDockIcon = false
        XCTAssertEqual(app.activationPolicy(), .regular)
        session.settings.hideDockIcon = true
        XCTAssertEqual(app.activationPolicy(), .accessory)
        session.settings.stealth = false
        XCTAssertEqual(app.activationPolicy(), .regular)
    }

    func testLocalHideShortcutKeepsSharingPrivateUntilLocalRestore() throws {
        try requireIsolatedStore()
        let app = NSApplication.shared
        let originalPolicy = app.activationPolicy()
        let originalMenu = app.mainMenu
        let windows = Windows()
        let session = windows.session
        let original = session.settings
        defer {
            session.simulate(nil)
            session.settings = original
            app.mainMenu = originalMenu
            app.setActivationPolicy(originalPolicy)
        }
        session.settings.stealth = false
        session.settings.hideDockIcon = false
        session.settings.subtitles = false
        windows.configureWindows()
        windows.showMain()
        windows.showChat()
        let chat = try visiblePanel()
        var cancelled = false
        windows.pickChatRegion(onSelect: { _ in XCTFail("Unexpected capture") }, onCancel: { cancelled = true })
        windows.shortcut(1)
        windows.shortcut(1)  // A repeated key-down must not reveal the chat.
        windows.shortcut(1, down: false)
        XCTAssertTrue(cancelled)
        // XCTest does not run NSApplication.run(), so NSApp.hide() cannot complete asynchronously.
        XCTAssertEqual(app.mainMenu?.numberOfItems, 0)
        windows.updateLanguage()
        XCTAssertEqual(app.mainMenu?.numberOfItems, 0)
        XCTAssertFalse(chat.isVisible)
        XCTAssertEqual(app.activationPolicy(), .accessory)
        XCTAssertFalse(windows.applicationShouldHandleReopen(app, hasVisibleWindows: false))
        windows.showMain()
        windows.showChat()
        windows.toggleHidden()
        XCTAssertTrue(windows.isOverlayHidden)
        XCTAssertFalse(app.windows.contains { $0.isVisible && ($0 is FloatingPanel || $0.canBecomeMain) })
        windows.shortcut(1)
        windows.shortcut(1, down: false)
        XCTAssertTrue(chat.isVisible)
        XCTAssertGreaterThan(app.mainMenu?.numberOfItems ?? 0, 0)
        XCTAssertFalse(app.isHidden)
        XCTAssertTrue(chat.canBecomeKey)
        XCTAssertEqual(app.activationPolicy(), .regular)

        session.settings.stealth = true
        XCTAssertEqual(chat.sharingType, .none)
        session.settings.stealth = false
        XCTAssertEqual(chat.sharingType, .readOnly)
        session.simulate(.meeting)
        windows.closeChat()
        let meeting = try visiblePanel()
        windows.shortcut(1)
        windows.shortcut(1, down: false)
        XCTAssertFalse(meeting.isVisible)
        session.settings.subtitles = true
        windows.switchOverlay()
        XCTAssertFalse(app.windows.contains { $0 is FloatingPanel && $0.isVisible })
        windows.shortcut(1)
        windows.shortcut(1, down: false)
        let captions = try visiblePanel()
        XCTAssertFalse(captions === meeting)
        windows.hideBriefly()
        windows.shortcut(1)
        windows.shortcut(1, down: false)
        windows.showOverlay()
        XCTAssertFalse(captions.isVisible)
        session.simulate(nil)
        windows.finishedMeeting()
        XCTAssertTrue(windows.isOverlayHidden)
        XCTAssertFalse(app.windows.contains { $0.isVisible && $0.canBecomeMain })
        windows.shortcut(1)
        windows.shortcut(1, down: false)
        XCTAssertTrue(app.windows.contains { $0.isVisible && $0.canBecomeMain })
        XCTAssertEqual(app.activationPolicy(), .regular)
        windows.toggleHidden()
    }

    /// Random user actions on the real windows, checked against `specs/tla/WindowVisibility.tla`.
    func testAnyOrderOfWindowActionsKeepsTheOverlayAndScreenWatchInAgreement() throws {
        try requireIsolatedStore()
        let app = NSApplication.shared
        let originalPolicy = app.activationPolicy(), originalMenu = app.mainMenu
        let windows = Windows(), session = windows.session
        let original = session.settings
        defer {
            session.simulate(nil)
            session.settings = original
            app.mainMenu = originalMenu
            app.setActivationPolicy(originalPolicy)
        }
        session.settings.subtitles = false
        session.settings.hideSeconds = 60
        windows.configureWindows()
        windows.showMain()
        let actions: [(String, () -> Void)] = [
            ("showMain", windows.showMain), ("showChat", windows.showChat), ("showOverlay", windows.showOverlay),
            ("toggleHidden", windows.toggleHidden), ("hideBriefly", windows.hideBriefly),
            ("shortcut", { windows.shortcut(1); windows.shortcut(1, down: false) }),
            ("start", { session.simulate(.meeting); windows.startedMeeting() }),
            ("stop", {
                guard session.recording else { return }
                session.simulate(nil)
                windows.finishedMeeting()
            }),
        ]
        var rng = SeededRNG(seed: 4_242), path = [String]()
        for _ in 0..<150 {
            let wasHidden = windows.isOverlayHidden
            let (name, run) = actions[rng.int(in: 0..<actions.count)]
            run()
            path = path.suffix(5) + [name]
            if ["start", "stop"].contains(name) && wasHidden {
                XCTAssertTrue(windows.isOverlayHidden, "Only the user may reveal the app: \(path)")
            }
            guard session.recording else { continue }
            let brief = windows.isBrieflyHidden, hidden = windows.isMeetingOverlayHidden || brief
            XCTAssertEqual(session.screenWatchLifecycle.overlayHidden, hidden, "\(path)")
            if hidden { XCTAssertFalse(windows.isOverlayOnScreen, "\(path)") }
            if session.screenWatchLifecycle.overlayHidden != hidden { break }
        }
    }

    private func requireIsolatedStore() throws {
        guard let dir = ProcessInfo.processInfo.environment["MEETING_ME_PREVIEW"] else {
            throw XCTSkip("Set MEETING_ME_PREVIEW to an empty temporary directory")
        }
        let expected = URL(fileURLWithPath: dir).appendingPathComponent("sandbox")
        guard !dir.isEmpty,
            Store.root.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path
        else {
            throw CocoaError(.fileReadNoPermission)
        }
    }

    private func visiblePanel() throws -> FloatingPanel {
        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? FloatingPanel }.first { $0.isVisible })
        XCTAssertFalse(panel.hasShadow)
        XCTAssertFalse(panel.isOpaque)
        XCTAssertEqual(panel.backgroundColor.alphaComponent, 0)
        XCTAssertEqual(panel.alphaValue, 1)
        return panel
    }
}
