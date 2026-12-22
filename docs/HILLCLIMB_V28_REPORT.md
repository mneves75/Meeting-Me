# Meeting Me v2.8.0: measurements

Everything here compares v2.8.0 with v2.7.1 (`000576d1`) and was measured, not estimated. Limits are listed at the end.

## How to repeat it

`./init.sh --bench` makes an optimized build and prints one `BENCH` line per metric. The input is synthetic: a two-hour
meeting with 2,000 transcript lines and 20 answers, stored in a temporary folder. Times are the median CPU time of the
main thread, so other programs on the machine change them little. Bytes and counts do not depend on the machine.

## Lag

| What the user does | Metric | v2.7.1 | v2.8.0 |
|---|---|---:|---:|
| Hears speech for ten seconds | `session_invalidations_10s_audio` | 240 redraws of every window | 0; only the meters redraw |
| Watches a live caption grow, two hours in | `caption_partial_update` | 23.11 ms | 1.07 ms |
| Drags the opacity slider | `settings_slider_step` | 1.10 ms a step | 0.03 ms a step |
| Types in a 2,000-word draft | `draft_keystroke` | 0.98 ms a key | 0.002 ms a key |
| Has a phone connected | `companion_snapshot` | 0.139 ms | 0.08 to 0.12 ms |
| Has a phone connected | `companion_delta_encode` | 0.498 ms an update | 0.029 ms an update |

Settings and drafts are still written to disk: the first change at once, the following ones at most four times a second.
The two rows above show work that was merged, not work that disappeared.

The first snapshot row is the weak one: two runs of v2.8.0 gave 0.080 and 0.120 ms, and the second is within the noise
of v2.7.1.

Codex answers also start sooner. With the requests of v2.7.1, a question left Codex after 13 to 32 seconds in five runs.
With those of v2.8.0 it took 0.1 to 2.4 seconds in five runs and 22.6 in a sixth. The Mac was very busy with other work
and has 7 servers and 14 hooks in its Codex settings, so other Macs will see other numbers.

Three more metrics are printed and did not improve: opening a two-hour meeting (8 to 11 ms), listing 200 meetings (17 to
24 ms) and appending a line (0.09 to 0.20 ms). Their code is the same as in v2.7.1. The runs still differed by up to 30%
and more, so a difference of that size in one run means nothing here. A faster way to read a transcript was tried and
dropped: it saved 1.7 ms of 8.7 ms and needed more code.

## Bytes on the wire

| Transfer to the phone | v2.7.1 | v2.8.0 |
|---|---:|---:|
| One minute of live speech | 8,409 KiB | 6 KiB |
| The same minute before compression | 8,409 KiB | 96 KiB |
| First full state | 40,216 bytes | 1,146 bytes |
| The page itself, compressed | 11,257 bytes | 8,977 bytes |

v2.7.1 compressed the page but not the live stream, and sent the visible transcript again on each update. Now each
browser has one compressed stream for the whole connection and receives only the difference from the last state sent to
it. One update is in flight at a time, so a slow phone skips states instead of queueing them.

The synthetic text repeats a small vocabulary, so it compresses better than real speech. The row before compression does not
depend on that: it is 98.9% smaller. A real minute lands between the two rows.

Requests to AI providers are the prompt, the transcript and the images the user chose, and those did not shrink. Codex is
the exception: it added 63 to 74 KB of tool lists, skills and personal instructions to every question. The same test
question now takes 2 KB in total.

## Layout shifts in the phone page

Chromium, cache disabled, 400 ms latency, 50 KB/s, at 390 and 1440 pixels, in Portuguese and English. The score is
Cumulative Layout Shift, counting shifts after user input too.

| Moment | v2.7.1 | v2.8.0 |
|---|---:|---:|
| Load, desktop | 0.163 | 0 |
| Load, phone | 0.013 | 0 |
| An answer lands | 0.025 to 0.080 | 0 |
| Profile button changes text | 0.147 | 0 |
| Typing a question of four lines | not measured | 0.003 desktop, 0.012 phone |
| Switching language | not measured | below 0.001 |

The last two remain: the question box grows with the text, up to 120 pixels, and takes that space from the list above.
A fixed tall box would remove the shift and leave less room for answers on a phone. Labels in another language have
other widths.

### What changed and why

| Change | Cause it removes |
|---|---|
| Labels stay hidden until they are translated | The page painted in one language and moved when the other arrived |
| The empty status strip is gone; errors float above the layout for 8 seconds | An error pushed the content down |
| Columns may shrink below their content | A long progress message pushed Cancel and Sign out off a phone screen |
| Quick actions are as wide as their labels | "Pesquisar" was cut to "Pesqui…" |
| Switches use a grid on desktop and a scrolling row on a phone, with the profile button last | A longer profile name moved every switch after it |
| Answers are in chat order and the live answer is the last row | The live answer was a separate box that covered or pushed the list |
| The model name is above the answer text | Below the text, each new line would push it down |
| Progress shows in the live row until the first words arrive | The row appeared late and moved the list |
| Cancel takes the place of Send | A new button moved the question box |
| "Tela e conceitos" is now "Contexto" | The tab label wrapped on narrow phones |
| Section titles are hidden on a phone where the tab already names them | Repeated text took space from the transcript |
| The screen insight area has a fixed height and slide chips have a full title | New slides changed the height; cut titles could not be read |
| "Nothing yet" messages wait for the connection | They flashed before the first data |
| Buttons react to a press within 120 ms, and motion respects the reduced-motion setting | There was no sign that a tap had worked |
| Lists follow the newest line, and asking a question scrolls to its answer | The answer landed out of view |

36 of 36 interaction checks passed in Chromium and 36 of 36 in WebKit.

## State machines

`./init.sh --tla` checks every state of seven models with `everystate` 0.4.13. It then turns on nine deliberate mistakes,
one at a time, and fails unless a property catches each one.

| Model | States | What it covers |
|---|---:|---|
| `CompanionStream` | 16,622 | Each browser ends on the last state, with one update in flight |
| `MeetingLifecycle` | 240 | Starting, stopping and late results; devices are always released |
| `VisualChangeGate` | 137 | A single slide change is always analyzed |
| `WindowVisibility` | 35 | A hidden app stays hidden when a meeting finishes starting |
| `InactivityAutoStop` | 17 | The countdown can always be cancelled |
| `ScreenWatchLifecycle` | 12 | Pause and resume |
| `StdioTransport` | 7 | A cancelled command-line turn always ends |

The models describe the design. They do not prove that the Swift code follows it. Tests replay real runs of
`ScreenWatchLifecycle`, `InactivityAutoStop` and `VisualChangeGate`. Random walks over real windows and real sockets
cover `WindowVisibility` and `CompanionStream`. For `MeetingLifecycle` there is only an assertion that stops a debug
build on an illegal move, because starting a real meeting needs a microphone and permissions.

## Bugs found on the way

| Bug | How it was found | Guard |
|---|---|---|
| Codex answered with its own tools, 927 on the developer's Mac, and could read any file without asking. Also in v2.4.0 to v2.7.1 | Independent security review, then a test file outside the app that Codex read | `testCodexThatKeepsOrUsesToolsGivesNoAnswer`, and a check with the real Codex that is off by default |
| Every test run since v2.1 overwrote the developer's own `settings.json` and `draft.json` | Reading what the tests wrote | `testStorageNeverTouchesTheUsersDocuments` |
| A meeting that finished starting while the app was hidden showed the overlay again | `WindowVisibility` model | Random walk over real windows |
| Screen Watch stayed paused after the main window brought the overlay back | Same walk | Same walk |
| Cancelling a Companion start could freeze the app: two threads each held a lock the other needed. Also in v2.7.1 | Random cancellation test, then the stacks of a stuck run | `testCancelledStartLeavesNothingListening`, 5 of 24 runs stuck before, 0 of 160 after |
| Renewing the QR code failed with "Address already in use" while a phone was connected. Also in v2.7.1 | The page test in WebKit | `testPageShowsProgressAndForgetsEverythingWhenTheSessionEnds` |
| A removed meeting stayed in meeting search until the next synchronization. Also in v2.7.1 | Independent review | `testMeetingsIndexAndExcludeActiveMeeting` |
| Local search cut words in long text without punctuation | Property test | `testChunksKeepEveryWordInOrderWithinTheLimit` |
| Local search lost the end of very long code lines | Same test | Same test |

Reviews of the candidate also found mistakes made during this work, fixed before release: a paste could be lost in a crash
within 250 ms, a saved search model could get another model's checksum, a late line could push a newer one off the phone,
and the phone no longer showed when a backup model took over.

Projects that are already indexed keep their old chunks until the user picks another chunk size and scans again. The
app does not do this alone, because an online embedding service would charge for it.

### Earlier fixes and their tests

| Fixed earlier | Test today |
|---|---|
| Leftover command-line processes, temporary images, wrong-thread errors, blocked `stderr` | `testRegression…` cases in `LiveScreenAndCLITests`; random splits in `testPropertyJSONLineFramingArbitrarySplits` |
| Keys visible in error messages | `testPropertyCLIErrorSanitizerNeverLeaksSecrets` |
| Animation blocked slide detection forever | `VisualChangeGate` model and its replay test |
| Companion commands refused or repeated | `testCommandsReachTheAppOnceAndRefusalsReachTheBrowser`, `testActionsThatNeedAMeetingAreRefusedWithoutOne` |
| Phone page kept meeting text after signing out, stayed on an expired QR code, left buttons in the wrong state | `testPageShowsProgressAndForgetsEverythingWhenTheSessionEnds`, the real page in WebKit |
| Listener left open after a cancelled start | `testCancelledStartLeavesNothingListening` |
| Companion text diverged between app and phone | `testDeltasRebuildEveryState`, which runs the page's own script |
| Turning off auto-pause left Screen Watch paused | `testRegressionTurningOffAutoPauseResumesAtOnce` |
| Undo brought back a cleared chat; late results after Cancel | `testNewChatDiscardsUndoEvenWhenDraftIsEmpty`, `testLateResultAfterCancellation` |
| First click in the chat panel; panel shadows | `testFloatingPanelAndEditor`, `testPanelBackgroundAlphaLeavesForegroundIntact` |
| Update timer that never fired | No test: the function is below the complexity limit of 5 set for this work |

Not every earlier bug became a property test. Where the failure needs one exact sequence, the test replays that sequence.

## Code size

| | v2.7.1 | v2.8.0 |
|---|---:|---:|
| Lines in `Sources` | 28,177 | 26,855 |
| Cognitive complexity in `Sources` (`cccc`) | 5,526 | 5,105 |

`cccc` could not read a few constructs in 11 files before and 12 files after, so its totals are close, not exact.

Half was the request, and it was not reached. Repeated code was 0.25% of the total, so a cut of that size means removing
features.

## Tests and CI

| | v2.7.1 | v2.8.0 |
|---|---:|---:|
| Checks on GitHub for one push | 158 s | not measured |
| The same 128 tests on the developer's Mac | 8.0 s | 2.7 to 3.2 s |
| The whole suite of v2.8.0, 125 tests, on the same Mac | not comparable | 9.0 s |

GitHub rarely had a free macOS runner for this branch on 2026-12-22. The models and lint passed there once, in 13
seconds, on commit `acf8b31`. The tests never started there in four runs, so they ran only on the developer's Mac.

Each test class now runs in its own process, all at once. v2.8.0 also has new tests, some of them long random runs, so
its whole suite is not faster by the same factor. The slowest class sets the total, because it waits for real
timeouts, sockets and the Vision framework. A hundred times faster would mean replacing those with imitations.

## Limits

- About 800 lines of manual preview code left `App.swift`. It never ran in CI. The window tests cover hiding, sharing
  lock and panel appearance; its checks for click-through, microphone switching and the Dock icon have no replacement.
- That code also made the README screenshots, so new ones have to be taken by hand or from v2.7.1.
- A later SwiftSyntax count found 756 calls without Portuguese in v2.8.0. The earlier estimate was 761. Version 2.8.1 supplies those translations.
- The phone page was checked in desktop Chromium and WebKit at phone width, not on a physical iPhone.
- Codex 0.179.0 was tested and 0.175.0 is refused. The versions between them were not tried.
- `mlx-audio` 0.6.11 gave the same transcript as 0.6.9 with one Nemotron model. Qwen batch mode was not tried.
- A phone page that is open during the update must be reloaded once.
- On macOS 15 and later, some browsers capture the whole screen in a way that ignores window privacy. Hide the overlay
  with `⌃⌥M` before sharing a full screen.
