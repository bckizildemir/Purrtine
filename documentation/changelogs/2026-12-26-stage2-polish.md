# 2026-12-26: stage 2 polish (#125, #127, #129, #130)

- Home cards and task rows use the system's grouped colors instead of glass. Home cards, "View All" and
  Welcome's button shrink slightly when pressed (not under Reduce Motion).
- Onboarding steps drift 24 pt and fade; the end of onboarding crossfades into the app.
- Chat bubbles grow in from their sender's side; all chat motion respects Reduce Motion.
- Typing dots and the dictation waveform stand still under Reduce Motion.
- No haptic on tab changes; Home navigation uses the selection haptic.
- Remaining hand-typed animation curves use the `Motion` tokens (calendar and the notification bell excepted).

- Empty calendar, "no tasks on this date" and the Whiskers chat empty state show a line-art cat drawn in code. It blinks; its tail sways in the chat only. Still under Reduce Motion and while the app is not active. (#128)
