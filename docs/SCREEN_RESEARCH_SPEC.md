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
- **Automatic mode**, in Settings, `Off` by default:
  - `Off`: no automatic work.
  - `Suggest`: prepares the query for review. Sends nothing.
  - `Local documents`: searches one selected project with the local GGUF embedding model. Sends nothing outside the Mac.
  - `Web`: searches with one provider chosen for this purpose. Without a chosen provider it behaves as `Suggest`.
- A web request carries the query, the answer language and fixed instructions. Never transcript, history, background,
  attachments, OCR text, document excerpts or images.
- One request, one provider, no failover.
- An answer counts as sourced only when the response contains at least one valid `http(s)` citation. Otherwise it is
  labelled as having no sources.
- Automatic work is skipped when: the slide is no longer current, the model gave no research reason, the query repeats,
  the query or screen contains sensitive data, the query looks like an instruction or a link, a manual research is open,
  or the budget is spent (default 1 per minute and 10 per meeting; attempts count, not successes).
- Changing the target, the mode or the meeting discards automatic work in flight.
- The first start watches the front window. When a chosen window closes, watching stops until the user picks another.
- Analyze Now captures a new frame unless Screen Watch is streaming the current one.
- **Open questions**: suggested questions stay visible until asked, dismissed or answered later in the presentation. The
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
6. Companion: the "search web" button uses the same path (after v2.8.0 lands, which rewrites that page).

## Not adopted

Electron, a hidden browser, Tesseract, mouse or keyboard control, Accessibility access, continuous cloud streaming,
keyword matching presented as fact checking, and automatic approval of actions.

## Known limits

- Citations prove that a provider returned a source, not that the claim is true.
- Google asks apps to render its Search Suggestions widget with grounded Gemini answers. The app lists the sources but
  does not embed that HTML.
