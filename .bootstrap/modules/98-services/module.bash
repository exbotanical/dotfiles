# Links into the user manager each unit of systemd/units that this machine's profile lists in
# SERVICES (x11/.config/machines/<name>.env), and disables and unlinks each other unit of
# systemd/units. It also removes each dangling link in ~/.config/systemd/user that points into the
# repo, such as one that make install left when a unit moved. Then it enables lingering, which
# starts the user manager at boot and keeps the services running without a session, and runs
# `system apply`, which enables and starts each linked unit whose [X-System] section sets
# Enabled=yes, and stops and disables each set to no. A unit without an [X-System] section, such
# as the service of a timer, is only linked. 46-releases installs system, and the modules before
# this one install the programs the units run.
readonly UNITS_DIR=$REPO_DIR/systemd/units
readonly USER_UNITS_DIR=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user
readonly MACHINES_DIR=$REPO_DIR/x11/.config/machines
readonly MACHINE_FILE=$HOME/.config/machine
readonly SYSTEM_BIN=$HOME/.local/bin/system

# systemctl --user needs the session's user manager, which a headless login may not have.
module::applies () {
  [[ $PROFILE == desktop ]] && systemctl --user show-environment &> /dev/null
}

module::install () {
  local unit listed
  listed=$(machine_services | paste -s -d ,) || die '[!] reading the SERVICES of the machine profile failed'
  remove_dangling_links
  for unit in "$UNITS_DIR"/*; do
    if bootstrap::listed "${unit##*/}" "$listed"; then
      link_unit "$unit"
    else
      unlink_unit "$unit"
    fi
  done
  systemctl --user daemon-reload || die '[!] systemctl --user daemon-reload failed'
  enable_linger
  "$SYSTEM_BIN" apply || die '[!] system apply failed'
}

module::outdated () {
  :
}

# Prints each unit that the SERVICES array of the selected machine profile lists, one per line.
machine_services () {
  local name
  # shellcheck source=../../../x11/.config/machines/select.bash
  source "$MACHINES_DIR/select.bash"
  name=$(machines_select "$MACHINES_DIR" "$(cat "$MACHINE_FILE" 2> /dev/null)") || return 1
  (
    SERVICES=()
    # The profile with the most keys, for the linter; the selected one is sourced.
    # shellcheck source=../../../x11/.config/machines/eve.env
    source "$MACHINES_DIR/$name.env"
    printf '%s\n' "${SERVICES[@]}"
  )
}

remove_dangling_links () {
  local link
  for link in "$USER_UNITS_DIR"/*; do
    [[ -L $link && ! -e $link && $(readlink -m "$link") == "$REPO_DIR"/* ]] || continue
    systemctl --user disable "${link##*/}" &> /dev/null || :
    rm -f -- "$link" || die "[!] removing $link failed"
    log "[-] ${link##*/} (dangling)"
  done
}

link_unit () {
  local unit=$1 link=$USER_UNITS_DIR/${1##*/}
  if [[ $(readlink -m "$link") == "$unit" ]]; then
    log "[=] ${unit##*/}"
    return 0
  fi
  [[ ! -e $link && ! -L $link ]] || die "[!] $link exists and is not a link to $unit"
  systemctl --user link "$unit" > /dev/null || die "[!] linking ${unit##*/} failed"
  log "[+] ${unit##*/}"
}

# systemctl disable also removes the link that systemctl link made.
unlink_unit () {
  local unit=$1 link=$USER_UNITS_DIR/${1##*/}
  [[ $(readlink -m "$link") == "$unit" ]] || return 0
  systemctl --user disable --now "${unit##*/}" &> /dev/null || die "[!] disabling ${unit##*/} failed"
  rm -f -- "$link" || die "[!] removing $link failed"
  log "[-] ${unit##*/}"
}

enable_linger () {
  if [[ $(loginctl show-user "$USER" --property=Linger --value) == yes ]]; then
    log '[=] linger'
    return 0
  fi
  loginctl enable-linger "$USER" || die '[!] loginctl enable-linger failed'
  log '[+] linger'
}
