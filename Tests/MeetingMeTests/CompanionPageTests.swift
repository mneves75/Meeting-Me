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

    private func open(_ server: RemoteCompanionServer, _ port: UInt16) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // WebKit draws no frames for a view that is not on screen.
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: "window.requestAnimationFrame=(work)=>setTimeout(work,0)", injectionTime: .atDocumentStart,
                forMainFrameOnly: true))
        let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        page.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/#token=\(server.authToken)")!))
        while page.isLoading { try await Task.sleep(for: .milliseconds(10)) }
        return page
    }

    func testPageShowsProgressAndForgetsEverythingWhenTheSessionEnds() async throws {
        var state = CompanionState(
            recording: true, transcript: [.init(time: 3, speaker: "S", text: "PRIVATE LINE")],
            replies: [.init(question: "Q1", answer: "PRIVATE ANSWER", model: "m")])
        let server = RemoteCompanionServer(initialState: state)
        let port = try await server.start(bindLAN: false, port: 0)
        addTeardownBlock { server.stop() }

        let shown = "$('#lines').textContent.includes('PRIVATE LINE')&&!$('dialog').open"
        let forgotten = "$('dialog').open&&!document.body.innerText.includes('PRIVATE')&&!$('#said').textContent&&!$('.shell').textContent.includes('PRIVATE')"

        let page = try await open(server, port)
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

    func testSearchButtonNamesItsDestinationAndSendsOnlyThatTextToIt() async throws {
        let old = CompanionState.ResearchTarget(id: UUID(), name: "OpenAI · old")
        var state = CompanionState(recording: true)
        state.screenInsight = .init(
            headline: "H", bullets: ["b"], suggestedQuestion: "", researchQuery: "QUIC", isCurrent: false)
        state.researchTarget = old
        let server = RemoteCompanionServer(initialState: state)
        var received = [CompanionCommand](), result = CompanionDispatchResult.conflict("target_changed")
        server.setHandler {
            received.append($0)
            return result
        }
        let port = try await server.start(bindLAN: false, port: 0)
        addTeardownBlock { server.stop() }
        let page = try await open(server, port)

        // The destination comes before the button, so a short pane cannot hide it.
        try await wait(page, "$('#insight .to').textContent.endsWith('OpenAI · old')")
        try await wait(page, "$('#insight .to').nextSibling.contains($('#insight [data-look-up]'))")
        try await wait(page, "$('#insight').textContent.startsWith(t('previousSlide'))")
        _ = try await page.evaluateJavaScript("$('#insight [data-look-up]').click()")
        try await wait(page, "$('#notice').textContent===t('target_changed')")

        // The button on screen is reused, and must follow the new destination.
        let new = CompanionState.ResearchTarget(id: UUID(), name: "xAI · new")
        state.researchTarget = new
        server.broadcast(state)
        try await wait(page, "$('#insight .to').textContent.endsWith('xAI · new')")
        result = .accepted
        _ = try await page.evaluateJavaScript("$('#insight [data-look-up]').click()")
        for _ in 0..<400 where received.count < 2 { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(received, [.research("QUIC", old), .research("QUIC", new)])

        // A tap sends all the text on the button. When the pane cuts the button off, the tap only shows the rest. The
        // second pane is shorter than the button.
        for (size, fits) in [(NSSize(width: 390, height: 844), true), (NSSize(width: 568, height: 320), false)] {
            let words = String(repeating: "recovery ", count: fits ? 9 : 8)
            let long = words + String(repeating: "x", count: 160 - words.count)
            state.screenInsight = .init(
                headline: "H", bullets: [String(repeating: "b ", count: 400)], suggestedQuestion: "",
                researchQuery: long, isCurrent: true)
            server.broadcast(state)
            page.setFrameSize(size)
            try await wait(
                page,
                "innerWidth===\(Int(size.width))&&$('#insight [data-look-up]').textContent.endsWith(': \(long)')")
            _ = try await page.evaluateJavaScript("$('#tab-context').click();$('#insight').scrollTop=0")
            let shown = """
                (()=>{const button=$('#insight [data-look-up]'),text=document.createRange();text.selectNodeContents(button);
                const [t,b,pane]=[text,button,$('#insight')].map((e)=>e.getBoundingClientRect());
                return t.height>0&&t.left>=b.left&&t.right<=b.right&&t.top>=b.top&&t.bottom<=b.bottom&&b.right<=pane.right
                &&b.bottom<=pane.bottom+1&&(b.height<=pane.height)===\(fits)&&(!\(fits)||b.top>=pane.top-1);})()
                """
            try await wait(page, "!\(shown)")
            let sent = received.count
            _ = try await page.evaluateJavaScript("$('#insight [data-look-up]').click()")
            try await wait(page, shown)
            XCTAssertEqual(received.count, sent, "Sent text that was not on screen")
            _ = try await page.evaluateJavaScript("$('#insight [data-look-up]').click()")
            for _ in 0..<400 where received.count == sent { try await Task.sleep(for: .milliseconds(25)) }
            XCTAssertEqual(received.last, .research(long, new))
        }

        state.research = .init(query: "QUIC", status: .searching)
        server.broadcast(state)
        try await wait(page, "$('#replies').textContent.includes(t('searching'))")
        try await wait(page, "$('[data-look-up]').disabled")
        state.research = nil
        let link = try XCTUnwrap(ResearchSource(link: "https://example.com/a", title: "Source"))
        state.replies = [.init(question: "QUIC", answer: "FOUND", model: "m", sources: [link])]
        server.broadcast(state)
        try await wait(page, "$('#replies a')?.href==='https://example.com/a'")
        try await wait(page, "$('#said').textContent==='FOUND'")
        try await wait(page, "!$('[data-look-up]').disabled")
    }
}
