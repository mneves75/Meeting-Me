import Carbon.HIToolbox
import SwiftUI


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
    #if DEBUG
        var isBrieflyHidden: Bool { temporary != nil }
        var isOverlayOnScreen: Bool { panel.isVisible || subtitles.isVisible }
    #endif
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
                CompanionSmoke.run(session.companion, infoPath: smokePath)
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
                        if notification.name == NSWindow.didChangeScreenNotification, let self {
                            self.session.panelMoved(to: self.panelDisplay)
                        }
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
        if session.settings.autoCheckUpdates {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                guard let self, !self.session.recording else { return }
                await self.session.updater.checkForUpdates(manual: false)
            }
        }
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
        // Also ends "hide briefly", whose timer would have resumed Screen Watch.
        session.handleOverlayVisibilityChanged(hidden: false)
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
    /// Opening the devices takes seconds. If the app was hidden or the chat opened meanwhile, it stays that way.
    func startedMeeting() {
        guard isMeetingOverlayHidden else { return showOverlay() }
        session.handleOverlayVisibilityChanged(hidden: true)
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
            pt: "Proteção das janelas reaplicada. Confira o que aparece para quem recebe a transmissão.",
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
            (tr("打开主窗口", en: "Open Main Window", fr: "Ouvrir la fenêtre principale", es: "Abrir ventana principal", pt: "Abrir janela principal", in: l), #selector(showMain), true),
            (tr("打开会议小窗", en: "Open Meeting Panel", fr: "Ouvrir la fenêtre flottante", es: "Abrir panel de reunión", pt: "Abrir painel da reunião", in: l), #selector(showOverlay), session.recording),
            (
                tr("退出鼠标直通", en: "Exit Click-Through", fr: "Quitter le clic traversant", es: "Salir de paso de clic", pt: "Voltar a receber cliques", in: l), #selector(exitPassThrough),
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
        session.saveNow()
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
                pt: "Antes de sair, espere o salvamento terminar ou cancele a importação.",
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
        appMenu.addItem(withTitle: tr("关于 Meeting Me", en: "About Meeting Me", fr: "À propos de Meeting Me", es: "Acerca de Meeting Me", pt: "Sobre o Meeting Me", in: l), action: #selector(about), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: tr("退出 Meeting Me", en: "Quit Meeting Me", fr: "Quitter Meeting Me", es: "Salir de Meeting Me", pt: "Encerrar Meeting Me", in: l), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editTitle = tr("编辑", en: "Edit", fr: "Édition", es: "Edición", pt: "Editar", in: l)
        let edit = NSMenu(title: editTitle)
        menu.addItem(withTitle: editTitle, action: nil, keyEquivalent: "").submenu = edit
        for (name, selector, key) in [
            (tr("撤销", en: "Undo", fr: "Annuler", es: "Deshacer", pt: "Desfazer", in: l), "undo:", "z"),
            (tr("重做", en: "Redo", fr: "Rétablir", es: "Rehacer", pt: "Refazer", in: l), "redo:", "Z"),
            (tr("剪切", en: "Cut", fr: "Couper", es: "Cortar", pt: "Recortar", in: l), "cut:", "x"),
            (tr("复制", en: "Copy", fr: "Copier", es: "Copiar", pt: "Copiar", in: l), "copy:", "c"),
            (tr("粘贴", en: "Paste", fr: "Coller", es: "Pegar", pt: "Colar", in: l), "paste:", "v"),
            (tr("全选", en: "Select All", fr: "Tout sélectionner", es: "Seleccionar todo", pt: "Selecionar tudo", in: l), "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        let meetingTitle = tr("会议", en: "Meeting", fr: "Réunion", es: "Reunión", pt: "Reunião", in: l)
        let windowMenu = NSMenu(title: meetingTitle)
        menu.addItem(withTitle: meetingTitle, action: nil, keyEquivalent: "").submenu = windowMenu
        for (title, action) in [
            (tr("打开主界面", en: "Open Main Window", fr: "Ouvrir la fenêtre principale", es: "Abrir ventana principal", pt: "Abrir janela principal", in: l), #selector(showMain)),
            (Chat.title(l), #selector(showChat)),
            (tr("回到会议小窗", en: "Return to Meeting Panel", fr: "Revenir à la fenêtre flottante", es: "Volver al panel de reunión", pt: "Voltar ao painel da reunião", in: l), #selector(showOverlay)),
            (tr("切换鼠标直通", en: "Toggle Click-Through", fr: "Basculer le clic traversant", es: "Alternar paso de clic", pt: "Alternar passagem de cliques", in: l), #selector(togglePass)),
            (tr("重新应用窗口保护", en: "Reapply Window Protection", fr: "Réappliquer la protection de fenêtre", es: "Reaplicar protección de ventana", pt: "Reaplicar proteção das janelas", in: l), #selector(restorePrivacy)),
        ] {
            windowMenu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if !sharingLocked { NSApp.mainMenu = menu }
        let quick = NSMenu()
        for (title, action) in [
            (tr("打开主界面", en: "Open Main Window", fr: "Ouvrir la fenêtre principale", es: "Abrir ventana principal", pt: "Abrir janela principal", in: l), #selector(showMain)),
            (Chat.title(l), #selector(showChat)),
            (tr("回到会议小窗", en: "Return to Meeting Panel", fr: "Revenir à la fenêtre flottante", es: "Volver al panel de reunión", pt: "Voltar ao painel da reunião", in: l), #selector(showOverlay)),
            (tr("隐藏或恢复窗口", en: "Hide or Show Window", fr: "Masquer ou afficher la fenêtre", es: "Ocultar o mostrar ventana", pt: "Ocultar ou mostrar janela", in: l), #selector(toggleHidden)),
        ] {
            quick.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        quick.addItem(withTitle: tr("限时隐藏小窗", en: "Hide Panel Briefly", fr: "Masquer brièvement", es: "Ocultar brevemente", pt: "Ocultar painel por alguns instantes", in: l), action: #selector(hideBriefly), keyEquivalent: "").target = self
        quick.addItem(withTitle: tr("重新应用窗口保护", en: "Reapply Window Protection", fr: "Réappliquer la protection de fenêtre", es: "Reaplicar protección de ventana", pt: "Reaplicar proteção das janelas", in: l), action: #selector(restorePrivacy), keyEquivalent: "").target = self
        quick.addItem(withTitle: tr("关于 Meeting Me", en: "About Meeting Me", fr: "À propos de Meeting Me", es: "Acerca de Meeting Me", pt: "Sobre o Meeting Me", in: l), action: #selector(about), keyEquivalent: "").target = self
        passItem = quick.addItem(withTitle: tr("鼠标直通", en: "Click-Through", fr: "Clic traversant", es: "Paso de clic", pt: "Passagem de cliques", in: l), action: #selector(togglePass), keyEquivalent: "")
        passItem?.target = self
        quick.addItem(.separator())
        quick.addItem(withTitle: tr("退出 Meeting Me", en: "Quit Meeting Me", fr: "Quitter Meeting Me", es: "Salir de Meeting Me", pt: "Encerrar Meeting Me", in: l), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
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
                session.flash(tr("上一条请求仍在进行", en: "Previous request is still running", fr: "La requête précédente est encore en cours", es: "La solicitud anterior sigue en curso", pt: "A solicitação anterior ainda está em andamento", in: session.lang))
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
            ? tr("关闭鼠标直通", en: "Disable Click-Through", fr: "Désactiver le clic traversant", es: "Desactivar paso de clic", pt: "Desativar passagem de cliques", in: l)
            : tr("鼠标直通", en: "Click-Through", fr: "Clic traversant", es: "Paso de clic", pt: "Passagem de cliques", in: l)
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
}
