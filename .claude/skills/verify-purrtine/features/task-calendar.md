# Task calendar

The View button in the Tasks tab top bar swaps the list for a calendar: a month grid (or a week strip), a day panel for
the selected day, and the same task rows below it (`TaskManagementView.swift:218-233,258-276`, `TaskCalendarView.swift`).
A daily task shows on every day from its start; a day panel can complete a task for that day and lists rows the same way
the list does. The Settings "Default Task View" makes the calendar the view the Tasks tab opens in
(`SettingsDetailViews.swift:3-35`, applied once per mount at `TaskManagementView.swift:392-397`). Status: Not yet
proved. Source-derived from `origin/main`; the calendar-mode completion was measured as not working on 2026-11-12
(`complete-task.md`), so the steps below say what the source predicts and ask for what you actually see.

## Sub-features

- `cal-switch` `taskManagement.viewModeButton` ("View | Görünüm"; its icon is a calendar in list mode and a list in
  calendar mode, `TaskManagementView.swift:224-232`). In calendar mode the tree holds `taskManagement.calendar` (`:275`)
  and not `taskManagement.list` (`:308`), and the filter chips are gone (`:195`).
- `cal-month` header "<Month> <Year>", "Total N tasks | Toplam N görev" (tasks with an occurrence this month), previous
  and next month arrows, the tabs "Month | Ay" and "Week | Hafta", the button "Today | Bugün", then 42 day cells
  (`TaskCalendarView.swift:53-189,349`). A cell shows up to 3 dots, blue for medium priority, and "+N" for more
  (`:396-445`).
- `cal-week` "Week" shows 7 cells with the weekday abbreviation and the day number (`:193-211,487-542`).
- `cal-day-select` tapping a cell selects the day: the panel shows the long date, "N tasks | N görev" or "No tasks | Görev
  yok", and the rows of that day, or "No tasks on this date | Bu tarihte görev yok" (`:242-285`).
- `cal-complete` the circle of a row on a day that accepts it completes the task for that day (`:327-333`,
  `TaskManagementViewModel.swift:95-106`). A day the rules refuse (a later day, a day already done, a day before the task
  existed) shows no circle and a reason line `taskRow.completionRefusal.<title>`, for example "This day hasn't come yet |
  Bu gün henüz gelmedi" or "Already done on this day | Bu gün zaten yapıldı" (`TaskRowComponents.swift:105-107,168-173`,
  `TaskActionService.swift:174-198`).
- `cal-delete` the row's trailing swipe is wired to delete (`TaskCalendarView.swift:317`), but the rows sit in a
  `LazyVStack` inside a `ScrollView`, not in a `List` (`:308`, `TaskManagementView.swift:260`). Swipe actions outside a
  `List` need `swipeActionsContainer()` on iOS 27 and do not work before it, and the app does not call it (a search of
  `Purrtine/` finds none). Expected: no Delete button shows. Not proved either way.
- `cal-default-view` More → Settings → "Task & Display | Görev ve Görünüm" → Default Task View → "Calendar | Takvim".
  After the Tasks tab is mounted again (relaunch), it opens in calendar mode.
- `cal-back` the same button returns to the list; a Home row tap or "View All" also returns to the list
  (`TaskManagementView.swift:62-67`).

## How to get to it (user POV)

- Tasks | Görevler tab → the View button (calendar icon) in the top bar, left of "+".
- More | Daha Fazla tab → Settings | Ayarlar → Task & Display → Default Task View → Calendar.

## Driving it with axe

Preconditions:

- Onboarding is done (cat `Miso`, `Daily Feeding`, `Refresh Water`), list mode, the filter chip on All (the calendar shows
  only the tasks the current filter and search keep: `TaskManagementView.swift:262`).
- A throwaway daily task `Calendar test` for cat Miso, created with the steps of `add-task.md`. It has a circle today,
  and it can lose its swipe.

Steps:

- **Switch to the calendar.** `vp tap --label Tasks --element-type RadioButton`,
  `vp tap --id taskManagement.viewModeButton`. The tree holds `taskManagement.calendar`, the month title, "Total N
  tasks", and the buttons Month, Week, Today; the chips are gone. `vp shot cal-month`, `vp tree cal-month`.
- **Today's panel.** `vp tap --label Today --element-type Button`. The panel header shows today's long date and "N tasks";
  the rows include `taskRow.Calendar test` with a circle `taskRow.complete.Calendar test` (value `Pending`). `vp shot
  cal-today`, `vp tree cal-today`.
- **Another day.** Read the frames of the day cells in `vp ui` (labels are the day numbers; no ids). The grid can hold a
  number twice (the days of the next month fill the last row), so choose by the frame's y and tap the cell of tomorrow:
  `axe tap -x <cell mid-x> -y <cell mid-y> --tap-style physical --udid $UDID` (estimate for iPhone 12: cells are 40 points
  wide, 7 per row). The panel header changes to tomorrow's date; the daily rows show, each with no circle and the line
  `taskRow.completionRefusal.Calendar test` reading "This day hasn't come yet". `vp shot cal-tomorrow`,
  `vp tree cal-tomorrow`. A day before the task started shows no `Calendar test` row (a daily task has an occurrence only
  from its start date: `TaskCalendarPresentation.swift:15-27`, `CareTask.swift:602-643`).
- **Week view.** `vp tap --label Week --element-type Button`: a strip of 7 cells with weekday names; tap one to select it.
  `vp tap --label Month --element-type Button` returns. `vp shot cal-week`.
- **Complete in the calendar.** `vp tap --label Today --element-type Button`, then
  `vp tap --once --id 'taskRow.complete.Calendar test'` (use any task that still shows a circle today: after
  `complete-task.md` the starter tasks may be done already). Source predicts: the circle disappears and the row shows
  "Already done on this day" (`TaskActionService.swift:186-188`). `vp shot cal-completed`, `vp tree cal-completed`.
- **Second view.** Back to the list (`vp tap --id taskManagement.viewModeButton`): `Calendar test` is under the heading
  Tomorrow. More tab → `settings.shortcut.history` (`BackButton` first if the tab shows an older screen): the tree holds
  `history.row.Calendar test` with today's date. If the history row is missing, record the case as not working (the
  2026-11-12 measurement), with the shots.
- **Swipe delete (expect no-op).** Switch to the calendar, select today, read the frame of `taskRow.Calendar test` (call
  its mid-y `Y`):
  `axe swipe --start-x 340 --start-y <Y> --end-x 140 --end-y <Y> --duration 0.4 --udid $UDID`. `vp tree cal-swipe`. If a
  Button `taskRow.delete.Calendar test` shows, tap it with `vp tap --once` and prove the row is gone in the list and on
  Home; if none shows, record "no Delete in calendar mode" with the shot, and delete `Calendar test` in list mode instead
  (`edit-delete-task.md`).
- **Home row flips to the list.** Switch to the calendar, go to Home, tap a row in Today & Overdue
  (`home.currentTask.Refresh Water`): the Tasks tab shows in list mode, not the calendar. `vp shot cal-home-flip`.
- **Default view.** More tab → `settings.appSettings.row` → the row "Task & Display" (no id; its detail text reads `List`).
  Tap it. In the tree read the Default Task View picker: segments "List | Liste" and "Calendar | Takvim" (no id, read the
  element type in `vp ui`). `vp tap --once --label Calendar`. Second view: go Back; the row's detail reads `Calendar`.
  The Tasks tab only reads the setting when it mounts, so relaunch with the data kept:
  `xcrun simctl terminate "$UDID" com.berkecankizildemir.CatCareCalendar`, then `vp launch`. Open the Tasks tab: the tree
  holds `taskManagement.calendar` at once. `vp shot cal-default-calendar`, `vp tree cal-default-calendar`.
- **Restore.** Set the picker back to `List` and relaunch the same way, so later recipes start in list mode.
- **Record.** `echo "feature=task-calendar entry=tasks-view-button result=pass" >> <evidence>/run.txt` and
  `echo "feature=task-calendar entry=settings-default-view result=pass" >> <evidence>/run.txt`. Write `result=fail` for
  any sub-feature that did not match, with the shot name.

## Gotchas

- The selected day is `@State` of the view model, so the panel starts on today at launch and keeps the last day while the
  tab stays open (`TaskManagementViewModel.swift:50`).
- The calendar shows the tasks the list filter keeps. Leaving the chip on Completed before the switch shows only completed
  rows (`TaskManagementView.swift:262`). Put the chip on All first.
- A day cell's accessibility label is the day number only; two cells can share it (`TaskCalendarView.swift:413`). Use frames.
- Completion on 2026-11-12 (`complete-task.md`): "a tap on a Tomorrow row's circle in calendar mode left the History count
  unchanged". A Tomorrow row has no circle in the source (`TaskRowComponents.swift:106`); only today and past days offer
  one. Select today for the completion step, and say what you saw if it still fails.
- The completion in the calendar records the day selected, not "now": completing today records today
  (`TaskManagementViewModel.swift:95-106`, `TaskActionService.swift:229-260`).
- A task with more than one cat opens the completion sheet instead of completing at once
  (`TaskManagementViewModel.swift:100-101`); this recipe uses one cat.
- The default view is read once per mount (`hasAppliedDefaultTaskView`, `TaskManagementView.swift:392-397`): changing the
  picker with the Tasks tab already open does not switch the open tab. Relaunch as in the Default view step, with no launch arguments.
- Missing id (follow-up): month arrows at `TaskCalendarView.swift:56,84`.
- Missing id (follow-up): Month and Week tabs at `TaskCalendarView.swift:97,114`, and Today at `:133`.
- Missing id (follow-up): day cells at `TaskCalendarView.swift:411` and week cells at `:501`.
- Missing id (follow-up): Default Task View picker at `SettingsDetailViews.swift:29`.
- Missing id (follow-up): "Task & Display" row at `AppSettingsView.swift:50` (the shared `SettingsDestinationRow`).
