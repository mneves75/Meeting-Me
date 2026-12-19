---- MODULE StdioTransport ----
EXTENDS Naturals

VARIABLES
    state,
    childAlive,
    descendantsAlive,
    pendingRPCs,
    tempImageExists,
    activeTurn,
    needsRestart,
    approvalsGranted

vars == <<state, childAlive, descendantsAlive, pendingRPCs, tempImageExists, activeTurn, needsRestart, approvalsGranted>>

States == {"disconnected", "handshaking", "ready", "turnRunning", "cancelling", "stopping"}

TypeOK ==
    /\ state \in States
    /\ childAlive \in BOOLEAN
    /\ descendantsAlive \in BOOLEAN
    /\ pendingRPCs \in 0..2
    /\ tempImageExists \in BOOLEAN
    /\ activeTurn \in BOOLEAN
    /\ needsRestart \in BOOLEAN
    /\ approvalsGranted = 0

Init ==
    /\ state = "disconnected"
    /\ childAlive = FALSE
    /\ descendantsAlive = FALSE
    /\ pendingRPCs = 0
    /\ tempImageExists = FALSE
    /\ activeTurn = FALSE
    /\ needsRestart = FALSE
    /\ approvalsGranted = 0

StartSpawn ==
    /\ state = "disconnected"
    /\ state' = "handshaking"
    /\ childAlive' = TRUE
    /\ descendantsAlive' = TRUE
    /\ pendingRPCs' = 1
    /\ tempImageExists' = FALSE
    /\ activeTurn' = FALSE
    /\ needsRestart' = FALSE
    /\ UNCHANGED <<approvalsGranted>>

HandshakeOK ==
    /\ state = "handshaking"
    /\ state' = "ready"
    /\ pendingRPCs' = 0
    /\ UNCHANGED <<childAlive, descendantsAlive, tempImageExists, activeTurn, needsRestart, approvalsGranted>>

HandshakeFail ==
    /\ state = "handshaking"
    /\ state' = "disconnected"
    /\ childAlive' = FALSE
    /\ descendantsAlive' = FALSE
    /\ pendingRPCs' = 0
    /\ tempImageExists' = FALSE
    /\ activeTurn' = FALSE
    /\ needsRestart' = FALSE
    /\ UNCHANGED <<approvalsGranted>>

BeginTurn ==
    /\ state = "ready"
    /\ ~needsRestart
    /\ state' = "turnRunning"
    /\ pendingRPCs' = 1
    /\ tempImageExists' = TRUE
    /\ activeTurn' = TRUE
    /\ UNCHANGED <<childAlive, descendantsAlive, needsRestart, approvalsGranted>>

\* Incoming server approval requests are ALWAYS denied unconditionally.
ReceiveApprovalRequest ==
    /\ state = "turnRunning"
    /\ approvalsGranted' = 0
    /\ UNCHANGED <<state, childAlive, descendantsAlive, pendingRPCs, tempImageExists, activeTurn, needsRestart>>

\* Errors from another threadId or with willRetry=true never abort the current turn.
ReceiveOtherThreadError ==
    /\ state = "turnRunning"
    /\ UNCHANGED vars

ReceiveRetryableError ==
    /\ state = "turnRunning"
    /\ UNCHANGED vars

FinishTurn ==
    /\ state = "turnRunning"
    /\ state' = "ready"
    /\ pendingRPCs' = 0
    /\ tempImageExists' = FALSE
    /\ activeTurn' = FALSE
    /\ UNCHANGED <<childAlive, descendantsAlive, needsRestart, approvalsGranted>>

CancelInFlight ==
    /\ state \in {"handshaking", "turnRunning"}
    /\ state' = "cancelling"
    /\ pendingRPCs' = 0
    /\ tempImageExists' = FALSE
    /\ activeTurn' = FALSE
    /\ needsRestart' = TRUE
    /\ UNCHANGED <<childAlive, descendantsAlive, approvalsGranted>>

FinishCancel ==
    /\ state = "cancelling"
    /\ state' = "stopping"
    /\ UNCHANGED <<childAlive, descendantsAlive, pendingRPCs, tempImageExists, activeTurn, needsRestart, approvalsGranted>>

\* Stdout EOF terminates any still-living child and all descendants.
StdoutEOF ==
    /\ state \in {"handshaking", "ready", "turnRunning", "cancelling"}
    /\ state' = "stopping"
    /\ pendingRPCs' = 0
    /\ tempImageExists' = FALSE
    /\ activeTurn' = FALSE
    /\ UNCHANGED <<childAlive, descendantsAlive, needsRestart, approvalsGranted>>

Stop ==
    /\ state \in {"handshaking", "ready", "turnRunning", "cancelling"}
    /\ state' = "stopping"
    /\ pendingRPCs' = 0
    /\ tempImageExists' = FALSE
    /\ activeTurn' = FALSE
    /\ UNCHANGED <<childAlive, descendantsAlive, needsRestart, approvalsGranted>>

CompleteStop ==
    /\ state = "stopping"
    /\ state' = "disconnected"
    /\ childAlive' = FALSE
    /\ descendantsAlive' = FALSE
    /\ pendingRPCs' = 0
    /\ tempImageExists' = FALSE
    /\ activeTurn' = FALSE
    /\ needsRestart' = FALSE
    /\ UNCHANGED <<approvalsGranted>>

Next ==
    \/ StartSpawn
    \/ HandshakeOK
    \/ HandshakeFail
    \/ BeginTurn
    \/ ReceiveApprovalRequest
    \/ ReceiveOtherThreadError
    \/ ReceiveRetryableError
    \/ FinishTurn
    \/ CancelInFlight
    \/ FinishCancel
    \/ StdoutEOF
    \/ Stop
    \/ CompleteStop

Spec == Init /\ [][Next]_vars /\ WF_vars(FinishCancel) /\ WF_vars(CompleteStop)

\* Safety Invariants
ApprovalsNeverGranted == approvalsGranted = 0
DisconnectedHasNoLiveProcesses == (state = "disconnected") => (~childAlive /\ ~descendantsAlive)
DisconnectedHasNoTempImage == (state = "disconnected") => ~tempImageExists
DisconnectedHasNoPendingRPCs == (state = "disconnected") => (pendingRPCs = 0 /\ ~activeTurn)
TurnRunningRequiresReadyChild == (state = "turnRunning") => (childAlive /\ activeTurn)

\* Liveness: stopping/cancelling always cleans up to disconnected.
CancelOrStopAlwaysTerminates ==
    [](state \in {"cancelling", "stopping"} => <>(state = "disconnected"))
====
