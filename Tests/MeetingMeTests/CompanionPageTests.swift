import WebKit
import XCTest

@testable import MeetingMe

/// The shipped page in WebKit against the real server.
@MainActor final class CompanionPageTests: XCTestCase {
    private func wait(_ page: WKWebView, _ condition: String, line: UInt = #line) async throws {
        for _ in 0..<400 {
            // WebKit drops a script that is running while the page changes. Ask again.
            if (try? await page.evaluateJavaScript("!!(\(condition))")) as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("Never became true: \(condition)", line: line)
    }

    func testPageShowsProgressAndForgetsEverythingWhenTheSessionEnds() async throws {
        var state = CompanionState(
            recording: true, transcript: [.init(time: 3, speaker: "S", text: "PRIVATE LINE")],
            replies: [.init(question: "Q1", answer: "PRIVATE ANSWER", model: "m")])
        let server = RemoteCompanionServer(initialState: state)
        let port = try await server.start(bindLAN: false, port: 0)
        addTeardownBlock { server.stop() }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // WebKit draws no frames for a view that is not on screen.
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: "window.requestAnimationFrame=(work)=>setTimeout(work,0)", injectionTime: .atDocumentStart,
                forMainFrameOnly: true))
        let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        let shown = "$('#lines').textContent.includes('PRIVATE LINE')&&!$('dialog').open"
        let forgotten = "$('dialog').open&&!document.body.innerText.includes('PRIVATE')&&!$('#said').textContent&&!$('.shell').textContent.includes('PRIVATE')"

        page.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/#token=\(server.authToken)")!))
        while page.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        try await wait(page, shown)
        try await wait(page, "!location.href.includes('token')&&$$('[data-ask]:disabled').length===0")

        state.busy = true
        state.streamingModel = "Switched to backup"
        server.broadcast(state)
        try await wait(page, "$('#stream').textContent.includes('Switched to backup')")
        try await wait(page, "$$('[data-ask]:not(:disabled)').length===0&&!$('#cancel').hidden&&$('#send').hidden")
        state.busy = false
        state.replies.append(.init(question: "Q2", answer: "PRIVATE SECOND", model: "m"))
        server.broadcast(state)
        try await wait(page, "$('#said').textContent==='PRIVATE SECOND'&&$$('[data-ask]:disabled').length===0")

        _ = try await page.evaluateJavaScript("$('#logout').click()")
        try await wait(page, forgotten + "&&!$('#auth-error').textContent")

        // A QR code from an earlier session, scanned while the sign-in dialog is already open.
        _ = try await page.evaluateJavaScript("location.hash='#token=old';0")
        try await wait(page, forgotten + "&&$('#auth-error').textContent===t('badToken')")
        _ = try await page.evaluateJavaScript("location.hash='#token=\(server.authToken)';0")
        try await wait(page, shown)

        // A restart issues another token, so the stream closes and the page must not keep the old meeting.
        _ = try await server.start(bindLAN: false, port: port)
        try await wait(page, forgotten + "&&$('#auth-error').textContent===t('expired')")
    }
}
