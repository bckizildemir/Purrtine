# Task filters

In the Tasks tab list mode a row of five chips narrows the list: All, Overdue, Today, Upcoming, Completed
(`TaskFilterComponents.swift:69-92`, order from `CareTaskFilter.allCases`, `TaskManagementEnums.swift:23-28`). Each chip
shows a count when it is above 0 (`TaskFilterComponents.swift:17`). The chips exist in list mode only
(`TaskManagementView.swift:195`). From Home, "View All" on the Today & Overdue card opens Tasks with All, and a row in
that card opens Tasks with Today or Overdue (`HomePageView.swift:130,168,290-299`). Status: Not yet proved. Source-derived
from `origin/main`; the Overdue chip has no data on a fresh run (see Gotchas).

## Sub-features

- `filter-all` all tasks, in sections Overdue, Today, Tomorrow, This week, Later, Completed
  (`TaskListPresentation.swift:38-42`).
- `filter-today` tasks due today that are not overdue: due in `[start of today, start of tomorrow)`
  (`TaskListPresentation.swift:187-192`).
- `filter-overdue` tasks whose status is pending, in progress or overdue and whose due time has passed
  (`CareTask.swift:341-345`, `TaskListPresentation.swift:185-186`). A task with no time is due at 23:59:59 of its day
  (`CareTask.swift:465-486`), so on a fresh run nothing is overdue before midnight.
- `filter-upcoming` tasks due from tomorrow on, in sections Tomorrow, This week, Later (`:193-195`, `:46-47`).
- `filter-completed` tasks whose status is completed (`:196-197`). A one-time task gets this status when completed;
  a recurring task goes back to pending with its next date while it has one, so it lands here only when the series has
  ended (`TaskActionService.swift:118-122`, `:296-306`).
- `filter-empty` a chip with no match shows "No Tasks Found | Görev Bulunamadı" and "No tasks match your selected
  filter or search. | Seçili filtre veya aramanla eşleşen bir görev yok." (`TaskManagementView.swift:351-375`).
- `filter-counts` the number on each chip is the count for that filter over all tasks, whatever chip is selected
  (`TaskListDerivation.taskCounts`, `TaskListPresentation.swift:152-167`).
- `filter-home-viewall` Home "View All | Tümünü Gör" sets All and goes to the Tasks tab.
- `filter-home-row` a Home row under Today sets Today; under Overdue sets Overdue (`HomePageView.swift:168,290-299`).

## How to get to it (user POV)

- Tasks | Görevler tab (list mode) → the chip row at the top.
- Home tab → "Today & Overdue | Bugün & Gecikmiş" card → "View All" or a task row.

## Driving it with axe

Preconditions:

- Onboarding is done (cat `Miso`, `Daily Feeding`, `Refresh Water`), the app is in list mode (the default), and the Tasks
  tab shows its root (`taskManagement.view`).
- Data for the chips. From `complete-task.md`, complete `Daily Feeding` with its circle: it moves under Tomorrow, so
  Upcoming has 1. Add a one-time task `Nail check` with the steps of `add-task.md`, leaving Repeat at `Once`, then
  complete it: `vp tap --once --id 'taskRow.complete.Nail check'`. It ends as completed, so Completed has 1.
  Expected counts then: All 3, Today 1 (`Refresh Water`), Upcoming 1 (`Daily Feeding`), Completed 1 (`Nail check`),
  Overdue none. A task `Brush coat` from `add-task.md` adds one more to All and Today.

Steps:

- **Read the chips.** `vp tap --label Tasks --element-type RadioButton`, then `vp ui`. The chip row holds five Buttons;
  the label is the name, plus the count when it is above 0, in this order: All, Overdue, Today, Upcoming, Completed
  (Turkish Tümü, Gecikmiş, Bugün, Yaklaşan, Tamamlanan). Read the exact label of each chip from `vp ui` and use it
  below. The chips have no id and no "selected" state in the tree; the selected chip is filled in the screenshot.
  `vp shot filters-all`, `vp tree filters-all`: the list shows the headings Today, Tomorrow and Completed
  (rendered upper-case) with the rows above.
- **Today.** `vp tap --label '<Today chip label>' --element-type Button`. The list holds only the heading Today and its
  rows (`taskRow.Refresh Water`); no Tomorrow or Completed row. `vp shot filters-today`, `vp tree filters-today`.
- **Upcoming.** Tap the Upcoming chip. Only the heading Tomorrow and `taskRow.Daily Feeding` show. `vp shot
  filters-upcoming`, `vp tree filters-upcoming`.
- **Completed.** Tap the Completed chip. Only `taskRow.Nail check` shows, under the heading Completed. If the chip is
  off the right edge, swipe the chip row left first:
  `axe swipe --start-x 330 --start-y <chip row mid-y> --end-x 60 --end-y <chip row mid-y> --duration 0.4 --udid $UDID`
  (estimate: five chips are wider than 390 points; read `vp ui` for the frames). `vp shot filters-completed`,
  `vp tree filters-completed`.
- **Overdue (empty state).** Tap the Overdue chip. The list is replaced by "No Tasks Found" and the description line.
  `vp shot filters-overdue-empty`, `vp tree filters-overdue-empty`. A fresh run proves only the empty state, see
  Gotchas.
- **Back to All.** Tap the All chip: all rows are back, and the counts did not change.
- **Home "View All" sets the filter.** With the Completed chip selected (list shows only `Nail check`), tap
  `vp tap --label Home --element-type RadioButton`. In the Today & Overdue card:
  `vp tap --label 'View All' --element-type Button` (Turkish `Tümünü Gör`; no id). The tab switches to Tasks and the list
  shows every section again (Today, Tomorrow, Completed rows): the filter moved from Completed to All, not just the
  tab. `vp shot filters-home-viewall`, `vp tree filters-home-viewall`.
- **Home row sets Today.** Select the Completed chip again, go to Home, and tap `home.currentTask.Refresh Water` (a
  row under Today). The Tasks tab shows only the Today section (`taskRow.Refresh Water`), no Completed row.
  `vp shot filters-home-row`, `vp tree filters-home-row`. (A row under Overdue sets Overdue
  (`HomePageView.swift:292-293`); not driven, no overdue task on a fresh run.)
- **Record.** `echo "feature=task-filters entry=tasks-chips result=pass" >> <evidence>/run.txt` and
  `echo "feature=task-filters entry=home-view-all-and-row result=pass" >> <evidence>/run.txt`.

## Gotchas

- The chip is a plain Button with no id and no selected trait (`TaskFilterComponents.swift:11-33`). The selected state
  shows only as a filled capsule, so prove a chip by the list it produces, with a `vp shot`.
- The count is hidden at 0 (`:17`), so a chip's label changes with the data: read the label before each tap, and do not
  type a label from this file.
- The chosen filter stays while the Tasks tab stays open, because it is `@State` of the tab's view model
  (`TaskManagementView.swift:24`, `TaskManagementViewModel.swift:38-42`). Start each case from a known chip.
- Home → Tasks and cold mount: the filter is applied in `onChange` only; `onAppear` consumes the pending task id and the
  add-task flag, not the pending filter (`TaskManagementView.swift:62-68` against `:69-84`). If the Tasks tab was never
  mounted before the Home tap, the filter may not apply, and the router keeps the value. The recipe opens Tasks first,
  so it does not hit this; a run that taps Home "View All" straight after launch would, and should report what it sees
  (not measured).
- Overdue has no data on a fresh run. The only user paths to an overdue row are waiting past midnight, or an Add Task
  with a start date in the past from the graphical date picker (no id, `TaskAddDateSection.swift:11-31`; not driven).
- Completed holds only finished one-time tasks. The Settings switch "Show Completed Tasks" is read nowhere else in the
  source (`SettingsDetailViews.swift:5` is the only use, a search for `showCompletedTasks`), so it does not hide the
  Completed rows; do not assert on it here.
- Home shows at most 3 rows per section (`HomePageView.swift:166`) and only the Today and Overdue sections
  (`TaskListPresentation.swift:169-179`), so an Upcoming row has no Home entry.
- Section headings are `Text` rendered upper-case (`TaskManagementView.swift:295-301`); the tree label may be in either
  case.
- Missing id (follow-up): filter chip buttons at `TaskFilterComponents.swift:11` (for example
  `taskFilter.chip.<filter.rawValue>`, plus `.isSelected` at `:30`).
- Missing id (follow-up): Home "View All" button at `HomePageView.swift:130`.
- Missing id (follow-up): the Today & Overdue section heading text at `HomePageView.swift:161`.
