import Foundation

enum CompanionAction: String, CaseIterable, Codable, Sendable {
    case explainConcept, webResearch, explainSlide, recap, summary
    case toggleHidden, toggleWeb, toggleRAG, toggleConceptWatch, toggleZeroFocus
    case toggleScreenWatch, cycleScreenProfile, analyzeScreenNow
    case cancelAsk
}

/// Everything a paired browser may ask the app to do.
enum CompanionCommand: Equatable, Sendable {
    case ask(CompanionAskPayload)
    /// Searches the web for this text alone, with the provider the browser showed next to it.
    case research(String, CompanionState.ResearchTarget)
    case action(CompanionAction)
    case dismissConcept(UUID)
    case dismissScreenInsight
}

struct CompanionAskPayload: Codable, Equatable, Sendable {
    var question: String
    var webSearch: Bool?
    var ragSearch: Bool?
}

enum CompanionDispatchResult: Equatable, Sendable {
    case accepted
    case conflict(String)
}

/// What the browser shows. A field belongs here only if the page renders it: all of it crosses the network.
struct CompanionState: Codable, Equatable, Sendable {
    struct Line: Codable, Equatable, Sendable {
        /// Whole seconds from the start of the meeting.
        let time: Int
        let speaker: String
        let text: String
    }
    struct Concept: Codable, Equatable, Sendable {
        let id: UUID
        let term: String
        let summary: String
        let whyItMatters: String
        let researchQuery: String
    }
    struct Answer: Codable, Equatable, Sendable {
        let question: String
        let answer: String
        let model: String
        /// Pages the answer cites. Absent when there are none.
        var sources: [ResearchSource]?
    }
    /// Who receives a search. A tap is refused when this has changed since the browser drew it.
    struct ResearchTarget: Codable, Equatable, Sendable {
        let id: UUID
        let name: String
    }
    struct Research: Codable, Equatable, Sendable {
        enum Status: String, Codable, Sendable { case searching, noResults, searchFailed }
        let query: String
        let status: Status
    }
    struct Insight: Codable, Equatable, Sendable {
        let headline: String
        let bullets: [String]
        let suggestedQuestion: String
        let researchQuery: String
        /// False once the presentation has moved on.
        var isCurrent = true
    }
    struct Slide: Codable, Equatable, Sendable {
        let time: Int
        let title: String
        let ocr: String
    }

    var recording = false
    var zeroFocus = true
    var overlayHidden = false
    var webSearch = false
    var ragSearch = false
    var conceptWatch = false
    var busy = false
    var progress = ""
    var streamingQuestion = ""
    var streamingAnswer = ""
    var streamingModel = ""
    var screenWatchActive = false
    var screenWatchPhase = "off"
    var screenWatchProfile = "presentation"
    var screenInsight: Insight?
    var research: Research?
    var researchTarget: ResearchTarget?
    var slideTimeline = [Slide]()
    var transcript = [Line]()
    var concepts = [Concept]()
    var replies = [Answer]()

    /// The difference between two states, encoded as
    /// `{"set":{field:value},"more":"answer text to append","lists":{"transcript":[skip,keep,[rows]]}}`.
    ///
    /// A list becomes `old[skip ..< skip + keep] + rows`, so a sliding window or a growing last line costs one row.
    struct Delta: Encodable {
        let old: CompanionState
        let new: CompanionState
        private enum Part: CodingKey { case set, more, lists }

        func encode(to encoder: Encoder) throws {
            var root = encoder.container(keyedBy: Part.self)
            var set = root.nestedContainer(keyedBy: CodingKeys.self, forKey: .set)
            func field<T: Encodable & Equatable>(_ key: CodingKeys, _ path: KeyPath<CompanionState, T>) throws {
                if old[keyPath: path] != new[keyPath: path] { try set.encode(new[keyPath: path], forKey: key) }
            }
            try field(.recording, \.recording)
            try field(.zeroFocus, \.zeroFocus)
            try field(.overlayHidden, \.overlayHidden)
            try field(.webSearch, \.webSearch)
            try field(.ragSearch, \.ragSearch)
            try field(.conceptWatch, \.conceptWatch)
            try field(.busy, \.busy)
            try field(.progress, \.progress)
            try field(.streamingQuestion, \.streamingQuestion)
            try field(.streamingModel, \.streamingModel)
            try field(.screenWatchActive, \.screenWatchActive)
            try field(.screenWatchPhase, \.screenWatchPhase)
            try field(.screenWatchProfile, \.screenWatchProfile)
            try field(.screenInsight, \.screenInsight)
            try field(.research, \.research)
            try field(.researchTarget, \.researchTarget)
            // Compared as bytes: a new combining mark can merge into the last sent character.
            if new.streamingAnswer.utf8.starts(with: old.streamingAnswer.utf8) {
                let more = new.streamingAnswer.utf8.dropFirst(old.streamingAnswer.utf8.count)
                if !more.isEmpty { try root.encode(String(decoding: more, as: UTF8.self), forKey: .more) }
            } else {
                try set.encode(new.streamingAnswer, forKey: .streamingAnswer)
            }

            var lists = root.nestedContainer(keyedBy: CodingKeys.self, forKey: .lists)
            func list<T: Encodable & Equatable>(_ key: CodingKeys, _ path: KeyPath<CompanionState, [T]>) throws {
                let old = old[keyPath: path], new = new[keyPath: path]
                guard old != new else { return }
                let skip = new.first.flatMap { old.firstIndex(of: $0) } ?? 0
                let keep = zip(old.dropFirst(skip), new).prefix { $0 == $1 }.count
                var splice = lists.nestedUnkeyedContainer(forKey: key)
                try splice.encode(skip)
                try splice.encode(keep)
                try splice.encode(Array(new.dropFirst(keep)))
            }
            try list(.transcript, \.transcript)
            try list(.replies, \.replies)
            try list(.concepts, \.concepts)
            try list(.slideTimeline, \.slideTimeline)
        }
    }
}
