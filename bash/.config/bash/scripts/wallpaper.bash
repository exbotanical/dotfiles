#!/usr/bin/env bash

# Draws the wallpaper on every monitor
# Usage: wallpaper

set -euo pipefail

# WALLPAPER comes from the selected theme, which the theme script writes.
# shellcheck source=../../../../x11/.config/themes/alucard.env
source "$HOME/.cache/theme/palette.sh"

feh --no-fehbg --bg-fill "$HOME/.config/assets/$WALLPAPER"
