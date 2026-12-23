#!/usr/bin/env bash

# Selects and applies the desktop theme. Each theme is a palette, ~/.config/themes/<name>.env, and
# ~/.config/theme names the selected one. render writes the palette into a file of each program's
# own syntax, which that program's config imports; ~/.xprofile runs it at login. set saves the
# selection, reapplies ~/.xprofile, and reloads the running programs. Programs with an upstream
# theme (GTK, icons, cursors, vim, VSCodium, tmux, delta) get that theme's name instead, and the
# bootstrap installs the upstream themes of every palette.
# Usage: theme list | theme render | theme set NAME

readonly CONFIG_DIR=$HOME/.config
readonly THEMES_DIR=$CONFIG_DIR/themes
readonly SELECTION_FILE=$CONFIG_DIR/theme
readonly CACHE_DIR=$HOME/.cache/theme
# The configs of these programs import their palette only from inside their own directory, so
# the Makefile stows them with --no-folding, which makes these real directories outside the repo.
readonly ROFI_DIR=$CONFIG_DIR/rofi
readonly EWW_CSS_DIR=$CONFIG_DIR/eww/css
readonly LSD_DIR=$CONFIG_DIR/lsd
readonly DUNST_DROP_IN_DIR=$CONFIG_DIR/dunst/dunstrc.d
readonly TMUX_THEMES_DIR=$CONFIG_DIR/tmux/themes
readonly VSCODIUM_SETTINGS=$CONFIG_DIR/VSCodium/User/settings.json
readonly PROMPT_TEMPLATE=$HOME/.ohmyposh/prompt.omp.json

# The colors that program configs reference by name, in the palette's UPPER_SNAKE form. Configs
# spell them in their own case: theme.bar-bg in X resources, @bar-bg in rofi, $bar-bg in eww.
readonly ROLES=(BAR_BG BG SURFACE OVERLAY MUTED SUBTEXT SUBTEXT_BRIGHT TEXT
  RED RED_DARK ORANGE YELLOW GREEN TEAL CYAN CYAN_DARK BLUE BLUE_DARK SAPPHIRE BLUSH)
readonly TERMINAL_COLORS=(COLOR{0..15})
readonly NAMES=(ICON_THEME VIM_COLORSCHEME AIRLINE_THEME WALLPAPER VSCODIUM_THEME TMUX_THEME
  DELTA_THEME)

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

# Sources the palette $1 and fails unless it sets every role, terminal color, and name.
load_palette () {
  local palette=$1 key
  local -a missing=()

  # shellcheck source=../../../../x11/.config/themes/alucard.env
  source "$palette" || return 1
  for key in "${ROLES[@]}" "${TERMINAL_COLORS[@]}" "${NAMES[@]}"; do
    [[ -n ${!key:-} ]] || missing+=("$key")
  done
  ((${#missing[@]} == 0)) || die "theme: $palette does not set ${missing[*]}"
}

# Fails when the directory $1 resolves outside ~/.config, as a stow-folded directory does, because
# a file written there would land in the repo.
require_unfolded () {
  local dir=$1
  [[ $(readlink -f "$dir") == "$(readlink -f "$CONFIG_DIR")"/* ]] \
    || die "theme: $dir links into $(readlink -f "$dir"); run make install in the dotfiles repo"
}

# Prints ROLE in the kebab case that X resources, rofi, and eww use, e.g. BAR_BG as bar-bg.
kebab () {
  local name=${1,,}
  printf '%s\n' "${name//_/-}"
}

xresources_palette () {
  local role
  for role in "${ROLES[@]}"; do
    printf 'theme.%s: %s\n' "$(kebab "$role")" "${!role}"
  done
}

rasi_palette () {
  local role
  printf '* {\n'
  for role in "${ROLES[@]}"; do
    printf '  %s: %s;\n' "$(kebab "$role")" "${!role}"
  done
  printf '}\n'
}

scss_palette () {
  local role
  for role in "${ROLES[@]}"; do
    printf "\$%s: %s;\n" "$(kebab "$role")" "${!role}"
  done
}

alacritty_colors () {
  cat << EOF
[bell]
  color = '$BAR_BG'

[colors.primary]
  background = '$BAR_BG'
  foreground = '$TEXT'

[colors.cursor]
  text = 'CellBackground'
  cursor = '$TEAL'

[colors.vi_mode_cursor]
  text = 'CellBackground'
  cursor = 'CellForeground'

[colors.search.matches]
  foreground = '$BG'
  background = '$GREEN'

[colors.search.focused_match]
  foreground = '$BG'
  background = '$ORANGE'

[colors.line_indicator]
  foreground = 'None'
  background = 'None'

[colors.selection]
  text = 'CellForeground'
  background = '$BG'

[colors.normal]
  black = '$COLOR0'
  red = '$COLOR1'
  green = '$COLOR2'
  yellow = '$COLOR3'
  blue = '$COLOR4'
  magenta = '$COLOR5'
  cyan = '$COLOR6'
  white = '$COLOR7'

[colors.bright]
  black = '$COLOR8'
  red = '$COLOR9'
  green = '$COLOR10'
  yellow = '$COLOR11'
  blue = '$COLOR12'
  magenta = '$COLOR13'
  cyan = '$COLOR14'
  white = '$COLOR15'
EOF
}

# dunst merges each section of a drop-in into the dunstrc section of the same name, so these
# sections set only colors, and dunstrc sets the rest.
dunst_drop_in () {
  cat << EOF
[global]
    icon_theme = "$ICON_THEME, Adwaita"

[urgency_low]
    background = "$BAR_BG"
    foreground = "$SUBTEXT"
    frame_color = "$BG"
    highlight = "$TEAL"

[urgency_normal]
    background = "$BAR_BG"
    foreground = "$TEXT"
    frame_color = "$BG"
    highlight = "$TEAL"

[urgency_critical]
    background = "$BAR_BG"
    foreground = "$TEXT"
    frame_color = "$RED"
    highlight = "$RED"
    format = "<b><span foreground='$RED'>%s</span></b>\n<span alpha='70%%'>%b</span>"

[volume_muted]
    highlight = "$SURFACE"

[success]
    frame_color = "$GREEN"

[warning]
    frame_color = "$YELLOW"

[error]
    frame_color = "$RED"

[info]
    frame_color = "$CYAN"
EOF
}

vim_theme () {
  printf 'colorscheme %s\n' "$VIM_COLORSCHEME"
  printf "let g:airline_theme = '%s'\n" "$AIRLINE_THEME"
}

# Prints the color $1 as the [r, g, b] list that lsd reads.
rgb () {
  local hex=${1#\#}
  printf '[%d, %d, %d]\n' "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}"
}

lsd_colors () {
  cat << EOF
user: $(rgb "$CYAN")
group: $(rgb "$TEXT")
permission:
  read: $(rgb "$BLUE")
  write: $(rgb "$COLOR5")
  exec: $(rgb "$CYAN")
  exec-sticky: $(rgb "$CYAN")
  no-access: $(rgb "$RED")
date:
  hour-old: $(rgb "$SUBTEXT")
  day-old: $(rgb "$OVERLAY")
  older: $(rgb "$BG")
size:
  none: $(rgb "$BG")
  small: $(rgb "$GREEN")
  medium: $(rgb "$ORANGE")
  large: $(rgb "$RED")
inode:
  valid: $(rgb "$TEXT")
  invalid: $(rgb "$RED")
links:
  valid: $(rgb "$CYAN")
  invalid: $(rgb "$RED")
tree-edge: $(rgb "$BLUE")
EOF
}

# Prints the oh-my-posh prompt template with the palette whose names its segments reference.
prompt () {
  jq --arg text "$BAR_BG" --arg base "$BLUSH" --arg filepath "$CYAN" --arg modified "$YELLOW" \
    --arg green "$GREEN" --arg red "$RED" --arg cyan "$CYAN" '
    .palette = {
      text: $text, bg_base: $base, bg_filepath: $filepath, bg_modified: $modified,
      bg_stable: $green, bg_unstable: $red, arrow_1: $green, arrow_2: $red, arrow_3: $cyan,
      cyan: $cyan, green: $green
    }' "$PROMPT_TEMPLATE"
}

delta_gitconfig () {
  printf '[delta]\nsyntax-theme = %s\n' "$DELTA_THEME"
}

# VSCodium reads its theme only from its settings.json, which the repo tracks, so this edits the
# colorTheme line in place; sed follows the stow link to the repo file rather than replacing it.
set_vscodium_theme () {
  [[ -f $VSCODIUM_SETTINGS ]] || return 0
  grep -q '^ *"workbench.colorTheme": ' "$VSCODIUM_SETTINGS" \
    || die "theme: $VSCODIUM_SETTINGS sets no workbench.colorTheme"
  sed -i --follow-symlinks "s|^\( *\"workbench.colorTheme\": \)\".*\"|\1\"$VSCODIUM_THEME\"|" \
    "$VSCODIUM_SETTINGS" || die "theme: editing $VSCODIUM_SETTINGS failed"
}

render () {
  local palette
  palette=$(selected_palette) || die 'theme: no palette to render'
  load_palette "$palette"

  require_unfolded "$ROFI_DIR"
  require_unfolded "$EWW_CSS_DIR"
  require_unfolded "${DUNST_DROP_IN_DIR%/*}"
  require_unfolded "$LSD_DIR"
  [[ -f $TMUX_THEMES_DIR/$TMUX_THEME.conf ]] \
    || die "theme: no tmux theme $TMUX_THEME.conf in $TMUX_THEMES_DIR"
  mkdir -p "$CACHE_DIR" "$DUNST_DROP_IN_DIR" || die 'theme: creating the output directories failed'

  cp "$palette" "$CACHE_DIR/palette.sh" || die 'theme: copying the palette failed'
  xresources_palette > "$CACHE_DIR/xresources"
  alacritty_colors > "$CACHE_DIR/alacritty.toml"
  vim_theme > "$CACHE_DIR/vim.vim"
  rasi_palette > "$ROFI_DIR/palette.rasi"
  scss_palette > "$EWW_CSS_DIR/_palette.scss"
  dunst_drop_in > "$DUNST_DROP_IN_DIR/50-theme.conf"
  delta_gitconfig > "$CACHE_DIR/gitconfig"
  cp "$TMUX_THEMES_DIR/$TMUX_THEME.conf" "$CACHE_DIR/tmux.conf" \
    || die 'theme: copying the tmux theme failed'
  lsd_colors > "$LSD_DIR/colors.yaml"
  prompt > "$CACHE_DIR/prompt.omp.json" || die "theme: rendering $PROMPT_TEMPLATE failed"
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
