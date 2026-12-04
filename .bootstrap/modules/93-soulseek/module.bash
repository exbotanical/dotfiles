# Prepares the Soulseek setup: its folders, ClamAV signatures for the batch scan, the ClamAV
# daemon that beets-manager scans through, and the Batch Search plugin of Nicotine+.
# clamav-freshclam-once.timer, which the clamav package ships, runs freshclam daily and catches
# up after a missed day; freshclam then has the daemon reload the signatures (NotifyClamd in
# /etc/clamav/freshclam.conf).
# Each run replaces the plugin with the one on the PLUGIN_BRANCH branch of PLUGIN_REPO, from the
# source archive that GitHub serves for the branch, so the install needs no release and no clone.
# Nicotine+ keys a plugin and its saved settings by the plugin's folder name, so the folder is
# always batch_search, and a replacement keeps the settings.
readonly FOLDERS=(
  "$HOME/Downloads/soulseek/incomplete"
  "$HOME/Downloads/soulseek/received"
  "$HOME/Downloads/soulseek-quarantine"
  "$HOME/.local/share/beets/review"
)
readonly SIGNATURES_DIR=/var/lib/clamav
readonly FRESHCLAM_TIMER=clamav-freshclam-once.timer
readonly CLAMD_SERVICE=clamav-daemon.service
readonly PLUGIN_REPO=https://github.com/exbotanical/nicotine-batch-search
readonly PLUGIN_RAW=https://raw.githubusercontent.com/exbotanical/nicotine-batch-search
readonly PLUGIN_BRANCH=master
readonly PLUGIN_NAME=batch_search
readonly PLUGIN_DIR=$HOME/.local/share/nicotine/plugins/$PLUGIN_NAME

module::applies () {
  [[ $DISTRO == arch ]] && has nicotine && has freshclam && has curl
}

module::install () {
  mkdir -p "${FOLDERS[@]}"
  log '[=] soulseek folders'

  if systemctl is-enabled --quiet "$FRESHCLAM_TIMER"; then
    log "[=] $FRESHCLAM_TIMER"
  else
    sudo systemctl enable --now "$FRESHCLAM_TIMER"
    log "[+] $FRESHCLAM_TIMER"
  fi

  if compgen -G "$SIGNATURES_DIR/main.c[lv]d" > /dev/null; then
    log '[=] ClamAV signatures'
  else
    sudo freshclam
  fi

  # clamd refuses to start without signatures, which the step above provides
  if systemctl is-enabled --quiet "$CLAMD_SERVICE"; then
    log "[=] $CLAMD_SERVICE"
  else
    sudo systemctl enable --now "$CLAMD_SERVICE"
    log "[+] $CLAMD_SERVICE"
  fi

  install_plugin
}

# pacman upgrades the packages, and the timer the signatures. Install replaces the plugin on
# every run, so this reports when the Version in the PLUGININFO of PLUGIN_BRANCH differs from the
# installed one, i.e. when a run would change the plugin.
module::outdated () {
  local installed=none latest
  if [[ -f $PLUGIN_DIR/PLUGININFO ]]; then
    installed=$(plugin_version < "$PLUGIN_DIR/PLUGININFO")
  fi
  latest=$(curl -fsSL "$PLUGIN_RAW/$PLUGIN_BRANCH/$PLUGIN_NAME/PLUGININFO" | plugin_version)
  bootstrap::report_outdated "$PLUGIN_NAME" "$installed" "$latest"
}

# Prints the Version of the PLUGININFO on stdin, a line such as `Version = "0.1.0"`.
plugin_version () {
  sed -n 's/^Version = "\(.*\)"$/\1/p'
}

install_plugin () {
  local plugins_dir=${PLUGIN_DIR%/*}
  work=
  trap 'rm -rf "${work:-}"' EXIT

  # Extracts beside the plugin folder so that the swap is two renames, and Nicotine+ never
  # loads a partial plugin.
  mkdir -p "$plugins_dir"
  work=$(mktemp -d "$plugins_dir/.$PLUGIN_NAME.XXXXXX")
  curl -fsSL "$PLUGIN_REPO/archive/refs/heads/$PLUGIN_BRANCH.tar.gz" \
    | tar -xz -C "$work" --strip-components=1 --wildcards "*/$PLUGIN_NAME/*" \
    || die "[!] downloading $PLUGIN_NAME from $PLUGIN_REPO failed"
  [[ -f $work/$PLUGIN_NAME/PLUGININFO ]] || die "[!] the $PLUGIN_REPO archive has no $PLUGIN_NAME/PLUGININFO"

  if [[ -d $PLUGIN_DIR ]]; then
    mv "$PLUGIN_DIR" "$work/previous" || die "[!] moving the installed $PLUGIN_NAME aside failed"
  fi
  if ! mv "$work/$PLUGIN_NAME" "$PLUGIN_DIR"; then
    [[ -d $work/previous ]] && mv "$work/previous" "$PLUGIN_DIR"
    die "[!] installing $PLUGIN_NAME failed"
  fi
  log "[+] $PLUGIN_NAME $(plugin_version < "$PLUGIN_DIR/PLUGININFO")"
}
