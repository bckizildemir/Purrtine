# Task from a template

A user adds a task from a ready-made template: Tasks "+" → "Add from Template", pick a category chip or search, tap a
template card, and the Add Task form opens already filled with the template's title, notes, category, priority and
repeat. The user picks a cat and saves; the task shows in the list and its reminders are scheduled. Source:
`TaskManagementView.swift:92-100`, `TaskTemplateSelectionView.swift`, `TaskAddView.swift:90-109`. Status: Not yet proved.
Source-derived from `origin/main`.

## Sub-features

- `template-open` `taskManagement.addMenuButton` → `taskManagement.templateTaskButton` ("Add from Template | Şablondan
  Ekle", `TaskManagementView.swift:235-255`) opens the sheet "Add from Template | Şablondan Görev Ekle"
  (`TaskTemplateSelectionView.swift:86`) with a search field "Search tasks | Görev ara" (`:65-68`).
- `template-categories` the chip row: `taskTemplate.category.all` and one chip per category,
  `taskTemplate.category.<raw>` with raw values feeding, water, medication, grooming, health, exercise, litter, vet,
  general (`:120-139`, `CareTask.swift:144-153`). A chip narrows the list to that category; tapping the chosen chip again
  clears it (`:137`).
- `template-popular` with no chip and no search, a section "Popular Templates | Popüler Şablonlar" lists six templates
  above "All Templates | Tüm Şablonlar" with "N templates | N şablon" (`:57-59,147-157,196-206`,
  `CareTaskTemplate.swift:703-711`).
- `template-card` a card has the id `taskTemplate.<kind>`: morningFeeding, eveningFeeding, freeFeedingCheck, specialDiet,
  freshWater, waterFountainClean, medication, vitamin, brushing, nailTrim, bath, toothBrushing, weightCheck,
  temperatureCheck, vetAppointment, vaccination, playTime, interactivePlay, litterCleaning, litterChange, environmentCheck
  (`CareTaskTemplate.swift:5-26`, `TaskTemplateSelectionView.swift:312`). Its text holds title, description, repeat name
  and an optional tip.
- `template-prefill` the Add form opens with the template's values (`TaskAddView.swift:98-108`): title, notes
  (the description), Category, Priority, Repeat, and a reminder "On time" when the template sets none. The Cats row is
  `Not Selected`: no cat is preselected.
- `template-save` Save after picking a cat creates the task like a custom one (`TaskAddView.swift:524-593`).
- `template-search` the search matches title or description, case-insensitive (`:28-33`); no match shows "No Matches |
  Eşleşme Yok" (`:188-194`).
- `template-cancel` Close on the template list closes it with no task; Close on the prefilled form closes at once as long
  as nothing was changed, because the template values are in the form's starting snapshot (`TaskAddView.swift:265-268,497-500`).

## How to get to it (user POV)

- Tasks | Görevler tab → "+" (top bar) → "Add from Template | Şablondan Ekle".
- Home tab → Quick Actions Feeding, Water, Litter open a template too (see `add-task.md`); this recipe uses the Tasks entry.

## Driving it with axe

Preconditions:

- Onboarding is done (cat `Miso`, `Daily Feeding`, `Refresh Water`). No task titled `Trim Nails` exists (Turkish `Tırnak
  Kesimi`).
- Note the clock time with `date '+%Y-%m-%d %H:%M'`; the form's start date is the time it opens.

Steps:

- **Open the menu.** `vp tap --label Tasks --element-type RadioButton`, `vp tap --id taskManagement.addMenuButton`. The tree
  holds `taskManagement.templateTaskButton` and `taskManagement.customTaskButton`. `vp shot tpl-menu`.
- **Open the list.** `vp tap --id taskManagement.templateTaskButton`. The sheet shows: title "Add from Template", the chip
  row (`taskTemplate.category.all` plus nine), "Popular Templates", and the cards. `vp shot tpl-list`, `vp tree tpl-list`.
  Without a chip, each popular template appears twice (Popular and All) with the same id, so `vp tap --id` would meet two
  elements.
- **Narrow by category.** `vp tap --id taskTemplate.category.grooming`. The Popular section disappears and the header reads
  "Grooming | Bakım" with the count (source: four templates, brushing, nailTrim, bath, toothBrushing; read the real count
  from the tree). `taskTemplate.nailTrim` is now one element. `vp shot tpl-grooming`, `vp tree tpl-grooming`.
- **Pick the template.** `vp tap --once --id taskTemplate.nailTrim`. The list closes, then the Add form opens (the second
  sheet waits for the first, `TaskManagementViewModel.swift:103-107`): poll `vp ui` up to 3 s for `taskAdd.titleField`.
- **Check the prefill.** `taskAdd.titleField` has value `Trim Nails`. The notes field (no id) shows "Trim your cat's claws |
  Kedinin tırnaklarını kes". The Repeat row reads `Repeat, Every 2 weeks | Her 2 haftada bir` (`Every 2 Weeks` is the
  template's `biweekly`: `CareTaskTemplate.swift:477`). Category reads Grooming, Priority Medium,
  `reminderRow.notificationsMenu` reads `Notifications, On time`, `taskAdd.catsButton` has value `Not Selected`.
  `vp shot tpl-form`, `vp tree tpl-form`.
- **Pick the cat.** Same as `add-task.md`: `vp tap --id taskAdd.catsButton`, then `vp tap --once --id
  taskCatsSelection.cat.Miso`, then `vp tap --id taskCatsSelection.doneButton`. The Cats row reads `Miso`. (No keyboard is up here, so the
  first tap on the row is not lost.)
- **Save.** `vp shot tpl-form-filled`, then `vp tap --once --id taskAdd.saveButton`. The form closes after the reminders are
  scheduled; poll `vp ui` up to 8 s.
- **Proof in the list.** `taskRow.Trim Nails` reads `Trim Nails, Miso, Today`, and `taskRow.complete.Trim Nails` has value
  `Pending`. `vp shot tpl-list-after`, `vp tree tpl-list-after`.
- **Second view: the saved values.** Home tab: `home.currentTask.Trim Nails`. Tasks tab → `vp tap --id 'taskRow.Trim Nails'`:
  `taskEdit.titleField` has value `Trim Nails`, `taskEdit.notesField` has value `Trim your cat's claws`, the Repeat row
  reads `Repeat, Every 2 weeks`. `vp tap --id taskEdit.cancelButton` (no change: it closes at once).
- **Side effect: reminders.** `vp reminders "Trim Nails" "Daily Feeding" "Refresh Water"`: `Trim Nails` above 0, the total
  at most 60. A biweekly task schedules one reminder every 2 weeks from its start date, the first 14 days after the save
  at the same clock time (`CareTask.swift:568-578`, `NotificationManager.swift:708-780`), plus one overdue follow-up
  (`NotificationManager.swift:574-592`). The shared 59-reminder cap, filled mostly by the two daily starters, may keep
  only the first one or two. Expect 1 to 3 requests; the dates are not printed by `vp reminders`.
- **Cancel path.** Tasks "+" → template list → `taskTemplate.category.grooming` → `taskTemplate.bath`: the form opens with
  `Bath`. `vp tap --id taskAdd.cancelButton`: it closes at once, no dialog, and no new row in the list. Then
  "+" → template list → `vp tap --label Close --element-type Button` (the list's Close has no id): the list closes and
  no form opens.
- **Search (optional).** In the template list tap the search field, `axe type 'zzz' --udid $UDID`: "No Matches" shows.
- **Record.** `echo "feature=task-templates entry=tasks-plus-template result=pass" >> <evidence>/run.txt`.

## Gotchas

- The same card id appears in Popular and in All, so a tap by id needs a category chip first (Popular is hidden then,
  `TaskTemplateSelectionView.swift:57`). Otherwise take the first match by coordinates read from `vp ui`.
- The form opens only after the template sheet has closed (`TaskManagementViewModel.swift:93-95` with the
  `sheetsOnScreen` hand-over at `:103-107`); a read of `vp ui` straight after the tap can still show the list.
- No cat is preselected (`add-task.md`): Save without a cat shows the cat error, not a task. The prefilled form also has
  no cat when the Home Quick Actions open it.
- A template with fields (feeding: portion and food; medication) shows extra rows (`TaskAddView.swift:188-190,297-309`);
  `nailTrim` has none, which keeps this recipe short. A feeding template adds the sheet "Feeding details"
  (`FeedingDetailsSheet.swift`), not driven here.
- The template cards read their texts from the localisation tables, so a Turkish run has Turkish titles
  (`Tırnak Kesimi`, id `taskRow.Tırnak Kesimi`); the ids `taskTemplate.<kind>` do not change. Typed Turkish text has no
  use here: the title is prefilled.
- The popular templates can change; the id lists above are the source's (`CareTaskTemplate.swift:703-711`). The Popular section does
  not show the category header or the count.
- Missing id (follow-up): template sheet Close button at `TaskTemplateSelectionView.swift:90`.
- Missing id (follow-up): the card id is not unique across Popular and All at `TaskTemplateSelectionView.swift:164,217`
  (for example add a section prefix).
- Missing id (follow-up): the notes field of the Add form at `TaskAddNotesSection.swift`, and the Repeat, Priority and
  Category menu rows at `TaskAddFrequencySection.swift:10`.
