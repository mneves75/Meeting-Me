---- MODULE ScreenWatchLifecycle ----
EXTENDS Naturals

VARIABLES
    recording,
    watchActive,
    overlayHidden,
    autoPause,
    pausedForHide,
    streaming,
    phase

vars == <<recording, watchActive, overlayHidden, autoPause, pausedForHide, streaming, phase>>

Phases == {"off", "watching", "pausedHidden"}

TypeOK ==
    /\ recording \in BOOLEAN
    /\ watchActive \in BOOLEAN
    /\ overlayHidden \in BOOLEAN
    /\ autoPause \in BOOLEAN
    /\ pausedForHide \in BOOLEAN
    /\ streaming \in BOOLEAN
    /\ phase \in Phases

Init ==
    /\ recording = FALSE
    /\ watchActive = FALSE
    /\ overlayHidden = FALSE
    /\ autoPause = TRUE
    /\ pausedForHide = FALSE
    /\ streaming = FALSE
    /\ phase = "off"

StartRecording ==
    /\ ~recording
    /\ recording' = TRUE
    /\ streaming' = (watchActive /\ ~pausedForHide)
    /\ UNCHANGED <<watchActive, overlayHidden, autoPause, pausedForHide, phase>>

StopRecording ==
    /\ recording
    /\ recording' = FALSE
    /\ watchActive' = FALSE
    /\ pausedForHide' = FALSE
    /\ streaming' = FALSE
    /\ phase' = "off"
    /\ UNCHANGED <<overlayHidden, autoPause>>

ToggleWatchOn ==
    /\ recording
    /\ ~watchActive
    /\ watchActive' = TRUE
    /\ IF overlayHidden /\ autoPause
       THEN /\ pausedForHide' = TRUE
            /\ streaming' = FALSE
            /\ phase' = "pausedHidden"
       ELSE /\ pausedForHide' = FALSE
            /\ streaming' = TRUE
            /\ phase' = "watching"
    /\ UNCHANGED <<recording, overlayHidden, autoPause>>

ToggleWatchOff ==
    /\ watchActive
    /\ watchActive' = FALSE
    /\ pausedForHide' = FALSE
    /\ streaming' = FALSE
    /\ phase' = "off"
    /\ UNCHANGED <<recording, overlayHidden, autoPause>>

HideOverlay ==
    /\ ~overlayHidden
    /\ overlayHidden' = TRUE
    /\ IF watchActive /\ autoPause
       THEN /\ pausedForHide' = TRUE
            /\ streaming' = FALSE
            /\ phase' = "pausedHidden"
       ELSE UNCHANGED <<pausedForHide, streaming, phase>>
    /\ UNCHANGED <<recording, watchActive, autoPause>>

ShowOverlay ==
    /\ overlayHidden
    /\ overlayHidden' = FALSE
    /\ IF watchActive /\ pausedForHide
       THEN /\ pausedForHide' = FALSE
            /\ streaming' = recording
            /\ phase' = "watching"
       ELSE UNCHANGED <<pausedForHide, streaming, phase>>
    /\ UNCHANGED <<recording, watchActive, autoPause>>

EnableAutoPause ==
    /\ ~autoPause
    /\ autoPause' = TRUE
    /\ IF watchActive /\ overlayHidden
       THEN /\ pausedForHide' = TRUE
            /\ streaming' = FALSE
            /\ phase' = "pausedHidden"
       ELSE UNCHANGED <<pausedForHide, streaming, phase>>
    /\ UNCHANGED <<recording, watchActive, overlayHidden>>

DisableAutoPause ==
    /\ autoPause
    /\ autoPause' = FALSE
    /\ IF watchActive /\ pausedForHide
       THEN /\ pausedForHide' = FALSE
            /\ streaming' = recording
            /\ phase' = "watching"
       ELSE UNCHANGED <<pausedForHide, streaming, phase>>
    /\ UNCHANGED <<recording, watchActive, overlayHidden>>

Next ==
    \/ StartRecording
    \/ StopRecording
    \/ ToggleWatchOn
    \/ ToggleWatchOff
    \/ HideOverlay
    \/ ShowOverlay
    \/ EnableAutoPause
    \/ DisableAutoPause

Spec == Init /\ [][Next]_vars

\* Safety Invariants
IdleNeverStreams == (~recording \/ ~watchActive) => ~streaming
HiddenWithAutoPauseNeverStreams == (overlayHidden /\ autoPause) => ~streaming
VisibleNeverStuckPaused == (~overlayHidden) => ~pausedForHide
AutoPauseOffNeverStuckPaused == (~autoPause) => ~pausedForHide
PhaseMatchesLifecycle ==
    /\ (phase = "off") <=> (~watchActive)
    /\ (phase = "pausedHidden") <=> (watchActive /\ pausedForHide)
    /\ (phase = "watching") <=> (watchActive /\ ~pausedForHide)
====
