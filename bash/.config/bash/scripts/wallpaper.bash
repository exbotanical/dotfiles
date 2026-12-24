#!/usr/bin/env bash

# Draws the wallpaper on every monitor
# Usage: wallpaper

set -euo pipefail

# WALLPAPER comes from the selected theme, which theme writes.
# shellcheck source=../../../../theme/.config/theme/templates/cache/palette.sh.tmpl
source "$HOME/.cache/theme/palette.sh"

feh --no-fehbg --bg-fill "$HOME/.config/assets/$WALLPAPER"
