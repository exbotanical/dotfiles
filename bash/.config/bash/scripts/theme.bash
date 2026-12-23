#!/usr/bin/env bash

# Selects and applies the desktop theme. Each theme is a palette, ~/.config/themes/<name>.env, and
# ~/.config/theme names the selected one. render fills each template that
# ~/.config/themes/templates/manifest lists with the palette and writes it where that program's
# config imports it; ~/.xprofile runs render at login. set saves the selection, reapplies
# ~/.xprofile, and reloads the running programs. The bootstrap installs the upstream themes,
# packages, and plugins that every palette names.
# Usage: theme list | theme render | theme set NAME

readonly CONFIG_DIR=$HOME/.config
readonly THEMES_DIR=$CONFIG_DIR/themes
readonly TEMPLATES_DIR=$THEMES_DIR/templates
readonly SELECTION_FILE=$CONFIG_DIR/theme
readonly CACHE_DIR=$HOME/.cache/theme
readonly VSCODIUM_SETTINGS=$CONFIG_DIR/VSCodium/User/settings.json

die () {
  printf '%s\n' "$@" >&2
  exit 1
}

usage () {
  printf 'Usage: theme list | theme render | theme set NAME\n' >&2
  exit 2
}

list_themes () {
  local file
  for file in "$THEMES_DIR"/*.env; do
    [[ -f $file ]] || continue
    file=${file##*/}
    printf '%s\n' "${file%.env}"
  done
}

# Prints the path of the selected palette, or of the default one when ~/.config/theme names none.
selected_palette () {
  # shellcheck source=../../../../x11/.config/machines/select.bash
  source "$CONFIG_DIR/machines/select.bash"
  local name
  name=$(machines_select "$THEMES_DIR" "$(cat "$SELECTION_FILE" 2> /dev/null)") || return 1
  printf '%s\n' "$THEMES_DIR/$name.env"
}

# Exports every key of the palette $1, plus KEY_RGB, the [r, g, b] list of the color, for each key
# whose value is a #rrggbb color.
load_palette () {
  local palette=$1 key
  local -a keys
  mapfile -t keys < <(sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' "$palette")
  set -a
  # shellcheck source=../../../../x11/.config/themes/alucard.env
  source "$palette" || die "theme: sourcing $palette failed"
  set +a
  for key in "${keys[@]}"; do
    [[ ${!key} =~ ^#([[:xdigit:]]{2})([[:xdigit:]]{2})([[:xdigit:]]{2})$ ]] || continue
    printf -v "${key}_RGB" '[%d, %d, %d]' \
      "0x${BASH_REMATCH[1]}" "0x${BASH_REMATCH[2]}" "0x${BASH_REMATCH[3]}"
    export "${key}_RGB"
  done
}

# Prints each template of the manifest and its destination, separated by a tab, with ~ expanded.
manifest_entries () {
  local template destination
  while read -r template destination; do
    [[ -z $template || $template == \#* ]] && continue
    printf '%s\t%s\n' "$TEMPLATES_DIR/$template" "${destination/#\~/$HOME}"
  done < "$TEMPLATES_DIR/manifest"
}

# Prints, once each, the keys that the template $1 references as ${KEY}.
template_keys () {
  grep -o '\${[A-Z][A-Z0-9_]*}' "$1" | sed 's/^\${\(.*\)}$/\1/' | sort -u
}

# Fails when the template $1 references a key that the palette $3 leaves unset. Fails also when the
# nearest existing directory of the destination $2 resolves through a link, as a stow-folded
# directory does, because a file written there would land in the repo.
check_entry () {
  local template=$1 dir=${2%/*} palette=$3 key
  local -a missing=()
  while read -r key; do
    [[ -n ${!key:-} ]] || missing+=("$key")
  done < <(template_keys "$template")
  ((${#missing[@]} == 0)) \
    || die "theme: ${template##*/} references ${missing[*]}, which $palette does not set"

  while [[ ! -e $dir ]]; do
    dir=${dir%/*}
  done
  [[ $(readlink -f "$dir") == "$(readlink -f "$HOME")${dir#"$HOME"}" ]] \
    || die "theme: $dir links into $(readlink -f "$dir"); run make install in the dotfiles repo"
}

# Writes the template $1 to $2 with each ${KEY} it references replaced by the palette's value.
render_entry () {
  local template=$1 destination=$2
  mkdir -p "${destination%/*}" || die "theme: creating ${destination%/*} failed"
  envsubst "$(template_keys "$template" | sed 's/.*/${&}/' | tr '\n' ' ')" \
    < "$template" > "$destination" || die "theme: rendering ${template##*/} failed"
}

# VSCodium reads its theme only from its settings.json, which the repo tracks, so this edits the
# colorTheme line in place; sed follows the stow link to the repo file rather than replacing it.
set_vscodium_theme () {
  [[ -f $VSCODIUM_SETTINGS ]] || return 0
  [[ -n ${VSCODIUM_THEME:-} ]] || die 'theme: the palette sets no VSCODIUM_THEME'
  grep -q '^ *"workbench.colorTheme": ' "$VSCODIUM_SETTINGS" \
    || die "theme: $VSCODIUM_SETTINGS sets no workbench.colorTheme"
  sed -i --follow-symlinks "s|^\( *\"workbench.colorTheme\": \)\".*\"|\1\"$VSCODIUM_THEME\"|" \
    "$VSCODIUM_SETTINGS" || die "theme: editing $VSCODIUM_SETTINGS failed"
}

# Checks every manifest entry before it writes any, so a failed render leaves the previous theme.
render () {
  local palette entry template destination
  local -a entries
  palette=$(selected_palette) || die 'theme: no palette to render'
  load_palette "$palette"
  mapfile -t entries < <(manifest_entries)

  for entry in "${entries[@]}"; do
    IFS=$'\t' read -r template destination <<< "$entry"
    check_entry "$template" "$destination" "$palette"
  done

  mkdir -p "$CACHE_DIR" || die "theme: creating $CACHE_DIR failed"
  cp "$palette" "$CACHE_DIR/palette.sh" || die 'theme: copying the palette failed'
  for entry in "${entries[@]}"; do
    IFS=$'\t' read -r template destination <<< "$entry"
    render_entry "$template" "$destination"
  done
  set_vscodium_theme
}

running () {
  pgrep -x -u "$UID" "$1" > /dev/null
}

# dunst 1.12.0 added dunstctl reload; an older dunst restarts instead, once the old one has exited.
reload_dunst () {
  local pid
  dunstctl reload 2> /dev/null && return
  pid=$(pgrep -x -u "$UID" dunst) || return 0
  kill "$pid"
  timeout 5 tail --pid="$pid" -f /dev/null || die 'theme: dunst did not exit'
  setsid -f dunst > /dev/null 2>&1
}

# alacritty and VSCodium reload their edited files on their own, and rofi reads its palette at each
# launch. Brave follows the GTK theme when its Appearance theme is GTK.
reload_programs () {
  if running xsettingsd; then pkill -HUP -x -u "$UID" xsettingsd; fi
  if running i3; then i3-msg -q reload; fi
  if running dunst; then reload_dunst; fi
  if eww ping > /dev/null 2>&1; then eww reload > /dev/null; fi
  if tmux has-session 2> /dev/null; then tmux source-file "$HOME/.tmux.conf"; fi
  wallpaper
}

set_theme () {
  local name=$1
  [[ -f $THEMES_DIR/$name.env ]] || die "theme: no palette $name.env in $THEMES_DIR"
  printf '%s\n' "$name" > "$SELECTION_FILE" || die "theme: writing $SELECTION_FILE failed"

  if [[ -z ${DISPLAY:-} ]]; then
    render
    return
  fi
  # ~/.xprofile runs render, then applies the X resources and the GTK theme.
  bash -c 'source "$HOME/.xprofile"' || die 'theme: ~/.xprofile failed'
  reload_programs
}

main () {
  local command=${1:-}
  case $command,$# in
    list,1) list_themes ;;
    render,1) render ;;
    set,2) set_theme "$2" ;;
    *) usage ;;
  esac
}

# stop here if being sourced
return 2> /dev/null

set -euo pipefail

main "$@"
