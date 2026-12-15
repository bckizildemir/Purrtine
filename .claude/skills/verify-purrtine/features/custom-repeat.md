# Custom repeat

In the Add Task form (and the Edit Task sheet), Repeat → Custom opens a sheet "Custom | Özel" where the user sets how
often a task repeats: a unit (day, week, month, year), an interval ("Every 2 days") and, for weeks, the weekdays. Done
writes it back to the form's Repeat row ("Every 2 days", "Every week · Tue, Thu"); Save stores it and the reminders
follow it. Source: `TaskAddView.swift:356-425`, `TaskAddFrequencySection.swift`, `CustomRepeatSheet.swift`,
`RepeatConfiguration.swift`, `TaskEditView.swift:500-542`. Status: Not yet proved. Source-derived from `origin/main`.
`add-task.md` measured on 2026-11-12 that the sheet's Done did not close it in three taps; this file says how to retry.

## Sub-features

- `repeat-open` the Repeat menu holds Once, Daily, Weekly, Every 2 Weeks, Monthly, Custom (`TaskAddFrequencySection.swift:10-24`,
  `CareTaskFrequency`). Custom opens the sheet at once and leaves the form's Repeat as it was until Done
  (`TaskAddView.swift:356-360,407-414`).
- `repeat-sheet` the sheet starts from the form's current repeat: Once gives `day`, `1 day`, "Repeats: Every day |
  Tekrar: Her gün" (`RepeatConfiguration.swift:84-85`, `CustomRepeatSheet.swift:59-145`). Rows: Frequency (menu: day, week,
  month, year), Every (a row that opens a wheel of 1 to 99), and the "Days | Günler" weekday grid only while Frequency is
  `week` (`:24-26,121-132`).
- `repeat-interval` "Every 2 days" is stored as a daily schedule with interval 2 (`RepeatConfiguration.swift:92-94`).
- `repeat-weekdays` `week` with chosen weekdays is stored as a weekly schedule with those days, 0 = Sunday
  (`:95-97`, `TaskAddView.swift:570`); the summary reads "Every week · Tue, Thu" (`RepeatConfiguration.swift:113-129`).
  `week` with no day chosen is a plain weekly repeat from the start date (`CareTask.swift:560-566`).
- `repeat-done` Done applies the sheet to the form and closes it; Close with a change asks to discard first
  (`CustomRepeatSheet.swift:39-51,13-16`, `SheetToolbarButtons.swift:39-54`).
- `repeat-schedule` after Save the reminders are built from the schedule: one per occurrence, up to 30 for daily and 12 for
  weekly, soonest first under the 59 cap, each at the clock time of the form's start date
  (`NotificationManager.swift:708-780`, `CareTaskReminderSelection.swift:22`).
- `repeat-calendar` the Tasks calendar (see `task-calendar.md`) shows the task only on the days of its occurrences
  (`TaskCalendarPresentation.swift:15-27`).
- `repeat-edit` the Edit sheet has the same Repeat menu; Custom there starts from the saved schedule and Save keeps the
  start date (`TaskEditView.swift:500-542,524-531`, `TaskFormPersistence.swift:95-103`).

## How to get to it (user POV)

- Tasks | Görevler tab → "+" → "Custom Task | Özel Görev" → the Repeat row → Custom.
- Tasks tab → tap a task row → Edit Task → the Repeat row → Custom.

## Driving it with axe

Preconditions:

- Onboarding is done (cat `Miso`, `Daily Feeding`, `Refresh Water`). No task titled `Play session` or `Ear check`.
- Weekdays for the weekly case, in English short names, from the Mac's clock:
  `LC_ALL=en_US.UTF-8 date -v+1d +%a` (tomorrow) and `LC_ALL=en_US.UTF-8 date -v+3d +%a` (in 3 days). In a Turkish
  pass read the symbols from the sheet instead (`Paz`, `Pzt`, ...).
- Before each Save note the clock: `date '+%Y-%m-%d %H:%M:%S'`. The form's start date is the moment it opened, so the
  reminders land at that clock time (minute).
- The sheet's toolbar buttons have no id and sit under the form's own toolbar buttons in the same tree. Two buttons then
  carry the same label (the form's `taskAdd.saveButton` or `taskAdd.cancelButton`, and the sheet's). **Never tap them by
  label here**: a tap on "Done" can hit the form's Save and save a half-made task. In `vp ui` the sheet's button is the
  one with an empty Id column. Tap it by its frame centre:
  `axe tap -x <mid-x> -y <mid-y> --tap-style physical --udid $UDID`. If the sheet stays, read `vp ui`, then try
  `--tap-style simulator` once.

Steps, every 2 days (Add path):

- **Open the form.** `vp tap --label Tasks --element-type RadioButton`, `vp tap --id taskManagement.addMenuButton`,
  `vp tap --id taskManagement.customTaskButton`. Type `Play session` into `taskAdd.titleField`, close the keyboard with its
  Done key, and pick `Miso` as in `add-task.md` (`taskAdd.catsButton`, `taskCatsSelection.cat.Miso`,
  `taskCatsSelection.doneButton`). The Repeat row reads `Repeat, Once`.
- **Open Custom.** `vp tap --label 'Repeat, Once' --element-type PopUpButton`, then
  `vp tap --label Custom --element-type Button`. A sheet "Custom" shows (`vp shot custom-open`): Frequency `day`, Every
  `1 day`, "Repeats: Every day", no weekday grid. The form's Repeat row still reads `Once`.
- **Cancel path.** Open the Every row, move the wheel to 2 (next step), then tap the sheet's Close (frame centre). A dialog
  asks to discard; `vp tap --label 'Discard Changes' --element-type Button`. The sheet closes, the form's Repeat row is
  still `Repeat, Once`. Open Custom again for the next step.
- **Set 2.** Tap the Every row (its label holds "Every" and `1 day`; read it in `vp ui`). A wheel shows with the value 1.
  Move it to 2: swipe up by about one row, `axe swipe --start-x <wheel mid-x> --start-y <wheel mid-y + 16> --end-x <wheel
  mid-x> --end-y <wheel mid-y - 16> --duration 0.3 --udid $UDID`, or tap the next row's centre (about 32 points below the
  middle). This is an estimate: read the wheel's value and the line "Repeats: Every 2 days | Tekrar: Her 2 günde bir" in `vp
  ui` after each try. The Every row reads `2 days`. `vp shot custom-two-days`, `vp tree custom-two-days`.
- **Done.** Tap the sheet's Done by frame centre. The sheet closes and the form's Repeat row reads `Repeat, Every 2 days`.
  `vp shot custom-form-filled`.
- **Save.** `vp tap --once --id taskAdd.saveButton`; poll `vp ui` up to 8 s for the sheet to close.
- **Proof in the list.** `taskRow.Play session` reads `Play session, Miso, Today`. The row does not show the repeat, so
  open it: `vp tap --id 'taskRow.Play session'`; the Repeat row of the Edit sheet reads `Repeat, Every 2 days`
  (`TaskEditView.swift:486-497`). `vp tap --id taskEdit.cancelButton`.
- **Proof in the calendar.** `vp tap --id taskManagement.viewModeButton`, then today and the days after it as in
  `task-calendar.md`: `taskRow.Play session` shows on today and today + 2 days, and is absent on today + 1 and today + 3
  (daily, interval 2, from the start date: `CareTask.swift:541-548,602-643`). Switch back to the list.
- **Side effect: reminders.** `vp reminders "Play session" "Daily Feeding" "Refresh Water"`: `Play session` above 0. The
  requests are due on the day of the save + 2 days, + 4, + 6, ... at the noted clock time (a request has the first date
  because the start moment itself has passed, `CareTask.swift:762-768`), plus one overdue follow-up an hour after the first
  (`NotificationManager.swift:574-592`). The cap lets about 10 of them through beside two daily starters; do not assert
  the exact count. `vp reminders` prints counts only (`count-pending.py`); to read the dates, open the copied
  `<evidence>/NN-pending-notifications.plist` with `plutil -p` and look at the trigger date components (year, month, day,
  hour, minute) of each request whose text holds `Play session` (`NotificationManager.swift:547-551`; the exact key names
  in the archive are not verified). If they cannot be read, record "dates not proved" and keep the calendar proof.

Steps, chosen weekdays (Add path):

- **Open and fill.** As above, with the title `Ear check`. Repeat → Custom. Tap the Frequency row (menu), then
  `vp tap --label week --element-type Button` (Turkish `hafta`). The grid "Days | Günler" shows 7 buttons `Sun` ... `Sat`
  (`Calendar.shortWeekdaySymbols`, `CustomRepeatSheet.swift:190-225`). Every reads `1 week`.
- **Choose.** Tap the buttons for tomorrow's and the 3-days-ahead weekday, for example
  `vp tap --label Tue --element-type Button` and `vp tap --label Thu --element-type Button`. The line reads "Repeats:
  Every week · Tue, Thu" (days sorted by Sunday first, `RepeatConfiguration.swift:120-127`). `vp shot custom-weekdays`,
  `vp tree custom-weekdays`.
- **Done and save.** Done by frame centre; the form's Repeat row reads `Repeat, Every week · Tue, Thu`. Save with
  `vp tap --once --id taskAdd.saveButton`.
- **Proof.** Open `taskRow.Ear check`: the Repeat row reads `Repeat, Every week · Tue, Thu`. In the calendar, the task shows
  on tomorrow and in 3 days and on the same weekdays a week later, and is absent on today and the other days (custom
  weekly, `CareTask.swift:645-742`). `vp reminders "Ear check" "Play session"`: `Ear check` above 0. Its first date is
  tomorrow at the noted clock time, then the chosen weekdays (at most 12 occurrences, `NotificationManager.swift:734-746`);
  the cap may cut the later ones. Today's slot passed the moment the form opened and is not scheduled
  (`NotificationManager.swift:772`).

Steps, edit path:

- **Open.** `vp tap --id 'taskRow.Play session'`. `vp tap --label 'Repeat, Every 2 days' --element-type PopUpButton`, then
  `vp tap --label Custom --element-type Button`. The sheet starts at Frequency `day`, Every `2 days`
  (`TaskEditView.swift:524-531`, `RepeatConfiguration.swift:66-67`).
- **Change to 3.** Move the wheel to 3 as above; "Repeats: Every 3 days". Done by frame centre (the form behind has
  `taskEdit.saveButton` and `taskEdit.cancelButton`; again, do not tap by label). The Repeat row reads `Repeat, Every 3 days`.
- **Save.** `vp tap --once --id taskEdit.saveButton`.
- **Proof.** Reopen the row: `Repeat, Every 3 days`; `taskEdit.cancelButton`. Calendar: `Play session` on today, today + 3,
  today + 6 only. `vp reminders "Play session"` above 0; the dates moved to the save day + 3, + 6, ... (the start date is
  kept, `TaskFormPersistence.swift:95-103`; the old requests are removed in the resync, `NotificationManager.swift:456-462`).
- **Record.** `echo "feature=custom-repeat entry=add-every-2-days result=pass" >> <evidence>/run.txt`,
  `echo "feature=custom-repeat entry=add-weekdays result=pass" >> <evidence>/run.txt`,
  `echo "feature=custom-repeat entry=edit-every-3-days result=pass" >> <evidence>/run.txt`. Use `result=fail` or
  `result=partial` for a step that did not match, with the shot name.

## Gotchas

- The sheet's toolbar buttons are not tappable by label without risk, see Preconditions. On 2026-11-12 (`add-task.md`)
  three Done taps did not close the sheet, while Close did; the source calls the save and then dismisses
  (`CustomRepeatSheet.swift:43-47`), so say what happened with a shot instead of retapping blindly.
- The wheel has no id and no direct set command; the line "Repeats: Every N days" in the tree is the readout. The wheel
  is a UIKit picker inside the sheet; its rows may not be separate elements in `vp ui`.
- The row in the list never shows the repeat (it shows a time, Today, Tomorrow or "N days later": `CareTask.swift:398-422`),
  so the repeat is proved from the Edit sheet, the calendar and the reminders.
- The row's due date is the start date, not the first chosen weekday. A weekly task made with tomorrow and Thursday as days
  still reads `Today` in the list (its schedule date is the form's start date, `CareTask.swift:337-339,465-486`), and shows in the
  Today filter and on Home, while its first reminder and its first calendar day are later. Report that gap with the
  shots; it is the source's behaviour, not a failure of this recipe.
- Weekdays are kept only for a weekly schedule: a daily or monthly choice drops them
  (`TaskFormPersistence.swift:176-188`, `TaskAddView.swift:570`). Weekly from the Repeat menu directly ("Weekly") has no
  weekdays and repeats from the start date.
- Year is saved as monthly with interval 12 × N (`RepeatConfiguration.swift:98-101`); not driven.
- The weekly weekday labels are `Sun ... Sat` in English and `Paz ... Cmt` in Turkish; read them in `vp ui`. The sheet
  adds " · " between the base and the days.
- The 59 cap and the nudge (`reminder-nudge.md`) change which reminders stay pending; use the title count for "above 0"
  and the dates for the schedule, never a fixed total.
- Missing id (follow-up): Repeat menu row in the Add form at `TaskAddFrequencySection.swift:10` and in the Edit sheet at
  `TaskEditView.swift:415`.
- Missing id (follow-up): Frequency menu at `CustomRepeatSheet.swift:61` and the Every row at `:90`.
- Missing id (follow-up): the interval wheel at `CustomRepeatSheet.swift:104`.
- Missing id (follow-up): the weekday buttons at `CustomRepeatSheet.swift:205`.
- Missing id (follow-up): the sheet's Close and Done at `CustomRepeatSheet.swift:40,44`.
- Missing id (follow-up): the summary line "Repeats: ..." at `CustomRepeatSheet.swift:135`.
