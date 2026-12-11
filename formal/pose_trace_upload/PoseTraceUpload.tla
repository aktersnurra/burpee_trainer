------------------------- MODULE PoseTraceUpload -------------------------
(***************************************************************************)
(* The upload of one workout's pose trace from the phone to the server.    *)
(*                                                                         *)
(* The phone records chunks into its own store while the camera runs       *)
(* (session_store.mjs), and the uploader drains that store in batches when *)
(* no workout owns the page (pose_trace_uploader.mjs).  The server keeps   *)
(* the first copy of each chunk index and acknowledges every index it was  *)
(* sent (Workouts.ingest_pose_trace_batch); the phone deletes what was     *)
(* acknowledged.                                                           *)
(*                                                                         *)
(* A chunk is modelled as an id (the order it was recorded in) with the    *)
(* index it was stored under.  Payloads, sizes, sign-in errors and the     *)
(* "blocked" notices are left out: they stop an upload, they do not move   *)
(* chunks.                                                                 *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANTS
    MaxChunks,      \* chunks the camera records in all
    MaxCaptures,    \* times recording (re)starts: the start, then each resume or reload
    BatchSize,      \* chunks in one request
    KeepNextIndex   \* TRUE: the proposed fix, the phone remembers the next free index
                    \* FALSE: today's code, the next index is read off the chunks still stored

VARIABLES
    recorded,   \* ids of every chunk the camera ever wrote
    indexOf,    \* id -> the index it was stored under
    local,      \* ids in the phone's store
    queued,     \* the phone's upload marker (trace_uploads)
    recording,  \* a workout owns the page: chunks are written, nothing is drained
    captures,   \* how many times recording has started
    offset,     \* the running capture's first index
    written,    \* chunks the running capture has written
    nextIndex,  \* KeepNextIndex only: the first index never used
    session,    \* the server's workout: "started", "completed" or "deleted"
    stored,     \* server: index -> id of the chunk kept there (0 = none)
    run,        \* server's capture run: "none", "active" or "completed"
    reply       \* the answer to the request in flight, or NoReply

vars == <<recorded, indexOf, local, queued, recording, captures, offset, written,
          nextIndex, session, stored, run, reply>>

Ids     == 1..MaxChunks
Indexes == 0..(MaxChunks - 1)
NoReply == [kind |-> "none"]

LocalIndexes == {indexOf[id] : id \in local}
StoredIds    == {stored[i] : i \in Indexes} \ {0}
Max(S)       == CHOOSE x \in S : \A y \in S : y <= x

Init ==
    /\ recorded = {}
    /\ indexOf = [id \in Ids |-> 0]
    /\ local = {}
    /\ queued = FALSE
    /\ recording = TRUE
    /\ captures = 1
    /\ offset = 0
    /\ written = 0
    /\ nextIndex = 0
    /\ session = "started"
    /\ stored = [i \in Indexes |-> 0]
    /\ run = "none"
    /\ reply = NoReply

(***************************************************************************)
(* The phone                                                               *)
(***************************************************************************)

\* The camera writes a chunk under the capture's next index.  A put under an index
\* that is still stored replaces that chunk (IndexedDB key [session, index]).
Record ==
    /\ recording /\ session = "started"
    /\ Cardinality(recorded) < MaxChunks
    /\ LET id    == Cardinality(recorded) + 1
           index == offset + written
       IN /\ index \in Indexes
          /\ recorded' = recorded \cup {id}
          /\ indexOf' = [indexOf EXCEPT ![id] = index]
          /\ local' = {other \in local : indexOf[other] # index} \cup {id}
          /\ nextIndex' = IF index + 1 > nextIndex THEN index + 1 ELSE nextIndex
    /\ written' = written + 1
    /\ UNCHANGED <<queued, recording, captures, offset, session, stored, run, reply>>

\* The athlete leaves the running workout (Home, or its finish screen): the uploader may drain.
Leave ==
    /\ recording
    /\ recording' = FALSE
    /\ UNCHANGED <<recorded, indexOf, local, queued, captures, offset, written,
                   nextIndex, session, stored, run, reply>>

\* Back into the workout: a new capture, numbered on from what the phone knows.
Resume ==
    /\ ~recording /\ session = "started"
    /\ captures < MaxCaptures
    /\ recording' = TRUE
    /\ captures' = captures + 1
    /\ written' = 0
    /\ offset' = IF KeepNextIndex THEN nextIndex
                 ELSE IF local = {} THEN 0 ELSE Max(LocalIndexes) + 1
    /\ UNCHANGED <<recorded, indexOf, local, queued, nextIndex, session, stored, run, reply>>

\* The workout is saved: the server completes it and a run that has chunks; the phone
\* marks the trace for upload if it still holds chunks (finalizeServerCompletion).
Save ==
    /\ ~recording /\ session = "started"
    /\ session' = "completed"
    /\ run' = IF run = "active" /\ StoredIds # {} THEN "completed" ELSE run
    /\ queued' = (local # {})
    /\ UNCHANGED <<recorded, indexOf, local, recording, captures, offset, written,
                   nextIndex, stored, reply>>

\* The workout is deleted or discarded on the server, and its trace with it.
Delete ==
    /\ session # "deleted"
    /\ session' = "deleted"
    /\ stored' = [i \in Indexes |-> 0]
    /\ run' = "none"
    /\ UNCHANGED <<recorded, indexOf, local, queued, recording, captures, offset,
                   written, nextIndex, reply>>

\* The lowest-indexed chunks the phone holds, at most a batch of them.
Batch == CHOOSE B \in SUBSET local :
            /\ B # {}
            /\ Cardinality(B) <= BatchSize
            /\ \A b \in B, o \in local \ B : indexOf[b] < indexOf[o]
            /\ (Cardinality(B) < BatchSize => B = local)

\* One request reaches the server (or not), which handles it in one transaction.
\* The reply is in flight afterwards.
Send ==
    /\ ~recording /\ reply = NoReply /\ local # {}
    /\ LET B     == Batch
           final == (B = local)
       IN \/ \* the request never arrives
             UNCHANGED <<stored, run, reply>>
          \/ /\ session = "deleted"
             /\ reply' = [kind |-> "gone"]
             /\ UNCHANGED <<stored, run>>
          \/ /\ session # "deleted"
             /\ LET kept == [i \in Indexes |->
                               IF stored[i] = 0 /\ \E b \in B : indexOf[b] = i
                               THEN CHOOSE b \in B : indexOf[b] = i
                               ELSE stored[i]]
                    done == final /\ session = "completed"
                    run2 == IF run = "completed" \/ done THEN "completed" ELSE "active"
                IN /\ stored' = kept
                   /\ run' = run2
                   /\ reply' = [kind     |-> "ok",
                                accepted |-> {indexOf[b] : b \in B},
                                final    |-> final,
                                complete |-> run2 = "completed",
                                awaiting |-> session = "started"]
    /\ UNCHANGED <<recorded, indexOf, local, queued, recording, captures, offset,
                   written, nextIndex, session>>

\* The reply arrives.  The phone deletes the acknowledged indexes, whatever is
\* stored under them now, and on a final batch its upload marker.
Receive ==
    /\ reply # NoReply
    /\ reply' = NoReply
    /\ \/ /\ reply.kind = "gone"
          /\ local' = {}
          /\ queued' = FALSE
       \/ /\ reply.kind = "ok"
          /\ IF reply.final /\ ~reply.complete /\ ~reply.awaiting
             THEN UNCHANGED <<local, queued>>
             ELSE /\ local' = {id \in local : indexOf[id] \notin reply.accepted}
                  /\ queued' = IF reply.final THEN FALSE ELSE queued
    /\ UNCHANGED <<recorded, indexOf, recording, captures, offset, written, nextIndex,
                   session, stored, run>>

\* The reply is lost (timeout, offline, the page reloaded).
Lose ==
    /\ reply # NoReply
    /\ reply' = NoReply
    /\ UNCHANGED <<recorded, indexOf, local, queued, recording, captures, offset,
                   written, nextIndex, session, stored, run>>

Next == Record \/ Leave \/ Resume \/ Save \/ Delete \/ Send \/ Receive \/ Lose

\* The network works often enough, and the athlete does save.
Fairness == /\ SF_vars(Send /\ reply' # NoReply)
            /\ SF_vars(Receive)
            /\ WF_vars(Leave)
            /\ SF_vars(Save)

Spec == Init /\ [][Next]_vars /\ Fairness

(***************************************************************************)
(* What must hold                                                          *)
(***************************************************************************)

TypeOK ==
    /\ recorded \subseteq Ids /\ local \subseteq recorded
    /\ indexOf \in [Ids -> Indexes]
    /\ queued \in BOOLEAN /\ recording \in BOOLEAN
    /\ session \in {"started", "completed", "deleted"}
    /\ stored \in [Indexes -> Ids \cup {0}]
    /\ run \in {"none", "active", "completed"}

\* The one that matters: a recorded chunk is on the phone or on the server, unless
\* the workout itself was deleted.
NoChunkLost ==
    session # "deleted" => \A id \in recorded : id \in local \/ id \in StoredIds

\* Two chunks the phone holds never share an index.
LocalIndexesDistinct ==
    \A a, b \in local : indexOf[a] = indexOf[b] => a = b

\* The server only calls a trace complete for a saved workout that has chunks.
CompleteIsEarned ==
    run = "completed" => session = "completed" /\ StoredIds # {}

\* What the server holds stays, until the workout is deleted.
StoredStays ==
    [][session' # "deleted" => \A i \in Indexes : stored[i] # 0 => stored'[i] = stored[i]]_vars

\* A saved workout's trace ends up whole on the server, marked complete, and off the phone.
Settles ==
    (session = "completed" /\ recorded # {}) ~>
        (session = "deleted" \/ (local = {} /\ run = "completed" /\ ~queued))
=============================================================================
