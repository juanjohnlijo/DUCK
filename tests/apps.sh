#!/bin/bash
# Per-app detection test. Plays a quiet tone ("music") and a short spoken clip ("the other
# person"), makes the clip's process look like each calling app via DUCK_TEST_FAKE_APP, and
# checks DUCK's log: call detected → speech heard → music ducked to 20 %.
# Uses a throwaway settings folder; your real settings are untouched.
# This exercises DUCK's real detection, tap and ducking code. It does NOT prove that a given
# app's real calls behave the same way (that needs a real call; see "Verified" in the app).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${DUCK_APP:-$ROOT/build/DUCK.app}"
W="${TMPDIR:-/tmp}/duck-tests"; mkdir -p "$W/settings" "$W/log"
LOG="$W/log/duck.log"   # separate from your real log
[ -f "$W/music.wav" ] || python3 - "$W/music.wav" <<'PY'
import wave, struct, math, sys
fs=44100; w=wave.open(sys.argv[1],'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(fs)
w.writeframes(b''.join(struct.pack('<hh',*(2*[int(8000*sum(math.sin(2*math.pi*f*i/fs) for f in (220,277,330))/3)])) for i in range(fs*20)))
PY
[ -f "$W/speech.aiff" ] || say -o "$W/speech.aiff" "[[slnc 4000]] Hi, can you hear me okay? I'm just testing the call. [[slnc 2500]]"

ALL='{"id":"instagram"},{"id":"whatsapp"},{"id":"discord"},{"id":"telegram"},{"id":"messenger"},{"id":"zoom"},{"id":"meet"},{"id":"teams"},{"id":"facetime"},{"id":"skype"},{"id":"slack"},{"id":"signal"},{"id":"custom-test","name":"Caller","bundle_id":"com.example.Caller"}'
pass=0; fail=0

# Kill every DUCK instance (and test audio) and wait until they are really gone,
# so no stale instance writes into the next case's log.
stop_all() {
  pkill -9 -x DUCK 2>/dev/null; pkill afplay 2>/dev/null
  for _ in $(seq 50); do pgrep -x DUCK >/dev/null || break; sleep 0.1; done
  wait 2>/dev/null
}
trap stop_all EXIT

# run <label> <settings-apps-json> <fake-app> <expect: call name | none> [manual-app-id]
run() {
  local label="$1" apps="$2" fake="$3" expect="$4" manual="${5:-}"
  echo "{\"apps\":[$apps]}" > "$W/settings/settings.json"
  stop_all; rm -f "$LOG"
  afplay -v 0.15 "$W/music.wav" & local M=$!
  afplay -v 0.5 "$W/speech.aiff" & local S=$!
  local envs=(--env "DUCK_SETTINGS_DIR=$W/settings" --env "DUCK_LOG_DIR=$W/log" --env "DUCK_TEST_FAKE_APP=$S=$fake")
  [ -n "$manual" ] && envs+=(--env "DUCK_TEST_MANUAL=$manual")
  open -n "${envs[@]}" "$APP"
  sleep 10.5
  stop_all
  local started; started=$(grep -o "Call started: .*" "$LOG" | head -1 | sed 's/Call started: //')
  local ducked; ducked=$(grep -c "speaking=1 music=20%" "$LOG")
  local ok=0
  if [ "$expect" = none ]; then
    [ -z "$started" ] && ! grep -q "Engine started" "$LOG" && ok=1
  else
    [[ "$started" == "$expect"* ]] && [ "$ducked" -gt 0 ] && ok=1
  fi
  if [ $ok = 1 ]; then pass=$((pass+1)); printf "PASS  %-34s %s\n" "$label" "${started:-no call}${started:+ · ducked}"
  else fail=$((fail+1)); printf "FAIL  %-34s started='%s' ducked=%s\n" "$label" "$started" "$ducked"; tail -5 "$LOG"; fi
}

echo "— automatic detection (native app processes) —"
run "Instagram app"        "$ALL" com.burbn.instagram              Instagram
run "WhatsApp"             "$ALL" net.whatsapp.WhatsApp            WhatsApp
run "Discord (helper)"     "$ALL" com.hnc.Discord.helper           Discord
run "Telegram"             "$ALL" ru.keepcoder.Telegram            Telegram
run "Messenger"            "$ALL" com.facebook.archon              Messenger
run "Zoom"                 "$ALL" us.zoom.xos                      Zoom
run "Microsoft Teams"      "$ALL" com.microsoft.teams2             "Microsoft Teams"
run "FaceTime (avconferenced)" "$ALL" com.apple.avconferenced      FaceTime
run "Skype"                "$ALL" com.skype.skype                  Skype
run "Slack"                "$ALL" com.tinyspeck.slackmacgap        Slack
run "Signal"               "$ALL" org.whispersystems.signal-desktop Signal
run "Custom app"           "$ALL" com.example.Caller               Caller

echo "— manual call mode —"
run "Google Meet (manual, browser)" "$ALL" com.google.Chrome.helper=nomic "Google Meet · Google Chrome · manual" meet
run "Zoom (manual)"        '{"id":"zoom","auto_detect":false}' us.zoom.xos=nomic "Zoom · manual" zoom

echo "— must NOT trigger —"
run "Zoom playing, no mic"         "$ALL" us.zoom.xos=nomic        none
run "Spotify with mic"             "$ALL" com.spotify.client       none
run "Zoom disabled"                '{"id":"zoom","enabled":false}' us.zoom.xos none
run "WhatsApp set to manual only"  '{"id":"whatsapp","auto_detect":false}' net.whatsapp.WhatsApp none
run "App not on list (Discord)"    '{"id":"instagram"}' com.hnc.Discord none

echo; echo "$pass passed, $fail failed"
[ $fail = 0 ]
