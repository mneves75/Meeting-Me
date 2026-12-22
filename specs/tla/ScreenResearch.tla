---- MODULE ScreenResearch ----
\* The research card (Sources/MeetingMe/ScreenResearch.swift, ScreenResearchState).
\* A cancelled request can still answer later, so `wire` keeps every request that may respond.
EXTENDS Naturals, FiniteSets

CONSTANTS PerMinute, PerMeeting, MaxRequests

VARIABLES
    phase,      \* what the card shows
    origin,     \* who started the live request
    mode,       \* automatic research setting
    minute,     \* automatic searches in the last minute
    total,      \* automatic searches in this meeting
    live,       \* id of the live request, 0 when there is none
    wire,       \* ids of requests that may still answer
    shown,      \* id of the request whose result is on screen, 0 when there is none
    issued      \* requests created so far

vars == <<phase, origin, mode, minute, total, live, wire, shown, issued>>

Modes == {"off", "suggest", "local", "web"}
Sending == {"local", "web"}

TypeOK ==
    /\ phase \in {"idle", "reviewing", "searching", "finished"}
    /\ origin \in {"none", "manual", "automatic"}
    /\ mode \in Modes
    /\ minute \in 0..PerMinute
    /\ total \in 0..PerMeeting
    /\ issued \in 0..MaxRequests
    /\ live \in 0..issued
    /\ shown \in 0..issued
    /\ wire \subseteq 1..issued

Init ==
    /\ phase = "idle" /\ origin = "none" /\ mode \in Modes
    /\ minute = 0 /\ total = 0
    /\ live = 0 /\ wire = {} /\ shown = 0 /\ issued = 0

UserBusy == phase = "searching" \/ (phase = "reviewing" /\ origin = "manual")

New(p, o) ==
    /\ issued < MaxRequests
    /\ issued' = issued + 1 /\ live' = issued + 1
    /\ phase' = p /\ origin' = o /\ shown' = 0

Clear == phase' = "idle" /\ origin' = "none" /\ live' = 0 /\ shown' = 0

OfferSuggestion ==
    /\ mode = "suggest" /\ ~UserBusy
    /\ New("reviewing", "automatic")
    /\ UNCHANGED <<mode, minute, total, wire>>

OfferSearch ==
    /\ mode \in Sending /\ ~UserBusy
    /\ minute < PerMinute /\ total < PerMeeting
    /\ New("searching", "automatic")
    /\ wire' = wire \cup {issued + 1}
    /\ minute' = minute + 1 /\ total' = total + 1
    /\ UNCHANGED mode

Propose ==
    /\ New("reviewing", "manual")
    /\ UNCHANGED <<mode, minute, total, wire>>

Edit ==
    /\ phase = "reviewing" /\ origin' = "manual"
    /\ UNCHANGED <<phase, mode, minute, total, live, wire, shown, issued>>

Submit ==
    /\ phase = "reviewing"
    /\ phase' = "searching" /\ origin' = "manual" /\ wire' = wire \cup {live}
    /\ UNCHANGED <<mode, minute, total, live, shown, issued>>

\* Any request on the wire may answer. Only the live one is accepted.
Respond ==
    \E id \in wire:
        /\ wire' = wire \ {id}
        /\ IF phase = "searching" /\ id = live
           THEN phase' = "finished" /\ shown' = id
           ELSE UNCHANGED <<phase, shown>>
        /\ UNCHANGED <<origin, mode, minute, total, live, issued>>

Dismiss ==
    /\ Clear
    /\ UNCHANGED <<mode, minute, total, wire, issued>>

DropAutomatic ==
    IF origin = "automatic" THEN Clear ELSE UNCHANGED <<phase, origin, live, shown>>

ChangeTarget ==
    /\ DropAutomatic
    /\ UNCHANGED <<mode, minute, total, wire, issued>>

SetMode ==
    /\ mode' \in Modes \ {mode}
    /\ DropAutomatic
    /\ UNCHANGED <<minute, total, wire, issued>>

MinutePasses ==
    /\ minute' = 0
    /\ UNCHANGED <<phase, origin, mode, total, live, wire, shown, issued>>

EndMeeting ==
    /\ Clear /\ minute' = 0 /\ total' = 0
    /\ UNCHANGED <<mode, wire, issued>>

Next ==
    \/ OfferSuggestion \/ OfferSearch \/ Propose \/ Edit \/ Submit \/ Respond \/ Dismiss
    \/ ChangeTarget \/ SetMode \/ MinutePasses \/ EndMeeting

Spec == Init /\ [][Next]_vars

\* A late answer never appears under another request.
ResultMatchesRequest == phase = "finished" => shown = live /\ live # 0
IdleHoldsNothing == phase = "idle" <=> live = 0
OriginMatchesPhase == phase = "idle" <=> origin = "none"
OffMeansNoAutomaticWork == mode = "off" => origin # "automatic"
AutomaticSearchNeedsConsent == phase = "searching" /\ origin = "automatic" => mode \in Sending

\* The next slide never replaces a query the user is writing or waiting for.
UserWorkIsKept == [][UserBusy /\ live' # live /\ live' # 0 => origin' = "manual"]_vars
====
