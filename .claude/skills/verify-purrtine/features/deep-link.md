# Deep links

The app has a router for `catcarecalendar://` links: `onOpenURL` parses the URL into a route and `NavigationRouter` moves the app
there (Home, Tasks with a filter, one task's Edit sheet, Whiskers, More, History, My Cats, a cat). The source never registers
the scheme with iOS (no URL type in the project, see the first step), so a link from outside the app may never reach it. This recipe records
exactly what happens, whatever it is. Not yet proved. See `README.md`.

## Sub-features

- `link-registration` the scheme is declared in the built app's Info.plist (`CFBundleURLTypes`). Source check: `Purrtine.xcodeproj/project.pbxproj` builds the plist from
  `GENERATE_INFOPLIST_FILE = YES` and `INFOPLIST_KEY_*` settings (:431, :470, …); there is no `INFOPLIST_FILE`, no `Info.plist` in the repo, and no key `CFBundleURLTypes` (a generated plist has no
  `INFOPLIST_KEY_` for URL types). The Info.plist of the Debug build in `~/Library/Caches/xcb/Purrtine/DerivedData` holds no URL types either (read 2026-11-30).
- `link-parse` `AppRoute(url:)` accepts only scheme `catcarecalendar` (any case) and reads the first **path** component (`Utilities/NavigationRouter.swift:135-178`): `home`, `tasks` (query `filter=` one of
  `all|overdue|today|upcoming|completed`, `Models/TaskManagementEnums.swift:23-28`), `task/<UUID>`, `assistant`, `settings`, `history` (query `taskId=<UUID>`), `cats`, `cats/<UUID>`. Anything else returns nil and nothing happens
  (`ContentView.swift:38-42`). Unit tests cover the parse only (`PurrtineTests/Utilities/NavigationRouterTests.swift`).
- `link-route` the router sets state (`NavigationRouter.swift:57-121`): `home` resets everything; `tasks` → Tasks tab, filter and list mode (`Views/Tasks/TaskManagementView.swift:62-67`); `task/<id>` → Tasks tab, then the
  Edit sheet (:52-56, :69-87); `assistant` → Whiskers tab; `settings` → More tab; `history` → More tab and History pushed, scoped when `taskId` is given (`Views/SettingsView.swift:58-63`, `Views/HistoryView.swift:19-22`); `cats` → More → My Cats (:58-60);
  `cats/<id>` → Home tab and `path.append(AppDestination.catDetail)`, but no `NavigationStack` in the app binds `router.path` (only `TaskAssistantView` has its own path, `Views/Tasks/TaskAssistantView.swift:17`), so the cat screen is not expected to open.
- `link-host-form` a URL written `catcarecalendar://tasks?filter=today` puts `tasks` in the **host**, the path is empty, and the parser returns `.home` (`NavigationRouter.swift:139-143`). Only the triple-slash form `catcarecalendar:///tasks?filter=today` routes as written (the unit tests use it).

## How to get to it (user POV)

- A user does not type these links: they come from another app, a web page, a QR code or a widget. The app ships no such source today (`grep -rn "catcarecalendar://" Purrtine` finds none). The only user-like way in on the simulator is
  `xcrun simctl openurl`.
- Launch flags such as `-launch-route` are out of scope (SKILL.md Rules).

## Driving it with axe

Preconditions:

- Onboarding is done (`onboarding.md`) with Daily Feeding and Refresh Water ticked; the app is on Home.
- `UDID=$(cat /tmp/verify-purrtine.lock/udid)`, `EV=$(cat /tmp/verify-purrtine.lock/evidence)`, `BUNDLE=com.berkecankizildemir.CatCareCalendar`.

Steps:

- **Registration.** `plutil -p "$(xcrun simctl get_app_container "$UDID" "$BUNDLE" app)/Info.plist" | grep -i -A6 URLTypes | tee "$EV/deep-link-urltypes.txt"`. No output = no URL type is registered. (Also
  `xcrun simctl listapps "$UDID" | grep -i -B2 -A6 CFBundleURLTypes`.) Write the result into `run.txt` (`urltypes=none` or the scheme list).
- **Open one link and record everything.** `vp ui | shasum > "$EV/deep-link-ui-before.txt"`, then
  `xcrun simctl openurl "$UDID" 'catcarecalendar:///tasks?filter=today' 2>&1 | tee "$EV/deep-link-openurl-tasks.txt"; echo "exit=${PIPESTATUS[0]}" | tee -a "$EV/deep-link-openurl-tasks.txt"`.
  Wait 2 s, `vp shot deep-link-tasks-today`, `vp tree deep-link-tasks-today`, and `vp ui | shasum` again. Record the exact error text and exit code, or the screen that came up.
  Expected if the scheme is not registered (estimate, read the output): a non-zero exit and a message like "The operation couldn't be completed. (OSStatus error -10814.)" or "Failed to open URL"; the tree and shasum do not change; the app stays on Home.
- **If the scheme is not registered (urltypes none and the open failed): this is an app finding, not a recipe failure.** The router, `onOpenURL` and `AppRoute` are dead code for any link from outside the app. Repeat the open once for each other family so the report names them all, each with its output file:
  `catcarecalendar:///task/AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE`, `catcarecalendar:///assistant`, `catcarecalendar:///history`, `catcarecalendar:///cats`, `catcarecalendar://tasks?filter=today` (host form). Expect the same error for all, and stop.
  Record `echo "feature=deep-link entry=openurl result=finding-scheme-not-registered" >> "$EV/run.txt"`. Suggested follow-up (not a recipe step): add `CFBundleURLTypes` with `catcarecalendar` (an `Info.plist` or `INFOPLIST_KEY` workaround) or delete the router.
- **If the scheme is registered (a later build): drive each route.** After each open read `vp ui`, `vp shot deep-link-<name>`, `vp tree deep-link-<name>`; start every case from Home (`vp tap --label Home --element-type RadioButton`, `BackButton` until the tab's root shows).
  Do the Tasks filter twice: **cold** (the Tasks tab never opened since launch) and **warm** (open Tasks once, return to Home). The filter is applied by an `onChange` of the router value (`TaskManagementView.swift:62-67`) and `onAppear` consumes only the task id and the add flag (:69-87), so a link that arrives before the Tasks tab was built may leave the filter unapplied; record what you see.
  - `catcarecalendar:///home`: Home tab, `home.view`. Run it once with My Cats open under More: `reset()` clears the push flags, so More is back at its root afterwards (`NavigationRouter.swift:27-36`).
  - `catcarecalendar:///tasks?filter=completed`: Tasks tab, `taskManagement.view`, no rows, text "No Tasks Found | Görev Bulunamadı" (nothing completed yet); `catcarecalendar:///tasks?filter=today`: `taskRow.Daily Feeding` and `taskRow.Refresh Water` listed; `?filter=overdue`: "No Tasks Found". The chips (`FilterChip`, no id) show the selection only by colour (`Views/Tasks/TaskFilterComponents.swift:6-33`): prove by rows, add a shot. `?filter=bogus` or no query: Tasks tab, filter cleared (`NavigationRouter.swift:67-71`).
  - `catcarecalendar:///task/<UUID>`: take a task id the way `notification-tap.md` does (title next to its id in the copied pending store, `vp reminders "Daily Feeding"`): Tasks tab and the Edit sheet with `taskEdit.titleField` value `Daily Feeding`, `taskEdit.cancelButton`. A random UUID: Tasks tab, no sheet.
  - `catcarecalendar:///assistant`: `taskAssistant.welcome` and `taskAssistant.startChatButton`.
  - `catcarecalendar:///settings`: `settings.view`.
  - `catcarecalendar:///history`: More tab with `history.view`, no scope header; with `?taskId=<UUID>`: the scoped header ("N completions | N tamamlanma", "Show All | Tümünü Göster") or `history.state.taskNoCompletions` when the task has none (`history.md`).
  - `catcarecalendar:///cats`: More tab with `cats.view` (`Views/Cat/CatsTabView.swift:101`). `catcarecalendar:///cats/11111111-2222-3333-4444-555555555555`: Home tab; expect no cat screen (see `link-route`); if one opens, that is a new finding. No cat id is visible on any user screen, so a real cat cannot be named.
  - Rejected: `catcarecalendar:///unknown`, `catcarecalendar:///task/not-a-uuid`: the screen does not change (shasum equal). A foreign scheme is parsed to nil as well, but `https://` URLs open Safari: do not test it.
  - Host form: `catcarecalendar://tasks?filter=today` goes to Home, not Tasks.
  Record `echo "feature=deep-link entry=openurl result=pass" >> "$EV/run.txt"` only when every route above did what its line says; otherwise `result=partial` with the routes that differed.

## Gotchas

- Missing id (follow-up): the Tasks filter chips (`FilterChip`, `Views/Tasks/TaskFilterComponents.swift:10`) have no id or selected state, so the selected filter cannot be read from the tree.
- Missing id (follow-up): the task-edit sheet and list rows exist (`taskEdit.titleField`, `taskRow.<title>`); the Tasks empty state text has no id (`Views/Tasks/TaskManagementView.swift:352-366`): match "No Tasks Found".
- `xcrun simctl openurl` needs a booted device; pass the UDID, never `booted` (SKILL.md Drive).
- When the open fails, `simctl` prints the error and exits non-zero; with `set -e` shells the next command never runs. Capture `$?` as shown.
- The URL must be quoted: `?` and `&` are shell characters.
- The router acts on the shared singleton (`NavigationRouter.shared`, `ContentView.swift:38-41`); a pending state left by one link (for example the filter of an unmounted Tasks tab) can show up on the next real visit to the tab. Reopen Home between cases and read `vp ui` before judging.
- This recipe is expected to end in "finding" until a URL type is added. Do not report it as a verified deep link on the strength of the unit tests.
