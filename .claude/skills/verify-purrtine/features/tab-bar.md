# Tab bar

The app has four tabs: Home, Tasks, Whiskers and More. On iOS 26 and later the bar floats (Liquid Glass) and collapses to a small pill while the
user scrolls down; before iOS 26 it is the standard bottom bar and never collapses. Each tab keeps its own screen stack and state when the user
switches away and back. The deployment target is iOS 18.4, so the older bar must be checked on an iOS 18.x runtime. Not yet proved. See `README.md`.

## Sub-features

- `tabs-four` the tabs and their order (`ContentView.swift:5-10`, `AppTab` raw values 0 to 3): Home | Ana Sayfa (SF Symbol `calendar`), Tasks | Görevler (`checklist`, `checklist.checked`
  while selected, :68-70, :118-120), Whiskers | Whiskers (`cat.circle.fill`), More | Daha Fazla (`gearshape.fill`) (`Resources/Localizable.xcstrings` keys `tab.home|tasks|assistant|more`).
- `tabs-roots` each tab's root: Home `home.view` (`Views/HomePageView.swift:43`), Tasks `taskManagement.view` (`Views/Tasks/TaskManagementView.swift:141`), Whiskers `taskAssistant.welcome` (the title text "How can I help? | Nasıl yardımcı olabilirim?",
  `Views/Tasks/TaskAssistantWelcomeView.swift:13`) with `taskAssistant.startChatButton`, More `settings.view` (`Views/SettingsView.swift:52`).
- `tabs-ios26` on iOS 26 and later `iOS26TabView` is used (`ContentView.swift:46-48,55-100`): `.tint(.blue)` (:95) and `.tabBarMinimizeBehavior(.onScrollDown)` (:96); the lists add bottom clearance for the floating bar
  and extend under it (`Views/Tasks/TaskListContentMarginsModifier.swift:4-13`, `TaskListBottomExtensionModifier.swift:4-12`). On iOS 27 the navigation bar also shrinks on scroll
  (`Views/Components/NavigationBarScrollMinimizationModifier.swift:12-21`, `#available(iOS 27.0)`).
- `tabs-legacy` below iOS 26 `legacyTabView` is used (`ContentView.swift:50,106-149`): the same four tabs and tint, no minimize behaviour, no extra clearance (the modifiers above return the content unchanged).
- `tabs-keep-state` a tab keeps its stack and state while another is selected: the `TabView` holds each root, and `NavigationStack` and `@State` live in it (`ContentView.swift:57-92`; `SKILL.md` "Tabs keep their stack").
- `tabs-programmatic` code can switch tabs: Home "View All | Tümünü Gör" selects Tasks with the filter All (`HomePageView.swift:130-132`, `goTo`) and the router does the rest (`deep-link.md`). A tab change plays a light haptic
  (`ContentView.swift:97-101`, `:146-148`; not observable).

## How to get to it (user POV)

- The bar is always at the bottom of the screen once onboarding is finished (`ContentView.swift:20-26`). Tap a tab. On iOS 26+ scroll a long screen (More) down to collapse the bar and up to restore it.

## Driving it with axe

Preconditions:

- Onboarding is done (`onboarding.md`) with Daily Feeding and Refresh Water ticked; the app is on Home.
- `UDID=$(cat /tmp/verify-purrtine.lock/udid)`, `EV=$(cat /tmp/verify-purrtine.lock/evidence)`.
- **Two runs, two runtimes.** `xcrun simctl list runtimes` on this Mac (2026-11-30) lists iOS **18.5** and iOS **27.0** only; there is no 26.x runtime, so `vp start --os 26.5` (still named in `SKILL.md` Device choice) stops with
  `vp: error: no iOS 26.5 simulator runtime on this Mac` (`scripts/vp.sh`, cmd_start). That is a skill gap, not an app failure.
  - Run A, default: `vp start` (iOS 27.0, takes the `iOS26TabView` path since 27 ≥ 26). Covers `tabs-four`, `tabs-roots`, `tabs-ios26`, `tabs-keep-state`, `tabs-programmatic`.
  - Run B, iOS 18.5: `vp start --os 18.5`, `vp build`, `vp install`, `vp launch`, `vp doctor`. `vp.sh` accepts it: `--os` only has to match `^[0-9]+\.[0-9]+$` and a runtime `SimRuntime.iOS-18-5` must exist
    (`scripts/vp.sh`, cmd_start; the usage comment "27.0|26.5" is only text), it hands the version on as `SLIM_SIM_OS` to `Scripts/slim-sim.sh clone` and later as `XCB_OS` to `Scripts/xcb.sh build` with `XCB_SIMULATOR=<clone name>` so the
    build finds the clone by name on that runtime (`xcb.sh` `simulator_udid`). The first `start` on 18.5 creates the pristine template `iPhone 12 slim tmpl (Purrtine)` for 18.5 and slims it
    (`Scripts/slim-sim.sh` `ensure_template_locked`, about a minute extra; today only a TriQ template exists on 18.5). Confirm the OS afterwards: `$EV/run.txt` says `os=18.5`, and
    `xcrun simctl list devices | grep "$UDID"` sits under `-- iOS 18.5 --`. Possible gaps to report, not to fix here: `simslim` was measured on 26.5 (a drift WARN from `vp doctor`), a slimming failure on 18.5, or the build for an old runtime.
- On iOS 18.5 the tab item type may not be `RadioButton`. Read `vp ui` first and use the type it shows (estimate: `Button`, `Tab` or `RadioButton`); the label still works. Coordinates for the last resort, estimate for iPhone 12 (390 × 844 points):
  y about 815, x about 49, 146, 244, 341 for the four items of the standard bar. On iOS 27 the floating bar has other x values; read the frames in `vp ui`.

Steps (both runs; run-specific lines say so):

- **The four tabs.** `vp ui` lists four tab items labelled Home, Tasks, Whiskers, More (Turkish Ana Sayfa, Görevler, Whiskers, Daha Fazla), Home selected (how selection shows in the tree is not proved; compare the shots). `vp shot tabs-home`, `vp tree tabs-home`.
  Assert `home.view` in the tree.
- **Each root.** For each tab: `vp tap --label Tasks --element-type RadioButton` (then Whiskers, More; type per the note above). Assert `taskManagement.view`, then `taskAssistant.welcome` and `taskAssistant.startChatButton`, then `settings.view`.
  Take `vp shot tabs-tasks`, `tabs-whiskers`, `tabs-more` and the matching `vp tree`. While Tasks is selected its item reads `checklist.checked` in the id column and `checklist` otherwise (SF Symbol ids; estimate, read `vp ui`).
- **Whiskers chat hides the bar.** On Whiskers `vp tap --id taskAssistant.startChatButton`: the chat pushes with the bar hidden (`TaskAssistantChatView.swift:57`, `.toolbarVisibility(.hidden, for: .tabBar)`) and the consent sheet shows (`whiskers.md`); decline it, then `vp ui` lists no tab items.
  `vp tap --id taskAssistant.endChatButton` brings the bar back. (Skip the consent answer if the run has other plans: a declined answer is stored.)
- **State is kept: More.** Tab More, `vp tap --id settings.appSettings.row` (the Settings screen with `settings.notifications.row`). `vp tap --label Home --element-type RadioButton`, then `vp tap --label More --element-type RadioButton`: `vp ui` still lists
  `settings.notifications.row` and a `BackButton`, not `settings.view` (the same behaviour as `SKILL.md` Gotchas). `vp tap --id BackButton` returns to `settings.view`.
- **State is kept: Tasks.** Tab Tasks, `vp tap --id taskManagement.viewModeButton`: `taskManagement.calendar` is listed. Switch to Home and back: `taskManagement.calendar` is still listed (not `taskManagement.list`). Toggle back with the same button. `vp shot tabs-keep-state`.
- **Programmatic switch.** On Home `vp tap --label "View All" --element-type Button` (Turkish `Tümünü Gör`; no id): Tasks is selected and `taskManagement.view` shows. Then Home again.
- **Run A only: collapse on scroll.** Tab More (a long list). `axe swipe --start-x 195 --start-y 650 --end-x 195 --end-y 250 --duration 0.4 --udid $UDID`, wait 1 s, `vp shot tabs-minimized` and `vp ui`: the bar is the collapsed pill
  (fewer or smaller tab items, estimate; compare `tabs-more` and `tabs-minimized`). Swipe back down (`--start-y 250 --end-y 650`): the full bar returns (`tabs-restored`). On Home and Tasks the content may be too short to scroll:
  the bar must then stay, and a run that cannot scroll Home or Tasks says so. Not proved: how axe lists the collapsed pill; fall back to the shots. Also note the iOS 27 navigation bar shrinking in the same shots.
- **Run B only: no collapse.** The same swipe on More: the bar stays complete (`tabs-legacy-scroll`); the bar is the standard bottom bar, not the floating one (shot comparison with run A).
  The lists reach the bar without the floating bar's bottom gap: scroll Tasks to the end with at least 3 tasks and compare with run A (optional).
- **Run B: tab taps work.** Repeat "Each root" and both "State is kept" steps; they must give the same results as run A (`tabs-legacy`).
- **Optional: tap the selected tab again.** Tap the selected tab with a pushed screen (More → Settings): record whether the stack pops to the root (iOS standard behaviour; not proved for this app).
- **Record.** `echo "feature=tab-bar entry=ios27-floating result=pass" >> "$EV/run.txt"` in run A and `entry=ios18-legacy` in run B (add `result=partial` with the steps that could not run).

## Gotchas

- Missing id (follow-up): the four tab items carry no app-owned id (SwiftUI `Tab` items: the SF Symbol name serves as id); the Home "View All" button has none (`Views/HomePageView.swift:129`).
- Missing id (follow-up): Whiskers' root is identified only by the title text (`taskAssistant.welcome`, `Views/Tasks/TaskAssistantWelcomeView.swift:13`); the Tasks filter chips have none (`deep-link.md`).
- iOS 26 and 27 share one code path here (`#available(iOS 26, *)`); this Mac has no 26.x runtime, so "iOS 26" is covered by 27.0 only. Say that in the report.
- The tab bar item type on 18.5 is not recorded in this skill; if `--element-type RadioButton` finds nothing, read `vp ui` and note the real type under Gotchas in the run's report.
- The floating bar sits above the content: a tap near the bottom of a list on iOS 26+ can hit the bar. Scroll first, and read frames in `vp ui`.
- A tab keeps its stack, so a recipe that starts "from More" must first tap `BackButton` until `settings.view` shows (`SKILL.md`).
- A run on 18.5 needs a free verify slot like any other (`SLIM_SIM_MAX`, default 2) and about a minute more on its first start. `vp cleanup` deletes its clone; the new 18.5 template stays.
- Never use `xcrun simctl shutdown all`; use the run's UDID only (`SKILL.md` Rules).
