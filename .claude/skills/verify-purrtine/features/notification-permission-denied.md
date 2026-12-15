# Notification permission denied

A user who taps "Don’t Allow" on the notification alert still gets a working app, but no reminders. The task step of
the onboarding warns "These tasks can't remind you yet." with an "Open Settings" button, and More → Settings →
Notifications shows a red permission card with a "Settings" button that raises an in-app alert and then opens the
app's page in the iOS Settings app. While permission is denied the app schedules nothing. Not yet proved. See
`README.md`.

## Sub-features

- `denied-onboarding` onboarding step "Notifications" → "Enable Notifications | Bildirimleri Etkinleştir" → system
  alert → "Don’t Allow | İzin Verme". The step continues to the cat step by itself after 500 ms, whatever the answer
  (`Views/Onboarding/NotificationPermissionView.swift:87-96`); the manager stores `.denied`
  (`Utilities/NotificationManager.swift:260-278`).
- `denied-reminder-row` task step, once a starter task is ticked: the row "These tasks can't remind you yet. | Bu
  görevler seni henüz hatırlatamaz." with the button "Open Settings | Ayarları Aç" (`Models/OnboardingTaskSetupModel.swift:94-99`
  gives `.openSettings` for `.denied`; `Views/Onboarding/TaskSetupView.swift:224-225`). The button opens iOS Settings on the
  app's notification page (`Views/Onboarding/OnboardingTaskSetupStep.swift:17-18`, `UIApplication.openNotificationSettingsURLString`).
- `denied-no-reminders` nothing is pending while denied: a resync with reminders off removes every care-task reminder and
  the nudge and adds none (`NotificationManager.swift:411-470`, `areRemindersOn` :187, `NotificationSchedulingEligibility` :143-153).
- `denied-settings-row` More → Settings → Notifications row shows the value "Needs Access | İzin Gerekli" and the footer "Allow
  notifications first to activate reminders and overdue alerts. | Hatırlatmaları ve gecikme uyarılarını etkinleştirmek için önce
  bildirim izni ver." (`Views/Settings/AppSettingsView.swift:34-44,93-102`, `Models/NotificationSettingsPresentation.swift:104-117`).
- `denied-card` the Notifications screen shows `notificationSettings.permissionCard` (`Views/NotificationSettingsView.swift:20-25`,
  only while status is not `.authorized`): title "Notification Permission | Bildirim İzni", badge "Needs Access | İzin Gerekli",
  text "Notifications were denied. Open Settings to allow reminders again. | Bildirimler reddedildi. Hatırlatmaları tekrar açmak
  için Ayarlar'a git.", button "Settings | Ayarlar" (`Models/NotificationSettingsPresentation.swift:85-93`,
  `Views/Settings/NotificationPermissionSection.swift:12-25`). The "Enable Notifications" switch is disabled and the footer reads "Allow
  notifications before turning reminders on. | Hatırlatmaları açmadan önce bildirim izni ver." (`NotificationSettingsView.swift:26-30`,
  `Views/Settings/NotificationTogglesSection.swift:19-28,48-62`).
- `denied-alert` the card button raises the alert "Notification Permission Needed | Bildirim izni gerekli", message "We need
  notification access to send cat care reminders. Please enable notifications in Settings. | Kedi bakım hatırlatıcıları almak için
  bildirim iznine ihtiyacımız var. Lütfen ayarlardan bildirimleri aç.", buttons "Open Settings | Ayarlara Git" and "Cancel | İptal"
  (`NotificationSettingsView.swift:35-43,80-81`).
- `denied-open-settings` "Open Settings" calls `openURL.openAppSettings()` → `UIApplication.openSettingsURLString`
  (`Utilities/OpenURLAction+AppSettings.swift:6-8`): the iOS Settings app comes forward on Purrtine's page.

## How to get to it (user POV)

- First launch, answer "Don’t Allow" on the system alert of the Notifications step (a device that finished onboarding never shows
  it again, so this is a fresh run: `vp start`).
- Or on a device that already denied: More | Daha Fazla tab → "Settings | Ayarlar" row (`settings.appSettings.row`) →
  "Notifications | Bildirimler" row (`settings.notifications.row`).

## Driving it with axe

Preconditions:

- A fresh run: `vp start` (add `--lang tr` for Turkish), `vp build`, `vp install`, `vp launch`, `vp doctor` exits 0.
- **Settings app check (do first).** The slim profile keeps everything off except `photos` and `siri`
  (`Scripts/simslim-profile.json`); no category turns the Settings app off, but only a run shows it works:
  `xcrun simctl listapps "$UDID" | grep -c com.apple.Preferences` must print 1 or more, and
  `xcrun simctl spawn "$UDID" launchctl list | grep -i preferences` shows the state before the tap (normally no row, or `-` as the PID: not running).
  If `listapps` prints 0, the steps "Settings forward" below cannot pass: run everything else and report those steps BLOCKED with the output, not failed.
- `UDID=$(cat /tmp/verify-purrtine.lock/udid)`, `EV=$(cat /tmp/verify-purrtine.lock/evidence)`.

Steps:

- **Welcome and Notifications step.** As in `onboarding.md`: `vp tap --id onboarding.welcome.continueButton`, then `vp shot denied-notify-step`.
- **Deny.** `vp tap --id onboarding.notification.enableButton`. The tree holds the SpringBoard `Sheet` with `Allow` and `Don’t Allow`
  (Turkish `İzin Ver`, `İzin Verme`). `vp shot denied-alert`, then `vp tap --label "Don’t Allow" --element-type Button` (curly apostrophe).
  Read `vp ui`: the sheet must be gone (a system-sheet tap can report "screen changed" and leave the sheet, see SKILL.md); if it stayed,
  `axe tap -x X -y Y --tap-style physical --udid $UDID` on the button's frame centre from `vp ui`. After about 1 s the step `Your First Cat` shows.
- **Cat and tasks.** `vp tap --id catForm.nameField`, `axe type 'Miso' --udid $UDID`, `vp tap --id onboarding.firstCat.continueButton`
  (as in `onboarding.md`). No reminder row yet: `vp ui` must not list "These tasks can't remind you yet." while no task is ticked
  (`OnboardingTaskSetupModel.swift:95`). `vp tap --once --id onboarding.taskDemo.feeding`, then read `vp ui`.
- **Reminder row.** `vp ui` lists the text "These tasks can't remind you yet." and a Button "Open Settings" (no id, see Gotchas) above
  `onboarding.taskSetup.continueButton`. `vp shot denied-reminder-row`, `vp tree denied-reminder-row`.
- **Settings forward (onboarding row).** `xcrun simctl spawn "$UDID" launchctl list | grep -i preferences | tee -a "$EV/settings-forward.txt"`
  (before). `vp tap --once --label "Open Settings" --element-type Button` (Turkish `Ayarları Aç`). Then:
  - `xcrun simctl spawn "$UDID" launchctl list | grep -i preferences | tee -a "$EV/settings-forward.txt"`: a row with a numeric PID (`UIKitApplication:com.apple.Preferences…`) proves the Settings app runs.
  - `vp shot settings-forward-onboarding` and `vp tree settings-forward-onboarding`: the screen is the iOS Settings page for Purrtine (a heading or row
    `Purrtine`, "Notifications" content with "Allow Notifications" off). The tree no longer holds `onboarding.taskSetup.continueButton`. Not proved: the exact labels axe reads
    in the Settings app; assert from the shot if the tree is thin.
  - If neither the process list nor the shot changed, report BLOCKED (Settings app missing on the slim clone) with the `listapps` and `launchctl` output.
- **Return.** `xcrun simctl launch "$UDID" com.berkecankizildemir.CatCareCalendar` (no arguments). `vp ui` lists
  `onboarding.taskSetup.continueButton` again and the reminder row: onboarding saves nothing until "Start Tracking", so never terminate the app here (SKILL.md Gotchas).
- **Finish.** `vp tap --once --id onboarding.taskSetup.continueButton`; the tree holds `home.view` and
  `home.currentTask.Daily Feeding`.
- **Nothing pending.** `vp reminders "Daily Feeding" app_open_nudge`. Pass: it prints "no notification store folder on this device yet" or
  "no pending notifications", or `0 requests` and `0` for each title. (Contrast: an allowed run holds 30 for the title and 1 nudge, `reminder-nudge.md`.)
- **More → Settings → Notifications row.** `vp tap --label More --element-type RadioButton` (Turkish `Daha Fazla`; `BackButton` first if the tab shows an old
  screen), `vp tap --id settings.appSettings.row`. `vp ui` shows `settings.notifications.row` with the value `Needs Access` (`İzin Gerekli`) and the
  footer text above. `vp shot denied-settings-row`.
- **Permission card.** `vp tap --id settings.notifications.row`. The tree holds `notificationSettings.view`, `notificationSettings.permissionCard`, and the
  texts above; the "Enable Notifications" switch carries `[disabled]`. `vp shot denied-card`, `vp tree denied-card`.
- **Alert, Cancel branch.** Tap the card's button "Settings": the id `notificationSettings.permissionCard` can be inherited by the card's children and "Settings" also names the
  back button, so read the button's frame in `vp ui` and tap its centre: `axe tap -x X -y Y --tap-style physical --udid $UDID`. The tree holds the alert title
  "Notification Permission Needed" with `Open Settings` and `Cancel`. `vp shot denied-alert-app`. `vp tap --label Cancel --element-type Button`:
  the alert closes, the app stays, `launchctl list | grep -i preferences` is unchanged.
- **Alert, Open Settings branch.** Tap the card button again, then `vp tap --once --label "Open Settings" --element-type Button` (Turkish `Ayarlara Git`).
  Prove as in "Settings forward": the process row, `vp shot settings-forward-card`, `vp tree settings-forward-card`. Same BLOCKED rule.
- **Return.** `xcrun simctl launch "$UDID" com.berkecankizildemir.CatCareCalendar`. `vp ui` lists `notificationSettings.view` and the card again (the app re-reads
  the status on activation, `PurrtineApp.swift:92-96`; still denied). `vp reminders "Daily Feeding"` again: still 0.
- **Optional, not proved: allowing in iOS Settings.** In the Settings app switch "Allow Notifications" on (axe reading and tapping the Settings app is untested), return with `simctl launch`: the card
  is gone, the switch is enabled, and `vp reminders "Daily Feeding" app_open_nudge` returns the allowed counts (`checkAuthorizationStatus` → resync, `NotificationManager.swift:282-286`). Say if skipped.
- **Record.** `echo "feature=notification-permission-denied entry=onboarding-dont-allow result=pass" >> "$EV/run.txt"` (write `result=blocked-settings-app` for the Settings-forward steps if the Settings app is missing, one line per branch).

## Gotchas

- Missing id (follow-up): onboarding reminder row button "Open Settings" at `Views/Onboarding/TaskSetupView.swift:225` (match by label).
- Missing id (follow-up): permission card action button "Settings" at `Views/Settings/SettingsComponents.swift:185` (the card's `notificationSettings.permissionCard`
  id sits on the container; tap by frame).
- Missing id (follow-up): the "Enable Notifications" and "Critical tasks only" switches at `Views/Settings/NotificationTogglesSection.swift:19,30`.
- The in-app alert's buttons are system alert buttons: match by label only.
- The status is read twice: from the system on every screen appearance (`NotificationSettingsView.swift:49`, `AppSettingsView.swift:28`) and on activation. A run that
  skipped the alert instead of denying shows the card with the button "Allow | İzin ver" (`.notDetermined`), not "Settings"; do not mix the two cases.
- The system alert appears only once per install. After a deny, "Enable Notifications" in the app never shows it again, which is why this flow sends the user to iOS Settings.
- The iOS Settings page for an app exists only while the app has something to show; for Purrtine it shows "Notifications" (notification categories are registered, `NotificationManager.swift:246-256`).
- A `simctl launch` brings the app forward with its state; `simctl terminate` first would lose the unsaved onboarding.
- The "Don’t Allow" label has a curly apostrophe (SKILL.md Drive).
- Never use More → Developer Tools → notification tools for proof (SKILL.md Rules).
