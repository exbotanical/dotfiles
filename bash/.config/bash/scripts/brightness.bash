#!/usr/bin/env bash

# Brightness control script with dunst notifications
# Usage: brightness [up|down] [step]

set -euo pipefail

BRIGHTNESS_STEP="${2:-5}"

get_brightness () {
  brightnessctl -m | cut -d, -f4 | tr -d %
}

notify_brightness () {
  local brightness
  brightness=$(get_brightness)
  notify-send -a "brightness" -u low -r 9991 -h int:value:"$brightness" -i "display-brightness-symbolic" "Brightness: ${brightness}%"
}

case "${1:-}" in
  up)
    brightnessctl -q set "${BRIGHTNESS_STEP}%+"
    notify_brightness
    ;;
  down)
    brightnessctl -q set "${BRIGHTNESS_STEP}%-"
    # The backlight's lowest level still lights the panel, so 0% turns the display off through
    # DPMS instead; X turns it back on at the next key press or pointer motion.
    if (($(get_brightness) == 0)); then
      xset dpms force off
    else
      notify_brightness
    fi
    ;;
  *)
    echo "Usage: $0 [up|down] [step]"
    echo "  up    - Increase brightness by step% (default: 5%)"
    echo "  down  - Decrease brightness by step% (default: 5%)"
    exit 1
    ;;
esac
