---- MODULE VisualChangeGate ----
EXTENDS Naturals

CONSTANTS MaxBudget, CooldownDuration, DwellDuration, MaxDirtyStreak

VARIABLES
    phase,
    hasBaseline,
    pendingChange,
    dwellTicks,
    cooldownTicks,
    budgetUsed,
    isBusy,
    dirtyStreak

vars == <<phase, hasBaseline, pendingChange, dwellTicks, cooldownTicks, budgetUsed, isBusy, dirtyStreak>>

Phases == {"watching", "changing", "settling", "analyzing", "cooldown", "budgetCapped", "pausedHidden"}

TypeOK ==
    /\ phase \in Phases
    /\ hasBaseline \in BOOLEAN
    /\ pendingChange \in BOOLEAN
    /\ dwellTicks \in 0..DwellDuration
    /\ cooldownTicks \in 0..CooldownDuration
    /\ budgetUsed \in 0..MaxBudget
    /\ isBusy \in BOOLEAN
    /\ dirtyStreak \in 0..MaxDirtyStreak

Init ==
    /\ phase = "watching"
    /\ hasBaseline = FALSE
    /\ pendingChange = FALSE
    /\ dwellTicks = 0
    /\ cooldownTicks = 0
    /\ budgetUsed = 0
    /\ isBusy = FALSE
    /\ dirtyStreak = 0

\* Initial baseline frame: honors cooldown and 60s budget even after failed attempts.
ReceiveBaseline ==
    /\ phase # "pausedHidden"
    /\ phase # "analyzing"
    /\ ~isBusy
    /\ ~hasBaseline
    /\ cooldownTicks = 0
    /\ budgetUsed < MaxBudget
    /\ phase' = "analyzing"
    /\ isBusy' = TRUE
    /\ UNCHANGED <<hasBaseline, pendingChange, dwellTicks, cooldownTicks, budgetUsed, dirtyStreak>>

\* Dirty changed frame (e.g. 1-frame slide cut or animation in progress).
\* Bounded by MaxDirtyStreak so continuous animation/blinking cursors cannot starve analysis.
ReceiveDirtyChange ==
    /\ phase # "pausedHidden"
    /\ phase # "analyzing"
    /\ ~isBusy
    /\ hasBaseline
    /\ dirtyStreak < MaxDirtyStreak
    /\ pendingChange' = TRUE
    /\ dwellTicks' = 0
    /\ dirtyStreak' = dirtyStreak + 1
    /\ phase' = "changing"
    /\ UNCHANGED <<hasBaseline, cooldownTicks, budgetUsed, isBusy>>

\* Stable frame following a change increments dwell until ready to analyze.
ReceiveStableFrame ==
    /\ phase # "pausedHidden"
    /\ phase # "analyzing"
    /\ ~isBusy
    /\ hasBaseline
    /\ pendingChange
    /\ IF dwellTicks < DwellDuration
       THEN /\ dwellTicks' = dwellTicks + 1
            /\ phase' = "settling"
            /\ isBusy' = FALSE
       ELSE IF cooldownTicks > 0
            THEN /\ dwellTicks' = dwellTicks
                 /\ phase' = "cooldown"
                 /\ isBusy' = FALSE
            ELSE IF budgetUsed >= MaxBudget
                 THEN /\ dwellTicks' = dwellTicks
                      /\ phase' = "budgetCapped"
                      /\ isBusy' = FALSE
                 ELSE /\ dwellTicks' = dwellTicks
                      /\ phase' = "analyzing"
                      /\ isBusy' = TRUE
    /\ UNCHANGED <<hasBaseline, pendingChange, cooldownTicks, budgetUsed, dirtyStreak>>

\* Idle heartbeat when compositor stops sending dirty rects after a 1-frame slide cut.
ReceiveIdleHeartbeat ==
    /\ phase # "pausedHidden"
    /\ phase # "analyzing"
    /\ ~isBusy
    /\ hasBaseline
    /\ pendingChange
    /\ IF dwellTicks < DwellDuration
       THEN /\ dwellTicks' = dwellTicks + 1
            /\ phase' = "settling"
            /\ isBusy' = FALSE
       ELSE IF cooldownTicks > 0
            THEN /\ dwellTicks' = dwellTicks
                 /\ phase' = "cooldown"
                 /\ isBusy' = FALSE
            ELSE IF budgetUsed >= MaxBudget
                 THEN /\ dwellTicks' = dwellTicks
                      /\ phase' = "budgetCapped"
                      /\ isBusy' = FALSE
                 ELSE /\ dwellTicks' = dwellTicks
                      /\ phase' = "analyzing"
                      /\ isBusy' = TRUE
    /\ UNCHANGED <<hasBaseline, pendingChange, cooldownTicks, budgetUsed, dirtyStreak>>

CompleteAnalysisSuccess ==
    /\ phase = "analyzing"
    /\ isBusy
    /\ hasBaseline' = TRUE
    /\ pendingChange' = FALSE
    /\ dwellTicks' = 0
    /\ dirtyStreak' = 0
    /\ cooldownTicks' = CooldownDuration
    /\ budgetUsed' = IF budgetUsed < MaxBudget THEN budgetUsed + 1 ELSE MaxBudget
    /\ phase' = "cooldown"
    /\ isBusy' = FALSE

CompleteAnalysisFail ==
    /\ phase = "analyzing"
    /\ isBusy
    /\ pendingChange' = FALSE
    /\ dwellTicks' = 0
    /\ dirtyStreak' = 0
    /\ cooldownTicks' = CooldownDuration
    /\ budgetUsed' = IF budgetUsed < MaxBudget THEN budgetUsed + 1 ELSE MaxBudget
    /\ phase' = "cooldown"
    /\ isBusy' = FALSE
    /\ UNCHANGED <<hasBaseline>>

\* Time advances: cooldown drains and rolling 60s window expires one budget slot.
TickTime ==
    /\ phase # "analyzing"
    /\ cooldownTicks' = IF cooldownTicks > 0 THEN cooldownTicks - 1 ELSE 0
    /\ budgetUsed' = IF cooldownTicks = 0 /\ budgetUsed > 0 THEN budgetUsed - 1 ELSE budgetUsed
    /\ IF phase = "pausedHidden"
       THEN phase' = "pausedHidden"
       ELSE IF pendingChange
            THEN phase' = phase
            ELSE IF cooldownTicks' > 0
                 THEN phase' = "cooldown"
                 ELSE IF budgetUsed' >= MaxBudget
                      THEN phase' = "budgetCapped"
                      ELSE phase' = "watching"
    /\ UNCHANGED <<hasBaseline, pendingChange, dwellTicks, isBusy, dirtyStreak>>

PauseHidden ==
    /\ phase # "pausedHidden"
    /\ phase # "analyzing"
    /\ ~isBusy
    /\ phase' = "pausedHidden"
    /\ pendingChange' = FALSE
    /\ dwellTicks' = 0
    /\ dirtyStreak' = 0
    /\ UNCHANGED <<hasBaseline, cooldownTicks, budgetUsed, isBusy>>

ResumeVisible ==
    /\ phase = "pausedHidden"
    /\ phase' = IF cooldownTicks > 0
                THEN "cooldown"
                ELSE IF budgetUsed >= MaxBudget
                     THEN "budgetCapped"
                     ELSE "watching"
    /\ pendingChange' = FALSE
    /\ dwellTicks' = 0
    /\ dirtyStreak' = 0
    /\ UNCHANGED <<hasBaseline, cooldownTicks, budgetUsed, isBusy>>

Reset ==
    /\ phase # "analyzing"
    /\ ~isBusy
    /\ phase' = "watching"
    /\ hasBaseline' = FALSE
    /\ pendingChange' = FALSE
    /\ dwellTicks' = 0
    /\ dirtyStreak' = 0
    /\ cooldownTicks' = 0
    /\ budgetUsed' = 0
    /\ isBusy' = FALSE

Next ==
    \/ ReceiveBaseline
    \/ ReceiveDirtyChange
    \/ ReceiveStableFrame
    \/ ReceiveIdleHeartbeat
    \/ CompleteAnalysisSuccess
    \/ CompleteAnalysisFail
    \/ TickTime
    \/ PauseHidden
    \/ ResumeVisible
    \/ Reset

Fairness ==
    /\ WF_vars(ReceiveIdleHeartbeat)
    /\ WF_vars(TickTime)
    /\ WF_vars(CompleteAnalysisSuccess \/ CompleteAnalysisFail)

Spec == Init /\ [][Next]_vars /\ Fairness

\* Safety Invariants
NeverAnalyzeWhileBusyMismatch == (phase = "analyzing") <=> isBusy
BudgetNeverExceedsCap == budgetUsed <= MaxBudget
PausedHiddenHasNoPending == (phase = "pausedHidden") => (~pendingChange /\ dwellTicks = 0)
CooldownRespected == (phase = "analyzing") => (cooldownTicks = 0 /\ budgetUsed < MaxBudget)

\* Liveness: a pending change that is not paused eventually clears (analyzed, paused, or reset).
SingleCutEventuallySettles ==
    []((pendingChange /\ phase # "pausedHidden") => <>(phase = "analyzing" \/ ~pendingChange))
====
