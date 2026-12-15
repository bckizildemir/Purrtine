# Assistant voice input

In the Whiskers chat, the microphone button next to the message field starts dictation: the app asks the user for speech recognition and
microphone access, then listens and puts the recognised words in the message field. A user who refuses gets a chat message that says what is
missing. The simulator has no real microphone input for this flow, so no transcript is expected; the recipe proves the permission alerts,
the refusal message and the recording state. The welcome screen's quick-action chips are covered here only where `whiskers.md` has nothing.
Not yet proved. See `README.md`.

## Sub-features

- `voice-mic` the mic button in the chat composer: `taskAssistant.micButton`, label "Start voice input | Sesli giriş başlat"
  (`Views/Tasks/TaskAssistantChatView.swift:392-405`). It shows while the message field is empty and nothing is processing; it is disabled while `isProcessing` (:403).
- `voice-alerts` the tap runs `TaskAssistantViewModel.startDictation()` (`Models/TaskAssistantViewModel.swift:702-735`), which asks `SpeechRecognitionService.requestPermissions()`:
  speech recognition first, then the microphone, one system alert each (`Utilities/SpeechRecognitionService.swift:15-24`). A refused speech alert ends the flow
  there (`guard speechStatus == .authorized`), so the microphone alert is never shown. Alert texts come from the Info.plist keys: microphone "Used to capture your voice for the task assistant. |
  Görev asistanı için sesinizi kaydetmek amacıyla kullanılır." and speech "Used to understand voice commands for completing your cat care tasks. | Kedi bakım görevlerinizi tamamlamaya yönelik sesli komutları anlamak için kullanılır."
  (`Resources/InfoPlist.xcstrings:58,75`; the project's `INFOPLIST_KEY_NSMicrophoneUsageDescription`, `INFOPLIST_KEY_NSSpeechRecognitionUsageDescription`).
- `voice-denied` either alert answered "Don’t Allow | İzin Verme": the chat adds one assistant bubble "Microphone or speech recognition access is required for voice input. Enable it in Settings. |
  Sesli giriş için mikrofon veya konuşma tanıma iznine ihtiyaç var. Ayarlar'dan etkinleştir." (`TaskAssistantViewModel.swift:709-715`, `task.assistant.voice_permission_denied`).
  Nothing else changes; no cloud call is made.
- `voice-recording` both allowed and the recogniser and audio engine start: `isRecording` is true (`TaskAssistantViewModel.swift:733`), the field's placeholder reads "Listening… | Dinliyorum…"
  (`TaskAssistantChatView.swift:323-326`), and the mic button is replaced by `taskAssistant.stopButton`, label "Stop recording | Kaydı durdur" (:379-391; shown while the draft is empty).
- `voice-stop` the stop button ends it (`stopDictation()`, `TaskAssistantViewModel.swift:739-743`); the mic button returns and no "voice unavailable" bubble appears, because a deliberate stop is ignored by the failure callback (:727-731).
- `voice-unavailable` the recogniser, audio session or engine cannot start, or the recognition fails (for example no speech heard): one bubble "Voice input is unavailable right now. You can continue by typing your request. |
  Sesli giriş şu anda kullanılamıyor. İsteğini yazarak devam edebilirsin." (`TaskAssistantViewModel.swift:745-752`, `SpeechRecognitionService.swift:27-80`, `SpeechRecognitionServiceError`).
- `voice-chips` quick-action chips `taskAssistant.quickAction.<task title>` (label "Mark <title> done | <title> tamamlandı olarak işaretle", `Views/Tasks/TaskAssistantEmptyStateView.swift:49-61`) show on the welcome screen **and**
  inside the chat's empty state (`TaskAssistantChatView.swift:123-128`), at most 3, only for tasks due today or overdue, soonest first (`Models/TaskAssistantQuickActionBuilder.swift:4-24`).

## How to get to it (user POV)

- Whiskers tab (`RadioButton` label `Whiskers`) → "Start Chat | Sohbeti Başlat" (`taskAssistant.startChatButton`) → the first time, the consent sheet "AI-Assisted Understanding" (decline it, see `whiskers.md`) → the chat
  with the composer at the bottom: message field `taskAssistant.input` and the mic at its right.

## Driving it with axe

Preconditions:

- A run is open and onboarding is done with Daily Feeding and Refresh Water ticked (`onboarding.md`). Data only from user screens. Notification permission does not matter.
- Cloud: leave the consent **declined** and send nothing. Dictation never sends by itself; this recipe never taps Send, so it makes no cloud request.
- One permission branch per fresh device: the system remembers the answer. Run **Deny** on one run and **Allow** on another (`vp start` again), or try `xcrun simctl privacy "$UDID" reset all "$BUNDLE"` between the branches and read `vp ui`:
  if the alert appears again the reset worked (not proved for speech recognition; if it does not, use a second run).
- `UDID=$(cat /tmp/verify-purrtine.lock/udid)`, `EV=$(cat /tmp/verify-purrtine.lock/evidence)`, `BUNDLE=com.berkecankizildemir.CatCareCalendar`.

Steps:

- **Welcome and chips.** `vp tap --label Whiskers --element-type RadioButton`. `vp ui` holds `taskAssistant.welcome`, `taskAssistant.startChatButton`, `taskAssistant.quickAction.Daily Feeding`, `taskAssistant.quickAction.Refresh Water` (see `whiskers.md`).
  `vp shot voice-welcome`. Chip tap (not in `whiskers.md`): `vp tap --once --id taskAssistant.quickAction.Daily Feeding`: the chat opens with the consent sheet over it; decline it (below), and the chat shows the user bubble and a confirmation card
  for Daily Feeding (`TaskAssistantView.swift:67-71`, `viewModel.chooseSuggestion`); `vp tap --id taskAssistant.cancelConfirmationButton` cancels it with no completion (check the Tasks tab row still reads `Pending`). Then `vp tap --id taskAssistant.endChatButton`.
  Chip rules: only these two starter tasks are due today, so two chips; after completing a task its chip is gone (`TaskAssistantQuickActionBuilder.swift:9-15`).
- **Open the chat and decline consent.** `vp tap --id taskAssistant.startChatButton`. The consent sheet opens (`taskAssistant.cloudConsent` on both buttons, so `--id` is ambiguous). Decline with `axe tap --label "Don't Allow" --tap-style physical --udid $UDID` (straight apostrophe on this build; Turkish `İzin Verme`),
  or by coordinates from `vp ui` (about (150,756), Turkish (142,756), estimate). Read `vp ui`: the sheet is gone, `taskAssistant.input` and `taskAssistant.micButton` are listed, and so are the chat's empty-state chips (`taskAssistant.emptyState` and the same `taskAssistant.quickAction.<title>` ids; the welcome screen's copies sit under the pushed chat and may not be in the tree). `vp shot voice-chat`, `vp tree voice-chat`.
- **Mic, first alert.** `vp tap --once --id taskAssistant.micButton`. The tree holds a SpringBoard `Sheet`: speech recognition (title like `“Purrtine” Would Like to Access Speech Recognition`, button `Don’t Allow` and an accept button that reads `OK`
  or `Allow`; Turkish `İzin Verme`, `Tamam`) with the Info.plist text above. Exact title and buttons are estimates: read `vp ui` and write them into the report. `vp shot voice-speech-alert`.
- **Branch Deny.** `vp tap --label "Don’t Allow" --element-type Button` (curly apostrophe; if the sheet stays, `axe tap -x X -y Y --tap-style physical --udid $UDID` on the button's frame centre from `vp ui`; SKILL.md Gotchas).
  `vp ui` lists a message bubble with the denied text (quote it exactly from the tree and compare with the EN or TR sentence in `voice-denied`) and the micButton again (no stop button, placeholder still "Message Whiskers… | Whiskers'a yaz…").
  No microphone alert appeared. `vp shot voice-denied`, `vp tree voice-denied`. Tap the mic again: no system alert (the answer is final) and a second identical bubble. Optional, not proved: allow speech but refuse the microphone gives the same bubble.
- **Branch Allow.** Accept the speech alert (`OK | Tamam`, by label or frame, then check the sheet is gone). A second SpringBoard `Sheet` asks for the microphone (title like `“Purrtine” Would Like to Access the Microphone`): accept it too. `vp shot voice-mic-alert`. Then read `vp ui` right away. One of two outcomes, record which:
  - `voice-recording`: `taskAssistant.stopButton` is listed (label "Stop recording | Kaydı durdur"), `taskAssistant.micButton` is not, and the field's placeholder reads "Listening… | Dinliyorum…". `vp shot voice-recording`, `vp tree voice-recording`.
    Stop at once: `vp tap --once --id taskAssistant.stopButton`; `vp ui` lists `taskAssistant.micButton` again and **no** "Voice input is unavailable" bubble. Do not let it run: a recording with no speech can end by itself in an error and post the unavailable bubble.
  - `voice-unavailable`: no stop button; a bubble with the unavailable text instead (quote it). Report the cause if the log shows it (not needed). This is the app's designed answer to a recogniser or audio route the simulator cannot give, not a failure of the recipe.
- **Transcript.** None is expected: the flow has no audio to recognise. If the field shows words anyway (the simulator can route the Mac's microphone), record them as incidental and do not assert on them or tap Send. If words appear, the stop button is replaced by the send button (`TaskAssistantChatView.swift:368-379`); clear the field before leaving.
- **Leave clean.** `vp tap --id taskAssistant.endChatButton`; this calls `stopDictation()` and clears the chat (`TaskAssistantViewModel.swift:238-248`).
- **Record.** `echo "feature=assistant-voice entry=mic-deny result=pass" >> "$EV/run.txt"` and, for the other run, `entry=mic-allow` with `result=pass` (recording or unavailable stated in the report) or `result=partial`; `entry=quick-action-chip` for the chip steps.

## Gotchas

- Missing id (follow-up): chat message bubbles have no id (`Views/Tasks/TaskAssistantMessageBubbleView.swift:3`): read the text from `vp ui`.
- Missing id (follow-up): the consent sheet's two buttons share `taskAssistant.cloudConsent` (`whiskers.md`); tap by label or coordinates.
- The system alerts are SpringBoard elements; a tap on them can report a change that did not happen (SKILL.md Gotchas). Read `vp ui` after every tap on an alert.
- The speech alert comes first, always. If only a microphone alert shows, the speech answer was already given (an earlier run on the same device).
- Slim profile: the `siri` category stays on (corespeechd, speech recognition); `simslim` lists `siri` as "speech features" (`Scripts/simslim-profile.json`). If a branch shows no alert at all and no bubble, run `vp doctor` and check `slim=ok`.
- A speech recogniser can be unavailable in the Turkish pass or without network: the unavailable bubble is then the expected result. Run the Deny branch in Turkish to check the Turkish sentence; ids do not change.
- Leaving the chat tab view by switching tabs keeps the chat; the X (`taskAssistant.endChatButton`) clears it. `onDisappear` stops dictation (`TaskAssistantChatView.swift:82-85`).
- `taskAssistant.input` is shared by the composer field and its send button in the tree (`whiskers.md`): narrow with `--element-type TextField` when you type.
