# Installs TPM, the plugins that tmux/.tmux.conf declares, and the tmux.plugin of every palette, so
# the theme script switches tmux themes without a download. TPM's own install reads only the config
# tmux loads, which names the plugin of one palette.
readonly PLUGINS_DIR=$HOME/.tmux/plugins
readonly TMUX_CONF=$REPO_DIR/tmux/.tmux.conf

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
  done < <(tmux_plugins)
}

# TPM's prefix + U updates the plugins.
module::outdated () {
  :
}

# Prints, once each, the user/repo of every plugin that tmux/.tmux.conf or a palette declares.
tmux_plugins () {
  {
    sed -n "s/^set -g @plugin '\([^']*\)'.*/\1/p" "$TMUX_CONF"
    bootstrap::palette_values .tmux.plugin
  } | sort -u
}
