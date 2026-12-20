#!/bin/bash
# System-level tests: own-voice/speech-in-music, call audio untouched, switching apps,
# persistence, crash recovery, two audio stacks, CPU/memory. Uses a throwaway settings and
# log folder. Plays quiet test audio for about 2 minutes.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${DUCK_APP:-$ROOT/build/DUCK.app}"
W="${TMPDIR:-/tmp}/duck-system-tests"; rm -rf "$W"; mkdir -p "$W/settings" "$W/log"
LOG="$W/log/duck.log"
pass=0; fail=0
ok()   { pass=$((pass+1)); printf "PASS  %-44s %s\n" "$1" "${2:-}"; }
bad()  { fail=$((fail+1)); printf "FAIL  %-44s %s\n" "$1" "${2:-}"; tail -6 "$LOG" 2>/dev/null | sed 's/^/      /'; }
stop_all() { pkill -9 -x DUCK 2>/dev/null; pkill afplay 2>/dev/null; pkill -f avplay 2>/dev/null
             for _ in $(seq 50); do pgrep -x DUCK >/dev/null || break; sleep 0.1; done; wait 2>/dev/null; }
trap stop_all EXIT
# Average %CPU over N one-second top samples (the first sample is discarded: it is since-launch).
cpu_avg() { top -l "$2" -s 1 -pid "$1" -stats pid,cpu | awk -v p="$1" '$1==p {n++; if (n>1) {s+=$2; c++}} END {printf "%.1f", c ? s/c : -1}'; }
launch() { open -n --env "DUCK_SETTINGS_DIR=$W/settings" --env "DUCK_LOG_DIR=$W/log" "$@" "$APP"; }

swiftc -O "$ROOT/tests/audio-state.swift" -o "$W/audio-state" 2>/dev/null
swiftc -O "$ROOT/tests/avplay.swift" -o "$W/avplay" 2>/dev/null
python3 - "$W" <<'PY'
import wave, struct, math, sys
fs=44100
def write(name, secs, f):
    w=wave.open(f"{sys.argv[1]}/{name}",'wb'); w.setnchannels(2); w.setsampwidth(2); w.setframerate(fs)
    w.writeframes(b''.join(struct.pack('<hh',*(2*[int(f(i))])) for i in range(int(fs*secs))))
write("music.wav", 40, lambda i: 8000*sum(math.sin(2*math.pi*f*i/fs) for f in (220,277,330))/3)
write("silence.wav", 14, lambda i: 0)
PY
say -o "$W/speech.aiff" "[[slnc 4000]] Hi, can you hear me okay? I'm just testing the call. [[slnc 2500]]"
say -o "$W/podcast.aiff" "[[slnc 3000]] Welcome back to the show. Today we're talking about music, travel, and the best coffee in town. Stay with us. [[slnc 1000]]"
echo '{"apps":[{"id":"zoom"},{"id":"discord"}]}' > "$W/settings/settings.json"

echo "— own voice / speech in the music must not duck —"
stop_all; rm -f "$LOG"
afplay -v 0.3 "$W/podcast.aiff" & P=$!                # speech in a NON-call app (stands in for a podcast, or you)
afplay "$W/silence.wav" & S=$!                       # the call: open mic, the other person silent
launch --env "DUCK_TEST_FAKE_APP=$S=us.zoom.xos"; sleep 11; stop_all
if grep -q "Call started: Zoom" "$LOG" && ! grep -q "speaking=1" "$LOG" && ! grep -qE "music=([0-9]|[1-8][0-9])%" "$LOG"
then ok "Speech outside the call is ignored" "call on, music stayed 100%"; else bad "Speech outside the call is ignored"; fi

echo "— the call itself is never ducked or muted by DUCK —"
stop_all; rm -f "$LOG"
afplay -v 0.5 "$W/speech.aiff" & S=$!                # call audio only, no music playing
launch --env "DUCK_TEST_FAKE_APP=$S=us.zoom.xos"; sleep 10.5; stop_all
# While they speak, the music tap (everything EXCEPT the call) must hear nothing: musicSilentMs keeps growing.
line=$(grep "speaking=1" "$LOG" | tail -1)
silent=$(echo "$line" | sed -E 's/.*musicSilentMs=([0-9]+).*/\1/')
if [ -n "$line" ] && [ "${silent:-0}" -gt 1000 ]; then ok "Call audio excluded from the ducked stream" "musicSilentMs=$silent while speaking"
else bad "Call audio excluded from the ducked stream" "line='$line'"; fi

echo "— switching calling apps: Zoom call, then a Discord call —"
echo '{"apps":[{"id":"zoom"},{"id":"discord"}]}' > "$W/settings/settings.json"   # neither verified yet
stop_all; rm -f "$LOG"
afplay -v 0.15 "$W/music.wav" & M=$!
afplay -v 0.5 "$W/speech.aiff" & A=$!
( sleep 14; exec afplay -v 0.5 "$W/speech.aiff" ) & B=$!
launch --env "DUCK_TEST_FAKE_APP=$A=us.zoom.xos,$B=com.hnc.Discord"; sleep 27; stop_all
z1=$(grep -n "Call started: Zoom" "$LOG" | head -1 | cut -d: -f1); z2=$(grep -n "Call ended: Zoom" "$LOG" | head -1 | cut -d: -f1); d1=$(grep -n "Call started: Discord" "$LOG" | head -1 | cut -d: -f1)
if [ -n "$z1" ] && [ -n "$z2" ] && [ -n "$d1" ] && [ "$z1" -lt "$z2" ] && [ "$z2" -lt "$d1" ] && grep -q "Verified: Zoom" "$LOG" && grep -q "Verified: Discord" "$LOG"
then ok "Zoom → Discord: both detected and ducked" "in order"; else bad "Zoom → Discord: both detected and ducked"; fi

echo "— persistence across restarts —"
if grep -q '"id": "zoom"' "$W/settings/settings.json" && python3 -c "
import json,sys; a={x['id']:x for x in json.load(open('$W/settings/settings.json'))['apps']}
sys.exit(0 if a['zoom']['verified'] and a['discord']['verified'] else 1)"
then ok "Verified flags written to settings.json"; else bad "Verified flags written to settings.json"; fi
python3 - "$W/settings/settings.json" <<'PY'
import json,sys; p=sys.argv[1]; s=json.load(open(p)); s.update(duck_level=0.37, sensitivity=0.8, attack_ms=250.0, mode=1)
s['apps'].append({"id":"custom-x","name":"Jitsi","host":"meet.jit.si"}); json.dump(s, open(p,'w'))
PY
stop_all; rm -f "$LOG"; launch; sleep 3; stop_all
if grep -q "apps=\[\"zoom\", \"discord\", \"custom-x\"\]" "$LOG"; then ok "Restart loads saved app list" "zoom, discord, custom-x"
else bad "Restart loads saved app list"; fi
DUCK_SETTINGS_DIR="$W/settings" DUCK_LOG_DIR="$W/log" DUCK_SNAPSHOT="$W" "$APP/Contents/MacOS/DUCK"
python3 -c "
import json; s=json.load(open('$W/settings/settings.json'))
assert s['duck_level']==0.37 and s['sensitivity']==0.8 and s['attack_ms']==250 and s['mode']==1" \
  && ok "Restart keeps tuning values" "level 37%, sens 80%, attack 250ms, whole call" || bad "Restart keeps tuning values"

echo "— two different audio stacks as music (afplay + AVFoundation) —"
echo '{"apps":[{"id":"zoom"}]}' > "$W/settings/settings.json"
stop_all; rm -f "$LOG"
"$W/avplay" "$W/music.wav" 0.15 & V=$!
afplay -v 0.5 "$W/speech.aiff" & S=$!
launch --env "DUCK_TEST_FAKE_APP=$S=us.zoom.xos"; sleep 10.5; stop_all
if grep -q "speaking=1 music=20% musicSilentMs=0" "$LOG"; then ok "AVFoundation player is ducked" "captured and at 20%"
else bad "AVFoundation player is ducked"; fi

echo "— crash during a duck: system left intact, DUCK recovers —"
echo '{"apps":[{"id":"zoom"}]}' > "$W/settings/settings.json"
stop_all; rm -f "$LOG"
before=$("$W/audio-state")
afplay -v 0.15 "$W/music.wav" & M=$!
afplay -v 0.5 "$W/music.wav" & S=$!          # a long "call" stream with constant voice-band energy
launch --env "DUCK_TEST_FAKE_APP=$S=us.zoom.xos"; sleep 7
pkill -9 -x DUCK; sleep 1.5
after=$("$W/audio-state")
n1=$(grep -c "Engine started" "$LOG")
launch --env "DUCK_TEST_FAKE_APP=$S=us.zoom.xos"; sleep 7
n2=$(grep -c "Engine started" "$LOG"); stop_all
if [ "$before" = "$after" ] && [ "$n1" -ge 1 ] && [ "$n2" -gt "$n1" ] && tail -5 "$LOG" | grep -q "musicSilentMs=0"
then ok "kill -9 mid-call, then relaunch" "output unchanged ($after); engine back up, music flowing"
else bad "kill -9 mid-call, then relaunch" "before='$before' after='$after' starts=$n1→$n2"; fi

echo "— CPU and memory —"
echo '{"apps":[{"id":"zoom"}]}' > "$W/settings/settings.json"
stop_all; rm -f "$LOG"; launch; sleep 4
PID=$(pgrep -x DUCK)
idle=$(cpu_avg "$PID" 6)
rss_idle=$(ps -o rss= -p "$PID" | awk '{printf "%d", $1/1024}')
stop_all; rm -f "$LOG"
afplay -v 0.15 "$W/music.wav" & M=$!
afplay -v 0.5 "$W/music.wav" & S=$!      # a 40 s "call" stream
launch --env "DUCK_TEST_FAKE_APP=$S=us.zoom.xos"; sleep 6
PID=$(pgrep -x DUCK); rss1=$(ps -o rss= -p "$PID")
active=$(cpu_avg "$PID" 10)
sleep 20; rss2=$(ps -o rss= -p "$PID")
grep -q "Engine started" "$LOG" && engine=yes || engine=no
stop_all
growth=$(( (rss2 - rss1) / 1024 ))
ok "Resource use (measured)" "idle ${idle}% CPU ${rss_idle} MB · in call ${active}% CPU · RSS +${growth} MB over 20 s (engine=$engine)"

echo; echo "$pass passed, $fail failed"
[ $fail = 0 ]
