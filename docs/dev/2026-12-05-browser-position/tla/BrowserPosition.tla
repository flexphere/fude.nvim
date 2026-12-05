--------------------------- MODULE BrowserPosition ---------------------------
(***************************************************************************)
(* Model of the comment browser position design (Issue #337, plan.md).     *)
(* lua/fude/ui/comment_browser.lua + config.reset_state().                 *)
(* Each Neovim callback is one atomic step (the main loop runs them one at *)
(* a time).                                                                *)
(*                                                                         *)
(* States: config.state tables. reset_state() (Stop) replaces the table;   *)
(*   the old table keeps its fields (closures still hold it).              *)
(* Keys:   <<state, t>>: thread t of the PR reviewed in that state table,  *)
(*   so a key from another session is recognisable.                        *)
(* Guards (TRUE = the plan's design):                                       *)
(*   GuardKey      selection carried by key (FALSE: clamp the index)       *)
(*   GuardReadLate the carried selection is read in the callback           *)
(*                 (FALSE: the selection at send time)                     *)
(*   GuardStale    a response for a closed browser does nothing            *)
(*                 (FALSE: current refresh: no closing check, and an empty *)
(*                 list runs close_browser() on config.state's browser)    *)
(*   GuardSave     save only from the browser of the current config.state  *)
(*                 (FALSE: any browser that closes writes the current one) *)
(* OpenDropStale  NOT in the plan: hypothetical fix, the open() callback   *)
(*                 does nothing when config.state changed since the call.  *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS MaxStates, NT, MaxGen, MaxReq, MaxChanges, None,
          GuardKey, GuardReadLate, GuardStale, GuardSave, OpenDropStale

States == 1..MaxStates
Thr    == 1..NT
Keys   == States \X Thr
Gens   == 1..MaxGen

VARIABLES
    cur,       \* index of config.state (the live table)
    active,    \* config.state.active
    started,   \* state tables that were started
    data,      \* [States -> Seq(Keys)]: thread list, newest first (state.comment_map)
    br,        \* [Gens -> browser]: sess, status, entries, idx
    nextGen,
    stBr,      \* [States -> 0..MaxGen]: state.comment_browser of each table
    saved,     \* [States -> pos | None]: state.comment_browser_position
    inflight,  \* set of in-flight fetch_issue_comments responses
    nreq,      \* requests sent (bound)
    nchg,      \* data changes made (bound)
    ev         \* last step, for the properties

vars == <<cur, active, started, data, br, nextGen, stBr, saved, inflight,
          nreq, nchg, ev>>

Range(s) == {s[i] : i \in 1..Len(s)}
IndexOf(s, k) == CHOOSE i \in 1..Len(s) : s[i] = k
Clamp(i, n) == IF i > n THEN n ELSE IF i < 1 THEN 1 ELSE i
Sel(g) == br[g].entries[br[g].idx]
Pos(g) == [key |-> Sel(g), idx |-> br[g].idx]
Remove(s, k) == SelectSeq(s, LAMBDA x : x # k)
ToFront(s, k) == <<k>> \o Remove(s, k)

\* Steps 2, 3, 5 of plan.md: same key, else the old index clamped.
\* (The path/line fallback of step 3 is not modelled: IDs never change here.)
SelectIdx(entries, pos) ==
    IF pos = None THEN 1
    ELSE IF GuardKey /\ pos.key \in Range(entries)
         THEN IndexOf(entries, pos.key)
         ELSE Clamp(pos.idx, Len(entries))

NoBrowser == [sess |-> 0, status |-> "none", entries |-> <<>>, idx |-> 1]

Init ==
    /\ cur = 1 /\ active = FALSE /\ started = {}
    /\ data = [s \in States |-> <<>>]
    /\ br = [g \in Gens |-> NoBrowser]
    /\ nextGen = 1
    /\ stBr = [s \in States |-> 0]
    /\ saved = [s \in States |-> None]
    /\ inflight = {}
    /\ nreq = 0 /\ nchg = 0
    /\ ev = [kind |-> "init"]

(* close_browser for browser g (step 4): mark closed, drop it from its    *)
(* state table, save its position into the current config.state.          *)
Belongs(g) == stBr[cur] = g
ClosedBr(b, g) == [b EXCEPT ![g].status = "closed"]
ClosedSt(g) == IF stBr[br[g].sess] = g THEN [stBr EXCEPT ![br[g].sess] = 0] ELSE stBr
SavedAfter(g) == IF ~GuardSave \/ Belongs(g) THEN [saved EXCEPT ![cur] = Pos(g)] ELSE saved
CloseEv(g) == [kind |-> "close", g |-> g, pos |-> Pos(g),
               wrote |-> (~GuardSave \/ Belongs(g))]

\* User closes browser g: q, <CR>, WinClosed, M.close() (comment_browser.lua:96-113).
Close(g) ==
    /\ br[g].status = "open"
    /\ br' = ClosedBr(br, g)
    /\ stBr' = ClosedSt(g)
    /\ saved' = SavedAfter(g)
    /\ ev' = CloseEv(g)
    /\ UNCHANGED <<cur, active, started, data, nextGen, inflight, nreq, nchg>>

\* :FudeReviewStart on a fresh table (init.lua start; no reset_state there).
Start ==
    /\ ~active /\ cur \notin started
    /\ active' = TRUE
    /\ started' = started \cup {cur}
    /\ data' = [data EXCEPT ![cur] = [i \in Thr |-> <<cur, i>>]]
    /\ ev' = [kind |-> "start"]
    /\ UNCHANGED <<cur, br, nextGen, stBr, saved, inflight, nreq, nchg>>

\* :FudeReviewStop: reset_state() replaces config.state (config.lua:283).
\* The browser is not closed (init.lua:581 does not touch it).
Stop ==
    /\ active /\ cur < MaxStates
    /\ cur' = cur + 1
    /\ active' = FALSE
    /\ ev' = [kind |-> "stop"]
    /\ UNCHANGED <<started, data, br, nextGen, stBr, saved, inflight, nreq, nchg>>

\* M.open (comment_browser.lua:1085): captures `state` at the call.
OpenReq ==
    /\ active /\ nreq < MaxReq /\ nextGen <= MaxGen
    /\ inflight' = inflight \cup {[kind |-> "open", n |-> nreq, sess |-> cur,
                                   data |-> data[cur]]}
    /\ nreq' = nreq + 1
    /\ ev' = [kind |-> "openreq"]
    /\ UNCHANGED <<cur, active, started, data, br, nextGen, stBr, saved, nchg>>

\* The open response: entries from the captured state's comment_map,     
\* create_browser (290-) reads config.state at callback time, closes the 
\* previous browser (saving its position) and selects the saved position.
OpenResp(r) ==
    /\ r \in inflight /\ r.kind = "open"
    /\ inflight' = inflight \ {r}
    /\ IF (OpenDropStale /\ r.sess # cur) \/ r.data = <<>> \/ nextGen > MaxGen
       THEN /\ ev' = [kind |-> "opennone"]
            /\ UNCHANGED <<br, nextGen, stBr, saved>>
       ELSE LET p   == stBr[cur]
                cl  == p # 0 /\ br[p].status = "open"
                b1  == IF cl THEN ClosedBr(br, p) ELSE br
                sv  == IF cl THEN SavedAfter(p) ELSE saved
                g   == nextGen
                i   == SelectIdx(r.data, sv[cur])
            IN /\ br' = [b1 EXCEPT ![g] = [sess |-> cur, status |-> "open",
                                           entries |-> r.data, idx |-> i]]
               /\ stBr' = [stBr EXCEPT ![cur] = g]
               /\ saved' = sv
               /\ nextGen' = nextGen + 1
               /\ ev' = [kind |-> "open", g |-> g, savedPos |-> sv[cur]]
    /\ UNCHANGED <<cur, active, started, data, nreq, nchg>>

\* CursorMoved on the left pane (440-457).
MoveCursor(g, i) ==
    /\ br[g].status = "open"
    /\ i \in 1..Len(br[g].entries) /\ i # br[g].idx
    /\ br' = [br EXCEPT ![g].idx = i]
    /\ ev' = [kind |-> "move"]
    /\ UNCHANGED <<cur, active, started, data, nextGen, stBr, saved, inflight, nreq, nchg>>

SendRefresh(g, d) ==
    [kind |-> "refresh", n |-> nreq, g |-> g, data |-> d,
     key |-> Sel(g), idx |-> br[g].idx]

\* R in the browser (refresh, 481): no active check.
RequestRefresh(g) ==
    /\ br[g].status = "open" /\ nreq < MaxReq
    /\ inflight' = inflight \cup {SendRefresh(g, data[br[g].sess])}
    /\ nreq' = nreq + 1
    /\ ev' = [kind |-> "refreshreq"]
    /\ UNCHANGED <<cur, active, started, data, br, nextGen, stBr, saved, nchg>>

\* A reply succeeds (restore_lower_after_submit, 561-594): the thread moves
\* to the head of the list, then refresh().
Reply(g) ==
    /\ br[g].status = "open" /\ active /\ br[g].sess = cur
    /\ nreq < MaxReq /\ nchg < MaxChanges
    /\ Sel(g) \in Range(data[cur])
    /\ LET d == ToFront(data[cur], Sel(g)) IN
       /\ data' = [data EXCEPT ![cur] = d]
       /\ inflight' = inflight \cup {SendRefresh(g, d)}
    /\ nreq' = nreq + 1 /\ nchg' = nchg + 1
    /\ ev' = [kind |-> "reply"]
    /\ UNCHANGED <<cur, active, started, br, nextGen, stBr, saved>>

\* Someone else replies / deletes on GitHub (seen by the next fetch).
ExtMove(k) ==
    /\ active /\ nchg < MaxChanges /\ k \in Range(data[cur])
    /\ data' = [data EXCEPT ![cur] = ToFront(@, k)]
    /\ nchg' = nchg + 1
    /\ ev' = [kind |-> "extmove"]
    /\ UNCHANGED <<cur, active, started, br, nextGen, stBr, saved, inflight, nreq>>

ExtDelete(k) ==
    /\ active /\ nchg < MaxChanges /\ k \in Range(data[cur])
    /\ data' = [data EXCEPT ![cur] = Remove(@, k)]
    /\ nchg' = nchg + 1
    /\ ev' = [kind |-> "extdelete"]
    /\ UNCHANGED <<cur, active, started, br, nextGen, stBr, saved, inflight, nreq>>

\* The refresh response (482-551).
RefreshResp(r) ==
    /\ r \in inflight /\ r.kind = "refresh"
    /\ inflight' = inflight \ {r}
    /\ LET g    == r.g
           live == br[g].status = "open"
       IN IF GuardStale /\ ~live
          THEN \* guard 3: the browser is closed, do nothing
               /\ ev' = [kind |-> "staleresp"]
               /\ UNCHANGED <<br, stBr, saved>>
          ELSE IF r.data = <<>>
          THEN \* No comments: close_browser()
               LET t == IF GuardStale THEN g ELSE stBr[cur]
               IN IF t # 0 /\ br[t].status = "open"
                  THEN /\ br' = ClosedBr(br, t)
                       /\ stBr' = ClosedSt(t)
                       /\ saved' = SavedAfter(t)
                       /\ ev' = IF live THEN CloseEv(t) ELSE [kind |-> "staleresp"]
                  ELSE /\ ev' = IF live THEN [kind |-> "emptynone"]
                                        ELSE [kind |-> "staleresp"]
                       /\ UNCHANGED <<br, stBr, saved>>
          ELSE LET prev == IF GuardReadLate THEN Pos(g)
                           ELSE [key |-> r.key, idx |-> r.idx]
                   i    == SelectIdx(r.data, prev)
               IN /\ br' = [br EXCEPT ![g].entries = r.data, ![g].idx = i]
                  /\ ev' = IF live
                           THEN [kind |-> "refresh", g |-> g, prevKey |-> Sel(g)]
                           ELSE [kind |-> "staleresp"]
                  /\ UNCHANGED <<stBr, saved>>
    /\ UNCHANGED <<cur, active, started, data, nextGen, nreq, nchg>>

Next ==
    \/ Start \/ Stop \/ OpenReq
    \/ \E r \in inflight : OpenResp(r) \/ RefreshResp(r)
    \/ \E g \in Gens : Close(g) \/ RequestRefresh(g) \/ Reply(g)
    \/ \E g \in Gens, i \in 1..NT : MoveCursor(g, i)
    \/ \E k \in Keys : ExtMove(k) \/ ExtDelete(k)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ cur \in States /\ active \in BOOLEAN
    /\ nextGen \in 1..(MaxGen + 1)
    /\ \A s \in States : stBr[s] \in 0..MaxGen
    /\ \A g \in Gens : br[g].status = "open" =>
          br[g].idx \in 1..Len(br[g].entries)

\* After a refresh redraw, the thread selected right before the redraw is
\* still selected when it is in the new list.
KeepSelectionOnRefresh ==
    (ev.kind = "refresh" /\ ev.prevKey \in Range(br[ev.g].entries))
        => Sel(ev.g) = ev.prevKey

\* The position saved at close is the thread selected at that moment.
SavedIsSelectionAtClose ==
    (ev.kind = "close" /\ ev.wrote) => saved[cur] = ev.pos

\* On (re)open, the saved thread is selected when it is still in the list.
ReopenRestores ==
    (ev.kind = "open" /\ ev.savedPos # None
       /\ ev.savedPos.key \in Range(br[ev.g].entries))
        => Sel(ev.g) = ev.savedPos.key

\* A saved position never points at a thread of another session.
NoStaleSaved ==
    \A s \in States : saved[s] # None => saved[s].key[1] = s

\* A stale response for a closed browser changes no open browser and no
\* saved position.
StaleResponseHarmless ==
    [][ ev'.kind = "staleresp" =>
          /\ saved' = saved
          /\ \A g \in Gens : br[g].status = "open" => br'[g] = br[g] ]_vars
=============================================================================
