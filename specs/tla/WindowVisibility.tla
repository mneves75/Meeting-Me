---- MODULE WindowVisibility ----
\* Windows in App.swift: what is on screen, and whether Screen Watch believes the overlay is hidden.
\* `overlay` is the meeting panel being ordered in. `watchHidden` is ScreenWatchLifecycleState.overlayHidden.
CONSTANT Fault

VARIABLES visibility, chat, brief, meeting, overlay, watchHidden, actor

vars == <<visibility, chat, brief, meeting, overlay, watchHidden, actor>>

TypeOK ==
    /\ visibility \in {"visible", "hidden", "sharingLock"}
    /\ meeting \in {"none", "starting", "running"}
    /\ {chat, brief, overlay, watchHidden} \subseteq BOOLEAN
    /\ actor \in {"user", "app"}

Init ==
    /\ visibility = "visible"
    /\ meeting = "none"
    /\ chat = FALSE /\ brief = FALSE /\ overlay = FALSE /\ watchHidden = FALSE
    /\ actor = "user"

ToChat ==
    /\ visibility' = "visible" /\ chat' = TRUE /\ brief' = FALSE /\ overlay' = FALSE
    /\ watchHidden' = (watchHidden \/ meeting = "running")

ToMain ==
    /\ visibility' = "visible" /\ chat' = FALSE /\ brief' = FALSE
    /\ overlay' = (overlay /\ meeting' = "running")
    /\ watchHidden' = IF Fault = "mainKeepsPause" /\ ~chat THEN watchHidden ELSE FALSE

ToOverlay ==
    /\ visibility' = "visible" /\ chat' = FALSE /\ brief' = FALSE /\ overlay' = TRUE /\ watchHidden' = FALSE

Reveal == IF chat THEN ToChat ELSE IF meeting = "running" THEN ToOverlay ELSE ToMain

Hide(how) ==
    /\ visibility' = how /\ brief' = FALSE /\ overlay' = FALSE /\ watchHidden' = TRUE
    /\ UNCHANGED chat

ShowChat == visibility # "sharingLock" /\ ToChat /\ actor' = "user" /\ UNCHANGED meeting
ShowMain == visibility # "sharingLock" /\ actor' = "user" /\ UNCHANGED meeting /\ ToMain
ShowOverlay == visibility # "sharingLock" /\ meeting = "running" /\ ToOverlay /\ actor' = "user" /\ UNCHANGED meeting

\* The menu and the phone cannot undo the sharing lock. The keyboard shortcut on the Mac can.
Toggle(local) ==
    /\ local \/ visibility # "sharingLock" \/ Fault = "phoneUnlocks"
    /\ IF visibility = "visible" THEN Hide(IF local THEN "sharingLock" ELSE "hidden") ELSE Reveal
    /\ actor' = IF local \/ visibility # "sharingLock" THEN "user" ELSE "app"
    /\ UNCHANGED meeting

HideBriefly ==
    /\ meeting = "running" /\ visibility = "visible" /\ (overlay \/ brief)
    /\ brief' = TRUE /\ overlay' = FALSE /\ watchHidden' = TRUE /\ actor' = "user"
    /\ UNCHANGED <<visibility, chat, meeting>>

BriefEnds ==
    /\ brief
    /\ brief' = FALSE /\ overlay' = TRUE /\ watchHidden' = FALSE /\ actor' = "app"
    /\ UNCHANGED <<visibility, chat, meeting>>

StartMeeting ==
    /\ meeting = "none" /\ visibility = "visible" /\ ~chat
    /\ meeting' = "starting" /\ actor' = "user"
    /\ UNCHANGED <<visibility, chat, brief, overlay, watchHidden>>

\* Opening the devices takes seconds. The user may hide the app or open the chat meanwhile.
Started ==
    /\ meeting = "starting" /\ meeting' = "running" /\ actor' = "app"
    /\ IF (visibility = "visible" /\ ~chat) \/ (Fault = "startReveals" /\ visibility # "sharingLock")
        THEN ToOverlay
        ELSE watchHidden' = TRUE /\ UNCHANGED <<visibility, chat, brief, overlay>>

\* An automatic stop in private mode keeps the app hidden.
EndMeeting(quietly) ==
    /\ meeting = "running" /\ meeting' = "none" /\ actor' = "app"
    /\ IF chat THEN UNCHANGED <<visibility, chat, brief, overlay, watchHidden>>
        ELSE IF visibility # "visible" \/ quietly
            THEN /\ visibility' = IF visibility = "sharingLock" THEN visibility ELSE "hidden"
                 /\ brief' = FALSE /\ overlay' = FALSE /\ UNCHANGED <<chat, watchHidden>>
            ELSE ToMain

Next ==
    \/ ShowChat \/ ShowMain \/ ShowOverlay \/ HideBriefly \/ BriefEnds \/ StartMeeting \/ Started
    \/ \E x \in BOOLEAN: Toggle(x) \/ EndMeeting(x)

Spec == Init /\ [][Next]_vars

HiddenShowsNoOverlay == (visibility # "visible" \/ chat \/ brief) => ~overlay
WatchPausesWhileHidden == (meeting = "running" /\ (visibility # "visible" \/ chat \/ brief)) => watchHidden
WatchResumesWhenVisible == (meeting = "running" /\ visibility = "visible" /\ ~chat /\ ~brief) => ~watchHidden
OnlyTheUserReveals == [][(visibility # "visible" /\ visibility' = "visible") => actor' = "user"]_vars
====
