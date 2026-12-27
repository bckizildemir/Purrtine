---
name: formal-recurring-completion-lifecycle
description: "Model-check (TLA+/TLC) what completing a recurring Care Task does to its schedules and completions, across every completion path: task list, calendar, Whiskers, the reminder's Complete action, a failed save with CompletionUndo, Edit Task, task and cat delete. Use before and after any change to TaskActionService.recordCompletion / handleRecurringCompletion, CareTaskSchedule.nextOccurrence, CareTaskWriter.complete or CompletionUndo, NotificationActionCoordinator, TaskFormPersistence.updateTask, TaskCalendarView's Complete, or the Whiskers complete flow; or when asked whether a task can get stuck, vanish, or be completed twice."
---

# Formal check: the recurring completion lifecycle

**Promise.** Completing a Care Task either leaves exactly one active schedule pointing to a strictly
later occurrence, or closes the task; a completed occurrence never comes back and is never completed twice.

**Harm when it breaks.** A task stuck on its first date, a task that vanishes, or doubled or missed care:
a second medication dose, or a feeding nobody gives.

TLA+ with TLC was chosen because the question is about the order of events (a reminder action in its own
`ModelContext`, a confirmation that waits in Whiskers, an Edit Task form that is open while something else
commits), which tests rarely line up, and TLC tries every order within the bounds.

## Run

```sh
.claude/skills/formal-recurring-completion-lifecycle/run.sh
```

About 20 s. It needs Java 11+ (`$JAVA`, else `mise which java --tool java@temurin-25`, else `java` on PATH) and
downloads `tla2tools.jar` 1.7.4 once into `~/.cache/tla2tools/` (checksum checked; or set `$TLA2TOOLS`).
No build, no simulator, no network after the first run.

It does three things, in order:

1. **Anchors.** Greps the covered Swift for the exact lines the model relies on. A missing line means the
   code moved away from the model: exit 3.
2. **Gate** (`promise.cfg`): every rule below (plus `TypeOK` and deadlock) over every completion path.
   Must pass. A break is a regression: exit 1.
3. **Known findings** (`findings.cfg`): each rule in `KNOWN_FINDINGS` must still break. The list is empty
   since #141. Add a rule there only for a new finding that waits for a product decision.

Exit 0 means: code matches the anchors and every rule holds (about 820,000 distinct states).

**Read every TLC result with the `/statechart` skill**, with `RecurringCompletion.tla`, the config in
question and `view.js` as the view (`--view`). It turns a violation into the shortest path in a caregiver's
words and draws the chart. Use `chart.cfg` for a readable chart of the normal lifecycle (72 states);
`promise.cfg` is too large for a chart (about 820,000 states), so for a gate break read its path in the
report. The saved output is in `charts/lifecycle/`. `/statechart` writes only to a new or empty folder: write to a fresh `--out` folder, then copy `chart.mmd` and `report.md` over.

## The rules

| Rule | In words | Today |
| --- | --- | --- |
| `OneActiveScheduleOrClosed` | An open task has exactly one active schedule; a closed one has none. | holds |
| `NextIsStrictlyLater` | A completion that keeps the task open moves it to a later day than the one completed. | holds |
| `FailedSaveChangesNothing` | When `save()` throws, `CompletionUndo` puts the task back exactly as it was. | holds |
| `CompletedNeverReappears` | The day the task is due again is never a day already completed (unless the caregiver reopened it in Edit Task: moved the date onto or before it). | holds (#141) |
| `NeverCompletedTwice` | No day carries two completions (same exception). | holds (#141) |
| `CompletesTheOccurrenceShown` | The completion is recorded for the day the caregiver saw and confirmed. | holds (#141) |
| `NoOccurrenceSkipped` | A day between the start date and the due day (or the end date, once closed) has a completion, or was left behind as missed because a later day was completed (owner decision 2). | holds (#141) |
| `NoFutureDayCompleted` | A completion that names its day (calendar, Whiskers) is never for a day after today. | holds (#141) |
| `OpenDayNeverMovesBack` | The open day only moves forward (a completion) or closes the task; it moves back only when Edit Task saves. A day before the open day is recorded without moving it. | holds (#141) |

## Fixed findings (#141)

The four paths below broke the rules until #141. The fix is one check every completion path shares,
`TaskActionService.validateOccurrence`, run before anything is recorded (`Valid` in the model):

- a caller that showed the caregiver a day passes it as `expectedOccurrence`, and it must be the open
  day: the reminder (its `userInfo` carries `occurrenceDate`), the Whiskers card (`openOccurrence` when the
  card was made), the task-list row (at the tap) and the completion sheet (when it opened);
- an explicit `completedForDate` (calendar, Whiskers "today"/"yesterday") must not be after today and
  must not already have a completion (owner decision 2, 2026-11-16: an earlier open, missed day does not
  block a later day up to today). Completing a later day leaves the earlier open days behind as missed
  (no completion) and the open day moves past the completed day. A day before the open day, filled in late,
  is recorded only: the open day does not move back. A reminder's Complete follows the same rule for its own
  day (owner, 2026-12-25, replaces owner decision 1: it had to be the open day). While its day is the open
  one it still completes it as the open day (`TaskActionService.reminderCompletionInput`, `Asked` in the model).

A named day is never combined with `expectedOccurrence`: the completion sheet, the list row and the Whiskers
card pass the open day only when they name no day of their own (a day named in the calendar or by Whiskers is
checked against that day, so the open day moving meanwhile does not refuse it).

A refused completion records nothing and shows the "Not recorded" alert with "Nothing was recorded: that day
is already done, hasn't come yet, or is no longer due. Check the task list." (`CompletionRefused`).

1. **`NoOccurrenceSkipped`**: completing a later day in the calendar (or Whiskers "today" on an overdue
   task) moved the task past today. Until owner decision 2 this was refused; now a day up to today is
   allowed (the earlier days stay missed on purpose) and only a day after today is refused
   (`NoFutureDayCompleted`).
2. **`CompletesTheOccurrenceShown`**: a reminder's Complete, or a Whiskers card / sheet confirmed after the
   task was completed elsewhere, credited a different day. Now they name their day and never credit another:
   a card or sheet is refused when its day is no longer open, a reminder when its day is done or not here yet.
3. **`CompletedNeverReappears`**: Edit Task saved its opened date over a schedule a reminder had moved.
   Now Save writes the date only when the caregiver changed it (`TaskFormPersistence.updateTask`,
   `openedScheduledDate`).
4. **`NeverCompletedTwice`**: Whiskers recorded the same day twice. Now refused.

Model notes from the fix: the ghost `moved` became a set of reopened days (a move onto or before a
completed day reopens it and every later one), because a single "last move" ghost flagged the
caregiver's own deliberate re-dos. The calendar keeps completing the selected day; a later day is
refused rather than mapped to the open one, which would break `CompletesTheOccurrenceShown`.

## What the model covers

| Model part (`RecurringCompletion.tla`) | Code |
| --- | --- |
| `ActiveI` / `ActiveDay` | `CareTask.activeSchedule` (`Models/CareTask.swift`, `activeSchedules.min`) |
| `NextOccurrence` | `CareTaskSchedule.nextOccurrence(from:calendar:)`: nil when inactive, never before the anchor, nil past `endDate` |
| `CompletionDate` | `TaskActionService.completionDate(for:explicit:now:)` |
| `Recorded` | `TaskActionService.recordCompletion` + `handleRecurringCompletion` (+1 day, then `nextOccurrence`, then `isActive = false`) |
| `CompletionSaved` | `CareTaskWriter.complete` → `commit` succeeds |
| `CompletionSaveFails` / `Restored` | `commit` catches, `CompletionUndo.restore` |
| `DeliveredRemindersRemoved` | `scheduler.removeDeliveredCareTaskNotifications` after the resync in `complete` |
| `TapCompleteInList` | `TaskManagementView` row → `TaskManagementViewModel.handleCompletionAction` / `submitCompletion` |
| `TapCompleteInCalendar` | `TaskCalendarView.handleTaskCompletion`, `TaskCalendarDerivation.tasksByDate` |
| `AskWhiskersToComplete` | `TaskAssistantViewModel.confirmPendingAction` / `completeDetailedTask`, `TaskAssistantInterpreter.detectCompletionDate`, cloud `"yesterday"` / `"today"` |
| `ReminderFires` | `NotificationManager` reminder series (`followingOccurrence`), `userInfo` with `taskId` and `occurrenceDate` |
| `CompletionSaved("notification")` | `NotificationActionCoordinator.handle(.complete)`: new `ModelContext`, `fetchTask`, `complete` |
| `OpenEditForm` / `SaveEditForm` | `TaskFormPersistence.updateTask` (`schedules.first(where: isActive) ?? schedules.first`, `apply`, date written only when changed) |
| `DeleteTask` / `DeleteCat` | `CareTaskWriter.delete` (cascade); `CatDeletionService.delete` (`assignedCats.count <= 1` deleted, shared kept) |
| `CompletionFindsNoTask` | `fetchTask` → `taskNotFound` |
| `Valid` / `CompletionRefused` | `TaskActionService.validateOccurrence` / `canComplete` (shared `completionRefusal`: `dayAfterToday`, `alreadyDone`, `beforeTaskExisted`; `timeAfterNow` is below the whole-day grain, see Bounds) → `TaskActionError.occurrenceNotOpen` |
| `expect` in a request | `CareTaskCompletionInput.expectedOccurrence`: `TaskCompletionRequest`, `handleCompletionAction`, `TaskAssistantConfirmation.openOccurrence`, `NotificationManager.occurrenceDateKey` |

`run.sh` lists the exact anchor lines per file.

Sync commit: `9b24006c94f909fe712e2be6c3fbe22b196a1d81` (2026-12-27; `TaskManagementViewModel` only lost `dateRangeText`, a date text nothing used. No action changed, no TLA+ changes.)
Earlier sync commit: `6d34002` (2026-12-26; re-read where #257 (Whiskers) meets #259 (reminders). Whiskers changes which card shows and adds refusals before the service call; the reminder branch changes which alert stays pending. Whiskers postpones through `CareTaskWriter.snooze`, so the new snooze rules apply there too, and a failed add shows the app's text. No completion, schedule or status transition changes, so no TLA+ change)
Earlier sync commit: `77190b1` (2026-12-26; re-read since `556b365`: a "which task?" answer of today's time names today like the direct card; a card whose chosen cats all left the task is cancelled with no write; "forgot" / "unut" stops the list tap from going to the card; the "which cat?" button shows its cat. One more refusal before the service call and only which card shows; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `556b365` (2026-12-26; re-read since `49d3ab6`: Whiskers asks for an unread day, an unclear cat or a question; a time of today names today on the card; Confirm writes nothing when the task or its cats changed since the card, and shows the card again. One more refusal before the service call; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `49d3ab6` (2026-12-26; re-read since `4fd21a7`: an unsure Whiskers message lists tasks and a tap opens the confirm card at once; "N hours ago" that reaches an earlier day names that day on the card. A list records nothing; the confirm and what a completion records are as before. No TLA+ transition changes).
Earlier sync commit: `4fd21a7` (2026-12-26; re-read since `4c4281b`, with the merge of main: Whiskers offers a completion card
only when the whole message is one report, lists the tasks where it offered nothing, reads "after food" as a time of the
care, and drops an AI postpone for a report. `TaskCalendarView` changed only its empty state (#128). Only which card
shows; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `4c4281b` (2026-12-26; re-read since `0bfe0d6`: Whiskers offers a completion card only when verb and thing name the same care, the named cat belongs to the task and no other sentence doubts it; the view model changed only in the gate for an AI card, and the interpreter bounds its input. Only which card shows; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `0bfe0d6` (2026-12-26; re-read since `9abcb68`: a done card now keeps only the tasks of the care the sentence names. Card and task match only; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `9abcb68` (2026-12-26; re-read since `755a19f`: Whiskers reads more everyday words for a done care, and "the cats" picks the one open task of its kind, not done today. Only which card shows; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `755a19f` (2026-12-26; re-read since `27282f5`: Whiskers offers a completion card only when every word of the reporting sentence is known, takes day and time from that sentence only, and asks for two days. The view model changed only in the call that refuses an AI card. Which card shows and which day it names; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `27282f5` (2026-12-26; re-read since `0c4ac28`: a failed snooze from Whiskers shows the app's text for a system error. Message only, and snooze is outside this model. No TLA+ transition changes).
Earlier sync commit: `0c4ac28` (2026-12-26; Whiskers asks which task when a report names two kinds of task. Card and task match only; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `1542973` (2026-12-26; re-read since `0440197`, with the merge of main: in a message with a refused part or a note, Whiskers picks the task only from the part that reports the care, or asks. Card and task match only; what a completion records is as before. No TLA+ transition changes).
Earlier sync commit: `0440197` (2026-12-26; re-read since `581c924`: Whiskers offers a completion card only for a report of care already done, reads the text up to its note, and matches past verb forms to their task. This changes only which card or task match the user gets; `detectCompletionDate`, `confirmPendingAction` and what a completion records are as before. No TLA+ transition changes).
Earlier sync commit: `581c924` (2026-12-26; re-read where `d703765` and `cb518c4` meet. `NotificationManager` changed only in which alert and snooze stay pending. Whiskers changed only which card shows: more postpone, open and question words, and a card confirmed on a later day is shown again instead of recording. What a completion records is as before. No TLA+ transition changes. The notes below are from the single branches).
Reminder branch sync commit: `8d59312` (2026-12-26; re-read: the same-day swap at 64 and the ring-at-once put-back change no modeled step. No TLA+ change, TLC not re-run here; CI runs it).
Reminder branch sync commit: `e70a781` (2026-12-26; re-read: a failed snooze rewrite and the order of eviction change no transition here. No TLA+ change, TLC not re-run).
Reminder branch sync commit: `e85a9ce` (2026-12-26; re-read: snooze eviction order, snooze refresh on resync and the 04:00 day start change no transition here. No TLA+ change, TLC not re-run).
Reminder branch sync commit: `b469277` (2026-12-26; re-read: only the title of the "not saved" notice changed. No TLA+ change).
Reminder branch sync commit: `4d5e59a` (2026-12-26; re-read the "not saved" and "today is open too" change: a snooze's text and its
`userInfo` gained a line, the coordinator posts a notice when a write fails, and the notice takes the tapped title.
No pending-set, completion or schedule transition changed, so no TLA+ change).
Reminder branch sync commit: `3db8c8c` (2026-12-26; re-read the one-alert change: `NotificationManager` changed only which alert
and snooze stay pending, and posts a "not saved" notice when a Complete arrives while the store did not open, where
nothing is recorded; `NotificationActionCoordinator` gained that notice reason. No completion, schedule or status
transition changed, so no TLA+ change).
Merged branch sync commit: `774fd8d` (2026-12-26; re-read where the empty-state branch meets `release/next`. `NotificationManager`
and `TaskAssistantViewModel` came in unchanged from `release/next` (note below); this branch adds only the
picture and sizing of the two empty states in `TaskCalendarView`, which touch no completion. No TLA+ transition
changes).
Branch sync commit: `d703765` (2026-12-26; `NotificationManager` changed only in which scheduled alert and snooze it keeps
pending. No completion, schedule or `occurrenceDate` change. No TLA+ transition changes).
Branch sync commit: `2a73e9b` (2026-12-26; `TaskCalendarView` changed only how its empty states are sized. No TLA+
changes). Before it: `fdb6a9e` (2026-12-26; `TaskCalendarView` changed only the picture of its two empty states. No TLA+
changes).
Earlier sync commit: `e1f886a` (2026-12-26; re-read where the branches meet since `07ce489`. Snooze and overdue follow-up changes: `CareTaskWriter.complete` records the completion, next schedule and undo as before, only which snoozes it cancels changed; a follow-up carries the same `occurrenceDate`, and a follow-up for an already due day is a reminder `ReminderFires` already allows. Whiskers changes: a question or a task done today gets no completion card, a comma amount is not a time, a refusal shows the day's reason; these stop or relabel a completion before it starts, so the model allows at least every path the code does. No TLA+ transition changes. The notes below are from the single branches).
Branch sync commit: `57de55e` (2026-12-26; `NotificationManager` changed only in the overdue follow-up search of
the resync and in the snooze add. A follow-up carries the same `occurrenceDate` as before, so `ReminderFires`
and `expect` do not change. No TLA+ transition changes).
Earlier sync commit: `429637f` (2026-12-26; re-read the per-day snooze change: `CareTaskWriter.complete` records the
completion, the next schedule and the undo as before; only which snoozes are cancelled afterwards changed, and
`NotificationManager` changed only in the snooze paths. Snooze is outside this model. No TLA+ transition changes).
Earlier sync commit: `f9f5dbf` (2026-12-26; re-read since `4da2b8d`: the retry screen only moves when the launch work runs; deleting the last caregiver is now refused; `CareTaskWriter.complete` records the completion as before and only skips the snooze cancel when an older day than the open one is recorded; the coordinator picks another notice text for a missing caregiver. Schedules and completions change as before. Snooze is outside this model. No TLA+ transition changes).
Branch sync commit: `924423d` (2026-12-26; re-read since `b0405a9`: the interpreter no longer reads a comma amount ("1,5 ml") as a time of day. Input reading only. No TLA+ transition changes).
Branch sync commit: `cb518c4` (2026-12-26; re-read since `3fe37a8`: more postpone and open words, and a late Confirm whose day was completed elsewhere goes to the normal refusal. What a completion records is as before. No TLA+ transition changes).
Earlier sync note, `3fe37a8`: (2026-12-26; re-read since `11b8db1`: Whiskers matches command words as whole words, and a card confirmed on a later day is shown again instead of recording. Both only change which card shows or delay the Confirm; what a completion records is as before. No TLA+ transition changes).
Earlier sync note, `11b8db1`: (2026-12-26; re-read since `924423d`: more question words stop Whiskers from offering a completion. Input reading only. No TLA+ transition changes).
Earlier sync note, `924423d`: (2026-12-26; re-read since `b0405a9`: the interpreter no longer reads a comma amount ("1,5 ml") as a time of day. Input reading only. No TLA+ transition changes).
Earlier sync note, `b0405a9`: (2026-12-26; re-read since `f3ac2e4`: Whiskers offers no completion for a question, and no card for a task done today whose open day is later; a card names the open day when it is not today. These only stop or relabel a completion before it starts; what a completion records is as before. No TLA+ transition changes).
Earlier sync note, `f3ac2e4`: (2026-12-26; re-read since `f9f5dbf`: a Whiskers confirm refused after its card now shows the day's own reason, and the interpreter reads the Turkish passive ending "-ndi". Both change only which text or task match the user gets; what a completion records is as before. No TLA+ transition changes).
Earlier sync note, `f9f5dbf`: (2026-12-26; re-read since `4da2b8d`: the retry screen only moves when the launch work runs; deleting the last caregiver is now refused; `CareTaskWriter.complete` records the completion as before and only skips the snooze cancel when an older day than the open one is recorded; the coordinator picks another notice text for a missing caregiver. Schedules and completions change as before. Snooze is outside this model. No TLA+ transition changes).
Branch sync commit: `4da2b8d` (2026-12-26; release/next merge of the open bug fixes. Re-read where they meet: `NotificationManager`'s delegate now snapshots `userInfo` before hopping to the main actor and passes the same `occurrence` to the coordinator (#220), and `NotificationActionCoordinator` posts the not-recorded notice for a closed day (with the reason from #254) and for a missing caregiver (`.notDue`, as in #253). No TLA+ transition changes. The notes below are from the single branches).
Branch sync commit: `0784d73` (2026-12-24; re-read the stale postpone-card fix against the model: Whiskers now stores `TaskAssistantConfirmation.openOccurrence` for a postpone card as well as a completion card, and `confirmPendingAction` passes that day to `taskWriter.snooze`. The completion path still passes `pendingConfirmation.openOccurrence` as `expectedOccurrence` when the card names no day; those anchors still match. Snooze stays outside this model's bounds. No TLA+ transition or anchor changes. Previous sync `1c32b23`).
Merged branch sync commit: `3a0e16288ca33e0ffdeb7d22c277d7ed2b842b8e` (2026-12-21; re-read the assistant overdue fix against the model: `CareTask.isOverdue` now delegates to `isOverdue(at:)`, and `TaskAssistantInterpreter` ranks with `isOverdue(at: referenceDate)` instead of the wall clock. Only the ranking bonus for an overdue task moves; which task is completed, `completedForDate`, `detectCompletionDate` and validation are unchanged. No TLA+ changes. Previous sync `71bc232`).
Merged branch sync commit: `0b02aec67d0fc52d56ca1babb7e5daeb4d5e478f` (2026-12-22; reviewed the merged calendar and caregiver changes together. Calendar completion still passes the selected day through the environment calendar guard and the shared writer; the month grid and day panel are read-only and delete still requires confirmation. At the completion boundary the service fetches caregivers in the caller's context and credits only a match from that fetch. If unresolved, the action is refused before any completion or schedule mutation. Caregiver identity is outside model bounds. Valid completion dates, monotone schedule advancement, and writer commit/undo stay unchanged. The calendar anchor from main is preserved; no TLA+ transition changes.)
Merged branch sync commit: `a9a61ad94cebf5c96072aa295be95cb211abcfbb` (2026-12-24; re-read the caregiver-refusal UI change against the model. Reminder Complete still opens a fresh context, fetches the task, and calls the shared writer with the named occurrence. A missing caregiver still refuses before any completion or schedule mutation; the coordinator now posts the existing not-recorded notice for that refusal as well as for a closed occurrence. One-tap Complete still goes through `completeCareTask` and the same writer. Caregiver identity and the alert copy stay outside model bounds. Valid completion dates, monotone schedule advancement, and writer commit/undo stay unchanged. Anchors unchanged; no TLA+ transition changes. Previous sync `0b02aec`.)
Merged branch sync commit: `1d2095ae46a02a7a62bfca985e66b0285c87e408` (2026-12-23; #193 Turkish completion-time parsing changes the stated clock time for an already named day, not completion intent, the credited day, the occurrence guards or the completion lifecycle. Nonexact daypart phrases no longer supply a false clock time; the existing no-time behavior is unchanged. No TLA+ transition changes. Previous sync `71bc232`).
Merged branch sync commit: `989febc71a0ae93580cde935334d81b94aec7732` (2026-12-25; #254 changed `Asked(s)`: a reminder's Complete for a day that is not the open one now asks for that day, by the calendar's rule. The gate passes. A one-off is refused instead when its day moved; the model holds repeating tasks only. Before that, sync `71bc232`, 2026-12-20; re-read #229 against the model: the calendar is now `UICalendarView` with the selected day's tasks in one `List`. Tapping or swiping Complete still goes through `TaskCalendarView.handleTaskCompletion`, which skips a day that already has a completion and then calls `TaskManagementViewModel.handleCalendarCompletion` with the selected day, as before; the guard now reads the environment's calendar (with the locale and time zone the grid uses) instead of `Calendar.current`. `TaskCalendarDerivation.tasksByDate` and the per-day completion refusal are unchanged; the new month-grid helpers (`daysInMonth`, `dotStates`, `dayPanelTasks`) only read. Delete still asks first and confirms through `DeleteTask`. The week strip is gone. Anchor updated in `run.sh`; no TLA+ transition changes. Previous sync `805e550`).
Any commit listed may have changed what the model describes, even when the anchors still match. Move the
sync commit forward only after you re-read those changes and confirm the model still describes them.

## Bounds and assumptions

- **Not re-run since #163.** On 2026-11-30 `Valid` gained `beforeTaskExisted` and the anchor moved, from code
  reading only (no `tla2tools.jar` on that Mac). The rules table says "holds" for the pre-#163 run; run `run.sh`
  and a break test of the new guard before you call it proof of today's code. Not modeled: completion time is
  now the stated care time (`careTime`), not "now"; `complete` also cancels snoozes; `beforeTaskExisted` is
  vacuous at this bound (the task is created on day 0, the first day modeled).

- One daily task (interval 1), days 0..2, end date on day 2, two cats (`promise.cfg`, `findings.cfg`); at most
  2 completions and 2 open requests at once (`Bounds`). `.once` and other frequencies are not modeled: the
  lifecycle only needs `nextOccurrence` to be monotone and never earlier than the anchor, which they share.
- **One commit is one step.** `recordCompletion` and `save()` run on the main actor with no `await` between them
  (`CareTaskWriter.commit`), and the reminder path fetches and commits in the same step.
- **Shared-store assumption.** Every commit reads the store as it is now. Measured in #141: the main context
  does NOT refresh objects it already holds after another context saves (a held task kept its old schedule
  active). `CareTaskWriter.complete` therefore runs `TaskActionService.refreshFromStore` (re-fetches this
  task and its schedules) before its undo snapshot and the occurrence check; tests pin it
  (`NotificationActionCoordinatorTests`). `TaskFormPersistence` (Edit Task) has no such refresh; its
  unchanged-date rule covers the date.
- Edit Task is modal: while it is open only a reminder action can complete (`OnScreen`). The list sheet and the
  calendar share one `taskCompletionRequest`. The caregiver picks a new date from today on, or keeps the shown one.
- A completion reaching a deleted task writes nothing. For the reminder path this is `taskNotFound`; for a stale
  main-context object (Whiskers holding a deleted task) it is an assumption, not measured.
- Left out: a delete whose commit failed and stays staged, then a completion's `save()` lands it; reminder
  contents and the resync itself (see `formal-reminder-resync-consistency` if present); times of day and time
  zones (the engine's DST tests own those); `isOnTime`, photos, caregivers, notes; snooze.
- The findings are traced through the code line by line, not replayed in a running app or a unit test.

## When a change touches this code

1. Run `run.sh` before and after.
2. Exit 3 (anchor gone): read the new code. If behavior changed, change the matching part of
   `RecurringCompletion.tla` (table above), then the anchor in `run.sh`, then this file. Keep every model step
   one indivisible step in the code.
3. Exit 1: read the path with `/statechart` (`promise.cfg`). Replay it against the code one action per step.
   If the code really does that, it is a regression. If it does not, the model is wrong: fix the model and say so.
4. Never weaken a rule or remove a source to make the gate pass.
5. Re-save `charts/lifecycle/` with `/statechart` (`chart.cfg`)
   and move the sync commit forward.

## How it was proven able to fail (2026-11-12)

- Scratch change in `TaskActionService.handleRecurringCompletion`: `.date(byAdding: .day, value: 0, …)` (the
  old "measure from the completed day" bug that pinned a task to its first date). `run.sh` stopped at the
  anchor check (exit 3). Mirrored in the model (`NextOccurrence(scheds[a], cfd)`), the gate failed on
  `NextIsStrictlyLater`: complete day 0 from the list, the task is due day 0 again.
- Scratch change in `CompletionUndo.restore`: removed `activeSchedule?.isActive = wasActiveScheduleActive`.
  Anchor check exit 3; mirrored in `Restored`, the gate failed on `FailedSaveChangesNothing` (and
  `OneActiveScheduleOrClosed`): a failed save leaves an open task with no active schedule (it vanishes from Today).
- Both scratch changes were dropped; `run.sh` is back to exit 0.
