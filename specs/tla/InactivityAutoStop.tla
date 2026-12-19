---- MODULE InactivityAutoStop ----
EXTENDS Naturals

CONSTANTS IdleLimit, CountdownMax

VARIABLES
    state,
    timeoutEnabled,
    busy,
    idleTicks,
    countdownLeft

vars == <<state, timeoutEnabled, busy, idleTicks, countdownLeft>>

States == {"idle", "active", "countdown", "stopped"}

TypeOK ==
    /\ state \in States
    /\ timeoutEnabled \in BOOLEAN
    /\ busy \in BOOLEAN
    /\ idleTicks \in 0..IdleLimit
    /\ countdownLeft \in 0..CountdownMax

Init ==
    /\ state = "idle"
    /\ timeoutEnabled = TRUE
    /\ busy = FALSE
    /\ idleTicks = 0
    /\ countdownLeft = 0

StartSession ==
    /\ state \in {"idle", "stopped"}
    /\ state' = "active"
    /\ idleTicks' = 0
    /\ countdownLeft' = 0
    /\ busy' = FALSE
    /\ UNCHANGED <<timeoutEnabled>>

ToggleTimeout ==
    /\ state \in {"active", "countdown"}
    /\ timeoutEnabled' = ~timeoutEnabled
    /\ IF ~timeoutEnabled'
       THEN /\ state' = "active"
            /\ countdownLeft' = 0
       ELSE /\ state' = state
            /\ countdownLeft' = countdownLeft
    /\ UNCHANGED <<busy, idleTicks>>

SetBusy ==
    /\ state \in {"active", "countdown"}
    /\ ~busy
    /\ busy' = TRUE
    /\ state' = "active"
    /\ idleTicks' = 0
    /\ countdownLeft' = 0
    /\ UNCHANGED <<timeoutEnabled>>

ClearBusy ==
    /\ busy
    /\ busy' = FALSE
    /\ UNCHANGED <<state, timeoutEnabled, idleTicks, countdownLeft>>

NoteActivity ==
    /\ state \in {"active", "countdown"}
    /\ state' = "active"
    /\ idleTicks' = 0
    /\ countdownLeft' = 0
    /\ UNCHANGED <<timeoutEnabled, busy>>

Tick ==
    /\ state \in {"active", "countdown"}
    /\ IF ~timeoutEnabled \/ busy
       THEN /\ state' = "active"
            /\ idleTicks' = 0
            /\ countdownLeft' = 0
       ELSE IF state = "active"
            THEN IF idleTicks + 1 >= IdleLimit
                 THEN /\ state' = "countdown"
                      /\ idleTicks' = IdleLimit
                      /\ countdownLeft' = CountdownMax
                 ELSE /\ state' = "active"
                      /\ idleTicks' = idleTicks + 1
                      /\ countdownLeft' = 0
            ELSE IF countdownLeft <= 1
                 THEN /\ state' = "stopped"
                      /\ idleTicks' = IdleLimit
                      /\ countdownLeft' = 0
                 ELSE /\ state' = "countdown"
                      /\ idleTicks' = IdleLimit
                      /\ countdownLeft' = countdownLeft - 1
    /\ UNCHANGED <<timeoutEnabled, busy>>

ManualStop ==
    /\ state \in {"active", "countdown"}
    /\ state' = "stopped"
    /\ busy' = FALSE
    /\ idleTicks' = 0
    /\ countdownLeft' = 0
    /\ UNCHANGED <<timeoutEnabled>>

Next ==
    \/ StartSession
    \/ ToggleTimeout
    \/ SetBusy
    \/ ClearBusy
    \/ NoteActivity
    \/ Tick
    \/ ManualStop

Spec == Init /\ [][Next]_vars

\* Safety Invariants
BusyNeverCountsDown == busy => state # "countdown"
DisabledNeverStops == (~timeoutEnabled) => (state # "countdown")
CountdownPositiveWhenCounting == (state = "countdown") => (countdownLeft > 0)
====
