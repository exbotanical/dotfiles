#!/usr/bin/env bash

# Keeps one nerd-dictation process with the Vosk model in memory, so listening turns on and off
# without reloading the model. Each change shows a notification and refreshes the eww bar.
# Usage: dictate mic|model|status
#   mic     starts or stops listening, loading the model first when it is unloaded
#   model   loads the model without listening, or unloads it
#   status  prints unloaded, loading, loaded (model in memory, not listening), or listening

set -euo pipefail

readonly ND_HOME="$HOME/.local/share/nerd-dictation"
readonly MODEL_DIR="$ND_HOME/models/vosk-model-en-us-0.22"
readonly NERD_DICTATION=("$ND_HOME/venv/bin/python" "$ND_HOME/src/nerd-dictation")
readonly COOKIE="${TMPDIR:-/tmp}/nerd-dictation.cookie"
readonly LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/dictate.lock"
readonly LOG_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/dictate/nerd-dictation.log"
readonly WAIT_TICKS=300 # 0.1 s each
readonly NOTIFY_ID=9994

usage () {
  printf 'Usage: dictate mic|model|status\n' >&2
  exit 2
}

notify () {
  notify-send -a dictate -u low -r "$NOTIFY_ID" -i "$1" "$2"
}

# Sets the eww bar's dictation indicator now rather than at the bar's next poll. Noops if eww is
# not running.
refresh_bar () {
  "$HOME/.config/eww/scripts/dictation" refresh &> /dev/null || true
}

# Prints the PID in the cookie when that process is nerd-dictation, because the cookie outlives
# a killed process
dictation_pid () {
  local pid

  [[ -r $COOKIE ]] || return 0
  pid=$(< "$COOKIE")
  [[ $pid =~ ^[0-9]+$ && -r /proc/$pid/cmdline ]] || return 0
  if grep -qa nerd-dictation "/proc/$pid/cmdline"; then
    printf '%s\n' "$pid"
  fi
}

# nerd-dictation stops itself with SIGSTOP while suspended, and records only while it has a
# parec child.
dictation_state () {
  local pid stat

  pid=$(dictation_pid)
  if [[ -z $pid ]]; then
    printf 'unloaded\n'
    return
  fi
  stat=$(< "/proc/$pid/stat")
  stat=${stat##*) }
  if [[ ${stat%% *} == T ]]; then
    printf 'loaded\n'
  elif pgrep -P "$pid" -x -r R,S,D parec > /dev/null; then
    printf 'listening\n'
  else
    printf 'loading\n'
  fi
}

# Waits until the state matches the extended regex $1
wait_for () {
  local tick

  for ((tick = 0; tick < WAIT_TICKS; tick++)); do
    [[ $(dictation_state) =~ ^($1)$ ]] && return
    sleep 0.1
  done
  notify dialog-error-symbolic "Dictation: nerd-dictation did not reach $1, see $LOG_FILE"
  refresh_bar
  exit 1
}

# Starts nerd-dictation in its own session. In this script's process group, it would still be
# suspended when this script exits; the kernel then sends SIGHUP and SIGCONT to the stopped
# members of the newly orphaned group, and SIGCONT resumes nerd-dictation.
load_model () {
  mkdir -p "${LOG_FILE%/*}"
  setsid "${NERD_DICTATION[@]}" begin --cookie="$COOKIE" --vosk-model-dir="$MODEL_DIR" --verbose=1 \
    --suspend-on-start >> "$LOG_FILE" 2>&1 < /dev/null 9>&- &
  wait_for 'loading|loaded'
  notify audio-input-microphone-symbolic 'Dictation: loading model'
  refresh_bar
  wait_for loaded
  notify audio-input-microphone-symbolic 'Dictation: model loaded, not listening'
  refresh_bar
}

# Suspends a listening process first, so nerd-dictation types its final result before the kill
unload_model () {
  local pid

  pid=$(dictation_pid)
  if [[ $(dictation_state) == listening ]]; then
    "${NERD_DICTATION[@]}" suspend --cookie="$COOKIE"
    wait_for loaded
  fi
  pkill -KILL -P "$pid" -x parec || true
  kill -KILL "$pid"
  rm -f "$COOKIE"
  notify microphone-disabled-symbolic 'Dictation: model unloaded'
  refresh_bar
}

start_listening () {
  "${NERD_DICTATION[@]}" resume --cookie="$COOKIE"
  wait_for listening
  notify audio-input-microphone-symbolic 'Dictation: listening'
  refresh_bar
}

stop_listening () {
  "${NERD_DICTATION[@]}" suspend --cookie="$COOKIE"
  wait_for loaded
  notify microphone-disabled-symbolic 'Dictation: not listening, model loaded'
  refresh_bar
}

# Waits for a loading model before resuming, because nerd-dictation installs its SIGUSR1 and
# SIGCONT handlers only after the model loads, and SIGUSR1 terminates it before then
toggle_mic () {
  case $(dictation_state) in
    unloaded)
      load_model
      start_listening
      ;;
    loading)
      wait_for loaded
      start_listening
      ;;
    loaded) start_listening ;;
    listening) stop_listening ;;
  esac
}

toggle_model () {
  if [[ $(dictation_state) == unloaded ]]; then
    load_model
  else
    unload_model
  fi
}

# Serializes key presses, so a second press acts on the state the first one left
lock () {
  exec 9> "$LOCK_FILE"
  flock 9
}

case ${1:-} in
  mic)
    lock
    toggle_mic
    ;;
  model)
    lock
    toggle_model
    ;;
  status) dictation_state ;;
  *) usage ;;
esac
