# Serves each local site in the sites file beside this file at http://NAME, on Arch and Ubuntu: a block of /etc/hosts
# between HOSTS_BEGIN and HOSTS_END maps each NAME to 127.0.0.1, and Caddy listens on 127.0.0.1
# port 80 and forwards each site's requests to its port on 127.0.0.1. Port 80 is below 1024, so
# only root may bind it, and caddy.service, a system unit, binds it for every site.
# Each run rewrites the hosts block and SITES_TARGET from the sites file, so a removed site loses
# its name and its proxy, and installs the Caddyfile beside this file in place of the package's.
# Caddy restarts when its Caddyfile or drop-in changed, and reloads when only the sites changed.
# Caddy keeps the Host header of a proxied request
# (https://caddyserver.com/docs/caddyfile/directives/reverse_proxy#headers), so each service
# sees the request's NAME.
readonly MODULE_DIR=${BASH_SOURCE[0]%/*}
readonly SITES=$MODULE_DIR/sites
readonly CADDYFILE_SOURCE=$MODULE_DIR/Caddyfile
readonly CADDYFILE_TARGET=/etc/caddy/Caddyfile
readonly SITES_TARGET=/etc/caddy/conf.d/local-sites.caddy
# The admin socket of the Caddyfile is in /run/caddy, which the caddy.service of the Ubuntu package
# does not create, so a drop-in has systemd create it for the caddy user.
readonly RUNTIME_DROP_IN=/etc/systemd/system/caddy.service.d/runtime-directory.conf
readonly RUNTIME_DROP_IN_TEXT=$'[Service]\nRuntimeDirectory=caddy'
readonly HOSTS=/etc/hosts
readonly HOSTS_BEGIN='# BEGIN 91-local-sites'
readonly HOSTS_END='# END 91-local-sites'
readonly LOOPBACK=127.0.0.1
readonly CADDY_SERVICE=caddy.service
# A lowercase DNS name, then a port.
readonly SITE_LINE='^[a-z0-9]([a-z0-9.-]*[a-z0-9])? [0-9]+$'

module::applies () {
  [[ $DISTRO == arch || $DISTRO == ubuntu ]] && has caddy
}

module::install () {
  local lines hosts changed=0 restart=0
  lines=$(bootstrap::read_list "$SITES")
  check_sites "$lines"
  hosts=$(hosts_with_block "$lines") || die "[!] reading $HOSTS failed"

  install_text "$HOSTS" "$hosts" || :
  install_text "$CADDYFILE_TARGET" "$(< "$CADDYFILE_SOURCE")" || restart=1
  install_text "$SITES_TARGET" "$(caddy_sites "$lines")" || changed=1
  if ! install_text "$RUNTIME_DROP_IN" "$RUNTIME_DROP_IN_TEXT"; then
    sudo systemctl daemon-reload || die '[!] systemctl daemon-reload failed'
    restart=1
  fi
  caddy validate --config "$CADDYFILE_TARGET" --adapter caddyfile &> /dev/null \
    || die "[!] caddy validate rejects $CADDYFILE_TARGET; run it to see why"
  start_caddy "$changed" "$restart"
}

module::outdated () {
  :
}

# Dies unless each of lines $1 is a name and a port.
check_sites () {
  local line
  while IFS= read -r line; do
    [[ -z $line || $line =~ $SITE_LINE ]] || die "[!] $SITES: not a name and a port: $line"
  done <<< "$1"
}

# Prints /etc/hosts without its block, then a block that maps each name of sites $1 to LOOPBACK.
# Returns 1, so that no caller replaces the file, when /etc/hosts is unreadable or has no other line.
hosts_with_block () {
  local name port rest
  rest=$(sed "/^$HOSTS_BEGIN\$/,/^$HOSTS_END\$/d" "$HOSTS") && [[ -n $rest ]] || return 1
  printf '%s\n' "$rest"
  printf '%s\n' "$HOSTS_BEGIN"
  while read -r name port; do
    [[ -n $name ]] && printf '%s\t%s\n' "$LOOPBACK" "$name"
  done <<< "$1"
  printf '%s\n' "$HOSTS_END"
}

# Prints one Caddy site per site of $1: http://NAME on LOOPBACK port 80, forwarded to its port.
caddy_sites () {
  local name port
  while read -r name port; do
    [[ -n $name ]] || continue
    printf 'http://%s {\n\tbind %s\n\treverse_proxy %s:%s\n}\n' "$name" "$LOOPBACK" "$LOOPBACK" "$port"
  done <<< "$1"
}

# Installs text $2 and a final newline as file $1 with mode 0644, unless the file has them already.
# Returns 1 when it installs the file.
install_text () {
  local target=$1 text=$2 work
  if [[ -f $target ]] && cmp -s <(printf '%s\n' "$text") "$target"; then
    log "[=] $target"
    return 0
  fi
  work=$(mktemp) || die '[!] mktemp failed'
  printf '%s\n' "$text" > "$work"
  sudo install -D -m 0644 "$work" "$target" || {
    rm -f "$work"
    die "[!] installing $target failed"
  }
  rm -f "$work"
  log "[+] $target"
  return 1
}

# Starts and enables caddy.service. A running Caddy restarts when $2 is 1, because a new Caddyfile
# can move the admin API, through which caddy reload sends the configuration, and the drop-in's
# runtime directory exists only from a start; it reloads when only $1, the sites, changed.
start_caddy () {
  if ! systemctl is-active --quiet "$CADDY_SERVICE"; then
    sudo systemctl enable --now "$CADDY_SERVICE" || die "[!] starting $CADDY_SERVICE failed"
    log "[+] $CADDY_SERVICE"
    return 0
  fi
  sudo systemctl enable --quiet "$CADDY_SERVICE" || die "[!] enabling $CADDY_SERVICE failed"
  if (($2)); then
    sudo systemctl restart "$CADDY_SERVICE" || die "[!] restarting $CADDY_SERVICE failed"
    log "[+] $CADDY_SERVICE restarted"
  elif (($1)); then
    sudo systemctl reload "$CADDY_SERVICE" || die "[!] reloading $CADDY_SERVICE failed"
    log "[+] $CADDY_SERVICE reloaded"
  else
    log "[=] $CADDY_SERVICE"
  fi
}
