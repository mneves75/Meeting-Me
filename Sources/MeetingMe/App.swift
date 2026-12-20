import Carbon.HIToolbox
import SwiftUI

#if DEBUG
    import AVFoundation
    import MeetingMeRAG
    import ScreenCaptureKit
#endif

@main struct MeetingMeApp {
    @MainActor static func main() {
        // A failed optional model worker must surface as a write error.
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let windows = Windows()
        app.delegate = windows
        withExtendedLifetime(windows) { app.run() }
    }
}
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
final class FloatingPanel: NSPanel {
    convenience init(width: CGFloat, height: CGFloat, title: String) {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    var allowsKeyFocus: Bool = true
    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }
    // A hosting view installed as the window root resets AppKit's size limits
    // during layout. Keep the frame under AppKit control across caption updates.
    func host<Content: View>(_ content: Content) {
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        let host = FirstMouseHostingView(rootView: content)
        host.sizingOptions = []
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        contentView = container
    }
}
@MainActor final class RegionSelectionGate {
    private var active = false
    private var cancelHandler: (() -> Void)?

    func begin(onCancel: (() -> Void)?) -> Bool {
        if active {
            onCancel?()
            return false
        }
        active = true
        cancelHandler = onCancel
        return true
    }

    func finish() -> (() -> Void)? {
        guard active else { return nil }
        active = false
        let handler = cancelHandler
        cancelHandler = nil
        return handler
    }

    func cancel() {
        guard active else { return }
        active = false
        let handler = cancelHandler
        cancelHandler = nil
        handler?()
    }
}

@MainActor final class Windows: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let session = Session()
    private var main: NSWindow!, panel: FloatingPanel!, status: NSStatusItem!
    private let chat = Chat()
    private var chatPanel: FloatingPanel?
    private var chatMode = false
    private var protection: Timer?
    let keys = HotKeys()
    private var holdOriginal: Bool?
    private var holdTimer: Timer?
    private enum PanelPopover { case settings, models, rag, screenWatch }
    private var panelMenu: FloatingPanel?
    private var panelPopoverKind: PanelPopover?
    private weak var panelMenuAnchor: NSWindow?
    private var menuMonitors = [Any]()
    private var selection = [FloatingPanel]()
    private let regionSelection = RegionSelectionGate()
    private var passItem: NSMenuItem?
    var panelDisplay: UInt32 { current.screen?.displayID ?? CGMainDisplayID() }
    private enum Visibility { case visible, hidden, sharingLock }
    private var visibility = Visibility.visible
    private var hideKeyDown = false
    private var hidden: Bool { visibility != .visible }
    var sharingLocked: Bool { visibility == .sharingLock }
    var isOverlayHidden: Bool { hidden }
    var isMeetingOverlayHidden: Bool { hidden || chatMode }
    private var subtitles: FloatingPanel!
    private var temporary: Task<Void, Never>?
    private var displayEpoch = UUID()
    private var expandedHeight: CGFloat = 520
    private var wasCollapsed = false
    private var current: FloatingPanel { session.settings.subtitles ? subtitles : panel }
    private var watchers = [NSObjectProtocol]()
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
            if AudioCheck.enabled {
                NSApp.setActivationPolicy(.accessory)
                Task {
                    await AudioCheck.run(session); NSApp.terminate(nil)
                }
                return
            }
            if let smokePath = ProcessInfo.processInfo.environment["MEETING_ME_COMPANION_SMOKE"] {
                NSApp.setActivationPolicy(.accessory)
                startCompanionSmoke(infoPath: smokePath)
                return
            }
        #endif
        configureWindows()
        registerShortcuts()
        showMain()
        observeWindowChanges()
        scheduleLaunchTasks()
    }

    func configureWindows() {
        session.windows = self
        syncActivationPolicy()
        main = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 700),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        main.title = "Meeting Me"; main.titleVisibility = .hidden; main.titlebarAppearsTransparent = true
        main.isReleasedWhenClosed = false; main.delegate = self
        main.contentView = NSHostingView(rootView: Dashboard(s: session))
        main.minSize = NSSize(width: 850, height: 610); main.center(); main.setFrameAutosaveName("MeetingMeMain")
        panel = FloatingPanel(width: 680, height: 450, title: "Meeting Me")
        panel.allowsKeyFocus = !session.settings.zeroFocus
        panel.isMovableByWindowBackground = false; panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior.formUnion([.ignoresCycle, .transient])
        panel.host(Overlay(s: session))
        panel.minSize = NSSize(width: 620, height: 330); panel.center();
        panel.setFrameAutosaveName("MeetingMePanel")
        subtitles = FloatingPanel(width: 760, height: 190, title: L10n.subtitlesWindowTitle(in: session.lang))
        subtitles.allowsKeyFocus = !session.settings.zeroFocus
        subtitles.collectionBehavior = panel.collectionBehavior; subtitles.isExcludedFromWindowsMenu = true
        subtitles.host(SubtitleOverlay(s: session))
        subtitles.minSize = NSSize(width: 330, height: 90); subtitles.center();
        subtitles.setFrameAutosaveName("MeetingMeSubtitles")
        makeMenu()
        privacy()
    }

    private func observeWindowChanges() {
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            watchers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] notification in
                    MainActor.assumeIsolated {
                        guard let self, self.panelMenu != nil,
                            let anchor = self.panelMenuAnchor,
                            notification.object as? NSWindow === anchor
                        else { return }
                        self.positionPanelMenu()
                    }
                })
        }
        watchers.append(
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.endHold(); self?.closePanelMenu()
                }
            })
        for name in [
            NSApplication.didBecomeActiveNotification, NSApplication.didChangeScreenParametersNotification,
            NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
            NSWindow.didDeminiaturizeNotification, NSWindow.didChangeScreenNotification,
            NSWindow.willBeginSheetNotification, NSWindow.didChangeOcclusionStateNotification,
        ] {
            watchers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] notification in
                    MainActor.assumeIsolated {
                        if notification.name == NSWindow.didChangeOcclusionStateNotification,
                            self?.sharingLocked != true
                        {
                            return
                        }
                        if let host = notification.object as? NSWindow,
                            let sheet = host.attachedSheet,
                            self?.session.settings.stealth == true
                        {
                            sheet.title = ""
                            sheet.sharingType = .none
                            sheet.isExcludedFromWindowsMenu = true
                            sheet.collectionBehavior.insert([.transient, .ignoresCycle])
                        }
                        self?.protect()
                    }
                })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            watchers.append(
                NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
                    [weak self] _ in
                    MainActor.assumeIsolated { self?.protect() }
                })
        }
        protection = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                if let self, self.sharingLocked || self.session.settings.stealth { self.protect() }
            }
        }
        if let protection { RunLoop.main.add(protection, forMode: .common) }
    }

    private func scheduleLaunchTasks() {
        #if DEBUG
            let isAutomatedCapture =
                ProcessInfo.processInfo.environment["MEETING_ME_PREVIEW"] != nil
                || ProcessInfo.processInfo.environment["MEETING_ME_SHOWCASE"] != nil
        #else
            let isAutomatedCapture = false
        #endif
        if session.settings.autoCheckUpdates && !isAutomatedCapture {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard let self, !self.session.recording else { return }
                await self.session.updater.checkForUpdates(manual: false)
            }
        }
        #if DEBUG
            if let dir = ProcessInfo.processInfo.environment["MEETING_ME_PREVIEW"] {
                Task { await renderPreview(dir) }
            } else if let dir = ProcessInfo.processInfo.environment["MEETING_ME_SHOWCASE"] {
                Task { await renderShowcase(dir) }
            }
        #endif
    }
    func updateIcon() {
        let icon = session.settings.stealth ? session.settings.stealthIcon : session.settings.normalIcon
        let resourceName = (icon == .meeting && !session.settings.stealth) ? "AppIcon" : "Launch"
        if let url = Bundle.main.url(forResource: resourceName, withExtension: "icns") {
            NSApp.applicationIconImage = NSImage(contentsOf: url)
        }
    }
    private func syncActivationPolicy() {
        // Dock membership is app-wide, including while a keyboard editor has focus.
        let hideDock = sharingLocked || (session.settings.stealth && session.settings.hideDockIcon)
        let desired: NSApplication.ActivationPolicy = hideDock ? .accessory : .regular
        if NSApp.activationPolicy() != desired {
            NSApp.setActivationPolicy(desired)
        }
    }
    private func applyWindowMetadata() {
        let on = session.settings.stealth
        main?.title = on ? "" : "Meeting Me"
        panel?.title = on ? "" : "Meeting Me"
        subtitles?.title = on ? "" : L10n.subtitlesWindowTitle(in: session.lang)
    }
    func privacy() {
        let on = session.settings.stealth
        status.isVisible = !on && !sharingLocked
        updateIcon()
        applyWindowMetadata()
        main.collectionBehavior = on ? [.transient, .ignoresCycle] : []
        main.isExcludedFromWindowsMenu = on
        syncActivationPolicy()
        protect()
    }
    private func orderOutWindows() {
        if let picker = NSApp.modalWindow as? NSSavePanel { picker.cancel(nil) }
        for window in NSApp.windows where (window.isVisible || window.isMiniaturized) && window.sheetParent == nil {
            if NSStringFromClass(type(of: window)).contains("StatusBar") { continue }
            window.orderOut(nil)
        }
    }

    private func protect() {
        if sharingLocked {
            orderOutWindows()
            return
        }
        let stealth = session.settings.stealth
        let allowKey = !session.settings.zeroFocus
        if status != nil && status.isVisible == stealth { status.isVisible = !stealth }
        // Reapply even if AppKit still reports .none. Activation, display and
        // Space transitions can invalidate the compositor's previous setting.
        for window in NSApp.windows {
            if window === chatPanel {
                window.sharingType = stealth ? .none : .readOnly
                continue
            }
            if NSStringFromClass(type(of: window)).contains("StatusBar") { continue }
            if stealth || window === panelMenu || selection.contains(where: { $0 === window }) {
                window.sharingType = .none
                if stealth {
                    window.isExcludedFromWindowsMenu = true
                    if window !== panel && window !== subtitles && window !== panelMenu
                        && !selection.contains(where: { $0 === window })
                    {
                        window.collectionBehavior.insert([.transient, .ignoresCycle])
                    }
                }
                if let sheet = window.attachedSheet, stealth {
                    sheet.title = ""
                    sheet.sharingType = .none
                    sheet.isExcludedFromWindowsMenu = true
                    sheet.collectionBehavior.insert([.transient, .ignoresCycle])
                }
            } else if window === main || window === panel || window === subtitles {
                window.sharingType = .readOnly
            }
        }
        for window in [panel, subtitles].compactMap({ $0 }) {
            window.ignoresMouseEvents = session.passThrough
            applyKeyFocusPolicy(window, allowKey: allowKey)
        }
        if let menu = panelMenu {
            applyKeyFocusPolicy(menu, allowKey: allowKey)
        }
    }
    private func applyKeyFocusPolicy(_ window: FloatingPanel, allowKey: Bool) {
        window.allowsKeyFocus = allowKey
        if !allowKey && window.isKeyWindow {
            let wasVisible = window.isVisible
            window.makeFirstResponder(nil)
            if wasVisible {
                // AppKit's resignKey() alone does not drop key status; cycling ordering yields WindowServer focus.
                window.orderOut(nil)
                window.orderFrontRegardless()
            }
        }
    }
    private func invalidateReveal() {
        temporary?.cancel(); temporary = nil; displayEpoch = UUID()
    }
    private func targetVisibleFrame(for window: NSWindow, preferredScreen: NSScreen? = nil) -> NSRect? {
        if let screen = window.screen, window.frame.intersects(screen.visibleFrame) {
            return screen.visibleFrame
        }
        if let matching = NSScreen.screens.first(where: { window.frame.intersects($0.visibleFrame) }) {
            return matching.visibleFrame
        }
        return (preferredScreen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
    }
    private func clampWindowOnScreen(_ window: NSWindow, minWidth: CGFloat? = nil, preferredScreen: NSScreen? = nil) {
        guard let visible = targetVisibleFrame(for: window, preferredScreen: preferredScreen) else { return }
        let clamped = CaptionMetrics.clampedFrame(
            window.frame,
            targetHeight: nil,
            minWidth: minWidth ?? max(330, window.minSize.width),
            visibleFrame: visible)
        if clamped != window.frame {
            window.setFrame(clamped, display: true)
        }
    }
    @objc func showChat() {
        guard !sharingLocked else { return }
        closePanelMenu()
        invalidateReveal()
        if session.preview { Task { await session.stop() } }
        visibility = .visible
        chatMode = true
        panel.orderOut(nil)
        subtitles.orderOut(nil)
        if session.recording { session.handleOverlayVisibilityChanged(hidden: true) }
        let window = chatPanel ?? FloatingPanel.chatWindow()
        if chatPanel == nil {
            chatPanel = window
            window.host(SessionChat(chat: chat, session: session))
            window.center()
            window.setFrameAutosaveName("MeetingMeChat")
        }
        clampWindowOnScreen(window, minWidth: window.minSize.width)
        window.sharingType = session.settings.stealth ? .none : .readOnly
        window.orderFrontRegardless()
        main.orderOut(nil)
        session.publishCompanionState()
    }

    func closeChat() {
        if session.recording { showOverlay() } else { showMain() }
    }

    @objc func showMain() {
        guard !sharingLocked else { return }
        if chatMode && session.recording {
            session.handleOverlayVisibilityChanged(hidden: false)
        }
        chatMode = false
        chatPanel?.orderOut(nil)
        closePanelMenu()
        invalidateReveal(); visibility = .visible
        if !session.recording { panel.orderOut(nil); subtitles.orderOut(nil) }
        if main.isMiniaturized { main.deminiaturize(nil) }
        clampWindowOnScreen(main, minWidth: main.minSize.width, preferredScreen: main.screen ?? NSScreen.main)
        protect(); main.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); protect()
        session.publishCompanionState()
    }
    func finishedMeeting(autoStopped: Bool = false) {
        closePanelMenu()
        if chatMode { return }
        let stayHidden = hidden || (autoStopped && session.settings.stealth)
        invalidateReveal(); panel.orderOut(nil); subtitles.orderOut(nil)
        if stayHidden {
            if !main.isVisible && !sharingLocked { visibility = .hidden }
            protect()
        } else {
            showMain()
        }
    }
    @objc func showOverlay() {
        guard !sharingLocked else { return }
        closePanelMenu()
        guard session.recording else { showMain(); return }
        chatMode = false
        chatPanel?.orderOut(nil)
        invalidateReveal(); visibility = .visible
        let target = current
        let other: FloatingPanel = session.settings.subtitles ? panel : subtitles
        let preferredScreen = (other.isVisible ? other.screen : nil) ?? target.screen ?? main.screen ?? NSScreen.main
        sizePanels(preferredScreen: preferredScreen)
        clampWindowOnScreen(target, minWidth: target.minSize.width, preferredScreen: preferredScreen)
        protect()
        target.level = .floating
        target.orderFrontRegardless()
        protect()
        other.orderOut(nil)
        main.orderOut(nil)
        session.handleOverlayVisibilityChanged(hidden: false)
        session.publishCompanionState()
    }
    func switchOverlay() {
        closePanelMenu()
        guard session.recording else { return }
        guard !hidden, !chatMode, temporary == nil, selection.isEmpty else {
            panel.orderOut(nil); subtitles.orderOut(nil)
            return
        }
        showOverlay()
    }
    @objc func toggleHidden() {
        guard !sharingLocked else { return }
        toggleVisibility(localShortcut: false)
    }

    private func toggleVisibility(localShortcut: Bool) {
        closePanelMenu()
        invalidateReveal()
        if hidden {
            if sharingLocked {
                visibility = .visible
                rebuildMenus()
                NSApp.unhideWithoutActivation()
                privacy()
                registerShortcuts()
            }
            if chatMode { showChat() } else if session.recording { showOverlay() } else { showMain() }
            NSApp.modalWindow?.makeKeyAndOrderFront(nil)
            return
        }

        // Set this before cancelling the picker, whose dismissal can otherwise restore the overlay.
        visibility = localShortcut ? .sharingLock : .hidden
        endHold()
        cancelSelection()
        orderOutWindows()
        if sharingLocked {
            NSApp.mainMenu = NSMenu()
            NSApp.hide(nil)
            privacy()
        }
        session.handleOverlayVisibilityChanged(hidden: true)
        session.publishCompanionState()
    }
    @objc func hideBriefly() {
        guard session.recording, !hidden, selection.isEmpty, current.isVisible || temporary != nil else { return }
        closePanelMenu(); invalidateReveal()
        let token = displayEpoch, seconds = session.settings.hideSeconds
        current.orderOut(nil)
        session.handleOverlayVisibilityChanged(hidden: true)
        session.publishCompanionState()
        temporary = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.displayEpoch == token, self.session.recording, !self.hidden
            else { return }
            self.temporary = nil
            self.protect(); self.current.orderFrontRegardless(); self.protect()
            self.session.handleOverlayVisibilityChanged(hidden: false)
            self.session.publishCompanionState()
        }
    }
    @objc func restorePrivacy() {
        guard !sharingLocked else { return }
        closePanelMenu()
        // Remap only windows that are already visible. Never reveal a hidden panel.
        let visible = [main, panel, subtitles].compactMap { $0 }.filter { $0.isVisible }
        visible.forEach { $0.orderOut(nil) }
        privacy()
        visible.forEach { $0.orderFrontRegardless() }
        protect()
        session.flash(tr(
            "已重新应用窗口保护。请在共享接收端核对。",
            en: "Window protection reapplied. Please verify from the receiving side.",
            fr: "Protection de fenêtre réappliquée. Vérifie côté destinataire.",
            es: "Protección de ventana reaplicada. Verifica desde el lado receptor.",
            in: session.lang))
    }
    func sizePanels(preferredScreen: NSScreen? = nil) {
        guard let panel, let subtitles else { return }
        let banners = CGFloat((session.offerMicSwitch ? 37 : 0) + (session.autoStopRemaining != nil ? 37 : 0))
        let panelH = CaptionMetrics.height(session.settings, subtitles: false) + banners
        let subtitleH = CaptionMetrics.height(session.settings, subtitles: true) + banners
        func resize(_ w: NSWindow, _ height: CGFloat, _ minWidth: CGFloat, _ fixed: Bool, minBody: CGFloat) {
            w.minSize = NSSize(width: minWidth, height: 1)
            w.maxSize = NSSize(width: 10000, height: 10000)
            let frame: NSRect
            if let visible = targetVisibleFrame(for: w, preferredScreen: preferredScreen) {
                frame = CaptionMetrics.clampedFrame(
                    w.frame, targetHeight: height, minWidth: minWidth, visibleFrame: visible)
            } else {
                var fallback = w.frame
                let top = fallback.maxY
                fallback.size.width = max(minWidth, fallback.width)
                fallback.size.height = height
                fallback.origin.y = top - height
                frame = fallback
            }
            w.setFrame(frame, display: true)
            let finalH = frame.height
            w.minSize = NSSize(width: minWidth, height: fixed ? finalH : min(finalH, minBody))
            if fixed { w.maxSize = NSSize(width: 10000, height: finalH) }
        }
        let collapse = session.collapsed
        if !wasCollapsed { expandedHeight = panel.frame.height }
        let width = CGFloat(min(1000, max(620, session.settings.minimumPanelWidth)))
        resize(panel, collapse ? panelH + 148 : max(expandedHeight, panelH + 265), width, collapse, minBody: panelH + 232)
        wasCollapsed = collapse
        resize(subtitles, subtitleH + 54, 330, true, minBody: subtitleH + 54)
    }
    func closePanelMenu() {
        menuMonitors.forEach { NSEvent.removeMonitor($0) }; menuMonitors.removeAll()
        panelPopoverKind = nil
        panelMenuAnchor = nil
        guard let menu = panelMenu else { return }
        panelMenu = nil
        menu.parent?.removeChildWindow(menu)
        menu.orderOut(nil)
    }
    private func positionPanelMenu() {
        guard let menu = panelMenu, let anchor = panelMenuAnchor, let bounds = anchor.screen?.visibleFrame else {
            return
        }
        let frame = anchor.frame, size = menu.frame.size
        if panelPopoverKind == .models {
            let x = max(bounds.minX, min(frame.minX + 12, bounds.maxX - size.width))
            let y = max(bounds.minY, min(frame.minY + 58, bounds.maxY - size.height))
            menu.setFrameOrigin(NSPoint(x: x, y: y))
            return
        }
        let right = frame.maxX + 6, left = frame.minX - size.width - 6
        let x =
            right + size.width <= bounds.maxX ? right : (left >= bounds.minX ? left : frame.maxX - size.width - 8)
        let top = frame.maxY - (x < frame.maxX && x >= frame.minX ? 42 : 0)
        menu.setFrameOrigin(
            NSPoint(
                x: max(bounds.minX, min(x, bounds.maxX - size.width)),
                y: max(bounds.minY, min(top, bounds.maxY) - size.height)))
    }
    func togglePanelMenu() {
        if panelMenu != nil && panelPopoverKind == .settings { closePanelMenu(); return }
        closePanelMenu()
        guard session.recording, current.isVisible, !session.passThrough else { return }
        presentProtectedPopover(kind: .settings, anchor: current, content: PanelMenu(s: session))
    }
    func toggleModelMenu(inPanel: Bool) {
        if panelMenu != nil && panelPopoverKind == .models { closePanelMenu(); return }
        closePanelMenu()
        let anchor: NSWindow = inPanel ? current : main
        guard anchor.isVisible else { return }
        if inPanel && session.passThrough { return }
        guard !session.settings.enabledRoutes.isEmpty else { return }
        presentProtectedPopover(kind: .models, anchor: anchor, content: ModelQuickMenu(s: session))
    }
    func toggleRAGMenu() {
        if panelMenu != nil && panelPopoverKind == .rag { closePanelMenu(); return }
        closePanelMenu()
        guard session.recording, current.isVisible, !session.passThrough, session.settings.ragModuleEnabled else { return }
        session.rag.refresh(settings: session.settings)
        presentProtectedPopover(kind: .rag, anchor: current, content: RAGQuickMenu(s: session))
    }
    func toggleScreenWatchMenu() {
        if panelMenu != nil && panelPopoverKind == .screenWatch { closePanelMenu(); return }
        closePanelMenu()
        guard session.recording, current.isVisible, !session.passThrough else { return }
        Task { await session.refreshShareableWindows() }
        presentProtectedPopover(kind: .screenWatch, anchor: current, content: ScreenWatchQuickMenu(s: session))
    }
    private func presentProtectedPopover<Content: View>(kind: PanelPopover, anchor: NSWindow, content: Content) {
        guard !sharingLocked else { return }
        let body = FirstMouseHostingView(rootView: content)
        let menu = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: body.fittingSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Set protection before attaching the child, which can itself order it on screen.
        menu.sharingType = .none
        menu.allowsKeyFocus = !session.settings.zeroFocus
        menu.isReleasedWhenClosed = false; menu.isExcludedFromWindowsMenu = true
        menu.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        menu.level = NSWindow.Level(rawValue: max(anchor.level.rawValue, NSWindow.Level.floating.rawValue))
        menu.hidesOnDeactivate = false; menu.backgroundColor = .clear; menu.isOpaque = false
        menu.hasShadow = true; menu.contentView = body
        panelMenu = menu
        panelPopoverKind = kind
        panelMenuAnchor = anchor
        positionPanelMenu()
        anchor.addChildWindow(menu, ordered: .above)
        if session.settings.zeroFocus {
            menu.orderFrontRegardless()
        } else {
            menu.makeKeyAndOrderFront(nil)
        }
        protect()
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseUp, .rightMouseDown, .keyDown],
            handler: {
                [weak self, weak menu] event in
                guard let self, let menu, self.panelMenu === menu else { return event }
                if event.type == .keyDown {
                    if event.keyCode == kVK_Escape { self.closePanelMenu(); return nil }
                } else if event.window !== menu {
                    // Let a second click on the trigger button toggle the existing menu.
                    DispatchQueue.main.async { [weak self, weak menu] in
                        if self?.panelMenu === menu { self?.closePanelMenu() }
                    }
                }
                return event
            })
        {
            menuMonitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in self?.closePanelMenu() })
        {
            menuMonitors.append(global)
        }
    }
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let l = session.lang
        let menu = NSMenu(); menu.autoenablesItems = false
        for (title, action, enabled) in [
            (tr("打开主窗口", en: "Open Main Window", fr: "Ouvrir la fenêtre principale", es: "Abrir ventana principal", in: l), #selector(showMain), true),
            (tr("打开会议小窗", en: "Open Meeting Panel", fr: "Ouvrir la fenêtre flottante", es: "Abrir panel de reunión", in: l), #selector(showOverlay), session.recording),
            (
                tr("退出鼠标直通", en: "Exit Click-Through", fr: "Quitter le clic traversant", es: "Salir de paso de clic", in: l), #selector(exitPassThrough),
                session.recording && (session.passThrough || holdOriginal != nil)
            ),
        ] {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self; item.isEnabled = enabled
        }
        return menu
    }
    @objc func exitPassThrough() { setPassThrough(false) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !sharingLocked else { return false }
        if session.recording {
            showOverlay()
            if !session.passThrough && !session.settings.zeroFocus {
                protect()
                current.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                protect()
            }
        } else {
            showMain()
        }
        return true
    }
    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === main { keys.cancel(session) }
    }
    func windowWillClose(_ notification: Notification) {
        if session.preview { Task { await session.stop() } }
        if session.recording && !hidden {
            showOverlay()
            return
        }
        // When idle (not recording and no background download/import/index task), closing the main window
        // quits the app completely so nothing lingers in the background.
        if notification.object as? NSWindow === main,
            !session.recording, !session.changing, !session.importing,
            !session.managingAnyModel, !session.rag.isBusy, !session.updater.isBusy, !hidden
        {
            NSApp.terminate(nil)
        }
    }
    private func teardownSync() {
        chat.clear()
        session.stopScreenWatch()
        session.stopCompanionSync()
        CLIRuntimeManager.shared.shutdownAllSync()
        session.rag.shutdownSync()
        MLXSpeech.unloadAllSync()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if session.changing || session.importing || session.managingAnyModel {
            session.warn(tr(
                "请等待保存完成或取消导入后再退出。",
                en: "Please wait for saving to finish or cancel the import before quitting.",
                fr: "Attends la fin de l'enregistrement ou annule l'import avant de quitter.",
                es: "Espera a que termine el guardado o cancela la importación antes de salir.",
                in: session.lang))
            return .terminateCancel
        }
        guard session.active else {
            teardownSync()
            return .terminateNow
        }
        Task {
            session.stopScreenWatch()
            session.stopCompanionSync()
            await CLIRuntimeManager.shared.shutdownAll()
            await session.rag.shutdown()
            MLXSpeech.unloadAllSync()
            await session.stop(); sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) {
        teardownSync()
    }
    private func makeMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.isVisible = !session.settings.stealth
        status.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Meeting Me")
        rebuildMenus()
    }
    func updateLanguage() {
        applyWindowMetadata()
        rebuildMenus()
        protect()
    }
    private func rebuildMenus() {
        let l = session.lang
        let menu = NSMenu()
        let appMenu = NSMenu()
        let root = menu.addItem(withTitle: "Meeting Me", action: nil, keyEquivalent: ""); root.submenu = appMenu
        appMenu.addItem(withTitle: tr("关于 Meeting Me", en: "About Meeting Me", fr: "À propos de Meeting Me", es: "Acerca de Meeting Me", in: l), action: #selector(about), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: tr("退出 Meeting Me", en: "Quit Meeting Me", fr: "Quitter Meeting Me", es: "Salir de Meeting Me", in: l), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editTitle = tr("编辑", en: "Edit", fr: "Édition", es: "Edición", in: l)
        let edit = NSMenu(title: editTitle)
        menu.addItem(withTitle: editTitle, action: nil, keyEquivalent: "").submenu = edit
        for (name, selector, key) in [
            (tr("撤销", en: "Undo", fr: "Annuler", es: "Deshacer", in: l), "undo:", "z"),
            (tr("重做", en: "Redo", fr: "Rétablir", es: "Rehacer", in: l), "redo:", "Z"),
            (tr("剪切", en: "Cut", fr: "Couper", es: "Cortar", in: l), "cut:", "x"),
            (tr("复制", en: "Copy", fr: "Copier", es: "Copiar", in: l), "copy:", "c"),
            (tr("粘贴", en: "Paste", fr: "Coller", es: "Pegar", in: l), "paste:", "v"),
            (tr("全选", en: "Select All", fr: "Tout sélectionner", es: "Seleccionar todo", in: l), "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let meetingTitle = tr("会议", en: "Meeting", fr: "Réunion", es: "Reunión", in: l)
        let windowMenu = NSMenu(title: meetingTitle)
        menu.addItem(withTitle: meetingTitle, action: nil, keyEquivalent: "").submenu = windowMenu
        for (title, action) in [
            (tr("打开主界面", en: "Open Main Window", fr: "Ouvrir la fenêtre principale", es: "Abrir ventana principal", in: l), #selector(showMain)),
            (Chat.title(l), #selector(showChat)),
            (tr("回到会议小窗", en: "Return to Meeting Panel", fr: "Revenir à la fenêtre flottante", es: "Volver al panel de reunión", in: l), #selector(showOverlay)),
            (tr("切换鼠标直通", en: "Toggle Click-Through", fr: "Basculer le clic traversant", es: "Alternar paso de clic", in: l), #selector(togglePass)),
            (tr("重新应用窗口保护", en: "Reapply Window Protection", fr: "Réappliquer la protection de fenêtre", es: "Reaplicar protección de ventana", in: l), #selector(restorePrivacy)),
        ] {
            windowMenu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if !sharingLocked { NSApp.mainMenu = menu }
        let quick = NSMenu()
        for (title, action) in [
            (tr("打开主界面", en: "Open Main Window", fr: "Ouvrir la fenêtre principale", es: "Abrir ventana principal", in: l), #selector(showMain)),
            (Chat.title(l), #selector(showChat)),
            (tr("回到会议小窗", en: "Return to Meeting Panel", fr: "Revenir à la fenêtre flottante", es: "Volver al panel de reunión", in: l), #selector(showOverlay)),
            (tr("隐藏或恢复窗口", en: "Hide or Show Window", fr: "Masquer ou afficher la fenêtre", es: "Ocultar o mostrar ventana", in: l), #selector(toggleHidden)),
        ] {
            quick.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        quick.addItem(withTitle: tr("限时隐藏小窗", en: "Hide Panel Briefly", fr: "Masquer brièvement", es: "Ocultar brevemente", in: l), action: #selector(hideBriefly), keyEquivalent: "").target = self
        quick.addItem(withTitle: tr("重新应用窗口保护", en: "Reapply Window Protection", fr: "Réappliquer la protection de fenêtre", es: "Reaplicar protección de ventana", in: l), action: #selector(restorePrivacy), keyEquivalent: "").target = self
        quick.addItem(withTitle: tr("关于 Meeting Me", en: "About Meeting Me", fr: "À propos de Meeting Me", es: "Acerca de Meeting Me", in: l), action: #selector(about), keyEquivalent: "").target = self
        passItem = quick.addItem(withTitle: tr("鼠标直通", en: "Click-Through", fr: "Clic traversant", es: "Paso de clic", in: l), action: #selector(togglePass), keyEquivalent: "")
        passItem?.target = self
        quick.addItem(.separator())
        quick.addItem(withTitle: tr("退出 Meeting Me", en: "Quit Meeting Me", fr: "Quitter Meeting Me", es: "Salir de Meeting Me", in: l), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        status?.menu = quick
        updatePassItem()
    }
    @objc func about() {
        guard !sharingLocked else { return }
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Meeting Me",
            .credits: NSAttributedString(string: "Meeting Me"),
        ])
        protect()
    }
    func registerShortcuts() {
        endHold()
        keys.reset(session, checkAll: session.page == .settings)
        updatePassItem()
    }
    func shortcut(_ id: Int, down: Bool = true) {
        if id == 1 {
            let pressed = down && !hideKeyDown
            hideKeyDown = down
            if pressed { toggleVisibility(localShortcut: true) }
            return
        }
        if !down { if id == 5 { endHold() }; return }
        guard !sharingLocked, !chatMode else { return }
        guard session.recording, !session.changing else { return }
        if id == 2 { togglePass(); return }
        if id == 5 { beginHold(); return }
        if id == 6 { toggleZeroFocus(); return }
        if id == 7 { session.toggleScreenWatch(); return }
        if id == 4 { hideBriefly(); return }
        guard !session.settings.subtitles else { return }
        if id == 3 { selectRegion(); return }
        if Shortcut.actions.indices.contains(id - 10), selection.isEmpty {
            if session.busy {
                session.flash(tr("上一条请求仍在进行", en: "Previous request is still running", fr: "La requête précédente est encore en cours", es: "La solicitud anterior sigue en curso", in: session.lang))
                return
            }
            session.ask(Shortcut.actions[id - 10])
        }
    }
    @objc func togglePass() { setPassThrough(!session.passThrough) }
    @objc func toggleZeroFocus() {
        session.settings.zeroFocus.toggle()
        protect()
        let l = session.lang
        session.flash(
            session.settings.zeroFocus
                ? tr("Zero-Focus 已开启：点击面板不会抢走浏览器焦点", en: "Zero-Focus enabled: panel clicks will not steal browser focus", fr: "Zero-Focus activé : aucun vol de focus", es: "Zero-Focus activado: no roba foco al navegador", pt: "Zero-Focus ativo: cliques no painel não tiram o foco do navegador", in: l)
                : tr("Zero-Focus 已临时解锁：可在面板中输入文字", en: "Zero-Focus unlocked: typing enabled in panel", fr: "Zero-Focus déverrouillé : saisie active", es: "Zero-Focus desbloqueado: escritura habilitada", pt: "Zero-Focus desbloqueado: digitação liberada no painel", in: l)
        )
    }
    private func beginHold() {
        guard holdOriginal == nil else { return }
        holdOriginal = session.passThrough
        applyPassThrough(!session.passThrough)
        let binding = Shortcut.binding(5, session.settings)
        // Cover release of the modifier first and missing key-up after sleep or a Space change.
        let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if !binding.isHeld { self?.endHold() } }
        }
        holdTimer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    func endHold() {
        holdTimer?.invalidate(); holdTimer = nil
        guard let original = holdOriginal else { return }
        holdOriginal = nil; applyPassThrough(original)
    }
    func setPassThrough(_ enabled: Bool) {
        endHold()
        applyPassThrough(enabled)
    }
    private func applyPassThrough(_ enabled: Bool) {
        if enabled { closePanelMenu() }
        session.passThrough = enabled && session.recording
        panel.ignoresMouseEvents = session.passThrough; subtitles.ignoresMouseEvents = session.passThrough
        if session.passThrough { current.resignKey() }
        updatePassItem()
        protect()
    }
    private func updatePassItem() {
        let l = session.lang
        passItem?.state = session.passThrough ? .on : .off
        let key = Shortcut.binding(2, session.settings)
        let title = session.passThrough
            ? tr("关闭鼠标直通", en: "Disable Click-Through", fr: "Désactiver le clic traversant", es: "Desactivar paso de clic", in: l)
            : tr("鼠标直通", en: "Click-Through", fr: "Clic traversant", es: "Paso de clic", in: l)
        passItem?.title = title + (key.enabled ? "    " + key.label(in: l) : "")
    }
    func cancelSelection() {
        dismissSelectionPanels()
        regionSelection.cancel()
    }
    private func dismissSelectionPanels() {
        guard !selection.isEmpty else { return }
        selection.forEach { $0.orderOut(nil) }; selection.removeAll()
        if session.recording && !isMeetingOverlayHidden { protect(); current.orderFrontRegardless() }
        protect()
    }
    func selectRegion() {
        presentRegionPicker { [weak self] capture in
            self?.session.ask(.region, selection: capture)
        }
    }
    func pickChatRegion(
        onSelect: @escaping (RegionCapture) -> Void,
        onCancel: @escaping () -> Void
    ) {
        presentRegionPicker(onSelect: onSelect, onCancel: onCancel)
    }
    func selectScreenWatchRegion() {
        presentRegionPicker { [weak self] capture in
            self?.session.setScreenRegion(capture)
        }
    }
    private func presentRegionPicker(
        onSelect: @escaping (RegionCapture) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        guard !hidden, temporary == nil, selection.isEmpty else {
            onCancel?()
            return
        }
        guard regionSelection.begin(onCancel: onCancel) else { return }
        closePanelMenu(); panel?.orderOut(nil)
        for screen in NSScreen.screens {
            let w = FloatingPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false)
            w.setFrame(screen.frame, display: false)
            w.backgroundColor = .clear; w.isOpaque = false; w.hasShadow = false; w.hidesOnDeactivate = false
            w.sharingType = .none; w.level = .screenSaver;
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            let view = RegionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.done = { [weak self] rect in
                guard let self, !self.selection.isEmpty else { return }
                let cancelHandler = self.regionSelection.finish()
                self.dismissSelectionPanels()
                guard let rect else {
                    cancelHandler?()
                    return
                }
                onSelect(RegionCapture(display: screen.displayID, rect: rect, size: screen.frame.size))
            }
            w.contentView = view; selection.append(w); w.makeKeyAndOrderFront(nil); w.makeFirstResponder(view)
        }
        if selection.isEmpty { regionSelection.cancel() }
    }
    #if DEBUG
        private func startCompanionSmoke(infoPath: String) {
            final class SmokeHolder: @unchecked Sendable {
                var state: CompanionState
                init(_ state: CompanionState) { self.state = state }
            }
            let xssCard = ConceptCard(
                term: "ScreenCaptureKit",
                summary: "Framework nativo do macOS para captura de tela e áudio. <img src=x onerror=window.__xss=1>",
                searchQuery: "ScreenCaptureKit sharingType none macOS"
            )
            let initial = CompanionState(
                recording: true,
                stealth: true,
                zeroFocus: true,
                overlayHidden: false,
                webSearch: false,
                ragSearch: false,
                conceptWatch: true,
                busy: true,
                progress: "Consultando Codex App Server · gpt-6.2-astra",
                streamingQuestion: "Resumo do slide atual",
                streamingAnswer: "Este slide compara **SCStream 1 FPS** com polling contínuo. Probe: <img src=x onerror=window.__xss=1>",
                streamingModel: "Codex App Server · gpt-6.2-astra",
                screenWatchActive: true,
                screenWatchPhase: "watching",
                screenWatchProfile: "presentation",
                screenInsight: CompanionScreenInsightDTO(
                    id: UUID().uuidString,
                    headline: "Arquitetura QUIC / HTTP/3 <img src=x onerror=window.__xss=1>",
                    bullets: [
                        "Multiplexação sem head-of-line blocking no transporte",
                        "0-RTT reduz latência de reconexão em redes móveis",
                        "Migração de conexão por Connection ID",
                    ],
                    suggestedQuestion: "Como o congestion control do QUIC lida com packet loss em Wi-Fi?",
                    searchQuery: "QUIC HTTP/3 head-of-line blocking",
                    profile: "presentation",
                    lod: "high",
                    model: "Codex · gpt-6.2-astra"
                ),
                slideTimeline: [
                    CompanionSlideDTO(id: "s1", timestamp: 12, title: "Intro: Kubernetes Ingress", ocrSummary: "Ingress controller e TLS termination", insightHeadline: "Ingress L7"),
                    CompanionSlideDTO(id: "s2", timestamp: 48, title: "QUIC & HTTP/3 <img src=x onerror=window.__xss=1>", ocrSummary: "UDP 443 e multiplexação", insightHeadline: "HTTP/3 sobre UDP"),
                ],
                lang: "pt-BR",
                transcript: [
                    CompanionLineDTO(id: "t1", time: 12, speaker: "Apresentador", text: "Hoje vamos falar de ScreenCaptureKit e zero-focus.", partial: false),
                    CompanionLineDTO(id: "t2", time: 18, speaker: "Apresentador", text: "Probe XSS: <img src=x onerror=window.__xss=1>", partial: false),
                ],
                translations: [],
                concepts: [
                    CompanionConceptDTO(id: xssCard.id.uuidString, term: xssCard.term, summary: xssCard.summary, whyItMatters: "", searchQuery: xssCard.searchQuery, model: "smoke")
                ],
                replies: []
            )
            let server = session.companion
            let holder = SmokeHolder(initial)
            server.setHandlers(
                CompanionHandlers(
                    onAsk: { payload in
                        holder.state.busy = false
                        holder.state.progress = ""
                        holder.state.streamingQuestion = ""
                        holder.state.streamingAnswer = ""
                        holder.state.replies.append(
                            CompanionReplyDTO(
                                id: UUID().uuidString,
                                question: payload.question,
                                answer: "Resposta smoke para: **\(payload.question)**\n\n```text\nok\n```",
                                model: "smoke-echo"
                            )
                        )
                        server.broadcastState(holder.state)
                        return .accepted
                    },
                    onAction: { action in
                        switch action {
                        case .toggleHidden: holder.state.overlayHidden.toggle()
                        case .toggleZeroFocus: holder.state.zeroFocus.toggle()
                        case .toggleWeb: holder.state.webSearch.toggle()
                        case .toggleRAG: holder.state.ragSearch.toggle()
                        case .toggleConceptWatch: holder.state.conceptWatch.toggle()
                        case .toggleScreenWatch:
                            holder.state.screenWatchActive.toggle()
                            holder.state.screenWatchPhase = holder.state.screenWatchActive ? "watching" : "off"
                        case .cycleScreenProfile:
                            let cur = ScreenWatchProfile(rawValue: holder.state.screenWatchProfile) ?? .presentation
                            holder.state.screenWatchProfile = cur.next.rawValue
                        case .cancelAsk:
                            holder.state.busy = false
                            holder.state.progress = ""
                            holder.state.streamingQuestion = ""
                            holder.state.streamingAnswer = ""
                        case .analyzeScreenNow:
                            holder.state.screenWatchPhase = "watching"
                            holder.state.screenInsight = CompanionScreenInsightDTO(
                                id: UUID().uuidString,
                                headline: "Análise sob demanda concluída",
                                bullets: ["Slide analisado imediatamente"],
                                suggestedQuestion: "",
                                searchQuery: "",
                                profile: holder.state.screenWatchProfile,
                                lod: "high",
                                model: "smoke-watch"
                            )
                        default:
                            holder.state.replies.append(
                                CompanionReplyDTO(
                                    id: UUID().uuidString,
                                    question: action.rawValue,
                                    answer: "Ação executada: \(action.rawValue)",
                                    model: "smoke-action"
                                )
                            )
                        }
                        server.broadcastState(holder.state)
                        return .accepted
                    },
                    onDismissConcept: { id in
                        holder.state.concepts.removeAll { $0.id == id.uuidString }
                        server.broadcastState(holder.state)
                    },
                    onDismissScreenInsight: {
                        holder.state.screenInsight = nil
                        server.broadcastState(holder.state)
                    }
                )
            )
            Task {
                do {
                    let port = try await server.start(bindLAN: false, port: 0)
                    server.broadcastState(holder.state)
                    let info: JSON = ["port": Int(port), "token": server.authToken]
                    let data = try JSONSerialization.data(withJSONObject: info)
                    let url = URL(fileURLWithPath: infoPath)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    FileManager.default.createFile(
                        atPath: url.path,
                        contents: data,
                        attributes: [.posixPermissions: 0o600]
                    )
                } catch {
                    fputs("companion smoke failed: \(error)\n", stderr)
                    NSApp.terminate(nil)
                }
            }
        }
        private func renderPreview(_ dir: String) async {
            func save(_ view: NSView, _ name: String) {
                view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: dir + "/" + name + ".png"))
            }
            try? await Task.sleep(for: .milliseconds(550)); save(main.contentView!, "main")
            session.page = .settings
            try? await Task.sleep(for: .milliseconds(450)); save(main.contentView!, "settings")
            let dashboard = main.contentView
            let originalSettings = session.settings
            session.settings.asr = .groq; session.settings.backupASR = .apple
            main.contentView = NSHostingView(rootView: SpeechSettings(s: session).padding(.top, 42))
            try? await Task.sleep(for: .milliseconds(650)); save(main.contentView!, "speech")
            main.contentView = NSHostingView(rootView: ShortcutEditor(s: session, keys: keys).padding(.top, 42))
            try? await Task.sleep(for: .milliseconds(350)); save(main.contentView!, "shortcuts")
            keys.record(5, session)
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.shift], timestamp: 0,
                windowNumber: main.windowNumber, context: nil, characters: "~", charactersIgnoringModifiers: "~",
                isARepeat: false, keyCode: UInt16(kVK_ANSI_Grave))
            {
                NSApp.sendEvent(event)
            }
            print(
                "customBinding=\(keys.editing == nil && Shortcut.binding(5,session.settings).key == kVK_ANSI_Grave)"
            )
            keys.cancel(session)
            var occupied: EventHotKeyRef?
            let test = Shortcut.binding(5, Settings())
            if RegisterEventHotKey(
                UInt32(test.key), UInt32(test.modifiers), EventHotKeyID(signature: 0x54455354, id: 1),
                GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &occupied) == noErr, let occupied
            {
                session.settings.bindings["5"] = test
                keys.reset(session, checkAll: true)
                let found = keys.issues[5] != nil
                UnregisterEventHotKey(occupied)
                keys.reset(session, checkAll: true)
                print("conflictDetectedAndCleared=\(found && keys.issues[5] == nil)")
            }
            main.contentView = dashboard
            session.settings = originalSettings
            session.meeting = Meeting(title: "预览"); session.recording = true
            session.lines = [
                Line(time: 15, speaker: "对方 · 系统", text: "How would you find the first repeated value in a list?")
            ]
            session.translations = [Line(time: 16, speaker: "译文", text: "怎样找出列表里第一个重复出现的值？")]
            session.replies = [
                Reply(
                    question: "我应该回答什么",
                    answer:
                        "我会用集合记录见过的值。遍历时，第一次遇到已经存在的值就返回它。\n\n```python\ndef first_repeat(values):\n    seen = set()\n    for value in values:\n        if value in seen:\n            return value\n        seen.add(value)\n    return None\n```",
                    model: "预览")
            ]
            showOverlay()
            try? await Task.sleep(for: .milliseconds(550)); save(panel.contentView!, "panel")
            func scrolls(_ v: NSView) -> [CaptionHistory.Scroll] {
                if let view = v as? CaptionHistory.Scroll { return [view] }
                return v.subviews.flatMap { scrolls($0) }
            }
            let original = session.lines, translated = session.translations
            let many = (0..<120).map { Line(time: Double($0), speaker: "测试", text: "测试字幕 \($0)") }
            session.lines = many; session.translations = many
            try? await Task.sleep(for: .milliseconds(250))
            let areas = scrolls(panel.contentView!)
            if areas.count == 2 {
                let reading = areas[0], live = areas[1]
                reading.contentView.scroll(to: CGPoint(x: 0, y: 70))
                reading.reflectScrolledClipView(reading.contentView)
                let before = reading.contentView.bounds.minY, bottom = live.contentView.bounds.minY
                session.lines.append(Line(time: 122, speaker: "测试", text: "追加"))
                session.translations.append(Line(time: 122, speaker: "测试", text: "追加"))
                try? await Task.sleep(for: .milliseconds(260))
                print(
                    "scrollPinned=\(before > 0 && reading.contentView.bounds.minY == before) scrollLive=\(live.contentView.bounds.minY > bottom && abs(live.text.frame.height - live.contentView.bounds.maxY) < 2)"
                )
            } else {
                print("missingScrollAreas", areas.count)
            }
            session.lines = original; session.translations = translated
            session.settings.light = true
            session.settings.stealth = true
            if let iconURL = Bundle.main.url(forResource: "Launch", withExtension: "icns"),
                let icon = NSImage(contentsOf: iconURL)
            {
                func pixels(_ icon: NSImage) -> Data? {
                    let view = NSImageView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
                    view.imageScaling = .scaleProportionallyUpOrDown
                    view.image = icon
                    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    return bitmap.representation(using: .png, properties: [:])
                }
                let actual = pixels(NSApp.applicationIconImage)
                let expected = pixels(icon)
                try? actual?.write(to: URL(fileURLWithPath: dir + "/dock.png"))
                try? expected?.write(to: URL(fileURLWithPath: dir + "/expected.png"))
                if let actual, let expected, let a = NSBitmapImageRep(data: actual),
                    let b = NSBitmapImageRep(data: expected),
                    a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh
                {
                    // AppKit can re-encode the icon and change its color profile.
                    // Compare the rendered, premultiplied colors instead of PNG bytes.
                    var difference = 0.0, samples = 0
                    func channels(_ color: NSColor) -> [CGFloat] {
                        let alpha = color.alphaComponent
                        return [
                            color.redComponent * alpha, color.greenComponent * alpha, color.blueComponent * alpha,
                            alpha,
                        ]
                    }
                    for x in stride(from: 0, to: a.pixelsWide, by: 4) {
                        for y in stride(from: 0, to: a.pixelsHigh, by: 4) {
                            guard let left = a.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                                let right = b.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
                            else { continue }
                            for (l, r) in zip(channels(left), channels(right)) {
                                difference += abs(l - r)
                                samples += 1
                            }
                        }
                    }
                    print("launchIcon=\(samples > 0 && difference / Double(samples) < 0.02)")
                }
            }
            setPassThrough(true)
            try? await Task.sleep(for: .milliseconds(550)); save(panel.contentView!, "light")
            let protected =
                panel.sharingType == .none && main.sharingType == .none && NSApp.activationPolicy() == .accessory
                && !status.isVisible
            func probe(_ mode: String, _ target: NSWindow? = nil) async {
                // Probe only this synthetic test window. Never capture a display or another app.
                if ProcessInfo.processInfo.environment["MEETING_CHECK_OWN_WINDOW"] == "1",
                    CGPreflightScreenCaptureAccess()
                {
                    do {
                        let content = try await SCShareableContent.excludingDesktopWindows(
                            true, onScreenWindowsOnly: true)
                        if let w = content.windows.first(where: {
                            $0.windowID == (target ?? panel).windowNumber
                                && $0.owningApplication?.processID == getpid()
                        }) {
                            let filter = SCContentFilter(desktopIndependentWindow: w)
                            let config = SCStreamConfiguration()
                            config.width = 240; config.height = 160; config.showsCursor = false
                            let image = try await SCScreenshotManager.captureImage(
                                contentFilter: filter, configuration: config)
                            var pixels = [UInt8](repeating: 0, count: 240 * 160 * 4)
                            let drawn = pixels.withUnsafeMutableBytes { memory -> Bool in
                                guard
                                    let context = CGContext(
                                        data: memory.baseAddress, width: 240, height: 160, bitsPerComponent: 8,
                                        bytesPerRow: 960, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                                else { return false }
                                context.draw(image, in: CGRect(x: 0, y: 0, width: 240, height: 160))
                                return true
                            }
                            guard drawn else { return }
                            var light = 0, dark = 0, visible = 0
                            for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 0 {
                                visible += 1
                                if Double(pixels[i]) > Double(pixels[i + 3]) * 0.8 { light += 1 }
                                if Double(pixels[i]) < Double(pixels[i + 3]) * 0.2 { dark += 1 }
                            }
                            print("ownWindowCapture", mode, "visible", visible, "light", light, "dark", dark)
                        } else {
                            print("ownWindowNotListed")
                        }
                    } catch { print("ownWindowCapture unavailable", error) }
                }
            }
            await probe("stealth")
            // Exercise Carbon's real handler without injecting input into other apps.
            keys.reset(session)
            print("holdRegistration=\(keys.issues[5] ?? "ok")")
            keys.simulate(5, down: true); keys.simulate(5, down: true)
            let interactive = !panel.ignoresMouseEvents && panel.sharingType == .none
            keys.simulate(5, down: false)
            let held = interactive && panel.ignoresMouseEvents
            let dock = applicationDockMenu(NSApp)
            exitPassThrough()
            keys.simulate(5, down: true)
            let inverse = panel.ignoresMouseEvents
            keys.simulate(5, down: false)
            print(
                "hold=\(held && inverse && !panel.ignoresMouseEvents) dockMenu=\(dock?.items.count == 3 && dock?.items.last?.isEnabled == true)"
            )
            keys.simulate(5, down: true)
            try? await Task.sleep(for: .milliseconds(160))
            print("lostReleaseRecovered=\(!panel.ignoresMouseEvents)")
            session.silent = [.mic, .system]
            panel.setContentSize(NSSize(width: max(620, panel.minSize.width), height: panel.frame.height))
            try? await Task.sleep(for: .milliseconds(180)); save(panel.contentView!, "narrow")
            let before = panel.frame
            togglePanelMenu()
            try? await Task.sleep(for: .milliseconds(250))
            if let menu = panelMenu {
                print(
                    "protectedMenu=\(menu.sharingType == .none && menu.isVisible && before == panel.frame && panel.isVisible) minimum=\(panel.minSize.width)"
                )
                save(menu.contentView!, "panel-settings")
                await probe("settings", menu)
            }
            session.silent = []
            setPassThrough(true)
            print("menuDismissed=\(panelMenu == nil)")
            let passed = panel.ignoresMouseEvents
            toggleHidden()
            let hiddenOK = !panel.isVisible && !main.isVisible
            _ = applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            print(
                "dockRestored=\(panel.isVisible && panel.ignoresMouseEvents && panel.sharingType == .none && !status.isVisible)"
            )
            session.observeMicrophone(0, start: 0, end: 7)
            let offered = session.offerMicSwitch && !session.directMic
            session.keepMicrophone()
            session.observeMicrophone(0, start: 7, end: 25)
            let kept = !session.offerMicSwitch && !session.directMic
            session.observeMicrophone(0.1, start: 25, end: 26)
            session.observeMicrophone(0, start: 26, end: 34)
            print("mutePrompt=\(offered && kept && session.offerMicSwitch)")
            session.observeMicrophone(0.1, start: 34, end: 35)
            setPassThrough(false)
            let restored = panel.isVisible && !panel.ignoresMouseEvents && panel.sharingType == .none
            session.settings.hideSeconds = 1
            setPassThrough(true); hideBriefly()
            let timedOut = !panel.isVisible
            try? await Task.sleep(for: .milliseconds(1250))
            let timedBack = panel.isVisible && panel.ignoresMouseEvents && panel.sharingType == .none
            await probe("restored")
            setPassThrough(false)
            session.collapsed = true
            try? await Task.sleep(for: .milliseconds(220)); save(panel.contentView!, "collapsed")
            let compactHeight = panel.frame.height
            session.collapsed = false
            session.settings.subtitles = true
            try? await Task.sleep(for: .milliseconds(220)); save(subtitles.contentView!, "subtitles")
            let separate = subtitles.isVisible && !panel.isVisible && subtitles.sharingType == .none
            print(
                "timedHidden=\(timedOut) timedRestored=\(timedBack) collapsedHeight=\(compactHeight) expandedHeight=\(panel.frame.height) subtitleWindow=\(separate)"
            )
            session.settings.subtitles = false
            session.settings.stealth = false
            let normal = panel.sharingType == .readOnly && NSApp.activationPolicy() == .regular && status.isVisible
            session.settings.light = false
            session.settings.hideSeconds = 1
            hideBriefly()
            try? await Task.sleep(for: .milliseconds(1200))
            await probe("normal")
            let normalRestore = panel.isVisible && !panel.ignoresMouseEvents && panel.sharingType == .readOnly
            hideBriefly(); showMain()
            try? await Task.sleep(for: .milliseconds(1200))
            let cancelled = !panel.isVisible && main.isVisible
            print("normalRestore=\(normalRestore) cancelledReveal=\(cancelled)")
            print(
                "privacy=\(protected) passThrough=\(passed) hidden=\(hiddenOK) restored=\(restored) normal=\(normal)"
            )
            session.recording = false; keys.reset(session)
            do {
                var retained = Meeting(title: "保留文件测试")
                try Store.create(&retained)
                try Store.removeMeeting(retained, trashFiles: false)
                let hiddenRecord = try !Store.meetings().contains { $0.id == retained.id }
                let keptFile = FileManager.default.fileExists(
                    atPath: retained.folder.appendingPathComponent("meeting.json").path)
                var discarded = Meeting(title: "移到废纸篓测试")
                try Store.create(&discarded)
                try Store.removeMeeting(discarded, trashFiles: true)
                print(
                    "historyRemoved=\(hiddenRecord && keptFile) folderTrashed=\(!FileManager.default.fileExists(atPath: discarded.folder.path))"
                )
            } catch { print("archiveTestError", error) }
            NSApp.terminate(nil)
        }

        private func renderShowcase(_ dir: String) async {
            let outRoot = URL(fileURLWithPath: dir, isDirectory: true)
            try? FileManager.default.createDirectory(at: outRoot, withIntermediateDirectories: true)

            func saveView(_ view: NSView, _ name: String, darkBackdrop: Bool = false) {
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                let bounds = view.bounds
                guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
                view.cacheDisplay(in: bounds, to: rep)

                let finalRep: NSBitmapImageRep
                if darkBackdrop {
                    let scale = view.window?.backingScaleFactor ?? 2.0
                    let pxW = Int(bounds.width * scale)
                    let pxH = Int(bounds.height * scale)
                    if let canvas = NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH,
                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                    ) {
                        canvas.size = bounds.size
                        NSGraphicsContext.saveGraphicsState()
                        if let ctx = NSGraphicsContext(bitmapImageRep: canvas) {
                            NSGraphicsContext.current = ctx
                            let path = NSBezierPath(roundedRect: bounds, xRadius: 16, yRadius: 16)
                            NSColor(calibratedRed: 0.14, green: 0.15, blue: 0.17, alpha: 1.0).setFill()
                            path.fill()
                            rep.draw(in: bounds)
                        }
                        NSGraphicsContext.restoreGraphicsState()
                        finalRep = canvas
                    } else {
                        finalRep = rep
                    }
                } else {
                    finalRep = rep
                }
                try? finalRep.representation(using: .png, properties: [:])?.write(
                    to: outRoot.appendingPathComponent("\(name).png"))
            }

            func saveWindow(_ window: NSWindow, _ name: String) async {
                window.sharingType = .readOnly
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                try? await Task.sleep(for: .milliseconds(350))
                if let cv = window.contentView {
                    saveView(cv, name)
                }
            }

            func scrollAllScrollViewsToBottom(in root: NSView) {
                func visit(_ v: NSView) {
                    if let sv = v as? NSScrollView, let doc = sv.documentView {
                        let maxY = max(0, doc.bounds.height - sv.contentView.bounds.height)
                        doc.scroll(NSPoint(x: 0, y: doc.isFlipped ? maxY : 0))
                        sv.reflectScrolledClipView(sv.contentView)
                    }
                    for sub in v.subviews { visit(sub) }
                }
                visit(root)
            }

            // Force clean light macOS Aqua appearance & 100% English UI for README screenshots.
            NSApp.appearance = NSAppearance(named: .aqua)
            var s = Settings()
            s.uiLanguage = .en
            s.replyLanguage = ""
            s.mode = .both
            s.asr = .mlx
            s.backupASR = .apple
            s.translator = .apple
            s.windowTranslation = true
            s.translatedLines = 2
            s.lines = 2
            s.subtitleLines = 2
            s.subtitleTranslatedLines = 2
            s.fontSize = 15
            s.subtitleFontSize = 19
            s.light = false
            s.opacity = 0.94
            s.stealth = false
            s.echoCancellation = true
            s.ragModuleEnabled = true
            s.ragDefaultOnInMeeting = true
            s.ragIncludePastMeetings = true
            s.ragEmbeddingModel = RAGCatalog.defaultLocalEmbedding
            s.ragChunking = ChunkingConfig(targetChars: 1400)
            s.ragRerank = RerankConfig(mode: .builtIn)
            s.routes = [
                ModelRoute(provider: .gemini, model: "gemini-2.5-flash", enabled: true),
                ModelRoute(provider: .openai, model: "gpt-4o", enabled: true),
                ModelRoute(provider: .anthropic, model: "claude-sonnet-4-6", enabled: true),
                ModelRoute(provider: .deepseek, model: "deepseek-chat", enabled: true),
                ModelRoute(provider: .custom, model: "qwen3:14b", enabled: true),
            ]
            s.preferredRoute = s.routes[0].id
            session.settings = s
            L10n.current = .en

            // Seed realistic sandboxed English RAG projects & real SQLite databases.
            let docsBase = URL(fileURLWithPath: "/tmp/DemoDocs", isDirectory: true)
            let docsDir1 = docsBase.appendingPathComponent("CloudArchitecture", isDirectory: true)
            let docsDir2 = docsBase.appendingPathComponent("InterviewPrep", isDirectory: true)
            try? FileManager.default.removeItem(at: docsBase)
            try? FileManager.default.createDirectory(at: docsDir1, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: docsDir2, withIntermediateDirectories: true)
            let doc1Text = """
                # Redis Sentinel Failover SLA
                Production webhook processing requires Redis Sentinel automatic failover to complete within 120ms p99 for cached read traffic and under 3 seconds for primary promotion.

                ## Retry & Exponential Backoff Policy
                All downstream workers must implement bounded exponential backoff starting at 50ms with full jitter (cap 2.0s, max 4 attempts) so thundering herds never saturate the newly promoted primary node.
                """
            let doc2Text = """
                # API Rate Limiting & Token Bucket
                Public GraphQL and REST gateways enforce a sliding token bucket of 1,200 requests per minute per tenant with burst capacity of 180 requests. Internal service-to-service traffic carries signed mTLS identities and bypasses tenant buckets.
                """
            let doc3Text = """
                # Deployment & Canary Rollout Runbook
                Every production release deploys to 5% canary traffic for 15 minutes. Automated rollback triggers immediately if HTTP 5xx exceeds 0.3% or p99 latency regresses by more than 25% against the baseline cohort.
                """
            let doc4Text = """
                # System Design Talking Points
                Led migration of payment settlement pipeline from synchronous RPC to idempotent Kafka event logs, cutting peak p99 latency from 480ms to 64ms across 40M daily events.
                """
            try? doc1Text.write(to: docsDir1.appendingPathComponent("redis-failover-sla.md"), atomically: true, encoding: .utf8)
            try? doc2Text.write(to: docsDir1.appendingPathComponent("api-rate-limits.md"), atomically: true, encoding: .utf8)
            try? doc3Text.write(to: docsDir1.appendingPathComponent("deployment-runbook.md"), atomically: true, encoding: .utf8)
            try? doc4Text.write(to: docsDir2.appendingPathComponent("system-design-notes.md"), atomically: true, encoding: .utf8)

            let spec = RAGCatalog.defaultLocalEmbedding
            let unitVec = VectorMath.normalize([Float](repeating: 0.1, count: spec.dimensions)) ?? [Float](repeating: 0.03, count: spec.dimensions)
            if let proj1 = try? session.rag.engine.createProject(name: "Cloud Architecture", folderPaths: [docsDir1.path]),
                let proj2 = try? session.rag.engine.createProject(name: "Interview Prep", folderPaths: [docsDir2.path])
            {
                try? session.rag.engine.indexer.ensureModelSpace(spec: spec)
                for (proj, files) in [
                    (proj1, [("redis-failover-sla.md", doc1Text), ("api-rate-limits.md", doc2Text), ("deployment-runbook.md", doc3Text)]),
                    (proj2, [("system-design-notes.md", doc4Text)]),
                ] {
                    let dbURL = session.rag.engine.indexer.projectDatabaseURL(projectId: proj.id, spaceKey: spec.spaceKey)
                    if let store = try? session.rag.engine.indexer.store(at: dbURL, spaceKey: spec.spaceKey, dimensions: spec.dimensions) {
                        for (fname, content) in files {
                            let fullPath = URL(fileURLWithPath: proj.folderPaths[0]).appendingPathComponent(fname).path
                            let chunks = TextChunker.chunkDocument(
                                sourceId: fname, sourceName: fname,
                                sections: [ExtractedSection(locator: "", text: content)],
                                isMarkdown: true, isCode: false
                            )
                            let rec = IndexedFileRecord(
                                relativePath: fname, absolutePath: fullPath, mtime: Date().timeIntervalSince1970,
                                size: Int64(content.utf8.count), sha256: DocumentExtractor.sha256String(content),
                                status: .ready, chunkCount: chunks.count
                            )
                            try? store.upsertFile(rec, chunks: chunks.map { ($0, unitVec) })
                        }
                        try? store.setMetaValue("1400", for: "chunk_target_chars")
                    }
                }
                let mDB = session.rag.engine.indexer.meetingsDatabaseURL(spaceKey: spec.spaceKey)
                if let ms = try? session.rag.engine.indexer.store(at: mDB, spaceKey: spec.spaceKey, dimensions: spec.dimensions) {
                    let draftChunk = ChunkDraft(
                        sourceKind: .meetingSummary, sourceId: "demo-m1", sourceName: "Q4 Architecture Review",
                        locator: "Summary · Action Items", chunkIndex: 0,
                        text: "Agreed on 120ms Redis failover SLA and full-jitter exponential backoff before Q4 launch.",
                        timestamp: Date().addingTimeInterval(-86400)
                    )
                    let mRec = IndexedFileRecord(
                        relativePath: "demo-m1", absolutePath: "demo-m1", mtime: Date().timeIntervalSince1970,
                        size: 120, sha256: "demo", status: .ready, chunkCount: 1
                    )
                    try? ms.upsertFile(mRec, chunks: [(draftChunk, unitVec)])
                }
                session.settings.ragSelectedProjectID = proj1.id
            }

            // Seed a realistic saved meeting with audio waveform, transcript, and summary for History view.
            var savedMeeting = Meeting(title: "Q4 Architecture & Failover Review", mode: .both)
            savedMeeting.generatedTitle = "Q4 Architecture & Failover Review"
            savedMeeting.context = "Discuss Redis Sentinel failover SLA, exponential backoff jitter, and Q4 canary rollout thresholds."
            savedMeeting.summary = """
                ## Key Decisions
                - Confirmed Redis Sentinel failover target: **< 120ms p99** cached reads and **< 3s** primary promotion.
                - Standardized bounded exponential backoff with **full jitter** (50ms base, 2.0s cap, max 4 retries).
                - Canary rollouts will hold at 5% traffic for 15 minutes with automatic rollback above 0.3% HTTP 5xx.

                ## Action Items
                - **Alex:** Publish the updated failover runbook and verify staging chaos tests by Friday.
                - **Elena:** Roll out the jittered retry middleware across payment and webhook workers.
                """
            savedMeeting.end = savedMeeting.start.addingTimeInterval(1840)
            if (try? Store.create(&savedMeeting)) != nil {
                let sampleCount = 16_000 * 6
                var pcm = [Int16](repeating: 0, count: sampleCount)
                for i in 0..<sampleCount {
                    let t = Double(i) / 16_000.0
                    let env = 0.25 + 0.75 * abs(sin(t * 2.4)) * abs(cos(t * 0.7))
                    pcm[i] = Int16(sin(t * 2 * .pi * 310) * 18_000 * env)
                }
                let rawPCM = pcm.withUnsafeBytes { Data($0) }
                let wav = Data.wavHeader(rawPCM.count) + rawPCM
                try? wav.write(to: savedMeeting.audio(.system))
                try? wav.write(to: savedMeeting.audio(.mic))

                let demoLines: [Line] = [
                    Line(time: 0.6, speaker: "Other", text: "Let's walk through our Q4 reliability targets before we freeze the release branch."),
                    Line(time: 1.9, speaker: "Me", text: "Sounds good — our Redis Sentinel failover SLA is capped at 120 milliseconds p99 for read cache and under 3 seconds for promotion."),
                    Line(time: 3.4, speaker: "Other", text: "What about downstream retry storms right after a failover event?"),
                    Line(time: 4.8, speaker: "Me", text: "Every worker uses bounded exponential backoff starting at 50ms with full jitter up to 2 seconds and 4 max attempts."),
                ]
                for ln in demoLines { try? Store.append(ln, "transcript", savedMeeting) }
                try? Store.save(savedMeeting)
                session.refresh()
            }

            session.draft.title = "Weekly Staff Engineering Sync"
            session.draft.context = "Agenda: Redis Sentinel failover SLA, retry jitter policy, and Q4 canary rollout thresholds."
            session.draft.files = [
                Attachment(name: "Q4-Architecture-Proposal.pdf", text: "Redis failover architecture overview..."),
            ]

            session.rag.applyShowcaseState(
                runtimeInstalled: true,
                installedLocalEmbeddings: ["qwen3-embedding-0.6b-q4"],
                installedLocalRerankers: ["bge-reranker-v2-m3-q4"],
                testQuery: "Redis failover SLA and exponential backoff",
                testSummary: "2 hits · L0 RRF · 6 ms",
                testSnippets: [
                    RAGSnippet(
                        sourceName: "redis-failover-sla.md",
                        locator: "Retry & Exponential Backoff Policy",
                        sourceKind: .document,
                        text: "Retry & Exponential Backoff Policy\nAll downstream workers must implement bounded exponential backoff starting at 50ms with full jitter (cap 2.0s, max 4 attempts) so thundering herds never saturate the newly promoted primary node.\n\nProduction webhook processing requires Redis Sentinel automatic failover to complete within 120ms p99 for cached read traffic and under 3 seconds for primary promotion.",
                        score: 0.942
                    ),
                    RAGSnippet(
                        sourceName: "Q4 Architecture Review",
                        locator: "Summary · Action Items",
                        sourceKind: .meetingSummary,
                        text: "Q4 Architecture Review — Summary · Action Items\nAgreed on 120ms Redis failover SLA and full-jitter exponential backoff before Q4 launch. Automated canary rollback triggers immediately if HTTP 5xx exceeds 0.3%.",
                        score: 0.876
                    ),
                ]
            )
            session.rag.refresh(settings: session.settings)

            // 1. Main Window: Meeting (Home)
            main.setContentSize(NSSize(width: 1020, height: 740))
            main.center()
            session.page = .home
            showMain()
            try? await Task.sleep(for: .milliseconds(500))
            await saveWindow(main, "home")

            // 2. Main Window: Documents (Micro-RAG + Full Scrollable Search Test)
            main.setContentSize(NSSize(width: 1020, height: 920))
            main.center()
            session.page = .documents
            try? await Task.sleep(for: .milliseconds(500))
            await saveWindow(main, "documents")

            // 3. RAG Models & Rerank Configuration Sheet
            let sheetWin = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
                styleMask: [.titled, .closable], backing: .buffered, defer: false
            )
            sheetWin.title = "Embedding & Rerank Settings"
            sheetWin.appearance = NSAppearance(named: .aqua)
            sheetWin.contentView = NSHostingView(rootView: RAGModelConfigSheet(s: session, coordinator: session.rag) {})
            sheetWin.center()
            try? await Task.sleep(for: .milliseconds(400))
            await saveWindow(sheetWin, "rag-models")
            sheetWin.orderOut(nil)

            // 4. Main Window: History Detail (Synced Lyrics + Waveform + Summary)
            main.setContentSize(NSSize(width: 1020, height: 700))
            main.center()
            main.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if let first = session.archives.first {
                do {
                    let testPlayer = try AVAudioPlayer(contentsOf: first.audio(.system))
                    print("showcase: testPlayer duration=\(testPlayer.duration)")
                } catch {
                    print("showcase: testPlayer error=\(error)")
                }
                session.meeting = nil
                session.page = .history
                session.detail = false
                try? await Task.sleep(for: .milliseconds(200))
                session.open(first)
                try? await Task.sleep(for: .milliseconds(900))
                await saveWindow(main, "history")
            }

            // 5. Main Window: Settings -> General (top + scrolled bottom showing RAG & Auto-Update), Panel (Stealth), Speech, Models
            main.setContentSize(NSSize(width: 1020, height: 740))
            main.center()
            session.page = .settings
            session.prefTab = .general
            try? await Task.sleep(for: .milliseconds(450))
            await saveWindow(main, "settings-general")
            if let cv = main.contentView {
                scrollAllScrollViewsToBottom(in: cv)
                try? await Task.sleep(for: .milliseconds(300))
                await saveWindow(main, "settings-updates")
            }

            main.setContentSize(NSSize(width: 1020, height: 700))
            main.center()
            session.prefTab = .appearance
            try? await Task.sleep(for: .milliseconds(450))
            await saveWindow(main, "settings-panel")

            session.prefTab = .speech
            try? await Task.sleep(for: .milliseconds(1000))
            await saveWindow(main, "settings-speech")

            session.prefTab = .models
            try? await Task.sleep(for: .milliseconds(450))
            await saveWindow(main, "settings-models")

            // 6. Floating Meeting Panel (Dark Mode + Stealth + RAG ON + Citations + Code Answer)
            session.meeting = savedMeeting
            session.recording = true
            session.elapsed = 148
            session.levels = [.system: 0.65, .mic: 0.38]
            session.silent = []
            session.webSearch = false
            session.ragSearch = true
            session.settings.stealth = true
            session.lines = [
                Line(time: 142, speaker: "Other", text: "What's our Redis failover SLA, and how should workers handle retries right after primary promotion?")
            ]
            session.translations = [
                Line(time: 143, speaker: "System Translation", text: "Quel est notre SLA de basculement Redis, et comment les workers doivent-ils gérer les tentatives après promotion ?")
            ]
            session.replies = [
                Reply(
                    question: "What Should I Say",
                    answer: """
                        Our failover SLA is **under 120ms p99** for cached reads and **under 3 seconds** for primary promotion. To prevent retry storms on the new primary, every worker uses bounded exponential backoff with **full jitter** (50ms base, 2.0s cap, max 4 attempts):

                        ```python
                        import random, time

                        def retry_backoff(attempt: int, base: float = 0.05, cap: float = 2.0) -> None:
                            delay = min(cap, base * (2 ** attempt))
                            time.sleep(random.uniform(0, delay))
                        ```
                        """,
                    model: "Gemini · gemini-2.5-flash · RAG",
                    ragCitations: [
                        "redis-failover-sla.md (Retry & Exponential Backoff Policy)",
                        "Q4 Architecture Review (Summary · Action Items)",
                    ]
                )
            ]
            panel.setContentSize(NSSize(width: 720, height: 505))
            showOverlay()
            try? await Task.sleep(for: .milliseconds(650))
            saveView(panel.contentView!, "panel", darkBackdrop: true)

            // 7. Standalone Floating Bilingual Captions Mode (English UI)
            session.settings.subtitles = true
            subtitles.setContentSize(NSSize(width: 780, height: 155))
            showOverlay()
            try? await Task.sleep(for: .milliseconds(550))
            saveView(subtitles.contentView!, "subtitles", darkBackdrop: true)

            try? FileManager.default.removeItem(at: docsBase)
            session.settings.subtitles = false
            session.settings.stealth = false
            session.recording = false
            NSApp.terminate(nil)
        }
    #endif
}
