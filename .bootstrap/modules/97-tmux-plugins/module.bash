# Installs TPM and every tmux plugin that tmux/.tmux.conf and the themes in tmux/.config/tmux/themes
# declare, so the theme script switches tmux themes without a download. TPM's own install reads only
# the config tmux loads, which names the plugin of one theme.
readonly PLUGINS_DIR=$HOME/.tmux/plugins
readonly TMUX_DIR=$REPO_DIR/tmux

module::applies () {
  :
}

module::install () {
  local plugin name
  while read -r plugin; do
    name=${plugin##*/}
    if [[ -d $PLUGINS_DIR/$name ]]; then
      log "[=] tmux $name"
      continue
    fi
    git clone -q --depth 1 "https://github.com/$plugin" "$PLUGINS_DIR/$name"
    log "[+] tmux $name"
  done < <(tmux_plugins "$TMUX_DIR")
}

# TPM's prefix + U updates the plugins.
module::outdated () {
  :
}

# Prints, once each, the user/repo of every plugin that a set -g @plugin line in the tmux package
# $1 declares.
tmux_plugins () {
  sed -n "s/^set -g @plugin '\([^']*\)'.*/\1/p" "$1/.tmux.conf" "$1"/.config/tmux/themes/*.conf \
    | sort -u
}
