---- MODULE RemoteCompanionSession ----
EXTENDS Naturals

CONSTANTS MaxConns, MaxSSE, MaxSeq

VARIABLES
    running,
    activeConns,
    sseConns,
    seq,
    clientSeq,
    clientSynced,
    hasValidToken,
    authRejectedCount

vars == <<running, activeConns, sseConns, seq, clientSeq, clientSynced, hasValidToken, authRejectedCount>>

TypeOK ==
    /\ running \in BOOLEAN
    /\ activeConns \in 0..MaxConns
    /\ sseConns \in 0..MaxSSE
    /\ sseConns <= activeConns
    /\ seq \in 0..MaxSeq
    /\ clientSeq \in 0..MaxSeq
    /\ clientSynced \in BOOLEAN
    /\ hasValidToken \in BOOLEAN
    /\ authRejectedCount \in 0..3

Init ==
    /\ running = FALSE
    /\ activeConns = 0
    /\ sseConns = 0
    /\ seq = 0
    /\ clientSeq = 0
    /\ clientSynced = FALSE
    /\ hasValidToken = FALSE
    /\ authRejectedCount = 0

Start ==
    /\ ~running
    /\ running' = TRUE
    /\ hasValidToken' = TRUE
    /\ seq' = 0
    /\ clientSeq' = 0
    /\ clientSynced' = FALSE
    /\ UNCHANGED <<activeConns, sseConns, authRejectedCount>>

Stop ==
    /\ running
    /\ running' = FALSE
    /\ activeConns' = 0
    /\ sseConns' = 0
    /\ hasValidToken' = FALSE
    /\ clientSynced' = FALSE
    /\ UNCHANGED <<seq, clientSeq, authRejectedCount>>

AcceptConn ==
    /\ running
    /\ activeConns < MaxConns
    /\ activeConns' = activeConns + 1
    /\ UNCHANGED <<running, sseConns, seq, clientSeq, clientSynced, hasValidToken, authRejectedCount>>

CloseConn ==
    /\ activeConns > sseConns
    /\ activeConns' = activeConns - 1
    /\ UNCHANGED <<running, sseConns, seq, clientSeq, clientSynced, hasValidToken, authRejectedCount>>

OpenSSE ==
    /\ running
    /\ hasValidToken
    /\ activeConns > sseConns
    /\ sseConns < MaxSSE
    /\ sseConns' = sseConns + 1
    /\ clientSeq' = seq
    /\ clientSynced' = TRUE
    /\ UNCHANGED <<running, activeConns, seq, hasValidToken, authRejectedCount>>

CloseSSE ==
    /\ sseConns > 0
    /\ sseConns' = sseConns - 1
    /\ activeConns' = activeConns - 1
    /\ clientSynced' = IF sseConns' = 0 THEN FALSE ELSE clientSynced
    /\ UNCHANGED <<running, seq, clientSeq, hasValidToken, authRejectedCount>>

RejectUnauth ==
    /\ running
    /\ activeConns > 0
    /\ authRejectedCount' = IF authRejectedCount < 3 THEN authRejectedCount + 1 ELSE 3
    /\ UNCHANGED <<running, activeConns, sseConns, seq, clientSeq, clientSynced, hasValidToken>>

BroadcastDelta ==
    /\ running
    /\ seq < MaxSeq
    /\ seq' = seq + 1
    \* If client receives in-order delta it advances; gap marks unsynced until resync.
    /\ UNCHANGED <<running, activeConns, sseConns, clientSeq, clientSynced, hasValidToken, authRejectedCount>>

ClientApplyDelta ==
    /\ running
    /\ sseConns > 0
    /\ clientSynced
    /\ clientSeq + 1 = seq
    /\ clientSeq' = seq
    /\ UNCHANGED <<running, activeConns, sseConns, seq, clientSynced, hasValidToken, authRejectedCount>>

ClientDetectGap ==
    /\ running
    /\ sseConns > 0
    /\ clientSynced
    /\ seq > clientSeq + 1
    /\ clientSynced' = FALSE
    /\ UNCHANGED <<running, activeConns, sseConns, seq, clientSeq, hasValidToken, authRejectedCount>>

ClientResync ==
    /\ running
    /\ hasValidToken
    /\ sseConns > 0
    /\ ~clientSynced
    /\ clientSeq' = seq
    /\ clientSynced' = TRUE
    /\ UNCHANGED <<running, activeConns, sseConns, seq, hasValidToken, authRejectedCount>>

RotateToken ==
    /\ running
    /\ hasValidToken' = TRUE
    /\ sseConns' = 0
    /\ activeConns' = 0
    /\ clientSynced' = FALSE
    /\ UNCHANGED <<running, seq, clientSeq, authRejectedCount>>

Next ==
    \/ Start
    \/ Stop
    \/ AcceptConn
    \/ CloseConn
    \/ OpenSSE
    \/ CloseSSE
    \/ RejectUnauth
    \/ BroadcastDelta
    \/ ClientApplyDelta
    \/ ClientDetectGap
    \/ ClientResync
    \/ RotateToken

Spec == Init /\ [][Next]_vars

\* Safety Invariants
ConnBounds == activeConns <= MaxConns
SSEBounds == sseConns <= MaxSSE /\ sseConns <= activeConns
StoppedHasZeroConns == (~running) => (activeConns = 0 /\ sseConns = 0 /\ ~hasValidToken)
SeqMonotonic == [][seq' >= seq \/ (~running /\ running')]_vars
ClientNeverAhead == clientSeq <= seq \/ (~running /\ seq = 0)
====
