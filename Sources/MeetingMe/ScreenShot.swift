import AppKit
@preconcurrency import ScreenCaptureKit

struct RegionCapture {
    let display: UInt32
    let rect: CGRect
    let size: CGSize
}
enum ScreenShot {
    static let follow = UInt32.max

    /// ScreenCaptureKit can lose a request and never answer, even after cancellation: it happens while two
    /// processes with one identity use it, such as two copies of the app. Without a limit the chat could not send
    /// again and Analyze Now would stay busy. A late answer is ignored: the caller already has its error.
    static func answered<T: Sendable>(
        within limit: Duration = .seconds(10), _ request: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let (answers, answer) = AsyncThrowingStream<T, Error>.makeStream()
        let work = Task {
            do { answer.yield(try await request()) } catch { answer.finish(throwing: error) }
        }
        let timer = Task {
            try await Task.sleep(for: limit)
            answer.finish(throwing: Failure(tr(
                "macOS 未响应截图请求，请重试。", en: "macOS did not answer the screen capture. Try again.",
                fr: "macOS n'a pas répondu à la capture d'écran. Réessaie.",
                es: "macOS no respondió a la captura de pantalla. Inténtalo de nuevo.",
                pt: "O macOS não respondeu à captura de tela. Tente de novo.", in: L10n.current)))
        }
        defer { work.cancel(); timer.cancel() }
        for try await value in answers { return value }
        throw CancellationError()
    }

    static func crop(_ rect: CGRect, screen: CGSize, pixels: CGSize) -> CGRect {
        let sx = pixels.width / screen.width, sy = pixels.height / screen.height
        return CGRect(
            x: rect.minX * sx, y: (screen.height - rect.maxY) * sy, width: rect.width * sx, height: rect.height * sy
        ).integral.intersection(CGRect(origin: .zero, size: pixels))
    }
    static func capture(_ s: Settings, overlay: UInt32, region: CGRect? = nil, screen: CGSize? = nil) async throws
        -> Data
    {
        // A test that forgot its own image must not get the user's screen.
        guard !Store.underTest else { throw CancellationError() }
        return try await answered { try await displayImage(s, overlay: overlay, region: region, screen: screen) }
    }

    static func captureWindow(_ windowID: CGWindowID, settings s: Settings) async throws -> Data {
        try await answered { try await windowImage(windowID, settings: s) }
    }

    private static func displayImage(_ s: Settings, overlay: UInt32, region: CGRect?, screen: CGSize?) async throws -> Data {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let id = region != nil || s.display == follow ? overlay : (s.display == 0 ? CGMainDisplayID() : s.display)
        let l = s.resolvedLanguage
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw Failure(tr("所选显示器已断开，请重新选择。", en: "Selected display is disconnected. Choose another display.", fr: "L'écran sélectionné est déconnecté. Choisis-en un autre.", es: "La pantalla seleccionada está desconectada. Elige otra.", pt: "A tela selecionada foi desconectada. Escolha outra tela.", in: l))
        }
        let apps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        guard !apps.isEmpty else { throw Failure(tr("无法确认已排除 Meeting Me 窗口，已取消截图。", en: "Could not verify Meeting Me windows were excluded; screenshot cancelled.", fr: "Impossible de confirmer l'exclusion des fenêtres Meeting Me ; capture annulée.", es: "No se pudo confirmar la exclusión de ventanas de Meeting Me; captura cancelada.", pt: "Não foi possível confirmar a exclusão das janelas do Meeting Me. A captura de tela foi cancelada.", in: l)) }
        let filter = SCContentFilter(display: display, excludingApplications: apps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let scale = Double(filter.pointPixelScale)
        config.width = Int(Double(display.width) * scale); config.height = Int(Double(display.height) * scale)
        config.showsCursor = false
        var image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        if let region, let screen {
            let bounds = crop(region, screen: screen, pixels: CGSize(width: image.width, height: image.height))
            guard !bounds.isEmpty, let cropped = image.cropping(to: bounds) else { throw Failure(tr("选区为空", en: "Selection is empty", fr: "Sélection vide", es: "La selección está vacía", pt: "A seleção está vazia", in: l)) }
            image = cropped
        }
        return try encodeJPEG(image, settings: s)
    }

    private static func windowImage(_ windowID: CGWindowID, settings s: Settings) async throws -> Data {
        let l = s.resolvedLanguage
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }), window.frame.width >= 1,
            window.frame.height >= 1
        else {
            throw Failure(tr(
                "所选窗口已关闭或不可见。",
                en: "The selected window is closed or not visible.",
                fr: "La fenêtre sélectionnée est fermée ou invisible.",
                es: "La ventana seleccionada está cerrada o no visible.",
                pt: "A janela selecionada foi fechada ou não está visível.",
                in: l))
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = Double(filter.pointPixelScale)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((window.frame.width * scale).rounded()))
        config.height = max(1, Int((window.frame.height * scale).rounded()))
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return try encodeJPEG(image, settings: s)
    }

    private static func encodeJPEG(_ source: CGImage, settings s: Settings) throws -> Data {
        let l = s.resolvedLanguage
        var image = source
        if !s.originalImage, max(image.width, image.height) > 1920 {
            let ratio = 1920.0 / Double(max(image.width, image.height))
            let width = max(1, Int(Double(image.width) * ratio)), height = max(1, Int(Double(image.height) * ratio))
            guard
                let ctx = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw Failure(tr("无法缩放截图", en: "Could not resize screenshot", fr: "Impossible de redimensionner la capture", es: "No se pudo redimensionar la captura", pt: "Não foi possível redimensionar a captura de tela", in: l)) }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let resized = ctx.makeImage() else { throw Failure(tr("无法缩放截图", en: "Could not resize screenshot", fr: "Impossible de redimensionner la capture", es: "No se pudo redimensionar la captura", pt: "Não foi possível redimensionar a captura de tela", in: l)) }
            image = resized
        }
        guard
            let data = NSBitmapImageRep(cgImage: image).representation(
                using: .jpeg, properties: [.compressionFactor: s.originalImage ? 0.98 : 0.84])
        else { throw Failure(tr("无法编码截图", en: "Could not encode screenshot", fr: "Impossible d'encoder la capture", es: "No se pudo codificar la captura", pt: "Não foi possível codificar a captura de tela", in: l)) }
        return data
    }
}
final class RegionView: NSView {
    var done: ((CGRect?) -> Void)?
    private var start: NSPoint?, rect: CGRect?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func mouseDown(with event: NSEvent) { start = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let p = convert(event.locationInWindow, from: nil)
        rect = CGRect(
            x: min(p.x, start.x), y: min(p.y, start.y), width: abs(p.x - start.x), height: abs(p.y - start.y)
        ).intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard let rect, rect.width >= 4, rect.height >= 4 else { done?(nil); return }
        done?(rect)
    }
    override func rightMouseDown(with event: NSEvent) { done?(nil) }
    override func cancelOperation(_ sender: Any?) { done?(nil) }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { done?(nil) } }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.16).setFill(); bounds.fill()
        if let rect {
            NSColor.clear.setFill(); rect.fill(using: .copy)
            NSColor.systemMint.setStroke(); let path = NSBezierPath(rect: rect); path.lineWidth = 2; path.stroke()
        }
    }
}
