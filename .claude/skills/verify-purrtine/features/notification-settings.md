# Notification settings

More → Settings → Notifications holds the switches that decide which reminders the app keeps pending: Enable Notifications and
Critical tasks only on the screen itself, and under Advanced Notification Settings the overdue reminder delay, sound, badge, task
details and one switch per task category. Every change is saved at once and followed by a full reminder resync, so the effect
shows in the pending notification store. Not yet proved. See `README.md`; the Enable Notifications off/on check also lives in
`reminder-nudge.md`, and a denied permission in `notification-permission-denied.md`.

## Sub-features

- `ns-enable` "Enable Notifications | Bildirimleri Etkinleştir" (`Views/Settings/NotificationTogglesSection.swift:19`, no id). Off:
  every care-task reminder, overdue reminder, snooze and the nudge is removed and none is added (`Utilities/NotificationManager.swift:187-189,
  411-470`; `NotificationSchedulingEligibility` :143-153). The switch below it disappears (`NotificationTogglesSection.swift:29`), the Settings
  row reads "Off | Kapalı" with the footer "Notification permission is available, but reminders are currently turned off. | Bildirim izni
  mevcut ancak hatırlatmalar şu anda kapalı." (`Models/NotificationSettingsPresentation.swift:119-128`).
- `ns-critical` "Critical tasks only | Sadece kritik görevler" (`NotificationTogglesSection.swift:30`, no id; detail "Only send notifications
  for Urgent-priority tasks."). On: only tasks with priority Urgent keep reminders (`NotificationManager.swift:151`). The starter tasks are
  Medium (`Utilities/OnboardingDataBuilder.swift:190-211`), so all their reminders go.
- `ns-overdue` Advanced → "Overdue Reminder | Gecikme Hatırlatması" menu `advancedNotificationSettings.overdueReminder` (`Views/AdvancedNotificationSettingsView.swift:30-41`):
  Off, 15 minutes after due, 30 minutes, 1 hour (default), 2 hours, 4 hours. One overdue request per task, identifier `<taskId>_<scheduleId>_overdue_<ts>`, only
  while the delay is above 0 (`NotificationManager.swift:574-591`).
- `ns-sound` Advanced → "Enable sound | Sesi etkinleştir" `advancedNotificationSettings.soundToggle` (value "On | Açık" / "Off | Kapalı", `AdvancedNotificationSettingsView.swift:49-51`):
  decides whether each request carries a sound (`NotificationManager.swift:538,659`). The count does not change.
- `ns-badge` Advanced → "Show badge count | Rozet sayısını göster" (no id, :53): off clears the icon badge and stops adding one to new requests
  (`NotificationManager.swift:324-331,1002-1004`, `Utilities/NotificationBadgePolicy.swift:52-58`). The count does not change; the badge is not visible to axe.
- `ns-details` Advanced → "Show task details | Görev ayrıntılarını göster" (no id, :55; the source key is `showTaskDetails`, older notes say "preview"): off swaps
  the title and cat names in each reminder for the generic text "You have a care task to review. | Gözden geçirmen gereken bir bakım görevin var." and puts only the
  task id in `userInfo` (`NotificationManager.swift:642-682`). The count does not change.
- `ns-category` Advanced → one switch per category `advancedNotificationSettings.category.<raw>`: feeding | Beslenme, water | Su, medication | İlaç, grooming | Bakım,
  health | Sağlık, exercise | Egzersiz, litter | Kum, vet | Veteriner, general | Genel (`AdvancedNotificationSettingsView.swift:66-71`, `Models/CareTask.swift:144-153`). A category
  switched off loses all its tasks' reminders (`NotificationManager.swift:152`).
- `ns-persist` the values are saved as JSON under the defaults key `notification_settings` (`Utilities/NotificationSettingsStore.swift:13-24`) and
  survive a relaunch; `applySettings` runs on every change (`Views/NotificationSettingsView.swift:51-54`, `NotificationManager.swift:320-336`) and again when Advanced closes
  (`AdvancedNotificationSettingsView.swift:23-25`).

## How to get to it (user POV)

- More | Daha Fazla tab → "Settings | Ayarlar" (`settings.appSettings.row`) → "Notifications | Bildirimler" (`settings.notifications.row`, `notificationSettings.view`) →
  for the rest, "Advanced Notification Settings | Gelişmiş Bildirim Ayarları" (`notificationSettings.advanced`, `advancedNotificationSettings.view`).

## Driving it with axe

Preconditions:

- Onboarding is done with **Allow** on the system alert and Daily Feeding and Refresh Water ticked (`onboarding.md`); the Settings row reads "Ready | Hazır". Data only from user screens.
- `UDID=$(cat /tmp/verify-purrtine.lock/udid)`, `EV=$(cat /tmp/verify-purrtine.lock/evidence)`.
- **Baseline.** `vp reminders "Daily Feeding" "Refresh Water" app_open_nudge _overdue_` (the last argument counts requests whose identifier holds `_overdue_`).
  Expect `60 requests`, the two titles adding to 59 with the overdue requests included (30 + 29 measured 2026-11-12), `app_open_nudge` 1, `_overdue_` 2. Write the four numbers down; every step below
  is compared with them. Read the store again after about 2 s if the total looks short (it updates a moment after a save).
- Switches are `CheckBox` elements and taps on them often do not land (`settings.md`, `reminder-nudge.md`): use `vp tap --once --label "<name>" --element-type CheckBox`, read the value in
  `vp ui` after every tap, retry at most twice, then try `axe tap --label "<name>" --element-type CheckBox --pre-delay 0.8 --post-delay 2 --tap-style physical --udid $UDID`.
  A label may join the title and its detail text: read the exact label in `vp ui`.

Steps:

- **Open the screen.** `vp tap --label More --element-type RadioButton` (`BackButton` first if the tab shows an old screen), `vp tap --id settings.appSettings.row`, `vp tap --id settings.notifications.row`.
  `vp ui` holds `notificationSettings.view`, no `notificationSettings.permissionCard` (authorized), the switches "Enable Notifications" (value 1) and "Critical tasks only" (value 0), and
  `notificationSettings.advanced`. `vp shot ns-root`, `vp tree ns-root`.
- **Enable Notifications off.** Switch it to 0. Assert in `vp ui`: "Critical tasks only" is gone. `vp reminders "Daily Feeding" "Refresh Water" app_open_nudge _overdue_`: the output is "no pending
  notifications", or `0 requests` with 0 for every name. `vp shot ns-enable-off`. Back to Settings (`BackButton`): the Notifications row reads `Off` (`Kapalı`) with the footer above; `vp shot ns-enable-off-row`. Open the row again and switch Enable Notifications to 1:
  the numbers return to the baseline (60 / 59 / 1 / 2). If the switch will not flip, use the fallback in `reminder-nudge.md` ("Notification switch") and say you did.
- **Critical tasks only on.** Switch it to 1. `vp reminders …`: both title counts 0, `_overdue_` 0, `app_open_nudge` 0 (no candidates, so no cut and no nudge, `Utilities/CareTaskReminderSelection.swift:60-67`); total 0 or "no pending". Switch it back to 0: baseline again.
  Optional, not driven: add a custom task with Priority Urgent (`add-task.md`), then switch Critical tasks only on: that task's reminders stay and the starter tasks' go.
- **Advanced: overdue.** `vp tap --id notificationSettings.advanced`. `vp ui` holds `advancedNotificationSettings.view` and `advancedNotificationSettings.overdueReminder` with the value "1 hour after due | Bitişten 1 saat sonra".
  `vp tap --id advancedNotificationSettings.overdueReminder` opens a menu; read the item labels in `vp ui` (not proved how axe lists menu items) and tap "Off | Kapalı". Go back to the Notifications screen (`BackButton`)
  and read `vp reminders "Daily Feeding" "Refresh Water" app_open_nudge _overdue_`: `_overdue_` 0. The total stays 60 and the titles still add to 59, because the freed slots fill with the next daily reminders (cap of 59,
  `Utilities/CareTaskReminderSelection.swift:22`). Return to Advanced, set "1 hour after due" again: `_overdue_` 2. Optionally set "15 minutes after due" and compare the overdue trigger minute with the first reminder's in the store copy (`<evidence>/NN-pending-notifications.*`; `TriggerDateComponents`, see `notification-tap.md`).
- **Advanced: sound and badge.** `vp tap --once --id advancedNotificationSettings.soundToggle`: the value flips from `On` (`Açık`) to `Off` (`Kapalı`); flip it back. `vp tap --once --label "Show badge count" --element-type CheckBox`: the value flips; flip it back.
  Say in the report that the effect (sound on a request, icon badge) was not proved: the count stays 60. Optional, not proved: `vp reminders UNNotificationSound` before and after turning sound off (the class name may be in the archive text).
- **Advanced: task details.** Switch "Show task details" to 0, go back. `vp reminders "Daily Feeding" "Refresh Water" "You have a care task to review"`: the title counts are 0 and the generic text counts 59 (every request but the nudge); the total stays 60. Turkish: "Gözden geçirmen gereken bir bakım görevin var". Switch it back to 1: the titles return.
- **Advanced: category.** `vp tap --once --id advancedNotificationSettings.category.feeding` (value flips to 0), go back. `vp reminders "Daily Feeding" "Refresh Water" app_open_nudge _overdue_`: Daily Feeding 0, Refresh Water above 0 and well below 59
  (its own daily series, about 30 plus one overdue), `_overdue_` 1. The nudge is expected (the water series is cut by its own cap, `CareTaskReminderSelection.swift:60-67`); report what the store shows. Turn it back on: baseline. `vp shot ns-category-feeding-off`.
  Optionally repeat for `…category.water`.
- **Persistence (second view).** Switch "Show task details" to 0 and a category off, then `xcrun simctl terminate "$UDID" com.berkecankizildemir.CatCareCalendar`, `vp launch`, reopen the screens: the values are still off and `vp reminders` still shows the reduced set.
  Switch both back on and read the baseline once more. Leave nothing changed.
- **Record.** `echo "feature=notification-settings entry=more-settings-notifications result=pass" >> "$EV/run.txt"`, one line per switch tested (`entry=ns-enable`, `ns-critical`, `ns-overdue`, `ns-details`, `ns-category`) and say which of `ns-sound` and `ns-badge` were value-only.

## Gotchas

- Missing id (follow-up): "Enable Notifications" switch at `Views/Settings/NotificationTogglesSection.swift:19`.
- Missing id (follow-up): "Critical tasks only" switch at `Views/Settings/NotificationTogglesSection.swift:30`.
- Missing id (follow-up): "Show badge count" switch at `Views/AdvancedNotificationSettingsView.swift:53`.
- Missing id (follow-up): "Show task details" switch at `Views/AdvancedNotificationSettingsView.swift:55`.
- The category and sound switches have ids; the sound switch also has an accessibility value, the category ones read value 0/1 only.
- The counts per title include each task's overdue request; the cap is 59 reminders across all tasks plus the nudge, so one switch can move a slot from one task to another without changing the total. Compare `_overdue_`, the titles and the nudge, not only the total.
- The reminder store follows a change after a moment, and the edit screen saves on change: read `vp reminders` about 2 s after the tap, and again before calling a number wrong.
- Advanced applies the settings as they change and once more on leaving. Go back to the Notifications screen before you read the store, so the leave-time save has run.
- Time dependent: a daily reminder due in less than the lead time or a time already past today shifts the counts by one between runs; compare two reads from the same run.
- A denied or skipped permission disables all these switches (`NotificationSettingsView.swift:26-30`); this recipe needs Allow.
- Run the Turkish pass for labels: the switch and menu labels are listed above; ids do not change.
