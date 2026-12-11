---------------------------- MODULE SessionSave ----------------------------
(***************************************************************************)
(* Saving a finished workout: the completion screen on the phone, the      *)
(* LiveView connection under it, and the server's row.                     *)
(*                                                                         *)
(* Code: assets/js/hooks/session_hook.js (saveCompletion, handleSaveReply, *)
(* reconnected), session_completed.mjs, SessionLive (mount, save_session), *)
(* Workouts.complete_session/4.                                            *)
(***************************************************************************)
EXTENDS Naturals

CONSTANTS
    MaxEdits,        \* how often the athlete changes the result
    MaxDrops,        \* how often the connection drops or the page reloads
    RetriesItself,   \* TRUE: a save that got no answer is reported and sent again on reconnect
    LateDelivery     \* TRUE: a request can still reach the server after its connection dropped

VARIABLES
    server,       \* "started" | "completed"
    serverFacts,  \* the result the server stored (0: none); results are numbered 1, 2, ...
    saves,        \* how often the server completed the row
    page,         \* "review" | "saved" (the already-saved screen) | "home"
    facts,        \* the result on the completion screen
    status,       \* the Save button: "idle" | "saving" | "failed"
    tapped,       \* the athlete asked for a save and has not been told the server refused it
    connected,
    epoch,        \* which connection this is; a reply only reaches the connection that asked
    requests,     \* save requests under way: [e |-> epoch, f |-> facts]
    replies,      \* answers under way: [ok |-> BOOLEAN]
    refused,      \* the server has refused once (invalid data, a failed write)
    drops

vars == <<server, serverFacts, saves, page, facts, status, tapped, connected, epoch,
          requests, replies, refused, drops>>

Init ==
    /\ server = "started" /\ serverFacts = 0 /\ saves = 0
    /\ page = "review" /\ facts = 1 /\ status = "idle" /\ tapped = FALSE
    /\ connected = TRUE /\ epoch = 0
    /\ requests = {} /\ replies = {} /\ refused = FALSE /\ drops = 0

(***************************************************************************)
(* The phone                                                               *)
(***************************************************************************)

\* The athlete corrects the result. The screen refuses while a save is under way.
Edit ==
    /\ page = "review" /\ status # "saving" /\ facts <= MaxEdits
    /\ facts' = facts + 1
    /\ status' = "idle" /\ tapped' = FALSE
    /\ UNCHANGED <<server, serverFacts, saves, page, connected, epoch, requests, replies,
                   refused, drops>>

\* Save. Without a connection LiveView does not send, and tells only a caller that asks.
TapSave ==
    /\ page = "review" /\ status # "saving"
    /\ tapped' = TRUE
    /\ IF connected
       THEN /\ status' = "saving"
            /\ requests' = requests \cup {[e |-> epoch, f |-> facts]}
       ELSE /\ status' = IF RetriesItself THEN "failed" ELSE "saving"
            /\ UNCHANGED requests
    /\ UNCHANGED <<server, serverFacts, saves, page, facts, connected, epoch, replies,
                   refused, drops>>

\* The answer reaches the screen that asked: saved and off to Home, or refused.
ReplyArrives ==
    /\ connected /\ page = "review"
    /\ \E reply \in replies :
          /\ replies' = replies \ {reply}
          /\ IF reply.ok
             THEN page' = "home" /\ UNCHANGED <<status, tapped>>
             ELSE status' = "failed" /\ tapped' = FALSE /\ UNCHANGED page
    /\ UNCHANGED <<server, serverFacts, saves, facts, connected, epoch, requests,
                   refused, drops>>

\* The already-saved screen settles the phone's own copy and goes Home.
SavedScreenLeaves ==
    /\ page = "saved"
    /\ page' = "home"
    /\ UNCHANGED <<server, serverFacts, saves, facts, status, tapped, connected, epoch,
                   requests, replies, refused, drops>>

(***************************************************************************)
(* The connection                                                          *)
(***************************************************************************)

Dropped == IF LateDelivery THEN requests ELSE {}

Disconnect ==
    /\ connected /\ page = "review" /\ drops < MaxDrops
    /\ connected' = FALSE /\ drops' = drops + 1
    /\ replies' = {} /\ requests' = Dropped
    /\ UNCHANGED <<server, serverFacts, saves, page, facts, status, tapped, epoch, refused>>

\* LiveView joins again and the server mounts the runner afresh: a completed workout
\* shows the already-saved screen; a started one leaves the completion screen as it was.
Reconnect ==
    /\ ~connected
    /\ connected' = TRUE /\ epoch' = epoch + 1
    /\ IF server = "completed"
       THEN page' = "saved" /\ UNCHANGED <<status, requests>>
       ELSE /\ UNCHANGED page
            /\ IF RetriesItself /\ tapped
               THEN /\ status' = "saving"
                    /\ requests' = requests \cup {[e |-> epoch + 1, f |-> facts]}
               ELSE UNCHANGED <<status, requests>>
    /\ UNCHANGED <<server, serverFacts, saves, facts, tapped, replies, refused, drops>>

\* The athlete reloads. The result comes back from the phone's draft; nothing else does.
Reload ==
    /\ page = "review" /\ drops < MaxDrops
    /\ drops' = drops + 1
    /\ connected' = TRUE /\ epoch' = epoch + 1
    /\ replies' = {} /\ requests' = Dropped
    /\ page' = IF server = "completed" THEN "saved" ELSE "review"
    /\ status' = "idle" /\ tapped' = FALSE
    /\ UNCHANGED <<server, serverFacts, saves, facts, refused>>

(***************************************************************************)
(* The server                                                              *)
(***************************************************************************)

\* One request, one transaction. A second save of a completed workout by the same
\* phone is answered as saved (acknowledge_completed_retry), whatever it carries.
ServerSaves ==
    \E request \in requests :
       /\ requests' = requests \ {request}
       /\ IF server = "started"
          THEN server' = "completed" /\ serverFacts' = request.f /\ saves' = saves + 1
          ELSE UNCHANGED <<server, serverFacts, saves>>
       /\ replies' = IF request.e = epoch /\ connected THEN replies \cup {[ok |-> TRUE]}
                     ELSE replies
       /\ UNCHANGED <<page, facts, status, tapped, connected, epoch, refused, drops>>

ServerRefuses ==
    /\ ~refused /\ server = "started" /\ connected
    /\ \E request \in requests :
          /\ request.e = epoch
          /\ requests' = requests \ {request}
          /\ replies' = replies \cup {[ok |-> FALSE]}
    /\ refused' = TRUE
    /\ UNCHANGED <<server, serverFacts, saves, page, facts, status, tapped, connected,
                   epoch, drops>>

Next == Edit \/ TapSave \/ ReplyArrives \/ SavedScreenLeaves \/ Disconnect \/ Reconnect
        \/ Reload \/ ServerSaves \/ ServerRefuses

\* The connection comes back, the server answers, and answers arrive.
Fairness == /\ WF_vars(Reconnect) /\ WF_vars(ServerSaves) /\ WF_vars(ReplyArrives)
            /\ WF_vars(SavedScreenLeaves)

Spec == Init /\ [][Next]_vars /\ Fairness

(***************************************************************************)
(* What must hold                                                          *)
(***************************************************************************)

TypeOK ==
    /\ server \in {"started", "completed"}
    /\ page \in {"review", "saved", "home"}
    /\ status \in {"idle", "saving", "failed"}
    /\ tapped \in BOOLEAN /\ connected \in BOOLEAN /\ refused \in BOOLEAN

\* A workout is saved once.
SavedOnce == saves <= 1

\* Home after a save means the server has it.
HomeMeansSaved == page = "home" => server = "completed"

\* What was stored is what the screen showed when the athlete left it.
StoredIsShown == page = "home" => serverFacts = facts

\* A Save that was asked for ends in a saved workout, unless the server says no or the
\* athlete changes the result or reloads. Nobody has to notice that it hangs.
Settles == tapped ~> (page = "home" \/ ~tapped)
=============================================================================
