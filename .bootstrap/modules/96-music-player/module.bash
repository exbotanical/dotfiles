# Enables and starts the user services of the music player:
#   mpd.service             MPD, which plays the beets library (mpd/.config/mpd/mpd.conf)
#   mpd-mpris.service       the MPRIS bridge, through which playerctl and the eww bar see MPD
#   beets-mpdstats.service  `beet mpdstats`, which records the tracks MPD plays in the beets library
# MPD ships mpd.socket too, and MPD ignores bind_to_address under socket activation, so this
# module leaves mpd.socket disabled.
# MPD writes its database and state into FOLDERS, which mpd.conf names and MPD does not create.
readonly FOLDERS=("$HOME/.cache/mpd" "$HOME/.local/state/mpd/playlists")
readonly SERVICES=(mpd.service mpd-mpris.service beets-mpdstats.service)

# systemctl --user needs the session's user manager, which a headless login may not have.
module::applies () {
  [[ $DISTRO == arch && $PROFILE == desktop ]] && has mpd && has mpd-mpris && has beet \
    && systemctl --user show-environment &> /dev/null
}

module::install () {
  local service

  mkdir -p "${FOLDERS[@]}"
  log '[=] mpd folders'

  # Reloads the user manager so that it sees the beets-mpdstats unit that 90-dotfiles linked.
  systemctl --user daemon-reload

  for service in "${SERVICES[@]}"; do
    if systemctl --user is-enabled --quiet "$service" && systemctl --user is-active --quiet "$service"; then
      log "[=] $service"
      continue
    fi
    systemctl --user enable --now "$service"
    log "[+] $service"
  done
}

# pacman upgrades the packages, and the services pin no version.
module::outdated () {
  :
}
