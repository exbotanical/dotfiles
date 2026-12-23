#!/usr/bin/env bash

# Selects and applies the desktop theme. Each theme is a palette, ~/.config/themes/<name>.toml,
# which may extend another palette and set only what differs from it; ~/.config/theme names the
# selected one. render fills each template that ~/.config/themes/templates/manifest lists with the
# palette and writes it where that program's config imports it; ~/.xprofile runs render at login.
# set saves the selection, reapplies ~/.xprofile, and reloads the running programs. show prints a
# palette, or every palette, as JSON, and import writes a palette from a base24 or base16 scheme.
# The bootstrap installs the upstream themes, packages, and plugins that every palette names.
# Usage: theme list | theme show [NAME] | theme render | theme set NAME | theme import SCHEME NAME

readonly CONFIG_DIR=$HOME/.config
readonly THEMES_DIR=${THEMES_DIR:-$CONFIG_DIR/themes}
readonly TEMPLATES_DIR=$THEMES_DIR/templates
readonly SELECTION_FILE=$CONFIG_DIR/theme
readonly CACHE_DIR=$HOME/.cache/theme
readonly VSCODIUM_SETTINGS=$CONFIG_DIR/VSCodium/User/settings.json
# The vault lists of a native Obsidian and of the Flatpak.
readonly OBSIDIAN_REGISTRIES=("$CONFIG_DIR/obsidian/obsidian.json"
  "$HOME/.var/app/md.obsidian.Obsidian/config/obsidian/obsidian.json")

# Turns the array of parsed palettes into an object of name to palette, each merged over the
# palettes it extends. A palette's default flag stays its own.
read -r -d '' RESOLVE_JQ << 'EOF'
([$names, .] | transpose | map({key: .[0], value: .[1]}) | from_entries) as $raw
| def resolve($name; $depth):
    if $depth > 8 then error("\($name) extends itself")
    else ($raw[$name] // error("no palette \($name) to extend")) as $palette
      | if $palette.extends == null then $palette
        else (resolve($palette.extends; $depth + 1) | del(.default)) * $palette | del(.extends)
        end
    end;
$raw | with_entries(.value = resolve(.key; 0))
EOF
readonly RESOLVE_JQ

# Replaces each %{path} of $template with the palette's value at that dotted path, and each
# %{path | filter} with what the filter makes of the value: rgb turns #rrggbb into [r, g, b],
# channels into r, g, b, and tmux turns a table into one `set -g name value` line per entry.
read -r -d '' RENDER_JQ << 'EOF'
def byte: explode | map(if . >= 97 then . - 87 elif . >= 65 then . - 55 else . - 48 end)
  | .[0] * 16 + .[1];
def rgb: ltrimstr("#") | "[\(.[0:2] | byte), \(.[2:4] | byte), \(.[4:6] | byte)]";
def channels: ltrimstr("#") | "\(.[0:2] | byte), \(.[2:4] | byte), \(.[4:6] | byte)";
def tmux: to_entries | map("set -g \(.key) \(.value)") | join("\n");
$template | gsub("%\\{(?<path>[a-z0-9_.]+)( *\\| *(?<filter>[a-z]+))?\\}";
  .path as $path | .filter as $filter
  | ($palette | getpath($path | split("."))) as $value
  | if $value == null then error("\($path) is unset") else . end
  | if $filter == null then $value | tostring
    elif $filter == "rgb" then $value | rgb
    elif $filter == "channels" then $value | channels
    elif $filter == "tmux" then $value | tmux
    else error("no filter \($filter)")
    end)
EOF
readonly RENDER_JQ

# Prints a palette of the scheme, base24 or base16, for the palette name $name. base16 lacks base10
# to base17, so its bright terminal colors fall back to the normal ones, as the base24 spec
# prescribes. Each *_dark role is 82% of its hue's RGB.
read -r -d '' IMPORT_JQ << 'EOF'
def byte: explode | map(if . >= 97 then . - 87 elif . >= 65 then . - 55 else . - 48 end)
  | .[0] * 16 + .[1];
def hex: [(. / 16 | floor), (. % 16)] | map("0123456789abcdef"[.:. + 1]) | add;
def dark: ltrimstr("#") | [.[0:2], .[2:4], .[4:6]] | map(byte * 0.82 | round | hex)
  | "#" + add;
(.palette // .) as $palette
| ($palette | with_entries(.key |= ascii_downcase | .value |= ascii_downcase)) as $b
| ($b + {base12: ($b.base12 // $b.base08), base13: ($b.base13 // $b.base0a),
    base14: ($b.base14 // $b.base0b), base15: ($b.base15 // $b.base0c),
    base16: ($b.base16 // $b.base0d), base17: ($b.base17 // $b.base0e)}) as $b
| [
    ("# \(.name // $name), imported from its \(.system // "base16") scheme"
      + " by \(.author // "an unknown author")."),
    "# Add the upstream themes and the wallpaper, or set extends to a palette that names them.",
    "",
    "[colors]",
    ({bar_bg: $b.base00, bg: $b.base02, surface: $b.base03, overlay: $b.base03,
      muted: $b.base04, subtext: $b.base04, subtext_bright: $b.base06, text: $b.base05,
      red: $b.base08, red_dark: ($b.base08 | dark), orange: $b.base09, yellow: $b.base0a,
      green: $b.base0b, teal: $b.base0c, cyan: $b.base0c, cyan_dark: ($b.base0c | dark),
      blue: $b.base0d, blue_dark: ($b.base0d | dark), sapphire: $b.base16, blush: $b.base0e}
      | to_entries[] | "  \(.key) = '\(.value)'"),
    "",
    "[terminal]",
    ({black: $b.base00, red: $b.base08, green: $b.base0b, yellow: $b.base0a, blue: $b.base0d,
      magenta: $b.base0e, cyan: $b.base0c, white: $b.base05, bright_black: $b.base03,
      bright_red: $b.base12, bright_green: $b.base14, bright_yellow: $b.base13,
      bright_blue: $b.base16, bright_magenta: $b.base17, bright_cyan: $b.base15,
      bright_white: $b.base07}
      | to_entries[] | "  \(.key) = '\(.value)'")
  ]
| join("\n")
EOF
readonly IMPORT_JQ

die () {
  printf '%s\n' "$@" >&2
  exit 1
}

usage () {
  printf '%s\n' 'Usage: theme list | theme show [NAME] | theme render | theme set NAME' \
    '       theme import SCHEME NAME' >&2
  exit 2
}

list_themes () {
  local file
  for file in "$THEMES_DIR"/*.toml; do
    [[ -f $file ]] || continue
    file=${file##*/}
    printf '%s\n' "${file%.toml}"
  done
}

# Prints every palette as one JSON object of name to palette, each merged over those it extends.
# tomlq parses all of them in one run.
palettes () {
  local -a files
  local raw names
  files=("$THEMES_DIR"/*.toml)
  [[ -f ${files[0]} ]] || die "theme: no palettes in $THEMES_DIR"
  names=$(list_themes | jq -R . | jq -cs .)
  raw=$(tomlq -s -c . "${files[@]}") || die "theme: parsing the palettes in $THEMES_DIR failed"
  jq -c --argjson names "$names" "$RESOLVE_JQ" <<< "$raw" \
    || die "theme: resolving the palettes in $THEMES_DIR failed"
}

# Prints the selected palette's name, or the default palette's when ~/.config/theme names none.
selected_name () {
  local name file
  name=$(cat "$SELECTION_FILE" 2> /dev/null) || true
  if [[ -n $name && -f $THEMES_DIR/$name.toml ]]; then
    printf '%s\n' "$name"
    return
  fi
  [[ -z $name ]] || printf 'theme: no palette %s.toml; using the default\n' "$name" >&2
  file=$(grep -l -x 'default = true' "$THEMES_DIR"/*.toml | head -1)
  [[ -n $file ]] || die "theme: no palette in $THEMES_DIR sets default = true"
  file=${file##*/}
  printf '%s\n' "${file%.toml}"
}

# Prints each template of the manifest and its destination, separated by a tab, with ~ expanded.
manifest_entries () {
  local template destination
  while read -r template destination; do
    [[ -z $template || $template == \#* ]] && continue
    printf '%s\t%s\n' "$TEMPLATES_DIR/$template" "${destination/#\~/$HOME}"
  done < "$TEMPLATES_DIR/manifest"
}

# Fails when the nearest existing directory of the destination $1 resolves through a link, as a
# stow-folded directory does, because a file written there would land in the repo.
check_destination () {
  local dir=${1%/*}
  while [[ ! -e $dir ]]; do
    dir=${dir%/*}
  done
  [[ $(readlink -f "$dir") == "$(readlink -f "$HOME")${dir#"$HOME"}" ]] \
    || die "theme: $dir links into $(readlink -f "$dir"); run make install in the dotfiles repo"
}

# Prints the vim-plug call for the colorscheme plugin of every palette in the palettes $1, which
# vim/.vim/plugins sources, so switching themes needs no PlugInstall.
vim_plugins () {
  jq -r '.[] | select(.vim.plugin)
    | "call plug#(\(.vim.plugin | @json), {\"as\": \(.vim.colorscheme | @json)})"' <<< "$1" \
    | sort -u
}

# VSCodium reads its theme only from its settings.json, which the repo tracks, so this edits the
# colorTheme line in place to $1; sed follows the stow link to the repo file and keeps the link.
set_vscodium_theme () {
  local theme=$1
  [[ -f $VSCODIUM_SETTINGS ]] || return 0
  [[ -n $theme ]] || die 'theme: the palette sets no vscodium.theme'
  grep -q '^ *"workbench.colorTheme": ' "$VSCODIUM_SETTINGS" \
    || die "theme: $VSCODIUM_SETTINGS sets no workbench.colorTheme"
  sed -i --follow-symlinks "s|^\( *\"workbench.colorTheme\": \)\".*\"|\1\"$theme\"|" \
    "$VSCODIUM_SETTINGS" || die "theme: editing $VSCODIUM_SETTINGS failed"
}

# Copies the rendered Obsidian snippet into each vault that an Obsidian registry lists, as
# .obsidian/snippets/palette.css, and adds palette to the enabled snippets of the vault's
# appearance.json when it is not there.
install_obsidian_snippets () {
  local registry vault appearance
  for registry in "${OBSIDIAN_REGISTRIES[@]}"; do
    [[ -f $registry ]] || continue
    while read -r vault; do
      [[ -d $vault/.obsidian ]] || continue
      if ! mkdir -p "$vault/.obsidian/snippets" \
        || ! cp "$CACHE_DIR/obsidian.css" "$vault/.obsidian/snippets/palette.css"; then
        die "theme: writing the Obsidian snippet of $vault failed"
      fi
      appearance=$vault/.obsidian/appearance.json
      [[ -f $appearance ]] || printf '{}\n' > "$appearance"
      jq -e '.enabledCssSnippets // [] | index("palette")' "$appearance" > /dev/null && continue
      if ! jq '.enabledCssSnippets = ((.enabledCssSnippets // []) + ["palette"])' "$appearance" \
        > "$appearance.part" || ! mv "$appearance.part" "$appearance"; then
        die "theme: enabling the Obsidian snippet in $appearance failed"
      fi
    done < <(jq -r '.vaults[]?.path' "$registry")
  done
}

# Renders every template into a staging directory before it moves any into place, so a palette
# that leaves a referenced value unset keeps the previous theme whole.
render () {
  local all name palette template destination i
  local -a entries
  all=$(palettes) || exit 1
  name=$(selected_name) || exit 1
  palette=$(jq -c --arg name "$name" '.[$name]' <<< "$all")
  mapfile -t entries < <(manifest_entries)

  Staging=$(mktemp -d) || die 'theme: creating a staging directory failed'
  trap 'rm -rf "$Staging"' EXIT
  for i in "${!entries[@]}"; do
    IFS=$'\t' read -r template destination <<< "${entries[i]}"
    check_destination "$destination"
    jq -nj --argjson palette "$palette" --rawfile template "$template" "$RENDER_JQ" \
      > "$Staging/$i" || die "theme: rendering ${template##*/} with $name failed"
  done
  vim_plugins "$all" > "$Staging/vim-plugins.vim"

  mkdir -p "$CACHE_DIR" || die "theme: creating $CACHE_DIR failed"
  for i in "${!entries[@]}"; do
    IFS=$'\t' read -r template destination <<< "${entries[i]}"
    mkdir -p "${destination%/*}" || die "theme: creating ${destination%/*} failed"
    mv "$Staging/$i" "$destination" || die "theme: writing $destination failed"
  done
  mv "$Staging/vim-plugins.vim" "$CACHE_DIR/vim-plugins.vim" \
    || die 'theme: writing vim-plugins.vim failed'
  install_obsidian_snippets
  set_vscodium_theme "$(jq -r '.vscodium.theme // empty' <<< "$palette")"
}

# Prints the palette $1, or every palette when $1 is absent, as JSON.
show () {
  local all
  all=$(palettes) || exit 1
  if (($# == 0)); then
    jq . <<< "$all"
    return
  fi
  [[ -f $THEMES_DIR/$1.toml ]] || die "theme: no palette $1.toml in $THEMES_DIR"
  jq --arg name "$1" '.[$name]' <<< "$all"
}

# Writes the palette $2 from $1, the YAML file of a tinted-theming base24 or base16 scheme.
import_scheme () {
  local scheme=$1 name=$2 destination=$THEMES_DIR/$2.toml
  [[ -f $scheme ]] || die "theme: no scheme file $scheme"
  [[ ! -e $destination ]] || die "theme: $destination exists"
  yq -r --arg name "$name" "$IMPORT_JQ" "$scheme" > "$destination.part" \
    || {
      rm -f "$destination.part"
      die "theme: reading the scheme $scheme failed"
    }
  mv "$destination.part" "$destination" || die "theme: writing $destination failed"
  printf 'theme: wrote %s\n' "$destination"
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

set_theme () {
  local name=$1
  [[ -f $THEMES_DIR/$name.toml ]] || die "theme: no palette $name.toml in $THEMES_DIR"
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
    show,1 | show,2) show "${@:2}" ;;
    render,1) render ;;
    set,2) set_theme "$2" ;;
    import,3) import_scheme "$2" "$3" ;;
    *) usage ;;
  esac
}

# stop here if being sourced
return 2> /dev/null

set -euo pipefail

main "$@"
