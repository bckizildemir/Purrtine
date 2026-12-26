---
name: formal-reminder-resync-consistency
description: Model-check (TLA+/TLC) that Purrtine's pending care-task reminders converge to the set derived from the saved tasks, inside iOS's 64-slot cap, and that no reminder or snooze outlives the occurrence or task it is for. Use when a change touches the reminder resync, snoozes, the CareTaskWriter verbs (save, delete, complete, snooze), cat deletion, NotificationActionCoordinator, the resync triggers (settings, permission, app activation) or CareTaskReminderSelection, or when asked whether reminders can go stale, go missing or overflow.
---

# Formal check: reminder resync consistency

**Property.** Once nothing is in flight, the pending local notifications are exactly the reminders
(plus the "open the app" nudge) derived from the saved, active schedules, within the 64-slot cap
(59 reminders + 1 nudge + 4 snoozes); a completed or deleted occurrence never fires; a snooze never
outlives its occurrence; reminders off means nothing pending; a failed store read never changes the set.

**Harm.** A caregiver silently misses a reminder, or gets a stale one and completes the same
occurrence twice.

Tool: TLA+ with TLC (a model checker), because the question is whether async steps can run in a bad
order. The model is `ReminderResync.tla`; each action names the Swift code it stands for, at the
granularity the code awaits.

## Does my change touch this?

Yes when you change any of these (the coverage record):

| Model action | Code |
| --- | --- |
| `PassFetch`, `PassAuth`, `PassRead`, `PassApply`, `PassAdd`, `Request` | `NotificationResyncCoordinator.scheduleResync` / `resync` / `resyncNow` / `activeScheduleInfos`; `NotificationManager.resyncCareTaskNotifications`, `selectedReminderCandidates`, `isCareTaskReminder`/`isNudge`/`isSnooze` |
| `Derived` | `CareTaskReminderSelection.soonest` (limit) and `nudgeFireDate` (nudge only when the set was cut) |
| `Complete` + `CancelSnoozesRead`/`Remove` | `CareTaskWriter.complete`, `NotificationManager.cancelSnoozedNotifications` (records a `SnoozeCancellation` through the recorded day, then its turn in `inSnoozeQueue`); `Cancelled` is `isCurrent` |
| `DeleteTask` | `CareTaskWriter.delete`, including the failed-commit path and `watchForStagedDelete` (`StagedDeleteWatch`) |
| `EditSchedule` | `CareTaskWriter.save` (and the staged-delete watch it fires) |
| `DeleteCat` | `CatDeletionService.delete` (cascade, then `refreshReminders`, which cancels the snoozes of touched tasks the store no longer holds, then resyncs) |
| `SnoozeTap`, `SnoozeAdd`, `SnoozeRead`, `SnoozeCommit` | `NotificationActionCoordinator.handle(.snooze)` (no await before the fetch), `CareTaskWriter.snooze` (refuses a staged delete), `NotificationManager.scheduleSnoozedNotification` (generation, reminders-on guards, `inSnoozeQueue`, the snooze cap) |
| `ToggleSettings`, `AppActivation`, `LaunchPermissionCheck`, `RefreshPerm` | `NotificationManager.applySettings`, `handleAppActivation`, `checkAuthorizationStatus`, `refreshAuthorizationStatusFromSystem`; wiring in `PurrtineApp.init` |

Files: `Purrtine/Utilities/NotificationResyncCoordinator.swift`, `NotificationManager.swift`,
`CareTaskReminderSelection.swift`, `CareTaskWriter.swift`, `NotificationActionCoordinator.swift`,
`CatDeletionService.swift`, `StagedDeleteWatch.swift`, `SnoozeCancellation.swift`, `Purrtine/PurrtineApp.swift`.

Sync commit: `8d59312` (2026-12-26; re-read: the same-day swap at 64 and the ring-at-once put-back change no modeled step. No TLA+ change, TLC not re-run here; CI runs it).
Earlier sync commit: `e70a781` (2026-12-26; model changed with the code: a snooze rewrite may fail and the pass then ends failed; all resync, snooze and day rules hold. The 64 limit during a snooze add is not modeled).
Earlier sync commit: `e85a9ce` (2026-12-26; model changed with the code: snoozes are refreshed by each pass, edits move them, removal goes by identifier; rule LineIsTrue added. All resync, snooze and day rules hold).
Earlier sync commit: `b469277` (2026-12-26; re-read: only the title of the "not saved" notice changed. No TLA+ change).
Earlier sync commit: `4d5e59a` (2026-12-26; re-read the "not saved" and "today is open too" change: a snooze's text and its
`userInfo` gained a line, the coordinator posts a notice when a write fails, and the notice takes the tapped title.
No pending-set, completion or schedule transition changed, so no TLA+ change).
Earlier sync commit: `3db8c8c` (2026-12-26; owner decisions on questions 10 and 13. The model changed first: a snooze's `ver`
says where it lands (apart, near its follow-up, a later day, a later day on the next day's reminder), the `day`
config derives the next day's reminder too, new rules `PutOffSilencesFollowUp` and `NextDayAlertKept`. Both
`PutOffSilencesFollowUp` and `OneAlertPerMinute` break with the old transitions put back. TLC: every rule holds).
Earlier sync commit: `d703765` (2026-12-26; a snooze and a follow-up within five minutes are one alert. The model changed
with it: a snooze carries whether it lands near the follow-up, its add may fail, it ends with a resync, and a
snooze cancel that removes a near one asks for a resync).
Earlier sync commit: `57de55e` (2026-12-26; the resync looks back by the follow-up delay, so a due day keeps its
follow-up; a snooze replaces the pending one of its task and day after its own add. New `day` config with
`TimePasses`, rules `OverdueFollowUpKept` and `OneSnoozePerDay`. TLC: every rule holds).
Earlier sync commit: `429637f` (2026-12-26; a snooze now belongs to its day. The model changed first: `occ` is the
snoozed reminder's day, `Complete` names a day, cancels cover days up to it, new rule `NoLaterSnoozeLost`;
`NoSnoozeAfterCompletion` now means "no snooze for a completed day or an earlier one". TLC: every rule holds).
Earlier sync commit: `f9f5dbf` (2026-12-26; re-read since `4da2b8d`: the launch work (coordinator, resync hooks) is the same, now started by `StoreLauncher` once the store opens, also after a retry. `CareTaskWriter.complete` no longer cancels snoozes or bumps the generation when the recorded day is older than the open one, so the open day's snooze stays. The model's `Complete` is the completion of the open day and does not change; the older-day completion is NOT modeled, so its rules are not checked for that path (unit test `completingAnOlderDayKeepsTheOpenDaysSnooze`)).
Branch sync commit: `4da2b8d` (2026-12-26; release/next merge of the open bug fixes. Re-read where they meet: `NotificationManager`'s delegate now snapshots `userInfo` before hopping to the main actor and passes the same `occurrence` to the coordinator (#220), and `NotificationActionCoordinator` posts the not-recorded notice for a closed day (with the reason from #254) and for a missing caregiver (`.notDue`, as in #253). No TLA+ transition changes. The notes below are from the single branches).
Branch sync commit: `a9a61ad94cebf5c96072aa295be95cb211abcfbb` (2026-12-24; re-read the reminder Complete catch: a refused Complete with no caregiver still records nothing and still does not resync; the coordinator now posts the existing not-recorded notice. Snooze still fetches and writes with no await before the generation read. Complete still goes through `CareTaskWriter.complete`. TLC re-run on 2026-12-24: every rule holds on both configs. Previous sync `dda07c5`). The take-back after a slow `add` is not modeled. The list of files is `covered.txt`. `run.sh` lists the covered files that changed since the sync commit.
Merged branch sync commit: `989febc71a0ae93580cde935334d81b94aec7732` (2026-12-25; re-read #254 against the model, no transition changes: the new "this evening", "tomorrow" and "in the morning" buttons only choose the minutes and then take the same `CareTaskWriter.snooze` path with no await before it; the category of a reminder now depends on its hour, which the model does not hold; a Complete for an older day records that day without moving the open one, and cancels the task's snoozes through the same `CareTaskWriter.complete` that the calendar already used, which only removes snoozes. Before that, sync `dda07c5`, 2026-12-20; re-read #205 against the model: `CareTaskWriter.snooze` now also refreshes the task from the store and refuses a snooze for a day already done (`validateSnoozeOccurrence`), and a cat delete whose save failed drops its tasks' snoozes at once (`cancelSnoozes`). Both only remove snoozes, so the model over-approximates them and every rule still holds; they are not modelled. TLC re-run on 2026-12-20: every rule holds on both configs. Previous sync `68d73b1`, 2026-11-30, where `SnoozeCommit` was reordered to check, then drop, then add from code reading; the 2026-12-20 TLC run covers that order). The take-back after a slow `add` is not modeled. The list of files is `covered.txt`. `run.sh` lists the covered files that changed since the sync commit.
Merged branch sync commit: `690681396aa138cf6af8e8889517f5a83cb95b26` (2026-12-26; then read again for the retry's `handleAppActivation()` call, which is the model's existing app activation; no TLA+ changes. Before that, at `5e2bff7`: re-read the store-retry change against the model: `PurrtineApp`'s launch work moved into `startStoreServices`, which `StoreLauncher` runs once, after the first successful store open and before any view reads the store. A store that cannot be opened runs none of it and shows no `ContentView`, so the model has no step there. No TLA+ changes. Previous sync `dda07c5`: 2026-12-20; re-read #205 against the model: `CareTaskWriter.snooze` now also refreshes the task from the store and refuses a snooze for a day already done (`validateSnoozeOccurrence`), and a cat delete whose save failed drops its tasks' snoozes at once (`cancelSnoozes`). Both only remove snoozes, so the model over-approximates them and every rule still holds; they are not modelled. TLC re-run on 2026-12-20: every rule holds on both configs. Previous sync `68d73b1`, 2026-11-30, where `SnoozeCommit` was reordered to check, then drop, then add from code reading; the 2026-12-20 TLC run covers that order). The take-back after a slow `add` is not modeled. The list of files is `covered.txt`. `run.sh` lists the covered files that changed since the sync commit.
Move the sync commit forward only after you re-read the changed functions and confirmed (or fixed)
the model at the new commit.

## Run

```sh
.claude/skills/formal-reminder-resync-consistency/run.sh
```

It needs Java 11+ and `tla2tools.jar` 1.7.4 (TLC 2.19); set `TLA2TOOLS` (and `JAVA`) or let it find
the copy the `/statechart` skill installs with mise. It runs every rule of both configs, one TLC run
per rule, in about two minutes on this Mac, and prints `holds` / `breaks (known finding)` / `BREAKS (NEW)` /
`HOLDS (was a known finding)`. Exit 0 means the result is the known one.

Three configs, to keep each run short:

- `ReminderResync-resync.cfg`: no snoozes; complete, delete (commit lands or fails and stays
  staged), edit, cat delete, settings toggle, permission change, app activation, cold launch with the
  permission not yet read, one failed store read; 4 events. Rules: `ConvergesToStore`,
  `OffMeansSilent`, `FailedReadKeepsSet`, `WithinIOSCap`.
- `ReminderResync-day.cfg`: one task whose occurrence comes due (`TimePasses`: the reminder fires,
  later its follow-up) between the other events. Rules: `ConvergesToStore`, `OverdueFollowUpKept`,
  `OffMeansSilent`, `OneSnoozePerDay`, `OneAlertPerMinute`, `PutOffSilencesFollowUp`, `NextDayAlertKept`,
  `SnoozesWithinSlots` (2 snooze slots, up to 2 snoozes; a snooze may land near the follow-up, on a later day or
  near the next day's reminder, and its add may fail).
- `ReminderResync-snooze.cfg`: the same events plus up to 2 snoozes, 3 events, no failed read.
  A completion may name the day before, of, or after the open one. Rules: `NoSnoozeAfterCompletion`,
  `NoLaterSnoozeLost`, `NoSnoozeForDeletedTask`, `OffMeansSilent`,
  `SnoozesWithinSlots`, `WithinIOSCap`.

Bounds: 2 tasks (task 1 is on the deletable cat only), a reminder limit of 1 for 59, 1 snooze slot
for 4, so the cap is 3 for 64.

## Charts

No charts are kept: every rule holds, and both state graphs are far over the chart budget. To read a
new break, run `/statechart` on the spec, the per-rule cfg `run.sh` wrote (its `TLC output` folder)
and `view.ts`.

## Read a result

Read every break with the `/statechart` skill, on `ReminderResync.tla`, the config, and the view
`view.ts` in this folder. It gives the shortest path to each broken rule in plain words. Then decide:

- **Real bug**: replay the path against the code, one action per step (the table above names the
  code). If every step is something the code can do in that order, it is a bug: report it with the
  path in the code's words. Do not weaken the rule.
- **Modeling error**: a step the code cannot take (for example an `await` the model splits that the
  code does not, or a check the code makes that the model skips). Fix the model, note it in the
  commit, and run again.
- `HOLDS (was a known finding)`: the code was fixed (move the finding out of `known` in `run.sh` and
  out of the list below), or the model drifted from the code.

When you change covered code on purpose, change the matching action in the model in the same PR, run
`run.sh`, and move the sync commit.

## Findings

None open at the sync commit; `known` in `run.sh` is empty. Fixed in #142 (each was a real path in
the code):

1. **A snooze outlived a completion** (`NoSnoozeAfterCompletion`): the snooze's add awaited the
   permission check while the occurrence was completed. Now `cancelSnoozedNotifications` bumps a
   per-task generation at once, and the snooze stands down when it sees the bump; adds and cancels
   run one at a time in `inSnoozeQueue`. The coordinator's own permission await before the fetch
   is gone: the model, with the ghost occurrence taken at the tap, showed a completion during it
   tagged the snooze to the next occurrence (found by the review of the first draft).
2. **A snooze outlived a deleted task** (`NoSnoozeForDeletedTask`): cat delete never cancelled
   snoozes, and a snooze tapped while a failed task delete was staged still landed. Now the resync
   drops snoozes of tasks with no active schedule, `refreshReminders` cancels the snoozes of touched
   tasks the store no longer holds (catches a snooze add already in the queue), and
   `CareTaskWriter.snooze` refuses a task whose delete is staged. The model found the last two after
   the first draft of the fix.
3. **Reminders off was not silent** (`OffMeansSilent`): the snooze path checked only the iOS
   permission. Now it checks the resync's own test (settings and the permission as the app last read
   it) before and inside the queue. The model found the in-queue race (permission or settings turned
   off while the add waited) after the first draft.
4. **Snoozes had no cap** (`SnoozesWithinSlots`, `WithinIOSCap`): now at most
   `CareTaskReminderSelection.snoozeSlots` (4) pending; a fifth replaces the oldest.

What holds: every rule of both configs (resync: about 2.6 million states; snooze: about 1.4 million; about 3.5 minutes).

## What the model leaves out

- A snooze stored with no day (made before #141), and a completion that finishes the task (a one-off, or a
  series that ends), which cancels every snooze. Unit tests cover the first.
- Time. Reminders fire only in the `day` config, and only while nothing is in flight, so the short window between a commit and the end of its
  resync (a reminder for a just-completed occurrence can still fire) is not checked; the rules look
  at states where nothing is in flight.
- Fire dates, recurrence and the 12-month horizon: each open task offers one reminder candidate,
  and the lower task number is "sooner". The nudge is wanted exactly when the limit cut the set; its
  date and the cut-by-horizon case are not modeled. The overdue follow-up is one per open occurrence and
  only in the `day` config; the delay and a change of it are not modeled.
- The exact times: where a snooze lands is one of four cases. The hour that splits "tonight" from "tomorrow"
  and a follow-up of another day near a snooze are unit tests only. Complete while the store did not open has no
  model step: nothing is scheduled or cancelled.
- The order of two taps on one day (the handler model runs one snooze at a time) and a failed add:
  unit tests cover both.
- Delivered notifications, the badge, and debug test notifications.
- `CareTaskWriter.save` of a new task, onboarding, `DebugDataService`; a failed commit of complete or
  save (their undo leaves nothing staged); a failed cat-delete commit (same shape as a task delete).
- iOS's own behavior past 64 (it keeps the soonest 64 and drops the rest): the model only counts.
- The in-app screens run one verb at a time, and a verb does not wait for its resync before the next
  one starts (a superset of what the screens allow).
