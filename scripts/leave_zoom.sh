#!/usr/bin/env bash
# Leave a Zoom meeting joined with join_zoom.sh and tear down what it set up.
# Leaving as a participant never ends a host-less meeting; the parent ends it
# with `zoom_meeting.py --end <id>`.
#
# macOS:  quits zoom.us.app (AppleScript quit, then pkill -x zoom.us if it lingers)
#         and the plain Chrome launched with the dedicated profile (chrome mode).
# Linux:  stops the Zoom client (/opt/zoom/zoom, child of the ZoomLauncher that
#         /usr/bin/zoom links to) plus any leftover helpers, the dedicated-profile Chrome, then
#         unloads the PulseAudio modules linux_audio.sh loaded (devin_mic,
#         zoom_out, devin_mic_src). Safe to re-run: missing pieces are skipped.
# Devin's own Chrome is never touched: only processes started with
# --user-data-dir=$ZOOM_CHROME_PROFILE (default ~/.zoom-chrome-profile) match.
#
# Usage: leave_zoom.sh [--keep-audio] [display_name]
#   display_name  the name passed to join_zoom.sh. On Linux, Zoom processes
#                 whose deep link carries that uname= are stopped first; one VM
#                 runs one Zoom client, so the whole client is stopped anyway.
#   --keep-audio  Linux: leave the PulseAudio sinks/source in place (rejoining soon).
#   ZOOM_LEAVE_WAIT seconds to wait for a graceful exit before SIGKILL (default 10).
set -euo pipefail

KEEP_AUDIO=0
NAME=""
for arg in "$@"; do
  case "$arg" in
    --keep-audio) KEEP_AUDIO=1 ;;
    -h|--help) sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option: $arg (usage: leave_zoom.sh [--keep-audio] [display name])" >&2; exit 1 ;;
    *) NAME="$arg" ;;
  esac
done
PROFILE="${ZOOM_CHROME_PROFILE:-$HOME/.zoom-chrome-profile}"
WAIT="${ZOOM_LEAVE_WAIT:-10}"

# pgrep -f with a fixed string: escape regex metacharacters
re_escape() { sed 's/[][\.*^$+?(){}|/]/\\&/g' <<<"$1"; }

# stop_pids <label> <pid...>: SIGTERM, wait up to $WAIT s, then SIGKILL survivors
stop_pids() {
  local label="$1"; shift
  [ $# -eq 0 ] && { echo "$label: not running"; return 0; }
  kill "$@" 2>/dev/null || true
  local i alive
  for ((i = 0; i < WAIT * 2; i++)); do
    alive=()
    for p in "$@"; do kill -0 "$p" 2>/dev/null && alive+=("$p"); done
    [ ${#alive[@]} -eq 0 ] && { echo "$label: stopped ($*)"; return 0; }
    sleep 0.5
  done
  kill -9 "${alive[@]}" 2>/dev/null || true
  echo "$label: killed after ${WAIT}s (${alive[*]})"
}

pids_matching() { pgrep -f -- "$1" 2>/dev/null | grep -vx "$$" || true; }

chrome_pids() { pids_matching "--user-data-dir=$(re_escape "$PROFILE")( |\$)"; }

# PulseAudio module indexes whose args contain <key>=<value> as a whole word
pa_modules() {
  pactl list short modules | awk -v kv="$1=$2" '{ for (i = 3; i <= NF; i++) if ($i == kv) { print $1; break } }'
}

teardown_audio() {
  command -v pactl >/dev/null || { echo "audio: pactl not installed, nothing to tear down"; return 0; }
  pulseaudio --check 2>/dev/null || { echo "audio: pulseaudio not running, nothing to tear down"; return 0; }
  local spec key val idx found
  # the remap source reads devin_mic.monitor, so it goes before the sink
  for spec in source_name=devin_mic_src sink_name=devin_mic sink_name=zoom_out; do
    key="${spec%%=*}"; val="${spec#*=}"; found=0
    for idx in $(pa_modules "$key" "$val"); do
      pactl unload-module "$idx" && found=1
    done
    [ $found -eq 1 ] && echo "audio: unloaded $val" || echo "audio: $val already gone"
  done
}

[ -n "$NAME" ] && echo "leaving as \"$NAME\""

case "$(uname -s)" in
  Darwin)
    if pgrep -x zoom.us >/dev/null; then
      osascript -e 'quit app "zoom.us"' >/dev/null 2>&1 || true
      # shellcheck disable=SC2046
      stop_pids zoom.us $(pgrep -x zoom.us || true)
    else
      echo "zoom.us: not running"
    fi
    # shellcheck disable=SC2046
    stop_pids "chrome ($PROFILE)" $(chrome_pids)
    ;;
  Linux)
    ZOOM_RE='^/opt/zoom/zoom( |$)'
    if [ -n "$NAME" ] && [ -n "$(pids_matching "$ZOOM_RE")" ]; then
      ENC="$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$NAME")"
      NAMED="$(pids_matching "^/opt/zoom/zoom .*[?&]uname=$(re_escape "$ENC")(&| |\$)")"
      # shellcheck disable=SC2086
      if [ -n "$NAMED" ]; then stop_pids "zoom ($NAME)" $NAMED
      else echo "no Zoom process carries uname=$ENC; stopping the VM's Zoom client" >&2; fi
    fi
    REST="$(pids_matching "$ZOOM_RE")"
    # shellcheck disable=SC2086
    if [ -n "$REST" ] || [ -z "${NAMED:-}" ]; then stop_pids zoom $REST; fi
    # ZoomLauncher (/usr/bin/zoom), ZoomWebviewHost and crashpad_handler exit with the
    # client; sweep any that did not so the next join starts clean
    LEFT="$(pids_matching '^(/usr/bin/zoom|/opt/zoom/)')"
    # shellcheck disable=SC2086
    [ -z "$LEFT" ] || stop_pids "zoom helpers" $LEFT
    # shellcheck disable=SC2046
    stop_pids "chrome ($PROFILE)" $(chrome_pids)
    if [ "$KEEP_AUDIO" -eq 1 ]; then echo "audio: kept (--keep-audio)"; else teardown_audio; fi
    ;;
  *) echo "unsupported OS (Windows: Get-Process Zoom* | Stop-Process -Force, SKILL.md section 4)" >&2; exit 1 ;;
esac
