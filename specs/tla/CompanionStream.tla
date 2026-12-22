---- MODULE CompanionStream ----
\* RemoteCompanionServer.swift and the page's applyDelta. A browser gets the whole state once, then differences.
\* `sending` is one unacknowledged NWConnection.send; frames already accepted by the kernel can still be on the wire.
EXTENDS Naturals, Sequences

CONSTANTS Clients, MaxVersion, MaxToken, Fault

VARIABLES version, token, open, held, sending, sent, wire, shown

vars == <<version, token, open, held, sending, sent, wire, shown>>

Broken == MaxVersion + 1
Snapshot(v) == [from |-> 0, to |-> v]
Difference(old, new) == [from |-> old, to |-> new]
Base(c) == IF Fault = "deltaFromPrevious" THEN version ELSE sent[c]

TypeOK ==
    /\ version \in 1..MaxVersion
    /\ token \in 1..MaxToken
    /\ open \in [Clients -> BOOLEAN]
    /\ held \in [Clients -> 0..MaxToken]
    /\ sending \in [Clients -> BOOLEAN]
    /\ sent \in [Clients -> 0..MaxVersion]
    /\ \A c \in Clients: Len(wire[c]) <= 2
    /\ shown \in [Clients -> 0..Broken]

Init ==
    /\ version = 1
    /\ token = 1
    /\ open = [c \in Clients |-> FALSE]
    /\ held = [c \in Clients |-> 0]
    /\ sending = [c \in Clients |-> FALSE]
    /\ sent = [c \in Clients |-> 0]
    /\ wire = [c \in Clients |-> <<>>]
    /\ shown = [c \in Clients |-> 0]

Pair(c) ==
    /\ held[c] # token
    /\ held' = [held EXCEPT ![c] = token]
    /\ UNCHANGED <<version, token, open, sending, sent, wire, shown>>

Connect(c) ==
    /\ ~open[c]
    /\ held[c] = token
    /\ open' = [open EXCEPT ![c] = TRUE]
    /\ sending' = [sending EXCEPT ![c] = TRUE]
    /\ sent' = [sent EXCEPT ![c] = version]
    /\ wire' = [wire EXCEPT ![c] = <<Snapshot(version)>>]
    /\ UNCHANGED <<version, token, held, shown>>

Broadcast ==
    /\ version < MaxVersion
    /\ version' = version + 1
    /\ LET idle == {c \in Clients: open[c] /\ ~sending[c]} IN
        /\ sending' = [c \in Clients |-> sending[c] \/ c \in idle]
        /\ sent' = [c \in Clients |-> IF c \in idle THEN version' ELSE sent[c]]
        /\ wire' = [c \in Clients |->
            IF c \in idle THEN Append(wire[c], Difference(Base(c), version')) ELSE wire[c]]
    /\ UNCHANGED <<token, open, held, shown>>

\* The completion of a send. Everything that changed meanwhile leaves as one difference.
Accepted(c) ==
    /\ sending[c]
    /\ Len(wire[c]) < 2
    /\ IF sent[c] # version /\ Fault # "forgetPending"
        THEN /\ wire' = [wire EXCEPT ![c] = Append(@, Difference(IF Fault = "deltaFromPrevious" THEN version - 1 ELSE sent[c], version))]
             /\ sent' = [sent EXCEPT ![c] = version]
             /\ UNCHANGED sending
        ELSE /\ sending' = [sending EXCEPT ![c] = FALSE]
             /\ UNCHANGED <<sent, wire>>
    /\ UNCHANGED <<version, token, open, held, shown>>

Deliver(c) ==
    /\ wire[c] # <<>>
    /\ LET frame == Head(wire[c]) IN
        shown' = [shown EXCEPT ![c] = IF frame.from \in {0, @} THEN frame.to ELSE Broken]
    /\ wire' = [wire EXCEPT ![c] = Tail(@)]
    /\ UNCHANGED <<version, token, open, held, sending, sent>>

Drop(c) ==
    /\ open[c]
    /\ open' = [open EXCEPT ![c] = FALSE]
    /\ sending' = [sending EXCEPT ![c] = FALSE]
    /\ wire' = [wire EXCEPT ![c] = <<>>]
    /\ UNCHANGED <<version, token, held, sent, shown>>

\* start() replaces the listener and the token.
Restart ==
    /\ token < MaxToken
    /\ token' = token + 1
    /\ IF Fault = "restartKeepsStreams"
        THEN UNCHANGED <<open, sending, wire>>
        ELSE /\ open' = [c \in Clients |-> FALSE]
             /\ sending' = [c \in Clients |-> FALSE]
             /\ wire' = [c \in Clients |-> <<>>]
    /\ UNCHANGED <<version, held, sent, shown>>

Next ==
    \/ Broadcast
    \/ Restart
    \/ \E c \in Clients: Pair(c) \/ Connect(c) \/ Accepted(c) \/ Deliver(c) \/ Drop(c)

Spec == Init /\ [][Next]_vars /\ \A c \in Clients: WF_vars(Accepted(c)) /\ WF_vars(Deliver(c))

NeverBroken == \A c \in Clients: shown[c] # Broken
OnlyTheCurrentToken == \A c \in Clients: open[c] => held[c] = token
Settled == \A c \in Clients: (open[c] /\ ~sending[c] /\ wire[c] = <<>>) => shown[c] = version
Converges == \A c \in Clients: []<>(~open[c] \/ shown[c] = version)
====
