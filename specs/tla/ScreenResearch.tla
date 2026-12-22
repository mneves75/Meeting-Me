---- MODULE ScreenResearch ----
\* The research card (Sources/MeetingMe/ScreenResearch.swift, ScreenResearchState).
\* A cancelled request can still answer later, so `wire` keeps every request that may respond.
EXTENDS Naturals, FiniteSets

CONSTANTS PerMinute, PerMeeting, MaxRequests, Fault

VARIABLES
    phase,      \* what the card shows
    origin,     \* who started the live request
    edited,     \* the user typed in the live query
    content,    \* the result on screen has something to read
    mode,       \* automatic research setting
    chosen,     \* the user chose a provider for automatic web searches
    minute,     \* automatic searches in the last minute
    aging,      \* those of them that leave the minute at the next half-minute tick
    total,      \* automatic searches in this meeting
    live,       \* id of the live request, 0 when there is none
    wire,       \* ids of requests that may still answer
    shown,      \* id of the request whose result is on screen, 0 when there is none
    issued      \* requests created so far

card == <<phase, origin, edited, content, live, shown>>
setup == <<mode, chosen>>
budget == <<minute, aging, total>>
vars == <<card, setup, budget, wire, issued>>

Modes == {"off", "suggest", "local", "web"}
Sending == {"local", "web"}

\* Web without a chosen provider only suggests.
Effective == IF mode = "web" /\ ~chosen /\ Fault # "webWithoutConsent" THEN "suggest" ELSE mode

TypeOK ==
    /\ phase \in {"idle", "reviewing", "searching", "finished"}
    /\ origin \in {"none", "manual", "automatic"}
    /\ edited \in BOOLEAN /\ content \in BOOLEAN
    /\ mode \in Modes /\ chosen \in BOOLEAN
    /\ minute \in 0..PerMinute /\ aging \in 0..minute
    /\ total \in 0..PerMeeting
    /\ issued \in 0..MaxRequests
    /\ live \in 0..issued
    /\ shown \in 0..issued
    /\ wire \subseteq 1..issued

Init ==
    /\ phase = "idle" /\ origin = "none" /\ edited = FALSE /\ content = FALSE
    /\ mode \in Modes /\ chosen \in BOOLEAN
    /\ minute = 0 /\ aging = 0 /\ total = 0
    /\ live = 0 /\ wire = {} /\ shown = 0 /\ issued = 0

\* The next slide waits for these.
UserBusy ==
    \/ phase = "searching"
    \/ origin = "manual" /\ (phase = "reviewing" \/ (phase = "finished" /\ ~content))

\* Even another proposal by the user does not replace these.
HoldsUserWork ==
    \/ phase = "searching" /\ origin = "manual"
    \/ edited /\ (phase = "reviewing" \/ (phase = "finished" /\ ~content))

New(p, o, e) ==
    /\ issued < MaxRequests
    /\ issued' = issued + 1 /\ live' = issued + 1
    /\ phase' = p /\ origin' = o /\ edited' = e /\ content' = FALSE /\ shown' = 0

Clear ==
    /\ phase' = "idle" /\ origin' = "none" /\ edited' = FALSE /\ content' = FALSE
    /\ live' = 0 /\ shown' = 0

\* In web mode, a query that names a site waits for the user too.
OfferSuggestion ==
    /\ Effective \in {"suggest", "web"} /\ (~UserBusy \/ Fault = "slideReplacesUser")
    /\ New("reviewing", "automatic", FALSE)
    /\ UNCHANGED <<setup, budget, wire>>

OfferSearch ==
    /\ Effective \in Sending /\ ~UserBusy
    /\ (minute < PerMinute /\ total < PerMeeting) \/ Fault = "ignoreBudget"
    /\ New("searching", "automatic", FALSE)
    /\ wire' = wire \cup {issued + 1}
    /\ minute' = minute + 1 /\ total' = total + 1
    /\ UNCHANGED <<setup, aging>>

Propose ==
    /\ ~HoldsUserWork \/ Fault = "discardTypedText"
    /\ New("reviewing", "manual", FALSE)
    /\ UNCHANGED <<setup, budget, wire>>

ReviewAgain ==
    /\ phase = "finished" /\ ~content
    /\ New("reviewing", "manual", edited)
    /\ UNCHANGED <<setup, budget, wire>>

Edit ==
    /\ phase = "reviewing" /\ origin' = "manual" /\ edited' = TRUE
    /\ UNCHANGED <<phase, content, live, shown, setup, budget, wire, issued>>

Submit ==
    /\ phase = "reviewing"
    /\ phase' = "searching" /\ origin' = "manual" /\ wire' = wire \cup {live}
    /\ UNCHANGED <<edited, content, live, shown, setup, budget, issued>>

\* Any request on the wire may answer. Only the live one is accepted.
Respond ==
    \E id \in wire:
        /\ wire' = wire \ {id}
        /\ IF phase = "searching" /\ (id = live \/ Fault = "acceptLateAnswer")
           THEN phase' = "finished" /\ shown' = id /\ content' \in BOOLEAN
           ELSE UNCHANGED <<phase, shown, content>>
        /\ UNCHANGED <<origin, edited, live, setup, budget, issued>>

Dismiss ==
    /\ Clear
    /\ UNCHANGED <<setup, budget, wire, issued>>

DropAutomatic == IF origin = "automatic" THEN Clear ELSE UNCHANGED card

ChangeTarget ==
    /\ DropAutomatic
    /\ UNCHANGED <<setup, budget, wire, issued>>

ChangeSettings ==
    /\ mode' \in Modes /\ chosen' \in BOOLEAN /\ setup' # setup
    /\ IF Fault = "settingsKeepSearch" THEN UNCHANGED card ELSE DropAutomatic
    /\ UNCHANGED <<budget, wire, issued>>

\* Attempts leave the last minute one by one, not all together.
HalfMinutePasses ==
    /\ minute' = minute - aging /\ aging' = minute - aging
    /\ UNCHANGED <<card, setup, total, wire, issued>>

EndMeeting ==
    /\ Clear /\ minute' = 0 /\ aging' = 0 /\ total' = 0
    /\ UNCHANGED <<setup, wire, issued>>

Next ==
    \/ OfferSuggestion \/ OfferSearch \/ Propose \/ ReviewAgain \/ Edit \/ Submit \/ Respond \/ Dismiss
    \/ ChangeTarget \/ ChangeSettings \/ HalfMinutePasses \/ EndMeeting

Spec == Init /\ [][Next]_vars

\* A late answer never appears under another request.
ResultMatchesRequest == phase = "finished" => shown = live /\ live # 0
IdleHoldsNothing == phase = "idle" <=> live = 0
OriginMatchesPhase == phase = "idle" <=> origin = "none"
OffMeansNoAutomaticWork == mode = "off" => origin # "automatic"
AutomaticSearchNeedsConsent ==
    phase = "searching" /\ origin = "automatic" => mode = "local" \/ (mode = "web" /\ chosen)

\* The next slide never replaces a query the user is writing, waiting for or may want to correct.
UserComesFirst == [][UserBusy /\ live' # live /\ live' # 0 => origin' = "manual"]_vars
\* Typed text is lost only when the user dismisses it or the meeting ends. Reopening it keeps it.
TypedTextIsKept == [][HoldsUserWork /\ live' # live /\ live' # 0 => phase = "finished" /\ edited' = edited]_vars
====
