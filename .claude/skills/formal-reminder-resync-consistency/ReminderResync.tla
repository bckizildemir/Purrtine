---------------------------- MODULE ReminderResync ----------------------------
(***************************************************************************)
(* The care-task reminder resync of Purrtine, at the granularity the code  *)
(* awaits. Every action names the Swift code it stands for.                *)
(*                                                                         *)
(* Pending set (iOS's pending notification requests):                     *)
(*   "rem"    one care-task reminder of an occurrence (task, occ, ver)     *)
(*   "nudge"  the one "open the app" nudge (app_open_nudge)                *)
(*   "fu"     the overdue follow-up of an occurrence (Time configs only)   *)
(*   "snooze" a snooze_<taskId>_<ts> request, carrying the day of the     *)
(*            reminder it postpones (content occurrenceDate, field occ);   *)
(*            field ver says where it lands (Time configs only):           *)
(*              0 apart from every scheduled alert                         *)
(*              1 within five minutes of its day's follow-up               *)
(*              2 on a later day than that follow-up ("Tomorrow")          *)
(*              3 like 2, and within five minutes of the next day's        *)
(*                reminder                                                 *)
(*            field says = 1: its text says "today's care is open too".    *)
(*            An edit can move where it lands; a resync writes the text    *)
(*            again before it leaves an alert out.                         *)
(*                                                                         *)
(* Scaled down: Limit stands for CareTaskReminderSelection.limit (59) and  *)
(* SnoozeSlots for the 4 snooze slots of its comment; the iOS cap is       *)
(* Limit + 1 + SnoozeSlots. Each open task offers one reminder candidate,  *)
(* the lower task number is "sooner".                                      *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets, Sequences

CONSTANTS
    Tasks,          \* task ids, numbers; lower number = sooner reminder
    CatOnlyTasks,   \* tasks only the deletable cat is on (the Cat.tasks cascade deletes them)
    Limit,          \* CareTaskReminderSelection.limit, scaled
    SnoozeSlots,    \* the snooze slots of the 64-slot budget, scaled
    MaxEvents,      \* bound on user and system events
    MaxSnoozes,     \* bound on snoozes added (taps count in MaxEvents too)
    OtherDays,      \* a completion may also name the day before or after the open one
    MaxFetchFailures,
    Time            \* occurrences come due and reminders fire (adds the overdue follow-ups)

Actors == {"app", "notif"}   \* the app's screens; the notification action handler

VARIABLES
    \* committed store (what a fresh ModelContext reads)
    alive, occ, ver,
    staged,         \* a failed task delete left staged in the main context (CareTaskWriter.delete catch)
    catGone,
    \* NotificationManager state
    settingsOn,     \* the settings half of areRemindersOn
    perm,           \* authorizationStatus as the app last read it: "unknown" | "on" | "off"
    sysPerm,        \* the permission in iOS Settings: "on" | "off"
    launched,       \* PurrtineApp's launch-time checkAuthorizationStatus has run
    pending,        \* iOS pending notification requests
    snoozeSeq,
    cancels,        \* NotificationManager.snoozeCancellations: per task, the last day each cancel covered
    done,           \* the days of each task that have a completion
    wrongDrop,      \* ghost: a snooze for a day after every completed one was dropped or never added
    \* NotificationResyncCoordinator
    queued,         \* scheduleResync() was called; a pass is owed
    cancelled,      \* the pass in flight was cancelled by a newer request
    passPc, passInfo, passOn, passSnap, passToAdd,
    lastPass,       \* "none" | "running" | "ok" | "failed" | "cancelled": the newest pass
    remAtPassStart, \* ghost: the reminder part of pending when the pass started
    \* actors
    act,
    phase,          \* the open occurrence: 0 not due, 1 due, 2 its follow-up fired too
    events, fetchFails

vars == <<alive, occ, ver, staged, catGone, settingsOn, perm, sysPerm, launched,
          pending, snoozeSeq, cancels, done, wrongDrop, queued, cancelled, passPc, passInfo, passOn, passSnap,
          passToAdd, lastPass, remAtPassStart, act, phase, events, fetchFails>>

Rec(k, t, o, v, n) == [kind |-> k, task |-> t, occ |-> o, ver |-> v, n |-> n, says |-> 0]
Rem(t, o, v) == Rec("rem", t, o, v, 0)
Nudge == Rec("nudge", 0, 0, 0, 0)
FollowUp(t, o, v) == Rec("fu", t, o, v, 0)
Snooze(t, o, near, n) == [Rec("snooze", t, o, near, n) EXCEPT !.says = IF near = 3 THEN 1 ELSE 0]

Reminders(S) == {r \in S : r.kind \in {"rem", "fu", "nudge"}}
Snoozes(S) == {r \in S : r.kind = "snooze"}
\* Removal goes by request identifier (n), also after a resync or an edit changed the request.
WithoutSnoozes(S, gone) == {r \in S : r.kind # "snooze" \/ \A g \in gone : g.n # r.n}

RemindersOn == settingsOn /\ perm = "on"

\* NotificationManager.selectedReminderCandidates + CareTaskReminderSelection.soonest/nudgeFireDate:
\* the Limit soonest candidates of the open tasks, plus the nudge when the limit cut the set.
\* A pending snooze that fires with the follow-up of this day already is that alert, and one that
\* puts the day off to a later day silences that follow-up.
CloseSnooze(S, t, o) == \E s \in S : s.kind = "snooze" /\ s.task = t /\ s.occ = o /\ s.ver # 0
\* A pending snooze of the day before that fires with this day's reminder is that alert too.
CloseNext(S, t, o) == \E s \in S : s.kind = "snooze" /\ s.task = t /\ s.occ + 1 = o /\ s.ver = 3 /\ s.says = 1

\* NotificationManager.refreshedSnoozes: the text follows where the snooze lands now.
Refreshed(S) == {IF r.kind = "snooze" THEN [r EXCEPT !.says = IF r.ver = 3 THEN 1 ELSE 0] ELSE r : r \in S}
\* A rewrite that fails leaves the old text in place: the pass then counts the line as not there, so
\* the next day's alert stays, and ends "failed" like any failed add. A later pass tries again.
Stale(r) == r.kind = "snooze" /\ r.says # (IF r.ver = 3 THEN 1 ELSE 0)
Silenced(S) == {IF Stale(r) THEN [r EXCEPT !.says = 0] ELSE r : r \in S}

Derived(info, on, S) ==
    IF ~on THEN {}
    ELSE LET open == {t \in Tasks : info.alive[t]}
             sel  == {t \in open : Cardinality({u \in open : u < t}) < Limit}
         IN {Rem(t, info.occ[t], info.ver[t]) : t \in {u \in sel : phase[u] = 0}}
            \* Time configs: the next day's reminder, which a "Tomorrow" snooze can land on
            \cup {Rem(t, info.occ[t] + 1, info.ver[t]) :
                      t \in {u \in sel : Time /\ ~CloseNext(S, u, info.occ[u] + 1)}}
            \* NotificationManager.reminderCandidates: the follow-up stays until it fired, also after the due time
            \cup {FollowUp(t, info.occ[t], info.ver[t]) : t \in {u \in sel : Time /\ phase[u] < 2 /\ ~CloseSnooze(S, u, info.occ[u])}}
            \cup (IF Cardinality(open) > Limit THEN {Nudge} ELSE {})

Store == [alive |-> alive, occ |-> occ, ver |-> ver]

Idle == [pc |-> "idle", task |-> 0, tasks |-> {}, occ |-> 0, seen |-> 0, near |-> 0, snap |-> {}, then |-> "none",
         thru |-> 0]

\* A cancel with no completed day (delete, cat delete) covers every day.
AllDays == 99

\* The latest day of the task that has a completion; a snooze up to it must go.
DoneThrough(t) == IF done[t] = {} THEN 0 ELSE CHOOSE d \in done[t] : \A e \in done[t] : e <= d

\* NotificationManager.isSnoozeCancelled: a cancel made after the tap covers the snooze's day.
Cancelled(a) == \E i \in (a.seen + 1)..Len(cancels[a.task]) : cancels[a.task][i] >= a.occ

\* Standing down is wrong when the day is still to be done.
Owed(a) == alive[a.task] /\ ~staged[a.task] /\ a.occ > DoneThrough(a.task)

\* NotificationResyncCoordinator.scheduleResync(): cancel the pass in flight, owe a new one.
Request == queued' = TRUE /\ cancelled' = TRUE

NoRequest == UNCHANGED <<queued, cancelled>>

PassVars == <<passPc, passInfo, passOn, passSnap, passToAdd, lastPass, remAtPassStart, fetchFails>>
\* cancels and done ride along: only Complete and the deletes change them.
StoreVars == <<alive, occ, ver, staged, catGone, cancels, done, phase>>

\* NotificationManager.inSnoozeQueue: one snooze add or cancel body at a time. The pcs that hold it.
LockHeld == \E a \in Actors : act[a].pc \in {"cs_remove", "sz_commit"}

-----------------------------------------------------------------------------
Init ==
    /\ alive = [t \in Tasks |-> TRUE]
    /\ occ = [t \in Tasks |-> 1]        \* day 0 is an older day that can still be filled in
    /\ ver = [t \in Tasks |-> 0]
    /\ staged = [t \in Tasks |-> FALSE]
    /\ catGone = FALSE
    /\ settingsOn = TRUE
    /\ perm = "unknown"                 \* cold launch: nothing read yet
    /\ sysPerm = "on"
    /\ launched = FALSE
    /\ phase = [t \in Tasks |-> 0]
    \* the set the previous run of the app left behind
    /\ pending = Derived([alive |-> alive, occ |-> occ, ver |-> ver], TRUE, {})
    /\ snoozeSeq = 0
    /\ cancels = [t \in Tasks |-> <<>>]
    /\ done = [t \in Tasks |-> {}]
    /\ wrongDrop = FALSE
    /\ queued = FALSE
    /\ cancelled = FALSE
    /\ passPc = "idle"
    /\ passInfo = [alive |-> alive, occ |-> occ, ver |-> ver]
    /\ passOn = FALSE
    /\ passSnap = {}
    /\ passToAdd = {}
    /\ lastPass = "none"
    /\ remAtPassStart = {}
    /\ act = [a \in Actors |-> Idle]
    /\ events = 0
    /\ fetchFails = 0

-----------------------------------------------------------------------------
(* NotificationResyncCoordinator: one pass at a time (scheduleResync awaits *)
(* the previous task's result before it starts).                           *)

\* scheduleResync task body + resyncNow + activeScheduleInfos (NotificationResyncCoordinator.swift:39-87)
PassFetch ==
    /\ UNCHANGED wrongDrop
    /\ passPc = "idle" /\ queued
    /\ queued' = FALSE /\ cancelled' = FALSE
    /\ remAtPassStart' = Reminders(pending)
    /\ \/ \* fetchTasks throws: the pass throws before it touches the pending set
          /\ fetchFails < MaxFetchFailures
          /\ fetchFails' = fetchFails + 1
          /\ lastPass' = "failed"
          /\ UNCHANGED <<passPc, passInfo, passOn, passSnap, passToAdd, pending>>
       \/ /\ passInfo' = Store
          /\ passPc' = "auth"
          /\ lastPass' = "running"
          /\ UNCHANGED <<passOn, passSnap, passToAdd, fetchFails, pending>>
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, snoozeSeq, act, events>>

\* resyncCareTaskNotifications: `if authorizationStatus == .notDetermined { await updateAuthorizationStatus() }`,
\* then checkCancellation (NotificationManager.swift:385-388)
PassAuth ==
    /\ UNCHANGED wrongDrop
    /\ passPc = "auth"
    /\ perm' = IF perm = "unknown" THEN sysPerm ELSE perm
    /\ passPc' = IF cancelled THEN "idle" ELSE "read"
    /\ lastPass' = IF cancelled THEN "cancelled" ELSE lastPass
    /\ UNCHANGED <<StoreVars, settingsOn, sysPerm, launched, pending, snoozeSeq, queued, cancelled,
                   passInfo, passOn, passSnap, passToAdd, remAtPassStart, act, events, fetchFails>>

\* `let areRemindersOn = ...` then `await notificationCenter.pendingNotificationRequests()` (:390-394).
\* The read happens in this step; the code resumes in PassApply.
PassRead ==
    /\ UNCHANGED wrongDrop
    /\ passPc = "read"
    /\ passOn' = RemindersOn
    /\ passSnap' = pending
    /\ passPc' = "apply"
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, pending, snoozeSeq, queued, cancelled,
                   passInfo, passToAdd, lastPass, remAtPassStart, act, events, fetchFails>>

\* Resume: checkCancellation, compute the wanted set, remove the stale ids (:395-416).
\* Owned = care-task reminders and the nudge, and snoozes when reminders are off or their task has
\* no active schedule in the infos (liveTaskIds, #142).
PassApply ==
    /\ UNCHANGED wrongDrop
    /\ passPc = "apply"
    \* refreshedSnoozes takes its turn in the snooze queue
    /\ ~LockHeld
    /\ IF cancelled
       THEN /\ passPc' = "idle" /\ lastPass' = "cancelled"
            /\ UNCHANGED <<pending, passToAdd>>
       ELSE \E broken \in {FALSE, passOn /\ RemindersOn /\ \E r \in passSnap : Stale(r)} :
            LET owned  == {r \in passSnap : r.kind \in {"rem", "fu", "nudge"}
                                       \/ (r.kind = "snooze" /\ (~passOn \/ ~passInfo.alive[r.task]))}
                fresh  == IF passOn /\ RemindersOn
                          THEN (IF broken THEN Silenced(passSnap) ELSE Refreshed(passSnap))
                          ELSE passSnap
                wanted == Derived(passInfo, passOn /\ RemindersOn, fresh)
                \* only snoozes still pending are written again (the code holds the snooze queue)
            IN /\ pending' = LET kept == pending \ (owned \ wanted)
                              IN IF passOn /\ RemindersOn /\ ~broken THEN Refreshed(kept) ELSE kept
               /\ passToAdd' = wanted \ owned
               /\ passPc' = "add"
               /\ lastPass' = IF broken THEN "rewrite_failed" ELSE lastPass
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, snoozeSeq, queued, cancelled,
                   passInfo, passOn, passSnap, remAtPassStart, act, events, fetchFails>>

\* The add loop: `try Task.checkCancellation(); try await notificationCenter.add(request)` (:423-432)
PassAdd ==
    /\ UNCHANGED wrongDrop
    /\ passPc = "add"
    /\ IF passToAdd = {}
       THEN /\ passPc' = "idle" /\ lastPass' = IF lastPass = "rewrite_failed" THEN "failed" ELSE "ok"
            /\ UNCHANGED <<pending, passToAdd>>
       ELSE IF cancelled
       THEN /\ passPc' = "idle" /\ lastPass' = "cancelled"
            /\ UNCHANGED <<pending, passToAdd>>
       ELSE \E r \in passToAdd :
            /\ pending' = pending \cup {r}
            /\ passToAdd' = passToAdd \ {r}
            /\ UNCHANGED <<passPc, lastPass>>
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, snoozeSeq, queued, cancelled,
                   passInfo, passOn, passSnap, remAtPassStart, act, events, fetchFails>>

-----------------------------------------------------------------------------
(* CareTaskWriter verbs. Either actor can run complete; the notification   *)
(* handler (NotificationActionCoordinator.handle) also snoozes.            *)

CanAct(a) == act[a].pc = "idle" /\ events < MaxEvents

\* CareTaskWriter.complete for day d: the open day, a later one (today's reminder while yesterday is
\* open), or an older one left behind. recordCompletion moves the open day only for d >= the open day.
\* Then cancelSnoozedNotifications(completing: d), which records the cancel before any await (#142).
Complete(a, t, d) ==
    /\ CanAct(a) /\ alive[t] /\ ~staged[t] /\ d \notin done[t]
    /\ occ' = [occ EXCEPT ![t] = IF d >= @ THEN d + 1 ELSE @]
    /\ done' = [done EXCEPT ![t] = @ \cup {d}]
    /\ phase' = [phase EXCEPT ![t] = IF d >= occ[t] THEN 0 ELSE @]
    /\ cancels' = [cancels EXCEPT ![t] = Append(@, d)]
    /\ act' = [act EXCEPT ![a] = [Idle EXCEPT !.pc = "cs_read", !.tasks = {t}, !.thru = d, !.then = "resync"]]
    /\ events' = events + 1
    /\ UNCHANGED <<alive, ver, staged, catGone, settingsOn, perm, sysPerm, launched, pending, snoozeSeq,
                   wrongDrop, queued, cancelled, PassVars>>

\* CareTaskWriter.delete: the commit lands, or fails and stays staged with a watch armed (:66-77)
DeleteTask(t) ==
    /\ UNCHANGED wrongDrop
    /\ CanAct("app") /\ alive[t] /\ ~staged[t]
    /\ \/ /\ alive' = [alive EXCEPT ![t] = FALSE]
          /\ act' = [act EXCEPT !["app"] = [Idle EXCEPT !.pc = "cs_read", !.tasks = {t}, !.thru = AllDays,
                                              !.then = "resync"]]
          /\ UNCHANGED staged
       \/ /\ staged' = [staged EXCEPT ![t] = TRUE]
          /\ act' = [act EXCEPT !["app"] = [Idle EXCEPT !.pc = "cs_read", !.tasks = {t}, !.thru = AllDays,
                                              !.then = "none"]]
          /\ UNCHANGED alive
    /\ cancels' = [cancels EXCEPT ![t] = Append(@, AllDays)]   \* cancelSnoozedNotifications, on both paths
    /\ events' = events + 1
    /\ UNCHANGED <<phase, occ, done, ver, catGone, settingsOn, perm, sysPerm, launched, pending, snoozeSeq,
                   queued, cancelled, PassVars>>

\* NotificationManager.cancelSnoozedNotifications: its turn in the snooze queue, then
\* `await pendingNotificationRequests()`.
CancelSnoozesRead(a) ==
    /\ UNCHANGED wrongDrop
    /\ act[a].pc = "cs_read" /\ ~LockHeld
    /\ act' = [act EXCEPT ![a].pc = "cs_remove",
                          ![a].snap = {r \in Snoozes(pending) : r.task \in act[a].tasks
                                                              /\ r.occ <= act[a].thru}]
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, pending, snoozeSeq, queued, cancelled,
                   PassVars, events>>

\* ...removePendingNotificationRequests, leaving the queue, then the verb's resyncReminders (CareTaskWriter :79, :99)
CancelSnoozesRemove(a) ==
    /\ act[a].pc = "cs_remove"
    /\ pending' = WithoutSnoozes(pending, act[a].snap)
    /\ wrongDrop' = (wrongDrop \/ \E s \in act[a].snap : alive[s.task] /\ ~staged[s.task]
                                                        /\ s.occ > DoneThrough(s.task))
    \* also asks for a resync when a removed snooze may have kept a scheduled alert out
    /\ IF act[a].then = "resync" \/ \E s \in act[a].snap \cap pending : s.ver # 0 THEN Request ELSE NoRequest
    /\ act' = [act EXCEPT ![a] = Idle]
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, snoozeSeq, PassVars, events>>

\* CareTaskWriter.save after an edit of the recurrence rule. The save also lands every staged
\* delete, whose watch (watchForStagedDelete) asks for one more resync; requests coalesce.
EditSchedule(t) ==
    /\ UNCHANGED wrongDrop
    /\ CanAct("app") /\ alive[t] /\ ~staged[t]
    /\ ver' = [ver EXCEPT ![t] = @ + 1]
    /\ alive' = [u \in Tasks |-> alive[u] /\ ~staged[u]]
    /\ staged' = [u \in Tasks |-> FALSE]
    /\ \E lands \in (IF Time THEN {2, 3} ELSE {0}) :
          pending' = {IF r.kind = "snooze" /\ r.task = t /\ r.ver \in {2, 3} THEN [r EXCEPT !.ver = lands] ELSE r :
                         r \in pending}
    /\ Request
    /\ events' = events + 1
    /\ UNCHANGED <<phase, occ, catGone, cancels, done, settingsOn, perm, sysPerm, launched, snoozeSeq, act, PassVars>>

\* CatDeletionService.delete: commit (the cascade deletes the cat's own tasks), then
\* taskWriter.refreshReminders: CareTaskWriter cancels the snoozes of every touched task the store no
\* longer holds (cancelSnoozedNotifications: generation bump, queued removal; #142), then a full resync.
DeleteCat ==
    /\ UNCHANGED wrongDrop
    /\ CanAct("app") /\ ~catGone
    /\ catGone' = TRUE
    /\ alive' = [t \in Tasks |-> IF t \in CatOnlyTasks THEN FALSE ELSE alive[t]]
    /\ cancels' = [t \in Tasks |-> IF t \in CatOnlyTasks /\ alive[t] THEN Append(cancels[t], AllDays)
                                                                  ELSE cancels[t]]
    /\ act' = [act EXCEPT !["app"] = [Idle EXCEPT !.pc = "cs_read", !.tasks = {t \in CatOnlyTasks : alive[t]},
                                                 !.thru = AllDays, !.then = "resync"]]
    /\ events' = events + 1
    /\ UNCHANGED <<phase, occ, done, ver, staged, settingsOn, perm, sysPerm, launched, pending, snoozeSeq,
                   queued, cancelled, PassVars>>

\* NotificationManager.applySettings -> requestFullReminderResync
ToggleSettings ==
    /\ UNCHANGED wrongDrop
    /\ CanAct("app")
    /\ settingsOn' = ~settingsOn
    /\ Request
    /\ events' = events + 1
    /\ UNCHANGED <<StoreVars, perm, sysPerm, launched, pending, snoozeSeq, act, PassVars>>

\* The caregiver changes the permission in iOS Settings; the app learns it later.
ChangePermission ==
    /\ UNCHANGED wrongDrop
    /\ events < MaxEvents
    /\ sysPerm' = IF sysPerm = "on" THEN "off" ELSE "on"
    /\ events' = events + 1
    /\ UNCHANGED <<StoreVars, settingsOn, perm, launched, pending, snoozeSeq, queued, cancelled, act, PassVars>>

\* PurrtineApp init: checkAuthorizationStatus resyncs only when access changed.
LaunchPermissionCheck ==
    /\ UNCHANGED wrongDrop
    /\ ~launched
    /\ launched' = TRUE
    /\ perm' = sysPerm
    /\ IF (perm = "on") # (sysPerm = "on") \/ perm = "unknown" THEN Request ELSE NoRequest
    /\ UNCHANGED <<StoreVars, settingsOn, sysPerm, pending, snoozeSeq, act, PassVars, events>>

\* handleAppActivation: badge, updateAuthorizationStatus, requestFullReminderResync
AppActivation ==
    /\ UNCHANGED wrongDrop
    /\ CanAct("app")
    /\ perm' = sysPerm
    /\ Request
    /\ events' = events + 1
    /\ UNCHANGED <<StoreVars, settingsOn, sysPerm, launched, pending, snoozeSeq, act, PassVars>>

\* refreshAuthorizationStatusFromSystem: a change of access asks for a resync.
RefreshPerm ==
    /\ perm' = sysPerm
    /\ IF (perm = "on") # (sysPerm = "on") THEN Request ELSE NoRequest

\* A "Remind me" button on a delivered reminder: NotificationActionCoordinator.handle(.snooze) fetches
\* the task in a fresh context (committed store) with no await before it (#142 dropped the
\* coordinator's own permission await), then CareTaskWriter.snooze refuses a task whose delete is
\* staged in the main context, and scheduleSnoozedNotification reads the task's snooze generation
\* before its first await. A tap for a task the store no longer holds, or a staged delete, does nothing.
\* `d` is the day the tapped reminder is for: the open day or a later one (validateSnoozeOccurrence).
SnoozeTap(t, d) ==
    /\ UNCHANGED wrongDrop
    /\ CanAct("notif") /\ snoozeSeq < MaxSnoozes
    /\ alive[t] /\ ~staged[t]
    \* where the chosen delay lands (field ver); once the follow-up fired only the next day matters
    /\ \E near \in (IF Time /\ d = occ[t] THEN (IF phase[t] < 2 THEN 0..3 ELSE {0, 3}) ELSE {0}) :
         act' = [act EXCEPT !["notif"] = [Idle EXCEPT !.pc = "sz_add", !.task = t, !.occ = d,
                                                       !.seen = Len(cancels[t]), !.near = near]]
    /\ events' = events + 1
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, pending, snoozeSeq, queued, cancelled, PassVars>>

\* scheduleSnoozedNotification: `await refreshAuthorizationStatusFromSystem()`, then
\* `guard areRemindersOn, isCurrent()` (#142), then it waits for its turn.
SnoozeAdd ==
    /\ act["notif"].pc = "sz_add"
    /\ RefreshPerm
    /\ wrongDrop' = (wrongDrop \/ (Cancelled(act["notif"]) /\ Owed(act["notif"])))
    /\ act' = IF sysPerm = "on" /\ settingsOn /\ ~Cancelled(act["notif"])
              THEN [act EXCEPT !["notif"].pc = "sz_q"]
              ELSE [act EXCEPT !["notif"] = Idle]
    /\ UNCHANGED <<StoreVars, settingsOn, sysPerm, launched, pending, snoozeSeq, PassVars, events>>

\* The queued body: `guard generation, areRemindersOn` (settings and the permission as the app last
\* read it, the resync's own test), then `await pendingNotificationRequests()`.
SnoozeRead ==
    /\ act["notif"].pc = "sz_q" /\ ~LockHeld
    /\ wrongDrop' = (wrongDrop \/ (Cancelled(act["notif"]) /\ Owed(act["notif"])))
    /\ act' = IF RemindersOn /\ ~Cancelled(act["notif"])
              THEN [act EXCEPT !["notif"].pc = "sz_commit", !["notif"].snap = Snoozes(pending)]
              ELSE [act EXCEPT !["notif"] = Idle]
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, pending, snoozeSeq, queued, cancelled,
                   PassVars, events>>

\* Resume: check the generation and areRemindersOn again FIRST, then
\* `try await notificationCenter.add(request)`, and only after it remove the oldest snoozes past
\* SnoozeSlots - 1 (from the read), the replaced one and the alerts stood in for. A dropped or failed
\* snooze removes nothing (the branch added = FALSE). At 64 pending the
\* code takes the old snooze out before the add and puts it back if the add fails: in one step here,
\* the same thing. The 64 limit during that step is not modeled. The queue is free after. Not modeled: the
\* take-back after a slow add (the code re-checks after `add` and removes its own request); here the
\* add is atomic with the check.
SnoozeCommit ==
    /\ act["notif"].pc = "sz_commit"
    /\ LET a    == act["notif"]
           S    == a.snap
           \* one snooze per task and day: the newest replaces the old one, after its own add
           same == {x \in S : x.task = a.task /\ x.occ = a.occ}
           drop == {x \in S \ same : Cardinality({u \in S \ same : u.n > x.n}) >= SnoozeSlots - 1}
           \* the scheduled alerts the snooze stands for go, only after the add
           close == {x \in pending : x.task = a.task
                        /\ \/ a.near # 0 /\ x.kind = "fu" /\ x.occ = a.occ
                           \/ a.near = 3 /\ x.kind = "rem" /\ x.occ = a.occ + 1}
           ok   == ~Cancelled(a) /\ RemindersOn
       IN \E added \in (IF ok THEN {TRUE, FALSE} ELSE {FALSE}) :   \* FALSE: the add failed, nothing is removed
          /\ pending' = IF added THEN (WithoutSnoozes(pending, drop \cup same) \ close) \cup {Snooze(a.task, a.occ, a.near, snoozeSeq)}
                        ELSE pending
          /\ snoozeSeq' = IF added THEN snoozeSeq + 1 ELSE snoozeSeq
          \* scheduleSnoozedNotification ends with an awaited full resync
          /\ IF added THEN Request ELSE NoRequest
    /\ wrongDrop' = (wrongDrop \/ (Cancelled(act["notif"]) /\ Owed(act["notif"])))
    /\ act' = [act EXCEPT !["notif"] = Idle]
    /\ UNCHANGED <<StoreVars, settingsOn, perm, sysPerm, launched, PassVars, events>>

Quiet ==
    /\ passPc = "idle" /\ ~queued
    /\ \A a \in Actors : act[a].pc = "idle"
    /\ launched

\* The clock: with nothing in flight the open occurrence comes due, later its follow-up fires. iOS
\* delivers the fired request, so it leaves the pending set.
TimePasses(t) ==
    /\ Time /\ Quiet /\ events < MaxEvents /\ alive[t] /\ phase[t] < 2
    /\ phase' = [phase EXCEPT ![t] = @ + 1]
    /\ pending' = IF phase[t] = 0 THEN pending \ {Rem(t, occ[t], ver[t])}
                  \* a snooze close to the follow-up fires at this time too
                  ELSE pending \ ({FollowUp(t, occ[t], ver[t])}
                                  \cup {s \in Snoozes(pending) : s.task = t /\ s.occ = occ[t] /\ s.ver = 1})
    /\ events' = events + 1
    /\ UNCHANGED <<alive, occ, ver, staged, catGone, cancels, done, settingsOn, perm, sysPerm, launched,
                   snoozeSeq, wrongDrop, queued, cancelled, act, PassVars>>

\* End state: nothing in flight. Lets TLC tell a real deadlock from the end of the bounded run.
Done == Quiet /\ UNCHANGED vars

Next ==
    \/ PassFetch \/ PassAuth \/ PassRead \/ PassApply \/ PassAdd
    \/ \E a \in Actors, t \in Tasks : \E d \in (IF OtherDays THEN (occ[t] - 1)..(occ[t] + 1) ELSE {occ[t]}) : Complete(a, t, d)
    \/ \E t \in Tasks : DeleteTask(t)
    \/ \E a \in Actors : CancelSnoozesRead(a) \/ CancelSnoozesRemove(a)
    \/ \E t \in Tasks : EditSchedule(t)
    \/ DeleteCat
    \/ ToggleSettings
    \/ ChangePermission
    \/ LaunchPermissionCheck
    \/ AppActivation
    \/ \E t \in Tasks : \E d \in occ[t]..(occ[t] + 1) : SnoozeTap(t, d)
    \/ SnoozeAdd
    \/ SnoozeRead
    \/ SnoozeCommit
    \/ \E t \in Tasks : TimePasses(t)
    \/ Done

Spec == Init /\ [][Next]_vars

\* What TLC compares to tell two states apart: a pass's scratch values stop mattering once it is
\* idle (PassFetch overwrites them), and the ghost only matters after a failed read.
StateView ==
    <<alive, occ, ver, staged, catGone, settingsOn, perm, sysPerm, launched, pending, snoozeSeq, cancels, done, wrongDrop,
      queued, passPc,
      IF passPc = "idle" THEN <<>> ELSE <<cancelled, passInfo, passOn, passSnap, passToAdd>>,
      lastPass, IF lastPass = "failed" THEN remAtPassStart ELSE {},
      act, phase, events, fetchFails>>

-----------------------------------------------------------------------------
(* Rules                                                                    *)

\* "Converge": once nothing is in flight and the newest pass succeeded, the reminders and the
\* nudge are exactly the set derived from the committed store.
ConvergesToStore ==
    Quiet /\ lastPass = "ok" => Reminders(pending) = Derived(Store, RemindersOn, pending)

\* Opening the app after the due time never cancels the follow-up that is still ahead.
OverdueFollowUpKept ==
    Quiet /\ lastPass = "ok" /\ RemindersOn =>
        \A t \in Tasks : alive[t] /\ phase[t] = 1 =>
            FollowUp(t, occ[t], ver[t]) \in pending \/ CloseSnooze(pending, t, occ[t])

\* One day of one task never alerts from two snoozes.
OneSnoozePerDay ==
    \A s, u \in Snoozes(pending) : s.task = u.task /\ s.occ = u.occ => s = u

\* One day of one task never alerts twice at the same time.
OneAlertPerMinute ==
    Quiet => \A f \in pending :
        /\ f.kind = "fu" => ~\E s \in Snoozes(pending) : s.task = f.task /\ s.occ = f.occ /\ s.ver = 1
        /\ f.kind = "rem" => ~CloseNext(pending, f.task, f.occ)

\* A day put off to a later day gets no "overdue" alert any more, also after the app is opened.
PutOffSilencesFollowUp ==
    Quiet => \A s \in Snoozes(pending) : s.ver \in {2, 3} =>
        \A f \in pending : ~(f.kind = "fu" /\ f.task = s.task /\ f.occ = s.occ)

\* A snooze says "today is open too" exactly when it rings for the next day as well.
LineIsTrue ==
    Quiet /\ lastPass = "ok" /\ RemindersOn =>
        \A s \in Snoozes(pending) : alive[s.task] => (s.says = 1) = (s.ver = 3)

\* The next day keeps an alert: its own reminder, or the snooze that rings at that time.
NextDayAlertKept ==
    Quiet /\ lastPass = "ok" /\ RemindersOn =>
        \A t \in Tasks : alive[t] =>
            Rem(t, occ[t] + 1, ver[t]) \in pending \/ CloseNext(pending, t, occ[t] + 1)

\* A snooze never outlives its occurrence: not past a completion of its day or a later one ...
NoSnoozeAfterCompletion ==
    Quiet => \A s \in Snoozes(pending) : alive[s.task] => s.occ > DoneThrough(s.task)

\* ... and a completion never takes the snooze of a day after it: that reminder would not come.
NoLaterSnoozeLost == ~wrongDrop

\* ... and not past the delete of its task.
NoSnoozeForDeletedTask ==
    Quiet => \A s \in Snoozes(pending) : alive[s.task] /\ ~staged[s.task]

\* Reminders off (settings or permission) means silence: nothing pending at all.
OffMeansSilent ==
    Quiet /\ lastPass = "ok" /\ ~RemindersOn => pending = {}

\* A failed store read never changes the pending reminders.
FailedReadKeepsSet ==
    lastPass = "failed" /\ passPc = "idle" => Reminders(pending) = remAtPassStart

\* The 64-slot budget: at most SnoozeSlots snoozes, and never more than iOS keeps.
SnoozesWithinSlots == Cardinality(Snoozes(pending)) <= SnoozeSlots
WithinIOSCap == Cardinality(pending) <= Limit + 1 + SnoozeSlots

=============================================================================
