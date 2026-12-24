#!/usr/bin/env bash
# Applies the rendered theme to the running X session: ~/.xprofile merges the X resources and
# applies the GTK theme, then each running program reloads its theme file. alacritty and VSCodium
# reload their edited files on their own, and rofi reads its palette at each launch. Brave follows
# the GTK theme when its Appearance theme is GTK. Without a display, there is no session to apply.
set -euo pipefail

die () {
  printf '%s\n' "$@" >&2
  exit 1
}

running () {
  pgrep -x -u "$UID" "$1" > /dev/null
}

# dunst 1.12.0 added dunstctl reload; an older dunst restarts instead, once the old one has exited.
reload_dunst () {
  local pid
  dunstctl reload 2> /dev/null && return 0
  pid=$(pgrep -x -u "$UID" dunst) || return 0
  kill "$pid"
  timeout 5 tail --pid="$pid" -f /dev/null || die 'reload: dunst did not exit'
  setsid -f dunst > /dev/null 2>&1
}

main () {
  [[ -n ${DISPLAY:-} ]] || return 0
  bash -c 'source "$HOME/.xprofile"' || die 'reload: ~/.xprofile failed'
  if running xsettingsd; then pkill -HUP -x -u "$UID" xsettingsd; fi
  # i3 and the root window load the X cursor theme only when they start, so i3 restarts in place,
  # keeping its windows, and xsetroot resets the root window's cursor. Other open programs keep
  # their cursor until they restart.
  if running i3; then i3-msg -q restart; fi
  xsetroot -cursor_name left_ptr
  if running dunst; then reload_dunst; fi
  if eww ping > /dev/null 2>&1; then eww reload > /dev/null; fi
  if tmux has-session 2> /dev/null; then tmux source-file "$HOME/.tmux.conf"; fi
  wallpaper
}

main "$@"
