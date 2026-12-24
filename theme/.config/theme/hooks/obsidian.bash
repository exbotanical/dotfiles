#!/usr/bin/env bash
# Copies the rendered Obsidian snippet into each vault that an Obsidian registry lists, as
# .obsidian/snippets/palette.css, and adds palette to the enabled snippets of the vault's
# appearance.json when it is not there.
set -euo pipefail

readonly SNIPPET=$HOME/.cache/theme/obsidian.css
# The vault lists of a native Obsidian and of the Flatpak.
readonly REGISTRIES=("$HOME/.config/obsidian/obsidian.json"
  "$HOME/.var/app/md.obsidian.Obsidian/config/obsidian/obsidian.json")

die () {
  printf '%s\n' "$@" >&2
  exit 1
}

install_snippet () {
  local vault=$1 appearance=$1/.obsidian/appearance.json
  if ! mkdir -p "$vault/.obsidian/snippets" || ! cp "$SNIPPET" "$vault/.obsidian/snippets/palette.css"; then
    die "obsidian: writing the snippet of $vault failed"
  fi
  [[ -f $appearance ]] || printf '{}\n' > "$appearance"
  jq -e '.enabledCssSnippets // [] | index("palette")' "$appearance" > /dev/null && return 0
  if ! jq '.enabledCssSnippets = ((.enabledCssSnippets // []) + ["palette"])' "$appearance" \
    > "$appearance.part" || ! mv "$appearance.part" "$appearance"; then
    die "obsidian: enabling the snippet in $appearance failed"
  fi
}

main () {
  local registry vault
  for registry in "${REGISTRIES[@]}"; do
    [[ -f $registry ]] || continue
    while read -r vault; do
      if [[ -d $vault/.obsidian ]]; then
        install_snippet "$vault"
      fi
    done < <(jq -r '.vaults[]?.path' "$registry")
  done
}

main "$@"
