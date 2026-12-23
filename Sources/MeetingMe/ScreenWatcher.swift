import AppKit
import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import ScreenCaptureKit

struct ShareableWindowInfo: Identifiable, Equatable, Sendable {
    let id: CGWindowID
    let title: String
    let appName: String
    let frame: CGRect

    var displayLabel: String {
        let app = appName.clean
        let t = title.clean
        if app.isEmpty {
            return t.isEmpty
                ? tr("窗口 \(id)", en: "Window \(id)", fr: "Fenêtre \(id)", es: "Ventana \(id)", pt: "Janela \(id)", in: L10n.current)
                : t
        }
        if t.isEmpty { return app }
        return "\(app) — \(t)"
    }
}

struct CapturedScreenFrame: @unchecked Sendable {
    let image: CGImage
    let features: VisualFrameFeatures
    let timestamp: TimeInterval
}

/// Dual-backend ScreenCaptureKit watcher:
/// - Default: `SCStream` at 1 FPS with `SCStreamFrameInfo.dirtyRects` early-out (zero per-frame SCShareableContent churn).
/// - Optional: Discrete snapshot loop every 2.5s via `SCScreenshotManager.captureImage`.
/// Properly stops capture on pause/hide so macOS clears the menu-bar capture indicator immediately.
@MainActor final class ScreenWatcher {
    typealias FrameHandler = @MainActor (CapturedScreenFrame) -> Void
    typealias StatusHandler = @MainActor (ScreenWatchPhase, String?) -> Void

    private var stream: SCStream?
    private var streamOutput: StreamOutputRelay?
    private var snapshotTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private let captureQueue = DispatchQueue(label: "local.meetingme.screenwatch.capture", qos: .utility)
    private let frameGate = FrameGateBox()
    private var startToken = UUID()

    private final class FrameGateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var isProcessing = false
        private var deliveredBaseline = false

        func reset() {
            lock.withLock {
                isProcessing = false
                deliveredBaseline = false
            }
        }

        func tryAcquire(hasDirtyRects: Bool) -> Bool {
            lock.withLock {
                if isProcessing { return false }
                if !hasDirtyRects && deliveredBaseline { return false }
                isProcessing = true
                return true
            }
        }

        func markBaselineDelivered() {
            lock.withLock { deliveredBaseline = true }
        }

        func release() {
            lock.withLock { isProcessing = false }
        }
    }

    static func listWindows() async throws -> [ShareableWindowInfo] {
        // Even a list made here would cut off a capture in another test process.
        guard !Store.underTest else { return [] }
        let content = try await ScreenShot.answered {
            try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        return content.windows.compactMap { win in
            guard win.isOnScreen else { return nil }
            guard let app = win.owningApplication, app.processID != ownPID else { return nil }
            guard win.frame.width >= 120, win.frame.height >= 80 else { return nil }
            let appName = app.applicationName.clean
            let title = (win.title ?? "").clean
            guard !appName.isEmpty || !title.isEmpty else { return nil }
            return ShareableWindowInfo(id: win.windowID, title: title, appName: appName, frame: win.frame)
        }.sorted { lhs, rhs in
            lhs.displayLabel.localizedStandardCompare(rhs.displayLabel) == .orderedAscending
        }
    }

    /// A minimized window or one on another Space disappears from the picker but still exists.
    static func windowExists(_ id: CGWindowID) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [JSON] else { return true }
        return windows.contains { $0[kCGWindowNumber as String] as? CGWindowID == id }
    }

    /// The window in front, which is what the user is looking at because the overlay never takes focus.
    static func frontmost(of windows: [ShareableWindowInfo]) -> ShareableWindowInfo? {
        let onScreen =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [JSON] ?? []
        let candidates = Dictionary(windows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return onScreen.lazy.filter { $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { ($0[kCGWindowNumber as String] as? CGWindowID).flatMap { candidates[$0] } }.first
    }

    nonisolated static func encodeJPEG(image: CGImage, lod: ImageDetail) -> Data? {
        let maxEdge: Double = (lod == .high) ? 1600.0 : 1024.0
        let quality: Double = (lod == .high) ? 0.84 : 0.72
        let targetImage: CGImage
        let longest = Double(max(image.width, image.height))
        if longest > maxEdge {
            let ratio = maxEdge / longest
            let width = max(1, Int(Double(image.width) * ratio))
            let height = max(1, Int(Double(image.height) * ratio))
            guard
                let ctx = CGContext(
                    data: nil,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                )
            else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let resized = ctx.makeImage() else { return nil }
            targetImage = resized
        } else {
            targetImage = image
        }
        return NSBitmapImageRep(cgImage: targetImage).representation(
            using: .jpeg,
            properties: [.compressionFactor: quality]
        )
    }

    func start(
        settings: Settings,
        targetWindowID: CGWindowID?,
        region: RegionCapture?,
        fallbackDisplayID: UInt32,
        onFrame: @escaping FrameHandler,
        onHeartbeat: (@MainActor (TimeInterval) -> Void)? = nil,
        onStatus: @escaping StatusHandler
    ) async throws {
        let token = UUID()
        await stop(replacingWith: token)
        // Tests feed their own frames. A capture opened here would cut off the one in another test process.
        guard startToken == token, !Store.underTest else { return }
        frameGate.reset()

        // A superseded start must not report an error against the replacement stream.
        let content: SCShareableContent
        do {
            content = try await ScreenShot.answered {
                try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            }
        } catch where startToken != token {
            return
        }
        guard startToken == token else { return }

        let (filter, size, cropRegion) = try makeFilter(
            content: content,
            settings: settings,
            targetWindowID: targetWindowID,
            region: region,
            fallbackDisplayID: fallbackDisplayID
        )

        let config = SCStreamConfiguration()
        let capEdge = 1600.0
        let longest = max(size.width, size.height)
        let scale = longest > capEdge ? (capEdge / longest) : 1.0
        config.width = max(16, Int(size.width * scale) & ~1)
        config.height = max(16, Int(size.height * scale) & ~1)
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA

        onStatus(.watching, nil)

        switch settings.screenWatch.captureMode {
        case .scStream1FPS:
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            config.queueDepth = 2
            let relay = StreamOutputRelay(
                handler: { [weak self] sampleBuffer in
                    guard let self else { return }
                    self.handleSampleBuffer(
                        sampleBuffer,
                        token: token,
                        cropRegion: cropRegion,
                        onFrame: onFrame
                    )
                },
                onStopWithError: { [weak self] error in
                    Task { @MainActor [weak self] in
                        guard let self, self.startToken == token else { return }
                        onStatus(.error, error.localizedDescription)
                        await self.stop()
                    }
                }
            )
            let newStream = SCStream(filter: filter, configuration: config, delegate: relay)
            try newStream.addStreamOutput(relay, type: .screen, sampleHandlerQueue: captureQueue)
            do {
                try await newStream.startCapture()
            } catch where startToken != token {
                return
            }
            guard startToken == token else {
                try? await newStream.stopCapture()
                return
            }
            self.stream = newStream
            self.streamOutput = relay
            if let onHeartbeat {
                heartbeatTask = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled, let self, self.startToken == token else { break }
                        onHeartbeat(ProcessInfo.processInfo.systemUptime)
                    }
                }
            }

        case .discreteSnapshot:
            snapshotTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, self.startToken == token else { break }
                    do {
                        let image = try await ScreenShot.answered {
                            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                        }
                        try Task.checkCancellation()
                        guard self.startToken == token else { break }
                        let finalImage = Self.applyRegionCrop(to: image, region: cropRegion)
                        if let finalImage {
                            let features = await Task.detached(priority: .utility) {
                                VisionFeatureExtractor.extract(from: finalImage, hasDirtyRects: true)
                            }.value
                            guard self.startToken == token else { break }
                            let frame = CapturedScreenFrame(
                                image: finalImage,
                                features: features,
                                timestamp: ProcessInfo.processInfo.systemUptime
                            )
                            onFrame(frame)
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        if self.startToken == token {
                            onStatus(.error, error.localizedDescription)
                        }
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(2500))
                }
            }
        }
    }

    func stop(replacingWith token: UUID = UUID()) async {
        startToken = token
        heartbeatTask?.cancel()
        heartbeatTask = nil
        snapshotTask?.cancel()
        snapshotTask = nil
        if let activeStream = stream {
            stream = nil
            streamOutput = nil
            try? await activeStream.stopCapture()
        }
    }

    nonisolated private func handleSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        token: UUID,
        cropRegion: (rect: CGRect, screen: CGSize)?,
        onFrame: @escaping FrameHandler
    ) {
        guard CMSampleBufferIsValid(sampleBuffer) else { return }
        guard let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer,
            createIfNecessary: false
        ) as? [[SCStreamFrameInfo: Any]],
            let attachments = attachmentsArray.first
        else { return }

        if let statusRaw = attachments[.status] as? Int,
            let status = SCFrameStatus(rawValue: statusRaw),
            status != .complete
        {
            return
        }

        let hasDirtyRects = Self.extractHasDirtyRects(from: attachments)
        guard frameGate.tryAcquire(hasDirtyRects: hasDirtyRects) else { return }

        defer {
            frameGate.release()
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard let rawImage = Self.makeCGImage(from: pixelBuffer) else { return }
        guard let finalImage = Self.applyRegionCrop(to: rawImage, region: cropRegion) else { return }

        let features = VisionFeatureExtractor.extract(from: finalImage, hasDirtyRects: hasDirtyRects)
        frameGate.markBaselineDelivered()
        let frame = CapturedScreenFrame(
            image: finalImage,
            features: features,
            timestamp: ProcessInfo.processInfo.systemUptime
        )
        Task { @MainActor [weak self] in
            guard let self, self.startToken == token else { return }
            onFrame(frame)
        }
    }

    private func makeFilter(
        content: SCShareableContent,
        settings: Settings,
        targetWindowID: CGWindowID?,
        region: RegionCapture?,
        fallbackDisplayID: UInt32
    ) throws -> (SCContentFilter, CGSize, (rect: CGRect, screen: CGSize)?) {
        let l = settings.resolvedLanguage
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        guard !ownApps.isEmpty else {
            throw Failure(
                tr(
                    "无法排除 Meeting Me 窗口，已取消屏幕观察。",
                    en: "Could not exclude Meeting Me windows from capture.",
                    fr: "Impossible d'exclure les fenêtres Meeting Me.",
                    es: "No se pudieron excluir las ventanas de Meeting Me.",
                    pt: "Não foi possível excluir as janelas do Meeting Me da captura.",
                    in: l
                )
            )
        }

        switch settings.screenWatch.targetKind {
        case .window:
            guard let targetWindowID,
                let scWindow = content.windows.first(where: { $0.windowID == targetWindowID })
            else {
                throw Failure(
                    tr(
                        "请先选择要观察的窗口。",
                        en: "Select a target window first.",
                        fr: "Choisis d'abord une fenêtre à observer.",
                        es: "Elige primero una ventana para observar.",
                        pt: "Selecione primeiro uma janela para observar.",
                        in: l
                    )
                )
            }
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let scale = Double(filter.pointPixelScale)
            return (
                filter,
                CGSize(width: scWindow.frame.width * scale, height: scWindow.frame.height * scale),
                nil
            )

        case .region:
            guard let region else {
                throw Failure(
                    tr(
                        "请先框选要观察的屏幕区域。",
                        en: "Select a screen region first.",
                        fr: "Sélectionne d'abord une zone d'écran.",
                        es: "Selecciona primero una región de pantalla.",
                        pt: "Selecione primeiro uma região (ROI) para observar.",
                        in: l
                    )
                )
            }
            guard let display = content.displays.first(where: { $0.displayID == region.display }) else {
                throw Failure(
                    tr(
                        "选区所在的显示器已断开。",
                        en: "Display for the selected region is disconnected.",
                        fr: "L'écran de la zone sélectionnée est déconnecté.",
                        es: "La pantalla de la región seleccionada está desconectada.",
                        pt: "O monitor da região selecionada foi desconectado.",
                        in: l
                    )
                )
            }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let scale = Double(filter.pointPixelScale)
            return (
                filter,
                CGSize(width: Double(display.width) * scale, height: Double(display.height) * scale),
                (rect: region.rect, screen: region.size)
            )

        case .display:
            let id = settings.display == ScreenShot.follow
                ? fallbackDisplayID
                : (settings.display == 0 ? CGMainDisplayID() : settings.display)
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                throw Failure(
                    tr(
                        "未找到可用显示器。",
                        en: "No available display found.",
                        fr: "Aucun écran disponible.",
                        es: "No hay pantallas disponibles.",
                        pt: "Nenhum monitor disponível encontrado.",
                        in: l
                    )
                )
            }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let scale = Double(filter.pointPixelScale)
            return (
                filter,
                CGSize(width: Double(display.width) * scale, height: Double(display.height) * scale),
                nil
            )
        }
    }

    nonisolated private static func extractHasDirtyRects(from attachments: [SCStreamFrameInfo: Any]) -> Bool {
        guard let rawDirty = attachments[.dirtyRects] else { return true }
        if let rects = rawDirty as? [CGRect] {
            return !rects.isEmpty
        }
        if let arr = rawDirty as? [Any] {
            if arr.isEmpty { return false }
            for item in arr {
                if let val = item as? NSValue {
                    if !val.rectValue.isEmpty { return true }
                } else if let dict = item as? NSDictionary,
                    let rect = CGRect(dictionaryRepresentation: dict as CFDictionary),
                    !rect.isEmpty
                {
                    return true
                }
            }
            return false
        }
        return true
    }

    nonisolated private static func makeCGImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard
            let context = CGContext(
                data: baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        else { return nil }
        return context.makeImage()
    }

    nonisolated private static func applyRegionCrop(
        to image: CGImage,
        region: (rect: CGRect, screen: CGSize)?
    ) -> CGImage? {
        guard let region else { return image }
        let bounds = ScreenShot.crop(
            region.rect,
            screen: region.screen,
            pixels: CGSize(width: image.width, height: image.height)
        )
        guard !bounds.isEmpty else { return nil }
        return image.cropping(to: bounds)
    }
}

private final class StreamOutputRelay: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let handler: @Sendable (CMSampleBuffer) -> Void
    let onStopWithError: @Sendable (Error) -> Void

    init(
        handler: @escaping @Sendable (CMSampleBuffer) -> Void,
        onStopWithError: @escaping @Sendable (Error) -> Void
    ) {
        self.handler = handler
        self.onStopWithError = onStopWithError
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen else { return }
        handler(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStopWithError(error)
    }
}
