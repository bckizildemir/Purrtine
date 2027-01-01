#!/usr/bin/env bash
# vp.sh - one verify-purrtine run: a fresh simulator, the real app, evidence that survives.
#
# Subcommands (run from the repo root, in this order):
#   start [--device NAME] [--os 27.0|26.5] [--lang en|tr]
#                                         take the verify lock and a slot, clone the slim
#                                         template (Scripts/slim-sim.sh), boot the clone
#   build                                 Scripts/xcb.sh build against that device, copy the .app
#   hold                                  optional: take the machine-wide xcb lock for the drive (see below)
#   install                               install the copied .app on the device
#   launch                                launch the app with NO launch arguments
#   doctor                                read-only: is this run worth driving?
#   shot NAME                             screenshot -> evidence/NN-NAME.png
#   tree NAME                             accessibility tree -> evidence/NN-NAME.json
#   ui                                    compact tree: type | label | id | value | frame
#   tap [--once] AXE-TAP-ARGS...          axe tap (physical style); waits up to 8 s for a change, then taps
#                                         once more unless --once (use --once on taps that save data)
#   reminders [TITLE...]                  pending local notifications -> evidence; requests per title
#   memory                                physical footprint of the device's processes
#   expect NAME --has TEXT [--missing TEXT]
#                                         record one check read from the app's tree (PASS or FAIL)
#   mark NAME pass|fail|blocked [NOTE]    record one check that only an eye can judge
#   finish                                write and sign the evidence package; run it before cleanup
#   revive                                boot the device again after another session shut it down
#   cleanup                               delete the device, drop the lock, keep the evidence
#   status                                print the run state
#
# State lives in the lock directory, so every Bash call (a new shell) finds the same run.
#
# The device: a SimSlim clone of the project's pristine slim template, "iPhone 12 slim tmpl
# (Purrtine)" (profile in Scripts/simslim-profile.json), so every run starts as a brand-new user
# on a slim simulator. Clones take a machine-wide slot first (SLIM_SIM_MAX, default 2, shared
# with TriQ's verify-triq), so a TriQ run and this one can drive at the same time.
#
# Optional hold (off by default; owner decision 2026-10-28): Scripts/xcb.sh never shuts down a
# simulator it did not boot, and slim clones let two runs drive at once. Use `hold` only when the
# owner asks, or with an old xcb.sh that shuts down other simulators.
# While `hold` is in force, xcb runs from other sessions wait for the lock, exactly as they
# wait for a build. A watcher process owns the lock; it lets go when cleanup removes the
# verify lock, or after VP_HOLD_MAX seconds (default 1800), whichever comes first. The hold depends on xcb's lock
# format (pid + owner files in $XCB_LOCK_DIR): change Scripts/xcb.sh's lock and this file together.
#
# TriQ runs the same kind of skill (verify-triq, /tmp/verify-triq.lock). Its runs and ours share
# the xcb lock and the verify slots; neither waits for the other's verify lock.

set -euo pipefail

LOCK_DIR="${VP_LOCK_DIR:-/tmp/verify-purrtine.lock}"
REPO_ROOT="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
cd "$REPO_ROOT"  # the build must come from this checkout, wherever the script was called
SLIM_SIM="$REPO_ROOT/Scripts/slim-sim.sh"
SLIM_PROFILE="$REPO_ROOT/Scripts/simslim-profile.json"
LOCK_TIMEOUT="${VP_LOCK_TIMEOUT:-3600}"
STALE_MINUTES="${VP_STALE_MINUTES:-45}"
DEFAULT_OS="${VP_OS:-27.0}"
DEFAULT_DEVICE="${VP_DEVICE:-iPhone 12}"
BUNDLE_ID="com.berkecankizildemir.CatCareCalendar"
EVIDENCE_ROOT="$HOME/verify-evidence/purrtine"
DEVICE_PREFIX="verify-purrtine-"
XCB_LOCK_DIR="${XCB_CACHE_ROOT:-$HOME/Library/Caches/xcb}/build.lock"
HOLD_MAX="${VP_HOLD_MAX:-1800}"

fail() { printf 'vp: error: %s\n' "$*" >&2; exit 1; }
say() { printf 'vp: %s\n' "$*"; }

# shellcheck source=/dev/null
source "$REPO_ROOT/Scripts/evidence-run.sh"

state() { cat "$LOCK_DIR/$1" 2>/dev/null || true; }
need_run() {
  [[ -d "$LOCK_DIR" ]] || fail "no run in progress (run: vp.sh start)"
  [[ -n "$(state udid)" ]] || fail "lock exists but holds no device; run vp.sh cleanup"
  touch "$LOCK_DIR/heartbeat"
}

device_exists() {
  xcrun simctl list devices -j | /usr/bin/python3 -c '
import json, sys
udid = sys.argv[1]
for entries in json.load(sys.stdin)["devices"].values():
    for d in entries:
        if d["udid"] == udid:
            sys.exit(0)
sys.exit(1)' "$1"
}

device_state() {
  xcrun simctl list devices -j | /usr/bin/python3 -c '
import json, sys
udid = sys.argv[1]
for entries in json.load(sys.stdin)["devices"].values():
    for d in entries:
        if d["udid"] == udid:
            print(d["state"]); sys.exit(0)
print("missing")' "$1"
}

# A lock is stale when its device is gone, or nobody touched it for STALE_MINUTES.
lock_is_stale() {
  local udid; udid="$(state udid)"
  if [[ -n "$udid" ]] && ! device_exists "$udid"; then return 0; fi
  if [[ -n "$(find "$LOCK_DIR/heartbeat" -mmin +"$STALE_MINUTES" 2>/dev/null)" ]]; then return 0; fi
  if [[ ! -f "$LOCK_DIR/heartbeat" && -n "$(find "$LOCK_DIR" -maxdepth 0 -mmin +2 2>/dev/null)" ]]; then
    return 0
  fi
  return 1
}

remove_stale_lock() {
  local udid name; udid="$(state udid)"; name="$(state device_name)"
  say "removing stale lock: $(state owner)"
  if [[ -n "$udid" && "$name" == "$DEVICE_PREFIX"* ]]; then
    "$SLIM_SIM" release "$udid" || true
  fi
  rm -rf "$LOCK_DIR"
}

acquire_lock() {
  local waited=0
  until mkdir "$LOCK_DIR" 2>/dev/null; do
    if lock_is_stale; then remove_stale_lock; continue; fi
    if (( waited % 60 == 0 )); then
      say "waiting for the verify lock (${waited}s) - held by: $(state owner)"
    fi
    (( waited < LOCK_TIMEOUT )) || fail "gave up on the verify lock after ${LOCK_TIMEOUT}s"
    sleep 15
    waited=$((waited + 15))
  done
  touch "$LOCK_DIR/heartbeat"
}

# Other booted simulators (not this run's device): warn only. The run never shuts down a
# device it did not create (owner decision 2026-10-14).
warn_other_booted() {
  local mine="${1:-}" others
  others="$(xcrun simctl list devices booted 2>/dev/null | grep -E '\(Booted\)' | grep -v -F "${mine:-@@none@@}" || true)"
  if [[ -n "$others" ]]; then
    say "WARN another simulator is booted (not touched by this run):"
    printf '%s\n' "$others" | sed 's/^ */vp:   /'
  fi
}

hold_alive() {
  local w; w="$(state hold_pid)"
  [[ -n "$w" ]] && kill -0 "$w" 2>/dev/null
}

next_evidence_name() {
  local dir="$1" name="$2" n
  # Every evidence file counts (png, json, plist), run.txt and the package files do not, so numbers never repeat.
  n=$(find "$dir" -maxdepth 1 -type f -name '[0-9]*-*' | wc -l | tr -d ' ')
  printf '%s/%02d-%s' "$dir" $((n + 1)) "$name"
}

cmd_start() {
  local device="$DEFAULT_DEVICE" os="$DEFAULT_OS" lang="en"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --device) device="${2:?}"; shift 2 ;;
      --os) os="${2:?}"; shift 2 ;;
      --lang) lang="${2:?}"; shift 2 ;;
      *) fail "unknown option: $1" ;;
    esac
  done
  [[ "$lang" == en || "$lang" == tr ]] || fail "--lang takes en or tr"
  [[ "$os" =~ ^[0-9]+\.[0-9]+$ ]] || fail "--os takes a version such as 27.0 or 26.5"
  local runtime_id="com.apple.CoreSimulator.SimRuntime.iOS-${os//./-}"
  # Read the list first: under pipefail, `simctl | grep -q` can fail when grep stops reading early.
  local runtimes; runtimes="$(xcrun simctl list runtimes)"
  [[ "$runtimes" == *"$runtime_id"* ]] || fail "no iOS $os simulator runtime on this Mac"
  acquire_lock
  # Any failure from here on would leave a lock and a slot that block the next start; undo the
  # half-made run instead.
  trap 'rc=$?; if [[ $rc -ne 0 ]]; then echo "vp: start failed (exit $rc); cleaning up" >&2; cmd_cleanup >&2; fi' EXIT

  local run_id evidence name udid
  run_id="$(date '+%H%M%S')-$(printf '%04x' $((RANDOM)))"
  evidence="$EVIDENCE_ROOT/$(date '+%Y-%m-%d')-$run_id"
  name="$DEVICE_PREFIX$run_id"
  mkdir -p "$evidence"
  evidence_started
  echo "$run_id" > "$LOCK_DIR/run_id"
  echo "$evidence" > "$LOCK_DIR/evidence"
  echo "$name" > "$LOCK_DIR/device_name"
  echo "$lang" > "$LOCK_DIR/lang"
  echo "$os" > "$LOCK_DIR/os"
  printf 'run %s, device %s (%s, iOS %s), lang %s, repo %s, since %s\n' "$run_id" "$name" "$device" "$os" "$lang" \
    "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" "$(date '+%Y-%m-%d %H:%M:%S')" > "$LOCK_DIR/owner"

  warn_other_booted
  # A clone of the pristine slim template: no app, no data, the project's SimSlim profile.
  # It waits for a free verify slot (SLIM_SIM_MAX, default 2, shared with TriQ).
  # The wait can last up to SLIM_SIM_SLOT_TIMEOUT (3600 s), longer than the stale threshold, so
  # keep this run's heartbeat fresh meanwhile. The loop ends with this shell or the lock.
  touch "$LOCK_DIR/heartbeat"
  ( while kill -0 $$ 2>/dev/null && [[ -d "$LOCK_DIR" ]]; do touch "$LOCK_DIR/heartbeat" 2>/dev/null; sleep 60; done ) \
    </dev/null >/dev/null 2>&1 &
  local clone_beat=$!
  udid="$(SLIM_SIM_DEVICE="$device" SLIM_SIM_OS="$os" "$SLIM_SIM" clone "$name" "$LOCK_DIR")" \
    || { kill "$clone_beat" 2>/dev/null; fail "Scripts/slim-sim.sh clone failed"; }
  kill "$clone_beat" 2>/dev/null || true
  echo "$udid" > "$LOCK_DIR/udid"
  say "cloned $name ($device, iOS $os, slim) $udid"
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" >/dev/null
  # A fresh device copies the Mac's languages (seen 2026-10-14: en-TR, tr-TR), so set the
  # system language of this device explicitly for both languages. The app gets no test flag.
  local languages=en-US locale=en_US
  [[ "$lang" == tr ]] && { languages=tr-TR; locale=tr_TR; }
  xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array "$languages"
  xcrun simctl spawn "$udid" defaults write -g AppleLocale -string "$locale"
  xcrun simctl shutdown "$udid"
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" >/dev/null
  say "device language $languages, locale $locale (rebooted)"
  local slim=ok
  simslim verify "$udid" --profile "$SLIM_PROFILE" >/dev/null 2>&1 || { slim=drift; say "WARN the clone does not match $SLIM_PROFILE (simslim verify $udid)"; }
  {
    echo "run_id=$run_id"; echo "udid=$udid"; echo "device=$device"; echo "os=$os"; echo "lang=$lang"
    echo "slim=$slim profile=$(tr -d ' \n' < "$SLIM_PROFILE")"
    echo "git_rev=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
    echo "started=$(date '+%Y-%m-%d %H:%M:%S')"
  } > "$evidence/run.txt"
  touch "$LOCK_DIR/heartbeat"
  trap - EXIT
  say "booted. UDID=$udid"
  say "evidence $evidence"
}

cmd_build() {
  need_run
  local name log out app
  name="$(state device_name)"
  out="$LOCK_DIR/build.out"
  # The build can wait up to an hour for the machine-wide build lock; keep our verify
  # lock fresh meanwhile so no other run declares it stale.
  ( while [[ -d "$LOCK_DIR" ]]; do touch "$LOCK_DIR/heartbeat" 2>/dev/null; sleep 60; done ) \
    </dev/null >/dev/null 2>&1 &
  local beat=$! status=0
  # A killed parent must not leave the heartbeat loop running.
  trap 'kill "$beat" 2>/dev/null' EXIT
  trap 'kill "$beat" 2>/dev/null; exit 130' INT
  trap 'kill "$beat" 2>/dev/null; exit 143' TERM
  evidence_before_build
  # Build against this run's own device, so the build never names a shared simulator.
  set +e
  # xcb finds the device by name on one runtime, so give it this run's iOS version too.
  XCB_SIMULATOR="$name" XCB_OS="$(state os)" Scripts/xcb.sh build 2>&1 | tee "$out"
  status="${PIPESTATUS[0]}"
  set -e
  { kill "$beat"; wait "$beat"; } 2>/dev/null || true
  trap - EXIT INT TERM
  [[ "$status" -eq 0 ]] || fail "build failed (see $out)"
  # xcb prints the first .app it finds, which can be PurrtineUITests-Runner.app;
  # take the app itself from the same products folder.
  app="$(dirname "$(sed -n 's/^xcb: app //p' "$out")")/Purrtine.app"
  log="$(sed -n 's/^xcb: log //p' "$out")"
  [[ -d "$app" ]] || fail "no Purrtine.app next to the path xcb printed"
  rm -rf "$LOCK_DIR/app"; mkdir -p "$LOCK_DIR/app"
  cp -R "$app" "$LOCK_DIR/app/"
  # DerivedData is shared by every worktree. A build that started after ours could have
  # replaced the .app before the copy; its log would be newer than ours.
  if [[ -n "$(find "$(dirname "$log")" -name '*.log' -newer "$log" 2>/dev/null)" ]]; then
    fail "another Purrtine build ran after ours; run vp.sh build again"
  fi
  evidence_after_build
  touch "$LOCK_DIR/heartbeat"
  say "app copied to $LOCK_DIR/app/$(basename "$app")"
}

cmd_hold() {
  need_run
  if [[ -f "$LOCK_DIR/hold_pid" ]] && kill -0 "$(cat "$LOCK_DIR/hold_pid")" 2>/dev/null; then
    say "already holding the xcb lock (watcher PID $(cat "$LOCK_DIR/hold_pid"))"; return 0
  fi
  local waited=0 holder
  until mkdir "$XCB_LOCK_DIR" 2>/dev/null; do
    holder="$(cat "$XCB_LOCK_DIR/pid" 2>/dev/null || true)"
    if [[ -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then rm -rf "$XCB_LOCK_DIR"; continue; fi
    if (( waited % 60 == 0 )); then
      say "waiting for the xcb lock (${waited}s) - held by: $(cat "$XCB_LOCK_DIR/owner" 2>/dev/null || echo unknown)"
    fi
    (( waited < LOCK_TIMEOUT )) || fail "gave up on the xcb lock after ${LOCK_TIMEOUT}s"
    touch "$LOCK_DIR/heartbeat"
    sleep 5; waited=$((waited + 5))
  done
  # The watcher outlives this shell; xcb treats a live PID as a live holder.
  nohup /bin/bash -c '
    lock="$1"; xcb="$2"; max="$3"; start=$SECONDS
    while [[ -d "$lock" ]] && (( SECONDS - start < max )); do touch "$lock/heartbeat" 2>/dev/null; sleep 5; done
    [[ "$(cat "$xcb/pid" 2>/dev/null)" == "$$" ]] && rm -rf "$xcb"
  ' vp-hold "$LOCK_DIR" "$XCB_LOCK_DIR" "$HOLD_MAX" >/dev/null 2>&1 &
  local watcher=$!
  echo "$watcher" > "$XCB_LOCK_DIR/pid"
  printf 'Purrtine verify-purrtine drive, run %s (PID %s, since %s, max %ss)\n' \
    "$(state run_id)" "$watcher" "$(date '+%H:%M:%S')" "$HOLD_MAX" > "$XCB_LOCK_DIR/owner"
  echo "$watcher" > "$LOCK_DIR/hold_pid"
  say "holding the xcb lock (watcher PID $watcher, max ${HOLD_MAX}s)"
}

release_hold() {
  local watcher; watcher="$(cat "$LOCK_DIR/hold_pid" 2>/dev/null || true)"
  [[ -n "$watcher" ]] || return 0
  if [[ "$(cat "$XCB_LOCK_DIR/pid" 2>/dev/null)" == "$watcher" ]]; then rm -rf "$XCB_LOCK_DIR"; fi
  kill "$watcher" 2>/dev/null || true
  say "xcb lock released"
}

cmd_install() {
  need_run
  local app; app="$(find "$LOCK_DIR/app" -maxdepth 1 -name '*.app' -print -quit)"
  [[ -n "$app" ]] || fail "no copied app (run vp.sh build)"
  if [[ "$(device_state "$(state udid)")" != Booted ]]; then
    say "device was shut down (another session's xcb.sh test?); booting it again"
    xcrun simctl boot "$(state udid)"; xcrun simctl bootstatus "$(state udid)" >/dev/null
    echo "revived=$(date '+%H:%M:%S')" >> "$(state evidence)/run.txt"
  fi
  xcrun simctl install "$(state udid)" "$app"
  evidence_installed
  say "installed $(basename "$app")"
}

cmd_launch() {
  need_run
  # No launch arguments, ever: no -ui-testing, no -keep-animations, no -seed-*.
  xcrun simctl launch "$(state udid)" "$BUNDLE_ID"
  wait_for_tree
}

# Ready means usable: axe returns a tree with the app's labelled elements.
wait_for_tree() {
  local i
  for i in $(seq 1 30); do
    if axe describe-ui --udid "$(state udid)" 2>/dev/null | grep -q '"AXLabel" : "[^"]'; then
      say "app is on screen"; return 0
    fi
    sleep 1
  done
  say "WARN no accessibility tree after 30s; run vp.sh doctor"
}

cmd_doctor() {
  [[ -d "$LOCK_DIR" ]] || fail "no run in progress"
  local udid ok=0; udid="$(state udid)"
  printf 'owner:   %s\n' "$(state owner)"
  printf 'device:  %s %s state=%s\n' "$(state device_name)" "$udid" "$(device_state "$udid")"
  if [[ "$(device_state "$udid")" != Booted ]]; then
    echo "FAIL device is not booted (another session shut it down?): run vp.sh revive"
    ok=1
  fi
  if xcrun simctl get_app_container "$udid" "$BUNDLE_ID" >/dev/null 2>&1; then
    echo "app:     installed"
  else
    echo "FAIL app is not installed"; ok=1
  fi
  local pid
  pid="$(xcrun simctl spawn "$udid" launchctl list 2>/dev/null \
    | awk -v b="UIKitApplication:$BUNDLE_ID" 'index($3, b) == 1 && $1 != "-" {print $1}' | head -1)" || true
  if [[ -n "$pid" ]]; then
    printf 'app pid: %s\n' "$pid"
    ps -o args= -p "$pid" 2>/dev/null | sed 's/^/app cmd: /'
    if ps -o args= -p "$pid" 2>/dev/null | grep -qE ' -(ui-testing|keep-animations|seed)'; then
      echo "FAIL the app runs with a test launch argument"; ok=1
    fi
  else
    echo "WARN app is not running"
  fi
  if simslim verify "$udid" --profile "$SLIM_PROFILE" >/dev/null 2>&1; then
    echo "slim:    matches Scripts/simslim-profile.json"
  else
    echo "WARN slim: the device does not match Scripts/simslim-profile.json (simslim verify $udid)"
  fi
  printf 'lang:    %s (AppleLanguages: %s)\n' "$(state lang)" \
    "$(xcrun simctl spawn "$udid" defaults read -g AppleLanguages 2>/dev/null | tr -d ' \n')"
  local count=0
  if read_tree "$LOCK_DIR/doctor.json"; then count="$(grep -c '"AXLabel"' "$LOCK_DIR/doctor.json" || true)"; fi
  printf 'ax tree: %s labelled elements\n' "$count"
  [[ "$count" -gt 0 ]] || { echo "WARN empty accessibility tree: open the Simulator app (open_sim)"; }
  local copied; copied="$(find "$LOCK_DIR/app" -maxdepth 1 -name '*.app' -print -quit 2>/dev/null || true)"
  if [[ -n "$copied" && -f "$copied/GoogleService-Info.plist" ]]; then
    echo "WARN the app carries GoogleService-Info.plist: the cloud tier is live; do not drive the assistant fallback"
  fi
  if [[ -f "$LOCK_DIR/hold_pid" ]]; then
    if hold_alive; then echo "hold:    xcb lock watcher alive (PID $(state hold_pid))"
    else echo "WARN the hold watcher (PID $(state hold_pid)) is not running: other sessions' builds and tests are no longer paused; run vp.sh hold"; fi
  else
    echo "hold:    not taken (optional)"
  fi
  warn_other_booted "$udid"
  printf 'evidence: %s\n' "$(state evidence)"
  touch "$LOCK_DIR/heartbeat"
  return "$ok"
}

cmd_revive() {
  need_run
  local udid; udid="$(state udid)"
  if [[ "$(device_state "$udid")" != Booted ]]; then
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" >/dev/null
    echo "revived=$(date '+%H:%M:%S')" >> "$(state evidence)/run.txt"
    say "device booted again; the app's data on it is kept"
  fi
  if xcrun simctl get_app_container "$udid" "$BUNDLE_ID" >/dev/null 2>&1; then
    xcrun simctl launch "$udid" "$BUNDLE_ID"
    wait_for_tree
  else
    say "app not installed yet: run vp.sh install, then vp.sh launch"
  fi
}

cmd_shot() {
  need_run
  local path; path="$(next_evidence_name "$(state evidence)" "${1:?shot needs a name}").png"
  xcrun simctl io "$(state udid)" screenshot "$path" >/dev/null 2>&1
  say "screenshot $path"
}

cmd_tree() {
  need_run
  local path; path="$(next_evidence_name "$(state evidence)" "${1:?tree needs a name}").json"
  axe describe-ui --udid "$(state udid)" > "$path"
  say "tree $path ($(grep -c '"AXLabel"' "$path" || true) labelled elements)"
}

cmd_ui() {
  need_run
  local json
  json="$(axe describe-ui --udid "$(state udid)" 2>&1)" || fail "axe describe-ui failed: ${json:0:200}"
  printf '%s' "$json" | /usr/bin/python3 -c '
import json, sys
def walk(nodes, depth=0):
    for n in nodes:
        label, uid, value = n.get("AXLabel"), n.get("AXUniqueId"), n.get("AXValue")
        if label or uid or value:
            f = n.get("frame") or {}
            box = "%d,%d %dx%d" % (f.get("x", 0), f.get("y", 0), f.get("width", 0), f.get("height", 0))
            flag = "" if n.get("enabled", True) else " [disabled]"
            print("%s | %s | %s | %s | %s%s" % (n.get("type"), label or "", uid or "", value or "", box, flag))
        walk(n.get("children") or [], depth + 1)
walk(json.load(sys.stdin))'
}

cmd_reminders() {
  need_run
  local store pending n
  store="$HOME/Library/Developer/CoreSimulator/Devices/$(state udid)/data/Library/UserNotifications"
  # On a fresh device only this app schedules notifications, so one pending store exists.
  if [[ ! -d "$store" ]]; then
    say "no notification store folder on this device yet ($store): nothing was scheduled"; return 0
  fi
  pending="$(find "$store" -name PendingNotifications.plist 2>/dev/null | head -1 || true)"
  if [[ -z "$pending" ]]; then say "no pending notifications on this device"; return 0; fi
  n="$(next_evidence_name "$(state evidence)" pending-notifications).json"
  # The store is a keyed archive with binary data, so JSON conversion usually fails.
  if ! plutil -convert json -o "$n" "$pending" 2>/dev/null; then
    rm -f "$n"; n="${n%.json}.plist"; cp "$pending" "$n"
  fi
  say "pending store copied to $n"
  # Count real pending requests whose text holds each title (a request holds its title twice,
  # so a plain text match would double the number).
  if [[ $# -gt 0 ]]; then
    /usr/bin/python3 -I "$(dirname "${BASH_SOURCE[0]}")/count-pending.py" "$pending" "$@" \
      || say "WARN could not parse the pending store; read $n by hand"
  fi
}

# Never fails: under set -e and pipefail a failed axe call here would end `tap` with no message.
tree_hash() { { axe describe-ui --udid "$(state udid)" 2>/dev/null || echo none; } | shasum | cut -c1-12; }

# Wait up to 8 s for the tree to differ from $1; a save with a reminder resync can take longer
# than one frame.
wait_for_change() {
  local before="$1" i
  for i in 1 2 3 4; do
    sleep 2
    [[ "$(tree_hash)" != "$before" ]] && return 0
  done
  return 1
}

cmd_tap() {
  need_run
  local once=0
  if [[ "${1:-}" == --once ]]; then once=1; shift; fi
  [[ $# -gt 0 ]] || fail "tap needs axe selector args, e.g. --id onboarding.welcome.continueButton"
  local udid before
  udid="$(state udid)"
  before="$(tree_hash)"
  axe tap "$@" --tap-style physical --wait-timeout 10 --udid "$udid" >/dev/null || fail "axe tap $* found no element"
  if wait_for_change "$before"; then say "tap $* -> screen changed"; return 0; fi
  if [[ $once == 1 ]]; then
    say "WARN screen unchanged 8 s after tap $* (--once: no second tap); read vp.sh ui"
    return 1
  fi
  # A tap during a transition animation can be lost; seen 2026-10-14 on the onboarding.
  say "screen unchanged 8 s after tap $*; tapping once more"
  axe tap "$@" --tap-style physical --wait-timeout 10 --udid "$udid" >/dev/null || fail "axe tap $* found no element"
  if wait_for_change "$before"; then say "tap $* -> screen changed"; return 0; fi
  say "WARN screen unchanged after two taps on $*; read vp.sh ui"
  return 1
}

cmd_memory() {
  need_run
  "$(dirname "${BASH_SOURCE[0]}")/sim-memory.sh" "$(state udid)"
}

cmd_cleanup() {
  [[ -d "$LOCK_DIR" ]] || { say "no run in progress"; exit 0; }
  local udid name evidence; udid="$(state udid)"; name="$(state device_name)"; evidence="$(state evidence)"
  if [[ -n "$udid" && "$name" == "$DEVICE_PREFIX"* ]]; then
    device_exists "$udid" && { xcrun simctl terminate "$udid" "$BUNDLE_ID" 2>/dev/null || true; }
    # Deletes the clone and frees its verify slot (a slot whose device is gone is freed too).
    "$SLIM_SIM" release "$udid" || say "WARN Scripts/slim-sim.sh release $udid failed; delete it by hand"
  fi
  release_hold
  [[ -n "$evidence" ]] && echo "finished=$(date '+%Y-%m-%d %H:%M:%S')" >> "$evidence/run.txt"
  rm -rf "$LOCK_DIR"
  say "lock released"
  if [[ -n "$evidence" && -d "$evidence" ]]; then
    [[ -f "$evidence/package.json" ]] || say "WARN no evidence package (finish was not run): the gate cannot accept this run"
    say "evidence kept: $evidence ($(find "$evidence" -type f | wc -l | tr -d ' ') files)"
  fi
  du -sh "$EVIDENCE_ROOT"
  return 0
}

cmd_status() {
  [[ -d "$LOCK_DIR" ]] || { say "no run in progress"; exit 0; }
  for f in owner run_id udid device_name os lang evidence; do printf '%-12s %s\n' "$f" "$(state "$f")"; done
  if [[ -f "$LOCK_DIR/hold_pid" ]]; then
    printf '%-12s %s (PID %s)\n' hold "$(hold_alive && echo alive || echo NOT-RUNNING)" "$(state hold_pid)"
  else
    printf '%-12s %s\n' hold "not taken"
  fi
}

sub="${1:-}"; shift || true
case "$sub" in
  start) cmd_start "$@" ;;
  build) cmd_build ;;
  hold) cmd_hold ;;
  install) cmd_install ;;
  launch) cmd_launch ;;
  doctor) cmd_doctor ;;
  shot) cmd_shot "$@" ;;
  tree) cmd_tree "$@" ;;
  memory) cmd_memory ;;
  reminders) cmd_reminders "$@" ;;
  ui) cmd_ui ;;
  tap) cmd_tap "$@" ;;
  expect) cmd_expect "$@" ;;
  mark) cmd_mark "$@" ;;
  finish) cmd_finish ;;
  revive) cmd_revive ;;
  cleanup) cmd_cleanup ;;
  status) cmd_status ;;
  *) sed -n '2,/^$/p' "$0"; exit 2 ;;
esac
