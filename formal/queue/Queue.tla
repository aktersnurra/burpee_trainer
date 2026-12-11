------------------------------- MODULE Queue -------------------------------
(***************************************************************************)
(* One day's queue with two writers: the coach, through MCP, and the owner *)
(* on up to two devices (a phone and a desktop, two tabs, a link opened    *)
(* twice).                                                                 *)
(*                                                                         *)
(* Code: BurpeeTrainer.Queue (schedule, start, skip, complete_for_session, *)
(* release_for_session), Workouts.start_plan/3, complete_session/4 and     *)
(* delete_session/2, QueueLinkController, HomeLive "start_workout".        *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    Devices,       \* the owner's screens
    MaxItems,      \* how many items are ever scheduled
    MaxSessions,   \* how many sessions are ever started
    AtomicStart    \* TRUE: starting an item is one transaction that resumes a session it already holds

Items    == 1..MaxItems
Sessions == 1..MaxSessions

VARIABLES
    status,    \* item -> "none" | "planned" | "done" | "skipped" | "undone"
    source,    \* item -> "coach" | "manual"
    holds,     \* item -> the session it holds, or 0
    session,   \* session -> "none" | "started" | "completed" | "deleted"
    origin,    \* session -> the item it was started from
    pc,        \* device -> "idle" | "read" | "created": where it is in starting an item
    target,    \* device -> the item it is starting
    made       \* device -> the session it created

vars == <<status, source, holds, session, origin, pc, target, made>>

Init ==
    /\ status = [i \in Items |-> "none"] /\ source = [i \in Items |-> "coach"]
    /\ holds = [i \in Items |-> 0]
    /\ session = [s \in Sessions |-> "none"] /\ origin = [s \in Sessions |-> 0]
    /\ pc = [d \in Devices |-> "idle"] /\ target = [d \in Devices |-> 0]
    /\ made = [d \in Devices |-> 0]

Fresh(i) == status[i] = "none" /\ \A j \in Items : j < i => status[j] # "none"
NewSession(s) == session[s] = "none" /\ \A t \in Sessions : t < s => session[t] # "none"

(***************************************************************************)
(* Scheduling and skipping: each one transaction                           *)
(***************************************************************************)

CoachSchedules ==
    \E i \in Items :
       /\ Fresh(i)
       /\ status' = [status EXCEPT ![i] = "planned"]
       /\ source' = [source EXCEPT ![i] = "coach"]
       /\ UNCHANGED <<holds, session, origin, pc, target, made>>

\* A pick by hand replaces an earlier pick by hand, which lets go of its session.
OwnerPicks ==
    \E i \in Items :
       /\ Fresh(i)
       /\ LET earlier == {j \in Items : status[j] = "planned" /\ source[j] = "manual"}
          IN /\ status' = [j \in Items |-> IF j = i THEN "planned"
                                             ELSE IF j \in earlier THEN "undone" ELSE status[j]]
             /\ holds' = [j \in Items |-> IF j \in earlier THEN 0 ELSE holds[j]]
       /\ source' = [source EXCEPT ![i] = "manual"]
       /\ UNCHANGED <<session, origin, pc, target, made>>

CoachSkips ==
    \E i \in Items :
       /\ status[i] = "planned"
       /\ status' = [status EXCEPT ![i] = "skipped"]
       /\ holds' = [holds EXCEPT ![i] = 0]
       /\ UNCHANGED <<source, session, origin, pc, target, made>>

(***************************************************************************)
(* Starting an item                                                        *)
(***************************************************************************)

\* A screen shows play only while it knows of no session in progress; another
\* screen's start may not have reached it yet.
Stale(d) == TRUE

\* One transaction: read the item, resume the session it holds or create and attach one.
StartAtomic(d) ==
    /\ AtomicStart /\ pc[d] = "idle" /\ Stale(d)
    /\ \E i \in Items :
          /\ status[i] = "planned"
          /\ IF holds[i] # 0 /\ session[holds[i]] = "started"
             THEN UNCHANGED <<holds, session, origin>>
             ELSE \E s \in Sessions :
                     /\ NewSession(s)
                     /\ session' = [session EXCEPT ![s] = "started"]
                     /\ origin' = [origin EXCEPT ![s] = i]
                     /\ holds' = [holds EXCEPT ![i] = s]
    /\ UNCHANGED <<status, source, pc, target, made>>

\* As three steps, each its own statement or transaction.
StartReads(d) ==
    /\ ~AtomicStart /\ pc[d] = "idle" /\ Stale(d)
    /\ \E i \in Items :
          /\ status[i] = "planned"
          /\ target' = [target EXCEPT ![d] = i]
    /\ pc' = [pc EXCEPT ![d] = "read"]
    /\ UNCHANGED <<status, source, holds, session, origin, made>>

StartCreates(d) ==
    /\ pc[d] = "read"
    /\ \E s \in Sessions :
          /\ NewSession(s)
          /\ session' = [session EXCEPT ![s] = "started"]
          /\ origin' = [origin EXCEPT ![s] = target[d]]
          /\ made' = [made EXCEPT ![d] = s]
    /\ pc' = [pc EXCEPT ![d] = "created"]
    /\ UNCHANGED <<status, source, holds, target>>

\* Attach, if the item is still planned; otherwise the start is refused and the
\* session it made is left behind.
StartAttaches(d) ==
    /\ pc[d] = "created"
    /\ holds' = IF status[target[d]] = "planned"
                THEN [holds EXCEPT ![target[d]] = made[d]] ELSE holds
    /\ pc' = [pc EXCEPT ![d] = "idle"]
    /\ UNCHANGED <<status, source, session, origin, target, made>>

(***************************************************************************)
(* Ending a session: each one transaction                                  *)
(***************************************************************************)

\* The owner can only end a session whose start has returned: the runner opens after it.
Starting == {s \in Sessions : \E d \in Devices : pc[d] = "created" /\ made[d] = s}

Saves ==
    \E s \in Sessions \ Starting :
       /\ session[s] = "started"
       /\ session' = [session EXCEPT ![s] = "completed"]
       /\ status' = [i \in Items |-> IF holds[i] = s /\ status[i] = "planned"
                                     THEN "done" ELSE status[i]]
       /\ UNCHANGED <<source, holds, origin, pc, target, made>>

\* A discarded or deleted session never happened: its item is planned again.
Deletes ==
    \E s \in Sessions \ Starting :
       /\ session[s] \in {"started", "completed"}
       /\ session' = [session EXCEPT ![s] = "deleted"]
       /\ status' = [i \in Items |-> IF holds[i] = s THEN "planned" ELSE status[i]]
       /\ holds' = [i \in Items |-> IF holds[i] = s THEN 0 ELSE holds[i]]
       /\ UNCHANGED <<source, origin, pc, target, made>>

Next ==
    \/ CoachSchedules \/ OwnerPicks \/ CoachSkips \/ Saves \/ Deletes
    \/ \E d \in Devices : StartAtomic(d) \/ StartReads(d) \/ StartCreates(d) \/ StartAttaches(d)

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* What must hold                                                          *)
(***************************************************************************)

TypeOK ==
    /\ status \in [Items -> {"none", "planned", "done", "skipped", "undone"}]
    /\ holds \in [Items -> Sessions \cup {0}]
    /\ session \in [Sessions -> {"none", "started", "completed", "deleted"}]

\* An item is done only through a saved session, its own.
DoneIsEarned ==
    \A i \in Items : status[i] = "done" =>
        holds[i] # 0 /\ session[holds[i]] = "completed" /\ origin[holds[i]] = i

\* A workout that was done is not still offered as planned.
DoneIsNotOffered ==
    \A s \in Sessions : session[s] = "completed" => status[origin[s]] # "planned"

\* Every session in progress belongs to a planned item, so finishing it counts and
\* Home's "in progress" is the workout the queue says is next.
NoStraySession ==
    \A s \in Sessions \ Starting : session[s] = "started" =>
        \/ holds[origin[s]] = s
        \/ status[origin[s]] \in {"skipped", "undone"}

\* An item is never started twice at once.
OneSessionPerItem ==
    \A i \in Items : Cardinality({s \in Sessions : session[s] = "started" /\ origin[s] = i}) <= 1
=============================================================================
