# Installs the X server input configuration beside this file into /etc/X11/xorg.conf.d. X reads
# it at startup, so a change takes effect when X restarts.
readonly CONF_NAME=50-ignore-bluez-mcs.conf
readonly CONF_SOURCE=${BASH_SOURCE[0]%/*}/$CONF_NAME
readonly CONF_TARGET=/etc/X11/xorg.conf.d/$CONF_NAME

module::applies () {
  [[ $PROFILE == desktop ]]
}

module::install () {
  if cmp -s "$CONF_SOURCE" "$CONF_TARGET"; then
    log "[=] $CONF_TARGET"
    return 0
  fi
  sudo install -D -m 0644 "$CONF_SOURCE" "$CONF_TARGET" || die "[!] installing $CONF_TARGET failed"
  log "[+] $CONF_TARGET"
}

module::outdated () {
  :
}
