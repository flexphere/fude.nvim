---------------------------- MODULE BrowserCursor ----------------------------
(***************************************************************************)
(* Model of the comment browser cursor design (Issue #337, PRD             *)
(* docs/dev/2026-12-05-comment-browser-cursor/prd.md) over                 *)
(* lua/fude/ui/comment_browser.lua and lua/fude/config.lua.                *)
(*                                                                         *)
(* A list row is abstracted to its key (build_entry_key); the Alloy model  *)
(* checks that keys identify rows. Each Neovim callback is one atomic step.*)
(*                                                                         *)
(* Sessions = config.state tables (reset_state() makes a new one; the old  *)
(* one stays reachable from closures that captured it).                    *)
(* Browsers = browser tables made by create_browser.                       *)
(*                                                                         *)
(* Guards (TRUE = the design; each can be removed for the _unguarded    *)
(* configs):                                                               *)
(*   GuardOtherBrowser  G1b: refresh callback does nothing if              *)
(*                      config.state.comment_browser ~= browser (closed or *)
(*                      replaced browser, other session), empty list incl. *)
(*   GuardCallbackSel   G2: key / fallback index read at callback time     *)
(*                      (FALSE: captured when refresh() was called)        *)
(*   GuardLatest        G4: browser.refresh_seq; a result whose number is  *)
(*                      not the browser's latest is dropped (no rebuild,   *)
(*                      no position write, no close on an empty list)      *)
(*   RefreshWritesCurrent  FALSE = the design (refresh writes the captured *)
(*                      table). TRUE = refresh writes config.state as it   *)
(*                      is at callback time (a hypothetical implementation *)
(*                      used to show what keeps a new session clean).      *)
(* G1a (browser.closing) and G3 (write only when captured == current) are  *)
(* not in the design (PRD revision 2) and were removed from the model.     *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS Keys,          \* row keys, e.g. {"k1","k2","k3"}
          MaxSessions,   \* review sessions (reset_state count + 1)
          MaxBrowsers,   \* create_browser calls
          MaxReq,        \* refresh() calls
          None,
          GuardOtherBrowser, GuardCallbackSel, GuardLatest,
          RefreshWritesCurrent

Sessions == 1..MaxSessions
Browsers == 1..MaxBrowsers
ReqIds   == 1..MaxReq

\* Every list of distinct keys (a row list built by build_comment_browser_entries
\* + merge_draft_entries; order = newest first, any order may arrive).
AllLists == { f \in UNION { [1..n -> Keys] : n \in 0..Cardinality(Keys) } :
                \A i, j \in DOMAIN f : i # j => f[i] # f[j] }
NonEmptyLists == AllLists \ {<<>>}

Range(f) == { f[i] : i \in DOMAIN f }
Clamp(i, n) == IF i < 1 THEN 1 ELSE IF i > n THEN n ELSE i

\* find_entry_index(entries, key, fallback_index)
FindIndex(L, k, fb) ==
    IF k \in Range(L) THEN CHOOSE i \in 1..Len(L) : L[i] = k ELSE Clamp(fb, Len(L))

Position == [key : Keys, idx : Nat]

VARIABLES
    cur,         \* index of config.state (current session)
    cb,          \* [Sessions -> Browsers \cup {None}]  state.comment_browser
    pos,         \* [Sessions -> Position \cup {None}]  state.comment_browser_position
    bstate,      \* [Browsers -> {"unused","open","closed"}]  ("closed" = browser.closing)
    bsess,       \* [Browsers -> Sessions \cup {None}]  config.state captured by create_browser
    blist,       \* [Browsers -> Seq(Keys)]              browser.entries (as keys)
    bsel,        \* [Browsers -> Nat]                    browser.current_entry_idx
    nextB, nextReq,
    bseq,        \* [Browsers -> Nat]                    browser.refresh_seq
    pending,     \* set of [id, b, seq, key, idx]: refresh() calls whose fetch is in flight
    lastClosed,  \* ghost: [Sessions -> Position \cup {None}] selection when the
                 \* session's browser was last closed
    ev           \* ghost: label of the last step [kind, b, seq, applied]

vars == <<bseq, cur, cb, pos, bstate, bsess, blist, bsel, nextB, nextReq, pending,
          lastClosed, ev>>

Ev(k, b) == [kind |-> k, b |-> b, seq |-> 0, applied |-> FALSE]

Sel(b) == [key |-> blist[b][bsel[b]], idx |-> bsel[b]]

Init ==
    /\ cur = 1
    /\ cb = [s \in Sessions |-> None]
    /\ pos = [s \in Sessions |-> None]
    /\ bstate = [b \in Browsers |-> "unused"]
    /\ bsess = [b \in Browsers |-> None]
    /\ blist = [b \in Browsers |-> <<>>]
    /\ bsel = [b \in Browsers |-> 0]
    /\ nextB = 1 /\ nextReq = 1
    /\ bseq = [b \in Browsers |-> 0]
    /\ pending = {}
    /\ lastClosed = [s \in Sessions |-> None]
    /\ ev = Ev("init", None)

\* close_browser(): acts on config.state.comment_browser (the current session),
\* whichever browser's key or callback called it.
CloseCurrentOpen == cb[cur] # None /\ bstate[cb[cur]] = "open"
AfterCloseBstate == IF CloseCurrentOpen THEN [bstate EXCEPT ![cb[cur]] = "closed"] ELSE bstate
AfterCloseCb     == IF CloseCurrentOpen THEN [cb EXCEPT ![cur] = None] ELSE cb
AfterCloseLast   == IF CloseCurrentOpen THEN [lastClosed EXCEPT ![cur] = Sel(cb[cur])] ELSE lastClosed

\* M.open -> fetch -> create_browser (taken as one step in session cur).
Open(L) ==
    /\ nextB <= MaxBrowsers
    /\ LET b == nextB
           p == pos[cur]
           i == IF p = None THEN 1 ELSE FindIndex(L, p.key, p.idx)
       IN /\ bstate' = [AfterCloseBstate EXCEPT ![b] = "open"]
          /\ lastClosed' = AfterCloseLast
          /\ cb' = [AfterCloseCb EXCEPT ![cur] = b]
          /\ bsess' = [bsess EXCEPT ![b] = cur]
          /\ blist' = [blist EXCEPT ![b] = L]
          /\ bsel' = [bsel EXCEPT ![b] = i]
          /\ pos' = [pos EXCEPT ![cur] = [key |-> L[i], idx |-> i]]
          /\ nextB' = nextB + 1
          /\ ev' = Ev("open", b)
    /\ UNCHANGED <<bseq, cur, nextReq, pending>>

\* CursorMoved on the left pane: writes the captured table.
Move(b, i) ==
    /\ bstate[b] = "open"
    /\ i \in 1..Len(blist[b]) /\ i # bsel[b]
    /\ bsel' = [bsel EXCEPT ![b] = i]
    /\ pos' = [pos EXCEPT ![bsess[b]] = [key |-> blist[b][i], idx |-> i]]
    /\ ev' = Ev("move", b)
    /\ UNCHANGED <<bseq, cur, cb, bstate, bsess, blist, nextB, nextReq, pending, lastClosed>>

\* q / <CR> jump / WinClosed in browser b: close_browser().
CloseKey(b) ==
    /\ bstate[b] = "open"
    /\ bstate' = AfterCloseBstate /\ cb' = AfterCloseCb /\ lastClosed' = AfterCloseLast
    /\ ev' = Ev("close", b)
    /\ UNCHANGED <<bseq, cur, pos, bsess, blist, bsel, nextB, nextReq, pending>>

\* refresh(): R, reply / edit / new PR comment success (after vim.schedule,
\* which may run after the browser closed), delete success. Advances
\* browser.refresh_seq and hands the number to the callback. Captures the
\* selection now (used only when GuardCallbackSel = FALSE).
Request(b) ==
    /\ bstate[b] \in {"open", "closed"}
    /\ nextReq <= MaxReq
    /\ bseq' = [bseq EXCEPT ![b] = @ + 1]
    /\ pending' = pending \cup {[id |-> nextReq, b |-> b, seq |-> bseq[b] + 1,
                                 key |-> Sel(b).key, idx |-> bsel[b]]}
    /\ nextReq' = nextReq + 1
    /\ ev' = Ev("request", b)
    /\ UNCHANGED <<cur, cb, pos, bstate, bsess, blist, bsel, nextB, lastClosed>>

\* :FudeReviewStop / start: config.reset_state(). Browsers are not closed.
Reset ==
    /\ cur < MaxSessions
    /\ cur' = cur + 1
    /\ ev' = Ev("reset", None)
    /\ UNCHANGED <<bseq, cb, pos, bstate, bsess, blist, bsel, nextB, nextReq, pending, lastClosed>>

\* The fetch_issue_comments callback of refresh(): rebuilds with list L
\* (any list: comment_map, issue comments and drafts may all have changed;
\* callbacks arrive in any order).
Deliver(r, L) ==
    /\ r \in pending
    /\ pending' = pending \ {r}
    /\ LET b == r.b
           s == bsess[b]
           pass == /\ (GuardOtherBrowser => cb[cur] = b)
                   /\ (GuardLatest => r.seq = bseq[b])
       IN /\ ev' = [kind |-> "deliver", b |-> b, seq |-> r.seq, applied |-> pass]
          /\ IF ~pass
             THEN UNCHANGED <<bseq, cur, cb, pos, bstate, bsess, blist, bsel, nextB, nextReq, lastClosed>>
             ELSE IF L = <<>>
             THEN \* "No comments found": close_browser()
                  /\ bstate' = AfterCloseBstate /\ cb' = AfterCloseCb /\ lastClosed' = AfterCloseLast
                  /\ UNCHANGED <<bseq, cur, pos, bsess, blist, bsel, nextB, nextReq>>
             ELSE LET k  == IF GuardCallbackSel THEN Sel(b).key ELSE r.key
                      fb == IF GuardCallbackSel THEN bsel[b] ELSE r.idx
                      i  == FindIndex(L, k, fb)
                      target == IF RefreshWritesCurrent THEN cur ELSE s
                  IN /\ blist' = [blist EXCEPT ![b] = L]
                     /\ bsel' = [bsel EXCEPT ![b] = i]
                     /\ pos' = [pos EXCEPT ![target] = [key |-> L[i], idx |-> i]]
                     /\ UNCHANGED <<bseq, cur, cb, bstate, bsess, nextB, nextReq, lastClosed>>

Next ==
    \/ \E L \in NonEmptyLists : Open(L)
    \/ \E b \in Browsers : Request(b) \/ CloseKey(b)
    \/ \E b \in Browsers, i \in 1..Cardinality(Keys) : Move(b, i)
    \/ Reset
    \/ \E r \in pending, L \in AllLists : Deliver(r, L)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Properties *)

TypeOK ==
    /\ cur \in Sessions
    /\ cb \in [Sessions -> Browsers \cup {None}]
    /\ pos \in [Sessions -> Position \cup {None}]
    /\ bstate \in [Browsers -> {"unused", "open", "closed"}]

Used(b) == bstate[b] \in {"open", "closed"}

\* 開いている（または閉じた）ブラウザの選択はいつも一覧の中の行を指す。
SelInRange == \A b \in Browsers : Used(b) => bsel[b] \in 1..Len(blist[b])

\* 今のセッション（config.state）のブラウザが開いているあいだ、保存した位置はそのブラウザの今の選択と同じ。
\* （古いセッションの表は誰からも読まれないので見ない）
SavedIsShown ==
    (cb[cur] # None /\ bstate[cb[cur]] = "open") => pos[cur] = Sel(cb[cur])

\* 今のセッションのブラウザが閉じているあいだ、保存した位置は閉じたときの選択のまま（リセット直後は無い）。
SavedWhenClosed == cb[cur] = None => pos[cur] = lastClosed[cur]

\* 開いたままのブラウザでは、カーソル移動以外の出来事（作り直しを含む）の前後で、
\* 選んでいた行のキーが新しい一覧にあればその行が、無ければ min(元の行番号, 行数) が選ばれる（AC1/AC2/AC5）。
KeepSelection == [][
    \A b \in Browsers :
        (bstate[b] = "open" /\ bstate'[b] = "open" /\ ~(ev'.kind = "move" /\ ev'.b = b))
        => IF Sel(b).key \in Range(blist'[b])
           THEN blist'[b][bsel'[b]] = Sel(b).key
           ELSE bsel'[b] = Clamp(bsel[b], Len(blist'[b]))
]_vars

\* 開くと、同じセッションで前に選んでいた行（無ければ近い行、セッションが新しければ 1 行目）が選ばれる（AC3/AC4/AC6）。
ReopenRestores == [][
    ev'.kind = "open" =>
        LET b == ev'.b
            prev == IF cb[cur] # None /\ bstate[cb[cur]] = "open"
                    THEN Sel(cb[cur]) ELSE lastClosed[cur]
        IN IF prev = None THEN bsel'[b] = 1
           ELSE IF prev.key \in Range(blist'[b])
                THEN blist'[b][bsel'[b]] = prev.key
                ELSE bsel'[b] = Clamp(prev.idx, Len(blist'[b]))
]_vars

\* refresh の結果は、その refresh を呼んだブラウザ以外のブラウザを変えない（閉じない・作り直さない）。
NoForeignChange == [][
    ev'.kind = "deliver" =>
        \A b2 \in Browsers \ {ev'.b} :
            bstate'[b2] = bstate[b2] /\ blist'[b2] = blist[b2] /\ bsel'[b2] = bsel[b2]
]_vars
\* 届いた結果のうち、そのブラウザで最後に頼んだもの（browser.refresh_seq の番号）以外は、
\* 一覧・選択・保存した位置を変えない（取得中の新しい依頼より前の結果、新しい結果の後に届いた古い結果を表示しない。AC7/AC14）。
ShowsLatest == [][
    (ev'.kind = "deliver" /\ ev'.applied) => ev'.seq = bseq[ev'.b]
]_vars

\* 捨てた結果（applied = FALSE）は何も変えない（ShowsLatest の前提の確かめ）。
DroppedChangesNothing == [][
    (ev'.kind = "deliver" /\ ~ev'.applied) =>
        /\ blist' = blist /\ bsel' = bsel /\ pos' = pos /\ bstate' = bstate /\ cb' = cb
]_vars
=============================================================================
