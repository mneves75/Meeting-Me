---- MODULE MeetingLifecycle ----
\* MeetingPhase in Session.swift. Recognition and translation answer late, so every callback carries the
\* generation it was started in, and a result from another generation is dropped.
EXTENDS Naturals

CONSTANTS MaxGeneration, Fault

VARIABLES phase, kind, generation, devices, waiting, meeting, lines

vars == <<phase, kind, generation, devices, waiting, meeting, lines>>

TypeOK ==
    /\ phase \in {"idle", "preparing", "opening", "running", "closing"}
    /\ kind \in {"none", "meeting", "test"}
    /\ generation \in 0..MaxGeneration
    /\ devices \in BOOLEAN
    /\ waiting \subseteq 0..MaxGeneration
    /\ meeting \in 0..MaxGeneration
    /\ lines \subseteq 0..MaxGeneration

Init ==
    /\ phase = "idle"
    /\ kind = "none"
    /\ generation = 0
    /\ devices = FALSE
    /\ waiting = {}
    /\ meeting = 0
    /\ lines = {}

Prepare ==
    /\ phase = "idle"
    /\ phase' = "preparing"
    /\ UNCHANGED <<kind, generation, devices, waiting, meeting, lines>>

\* No microphone permission, or the meeting folder cannot be created.
Refuse ==
    /\ phase = "preparing"
    /\ phase' = "idle"
    /\ UNCHANGED <<kind, generation, devices, waiting, meeting, lines>>

Open(k) ==
    /\ phase = "preparing"
    /\ generation + 1 < MaxGeneration
    /\ phase' = "opening"
    /\ kind' = k
    /\ generation' = generation + 1
    /\ meeting' = generation'
    /\ lines' = {}
    /\ UNCHANGED <<devices, waiting>>

Connect ==
    /\ phase = "opening"
    /\ ~devices
    /\ devices' = TRUE
    /\ UNCHANGED <<phase, kind, generation, waiting, meeting, lines>>

Ready ==
    /\ phase = "opening"
    /\ devices
    /\ phase' = "running"
    /\ UNCHANGED <<kind, generation, devices, waiting, meeting, lines>>

Speak ==
    /\ devices
    /\ waiting' = waiting \union {generation}
    /\ UNCHANGED <<phase, kind, generation, devices, meeting, lines>>

Result(g) ==
    /\ waiting' = waiting \ {g}
    /\ lines' = IF g = generation \/ Fault = "acceptLateResults" THEN lines \union {g} ELSE lines
    /\ UNCHANGED <<phase, kind, generation, devices, meeting>>

\* Stop, or a device that failed to open. The microphone closes before the last words are awaited.
Close ==
    /\ phase \in {"opening", "running"}
    /\ phase' = "closing"
    /\ devices' = (Fault = "leaveDevicesOpen" /\ devices)
    /\ UNCHANGED <<kind, generation, waiting, meeting, lines>>

\* All answers arrived, or 18 seconds passed: `waiting` can still hold requests.
Closed ==
    /\ phase = "closing"
    /\ phase' = "idle"
    /\ kind' = "none"
    /\ generation' = IF Fault = "keepGeneration" THEN generation ELSE generation + 1
    /\ UNCHANGED <<devices, waiting, meeting, lines>>

Next ==
    \/ Prepare \/ Refuse \/ Connect \/ Ready \/ Speak \/ Close \/ Closed
    \/ \E k \in {"meeting", "test"}: Open(k)
    \/ \E g \in waiting: Result(g)

Spec == Init /\ [][Next]_vars /\ WF_vars(Closed)

KindMatchesPhase == (kind = "none") <=> (phase \in {"idle", "preparing"})
MicrophoneOnlyInAMeeting == devices => phase \in {"opening", "running"}
LinesBelongToTheMeeting == lines \subseteq {meeting}
FinishedMeetingNeverChanges == [][(phase = "idle") => lines' = lines]_vars
AlwaysFinishes == (phase = "closing") ~> (phase = "idle")
====
