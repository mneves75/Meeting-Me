# Screen research: spec and plan

Origin: a read-only study of [Open Skydive](https://github.com/Valen-Team/open-skydive) (Apache-2.0). No code was copied.
Open Skydive never searches because the screen changed; it searches only on an explicit command, with approval for each
query. Meeting Me already detects slide changes better, so this work adds a safe search step behind that detector.

## Problems in v2.7.1

| # | Problem | Effect |
|---|---|---|
| 1 | "Deepen" and the concept "Web" button went through `Session.ask` | A web search about one slide sent the transcript, background, attachments and earlier answers |
| 2 | Provider citations were discarded and the "Web" label came from the request flag | An answer from memory looked like a sourced answer |
| 3 | A web request silently failed over to every other enabled provider | The query reached companies the user did not pick |
| 4 | Analyze Now reused the last frame after the target changed or capture paused, and fell back to the whole display | The wrong window could be sent |
| 5 | An insight about the previous slide looked current | Help for slide 3 shown on slide 4 |
| 6 | `suggestedQuestion` was generated and never shown | Paid for, not used |

## Behaviour

- **Manual research** ("Deepen", concept "Web"): shows the query and the destination, editable, before anything is sent.
  The card has room for the longest query. Characters that are not displayed are removed, because a slide can hide text
  in them. What is checked, shown and sent is the same text.
- **From a paired phone**: the button shows the exact query and the provider that receives it, so the tap is the review.
  When the pane cuts the button off, a tap shows the rest of its text and sends nothing.
  `POST /api/research` carries that text and the provider shown. If the Mac now uses another provider, it refuses with
  `target_changed` and searches nothing. The phone sees the search running, a failure, or the answer with its cited pages.
  It never replaces text typed on the Mac, and automatic results stay on the Mac.
- **Automatic mode**, in Settings, `Off` by default:
  - `Off`: no automatic work.
  - `Suggest`: prepares the query for review. Sends nothing.
  - `Local documents`: searches one selected project with the local GGUF embedding model. Sends nothing outside the Mac.
  - `Web`: searches with one provider chosen for this purpose. Without a chosen provider it behaves as `Suggest`. So
    does a query that names a site, such as `Node.js` or `203.0.113.5`: some search tools open pages, and a host name can
    carry meeting text to its owner.
- A web request carries the query, the answer language and fixed instructions. Never transcript, history, background,
  attachments, OCR text, document excerpts or images. The provider gets a search tool and no tool that opens links from
  the prompt. DeepSeek has one, and the app does not use it for meeting questions either.
- One request, one provider, no failover. A query over 160 characters is refused, never cut. When a model writes one that
  long, the card offers the title instead.
- Text the user typed is replaced only when the user closes the card. A failed search can be edited and sent again.
- With Zero-Focus on, the query is shown as text, with a button to edit it.
- An answer counts as sourced only when its text carries at least one valid `http(s)` citation. Search results that the
  answer does not cite do not count. A manual answer without citations is labelled as having no sources. Automatic answers without citations are discarded. Links show their real host, and a link
  inside an answer opens only if it is a web page.
- Automatic work is skipped when: the slide is no longer current, the model gave no research reason, the query repeats,
  the query contains personal data, the query or the screen contains a password or key, the query looks like an
  instruction or contains a link, with or without `https://`, a manual research is open, or the budget is spent (default
  1 per minute and 10 per meeting; attempts count, not successes).
- An email address or phone number on the slide does not stop a search, because speakers show their own. It is never sent.
- Changing the target or the meeting discards automatic work in flight, including a screen capture. An analysis that began
  under another mode, provider or project still shows its insight but starts no research.
- One capture or analysis runs at a time. Its place is taken before the first wait, so a second Analyze Now cannot
  overtake it. A capture that macOS does not answer fails after 10 seconds, counting every step of it.
- With "follow the panel", moving the panel to another display changes the target.
- When the slide changes, an automatic suggestion, search or result stays and is labelled as from the previous slide.
  The phone shows the same label on the insight.
- The watcher keeps the last dirty frame received while busy. The next free heartbeat checks it against the completed baseline and respects the cooldown and rate limit. Pausing or stopping the stream marks the previous insight stale. A one-off analysis describes the moment of capture.
- A minimized window stays selected. The first start watches the front window; opening the menu chooses nothing. When a chosen window closes, watching stops until the user picks another.
- Analyze Now captures a new frame unless Screen Watch is streaming the current one.
- **Open questions**: suggested questions stay until asked, dismissed or answered later in the presentation. The panel
  shows the newest three and can show all; the newest ten are checked against each new slide. The
  existing analysis request reports which ones were answered, so this adds no requests.

## Design

- `ScreenResearch.swift`: values, query policy, citation parsing and `ScreenResearchState`, an explicit state machine with
  an injected clock. No I/O.
- `ScreenResearchController.swift`: runs the state machine's effects. Its own `ObservableObject`, so research does not
  redraw everything that observes `Session`.
- `ScreenResearchViews.swift`: the review, progress and result card.
- `specs/tla/ScreenResearch.tla`: the model. A Swift test records a random run and `everystate conform` checks it.

## Slices

1. Request isolation, citations, single provider. Tests read the outgoing `URLRequest`.
2. Freshness: target generation, frame invalidation, "previous slide" label.
3. State machine, budget, query policy, TLA+ model.
4. Automatic modes, settings and card.
5. Open questions.
6. Companion: the "Search the web" buttons on a paired phone use the same path.

## Meeting questions with web search

The toolbar's "Research" action, the "Web" switch and questions typed in the panel ask about the discussion, so they send
the meeting like any other question and may fail over between enabled models. The Mac button says so.
The phone has the same three controls and they behave the same way.

## Not adopted

Electron, a hidden browser, Tesseract, mouse or keyboard control, Accessibility access, continuous cloud streaming,
keyword matching presented as fact checking, and automatic approval of actions.

## Known limits

- Citations prove that a provider returned a source, not that the claim is true.
- The filter for personal data, passwords and keys matches known patterns, so it is best effort. A name or a private project
  title can pass it. That is why automatic web search is off by default, and `Suggest` exists.
- The address check reads host names, IP addresses and their full-width forms. An address that is encoded or spelled out
  in words can still pass, and some search tools open pages on their own. The provider is told not to follow instructions
  found in the query.
- macOS cannot cancel a screen capture it has lost. The app stops waiting, but that request stays suspended until macOS
  answers or the app quits. Each one is small, and only another attempt creates another, so they are not counted.
- Google asks apps to render its Search Suggestions widget with grounded Gemini answers. The app lists the sources but
  does not embed that HTML.
