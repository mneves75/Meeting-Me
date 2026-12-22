import AppKit
import Combine
import XCTest

@testable import MeetingMe

/// Opt-in measurements over a two-hour meeting: `scripts/test.py --bench`.
/// Each prints `BENCH <name> <value> <unit>`; timings are median CPU milliseconds.
@MainActor final class BenchmarkTests: XCTestCase {
    private static let words = "the quarterly revenue forecast moved because regional demand changed after launch".split(separator: " ")
    private static func sentence(_ seed: Int, words count: Int = 14) -> String {
        (0..<count).map { String(words[(seed &* 31 &+ $0 &* 7) % words.count]) }.joined(separator: " ") + "."
    }
    private static func transcript(_ count: Int) -> [Line] {
        (0..<count).map {
            Line(time: Double($0) * 3.6, speaker: $0.isMultiple(of: 3) ? "Me · Mic" : "System · Audio", text: sentence($0))
        }
    }
    private func report(_ name: String, _ value: Double, _ unit: String) {
        print("BENCH \(name) \(String(format: "%.4f", value)) \(unit)")
    }
    /// CPU time of this thread, so other processes on the machine do not change the result.
    private func cpu(_ work: () -> Void) -> Double {
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        work()
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6
    }
    private func median(_ runs: Int, _ work: (Int) -> Void) -> Double {
        (0..<runs).map { run in cpu { work(run) } }.sorted()[runs / 2]
    }
    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MEETING_ME_BENCH"] != nil, "Run scripts/test.py --bench")
        let temporary = FileManager.default.temporaryDirectory.path
        guard Store.root.path.hasPrefix(temporary) else { return XCTFail("Refusing to run on real meetings") }
    }

    func testViewInvalidationsDuringTenSecondsOfAudio() {
        let session = Session()
        session.simulate(.test)
        var invalidations = 0
        let watch = session.objectWillChange.sink { invalidations += 1 }
        for index in 0..<100 {
            let level = Int16(400 + (index % 9) * 300)
            let pcm = Data((0..<1600).flatMap { _ in [UInt8(truncatingIfNeeded: level), UInt8(truncatingIfNeeded: level >> 8)] })
            for source in Source.allCases { session.receive(source, Frame(data: pcm, end: Double(index) / 10)) }
            if index.isMultiple(of: 5) { session.tick() }
        }
        watch.cancel()
        report("session_invalidations_10s_audio", Double(invalidations), "count")
    }

    func testLiveCaptionUpdate() {
        let session = Session()
        session.lines = Self.transcript(2_000)
        let scroll = CaptionHistory(content: "", size: 15, light: false).makeScroll()
        scroll.frame = NSRect(x: 0, y: 0, width: 640, height: 120)
        scroll.layoutSubtreeIfNeeded()
        let partial = Self.sentence(9, words: 120)
        scroll.refresh(session.sourceText, 15, false)
        report("caption_partial_update", median(120) { run in
            let text = String(partial.prefix(10 + run * 5))
            session.pending[.system] = Line(time: 7_300, speaker: "System · Audio", text: text, partial: true)
            scroll.refresh(session.sourceText, 15, false)
        }, "ms")
    }

    func testCompanionSnapshotAndWireBytes() throws {
        let session = Session()
        session.lines = Self.transcript(2_000)
        session.replies = (0..<20).map { Reply(question: Self.sentence($0), answer: Self.sentence($0, words: 120), model: "model") }
        report("companion_snapshot", median(60) { _ in _ = session.companionSnapshot() }, "ms")

        // One minute of live speech: eight partials per second, one final every four seconds.
        var state = session.companionSnapshot(), id = UUID(), encoding = 0.0, raw = 0, sent = 0, frames = 0
        let stream = try XCTUnwrap(GzipStream())
        report("companion_initial_state", Double(stream.compress(Data(RemoteCompanionServer.event("state", state).utf8)).count), "bytes")
        for step in 0..<480 {
            let time = 7_200 + Double(step / 32) * 4
            let text = String(Self.sentence(step / 32, words: 32).prefix(6 + (step % 32) * 6))
            if step % 32 == 31 {
                session.pending = [:]
                session.lines.append(Line(id: id, time: time, speaker: "System · Audio", text: text))
                id = UUID()
            } else {
                session.pending[.system] = Line(id: id, time: time, speaker: "System · Audio", text: text, partial: true)
            }
            let next = session.companionSnapshot()
            guard next != state else { continue }
            encoding += cpu {
                let frame = Data(RemoteCompanionServer.event("delta", CompanionState.Delta(old: state, new: next)).utf8)
                raw += frame.count
                sent += stream.compress(frame).count
            }
            frames += 1
            state = next
        }
        report("companion_live_minute_raw", Double(raw) / 1024, "KiB")
        report("companion_live_minute", Double(sent) / 1024, "KiB")
        report("companion_delta_encode", encoding / Double(frames), "ms_mean")
        let html = Data(RemoteCompanionUI.html.utf8)
        report("companion_shell_gzip", Double(try XCTUnwrap(HTTPCompression.gzip(html)).count), "bytes")
    }

    func testSettingsSliderDrag() throws {
        let session = Session()
        report("settings_slider_step", median(100) { run in session.settings.opacity = Double(run) / 100 }, "ms")
        session.draft.context = Self.sentence(1, words: 2_000)
        report("draft_keystroke", median(100) { _ in session.draft.context += "a" }, "ms")
    }

    func testOpeningALongMeeting() throws {
        var meeting = Meeting()
        try Store.create(&meeting)
        for line in Self.transcript(2_000) { try Store.append(line, "transcript", meeting) }
        report("open_transcript_2000_lines", median(15) { _ in _ = Store.transcript(meeting) }, "ms")
        report("append_transcript_line", median(60) { try? Store.append(Self.transcript(1)[0], "bench\($0 % 2)", meeting) }, "ms")
        for index in 0..<200 {
            var other = Meeting(); other.start = Date(timeIntervalSince1970: Double(index) * 86_400)
            other.summary = Self.sentence(index, words: 200); try Store.create(&other)
        }
        report("list_200_meetings", median(15) { _ in _ = try? Store.meetings() }, "ms")
    }
}
