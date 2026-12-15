# Edit and delete a task

A user taps a task row in the Tasks list and the Edit Task sheet opens (`TaskManagementView.swift:404`,
sheet at `:101`, form in `TaskEditView.swift`). Changing the title or notes and pressing Save updates the row in the
list and rebuilds that task's reminders under the new title (`TaskEditView.swift:712-746`). Close with a change asks
before it discards. A trailing swipe on a row shows Delete, which removes the task at once with no confirmation
(`TaskRowComponents.swift:179-188`); its reminders go with it. Status: Not yet proved. Source-derived from
`origin/main`; every step below still needs a real run.

## Sub-features

- `edit-open` tap on the row body opens "Edit Task | Görevi Düzenle" with `taskEdit.titleField`,
  `taskEdit.notesField`, `taskEdit.cancelButton`, `taskEdit.saveButton`, and the rows Date, Time, Cats, Caregiver
  (`taskEdit.caregiverButton`), Repeat, Notifications, Priority, Category (`TaskEditView.swift:91-168`). The fields
  hold the task's current values (`populateFromTask`, `:581-648`).
- `edit-save` Save writes title and notes, then resyncs reminders, then closes (`:651-746`). Save is disabled while
  the title is empty or no cat is chosen (`canSaveTask`, `:545-548`, `:158`).
- `edit-reminders` the pending notification of the task carries the title in its text, so after a rename the new
  title has pending requests and the old one has none (`NotificationManager.swift:619-637` compares content; a changed
  request replaces the pending one, `:472`).
- `edit-cancel` Close with no change closes at once; Close after a change asks "Are you sure you want to discard your
  changes? | Değişiklikleri silmek istediğinden emin misin?" and "Discard Changes | Değişiklikleri Sil"
  (`SheetToolbarButtons.swift:39-54`). Swiping the sheet down is blocked while there are unsaved changes
  (`TaskEditView.swift:186`).
- `delete-swipe` swipe a row to the left: a red "Delete | Sil" button (`taskRow.delete.<title>`) shows; it needs a
  tap, a full swipe does not delete (`allowsFullSwipe: false`, `TaskRowComponents.swift:179`). The tap deletes with no
  confirm and no undo (`TaskManagementViewModel.swift:380-413`).

## How to get to it (user POV)

- Tasks | Görevler tab → tap a task row → Edit Task sheet.
- Tasks tab → swipe a row left → Delete. (Calendar mode has the same rows; see `task-calendar.md`.)
- A reminder tap also opens this sheet (`notification-tap.md`); this recipe does not use it.

## Driving it with axe

Preconditions:

- Onboarding is done (cat `Miso`, tasks `Daily Feeding` and `Refresh Water`).
- A throwaway task `Brush coat` exists: daily, cat Miso, created with the steps of `add-task.md`. Do not edit or
  delete a starter task: other recipes use them.
- No task titled `Comb fur` exists.

Steps:

- **Open the Tasks tab.** `vp tap --label Tasks --element-type RadioButton` (Turkish `Görevler`).
  `taskRow.Brush coat` reads `Brush coat, Miso, Today`. `vp shot edit-before`, `vp tree edit-before`.
- **Baseline reminders.** `vp reminders "Brush coat" "Comb fur"`: `Brush coat` above 0, `Comb fur` 0 (see
  `add-task.md` for why the count is a share of the 60 cap).
- **Open the sheet.** `vp tap --id 'taskRow.Brush coat'`. Wait for the sheet (about 1 s; poll `vp ui`) until the tree
  holds `taskEdit.titleField` with value `Brush coat`. `taskEdit.notesField` shows the placeholder "Add notes | Not
  ekle" as its value, `taskEdit.saveButton` is enabled. `vp shot edit-open`, `vp tree edit-open`.
- **Cancel path.** `vp tap --id taskEdit.titleField`, `axe type 'Extra' --udid $UDID`, then
  `vp tap --id taskEdit.cancelButton`. A dialog asks to discard. `vp shot edit-discard-dialog`, then
  `vp tap --label 'Discard Changes' --element-type Button`. The sheet closes; `taskRow.Brush coat` still reads
  `Brush coat, Miso, Today` (second view). Open the row again and press `taskEdit.cancelButton` with no change: it
  closes at once, with no dialog.
- **Clear the title.** `vp ui`: read the frame of `taskEdit.titleField`. Tap its right end, so the caret is at the end:
  `axe tap -x <frame.maxX - 8> -y <frame mid-y> --tap-style physical --udid $UDID`. Then
  `axe key-sequence --keycodes "$(yes 42 | head -24 | paste -sd, -)" --delay 0.05 --udid $UDID` (42 = Backspace).
  The field shows the placeholder "Task name | Görev adı" as its value and `taskEdit.saveButton` is `[disabled]`
  (assertion for `canSaveTask`). If text is left, send the backspaces again.
- **Change title and notes.** `axe type 'Comb fur' --udid $UDID`. `vp tap --id taskEdit.notesField`,
  `axe type 'Soft brush only' --udid $UDID`. `taskEdit.saveButton` is enabled. `vp shot edit-filled`,
  `vp tree edit-filled`.
- **Save.** `vp tap --once --id taskEdit.saveButton`. The sheet closes after the reminders are rebuilt; poll `vp ui` up
  to 8 s before you read it as a failure.
- **Proof in the list.** `taskRow.Comb fur` reads `Comb fur, Miso, Today`, `taskRow.complete.Comb fur` has value
  `Pending`, and `taskRow.Brush coat` is gone. `vp shot edit-after`, `vp tree edit-after`.
- **Second view: Home and the notes.** Home tab: `home.currentTask.Comb fur` is in the tree (and keep this check: the
  delete step needs it). Back on Tasks, open `taskRow.Comb fur`: `taskEdit.notesField` has value `Soft brush only`.
  `vp tap --id taskEdit.cancelButton` closes it (no change).
- **Side effect: reminders follow the new title.** `vp reminders "Comb fur" "Brush coat" "Daily Feeding"
  "Refresh Water"`. Proof: `Comb fur` above 0, `Brush coat` 0, the starter titles still above 0. The notes text sits in
  the notification subtitle (`NotificationManager.swift:656-658`), and it holds neither title.
- **Delete by swipe.** `vp ui`: read the frame of `taskRow.Comb fur`; call its middle `Y`. Swipe left:
  `axe swipe --start-x 340 --start-y <Y> --end-x 140 --end-y <Y> --duration 0.4 --udid $UDID`. A `Button` labelled
  "Delete | Sil" with id `taskRow.delete.Comb fur` shows at the row's trailing edge. `vp shot delete-revealed`,
  `vp tree delete-revealed`. Then `vp tap --once --id 'taskRow.delete.Comb fur'`. No dialog shows.
- **Proof the row is gone.** Tasks: no `taskRow.Comb fur` and no `taskRow.complete.Comb fur`; the filter chip counts
  drop by one. Home tab: no `home.currentTask.Comb fur`. Routine Status: no `home.routineStatus.row.Comb fur`.
  `vp reminders "Comb fur" "Daily Feeding" "Refresh Water"`: `Comb fur` is 0, the starter titles still above 0.
  `vp shot delete-after`, `vp tree delete-after`.
- **Record.** `echo "feature=edit-delete-task entry=tasks-row-tap result=pass" >> <evidence>/run.txt` and
  `echo "feature=edit-delete-task entry=row-trailing-swipe result=pass" >> <evidence>/run.txt`.

## Gotchas

- The row ids hold the title (`taskRow.Brush coat`, `taskRow.delete.Comb fur`), so after a rename every selector
  changes. Read `vp ui` before you reuse an old id.
- The swipe needs a second tap on the revealed button; a longer swipe does not delete (`TaskRowComponents.swift:179`).
  A right swipe is Complete, not Delete.
- Delete has no confirm and no undo, so it is for the throwaway task only. If the save of the delete fails, an alert
  shows and the row stays removed by design (`TaskManagementViewModel.swift:380-398`,
  `TaskManagementView.swift:132-140`).
- Home "Today & Overdue" lists at most 3 tasks per section (`HomePageView.swift:166`). With more than 3 tasks due today
  the renamed task may not be on Home, and "absent from Home" proves nothing. Check it was present before the delete.
- `vp reminders` counts requests whose text holds the title. A count of 0 right after the delete is only a proof when
  the title was above 0 before; the file is written by the system, so if a count looks stale, run `vp reminders` once
  more after a few seconds (not measured yet).
- The keyboard's own Done key has no id; close the keyboard by tapping a field or a row instead. Autocorrect: type real
  words (`Comb fur` is fine).
- Edit does not touch the date: the date is written back only when it changed (`TaskFormPersistence.swift:95-103`).
- Missing id (follow-up): Repeat menu row in the edit sheet at `TaskEditView.swift:415`.
- Missing id (follow-up): Category and Priority menu rows in the edit sheet at `TaskEditView.swift:354,383`.
- Missing id (follow-up): keyboard Done button at `TaskEditView.swift:163` (none blocks this recipe).
