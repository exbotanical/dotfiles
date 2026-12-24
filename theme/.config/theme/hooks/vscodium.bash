#!/usr/bin/env bash
# Sets VSCodium's workbench.colorTheme to the palette's vscodium.theme. VSCodium reads its theme
# only from its settings.json, which the repo tracks, so this edits that line in place; sed follows
# the stow link to the repo file and keeps the link.
set -euo pipefail

readonly SETTINGS=$HOME/.config/VSCodium/User/settings.json

die () {
  printf '%s\n' "$@" >&2
  exit 1
}

main () {
  local theme
  [[ -f $SETTINGS ]] || return 0
  theme=$(jq -r '.vscodium.theme // empty' "$THEME_PALETTE") || die "vscodium: reading $THEME_PALETTE failed"
  [[ -n $theme ]] || die "vscodium: the palette $THEME_NAME sets no vscodium.theme"
  grep -q '^ *"workbench.colorTheme": ' "$SETTINGS" || die "vscodium: $SETTINGS sets no workbench.colorTheme"
  sed -i --follow-symlinks "s|^\( *\"workbench.colorTheme\": \)\".*\"|\1\"$theme\"|" "$SETTINGS" \
    || die "vscodium: editing $SETTINGS failed"
}

main "$@"
