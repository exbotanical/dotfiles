# Installs the CLIs that work on the beets library, each from its repository at URL_BASE/<cli>:
#   beets-manager  checks Soulseek downloads, imports them into the beets library, and shares library albums
# Each run executes `uv tool install --reinstall` per CLI, which installs the commit at the HEAD of its repository
# into ~/.local/bin from a uv tool environment. Per `uv tool install --help`, --reinstall reinstalls every package
# in said environment and implies --refresh, which refreshes all of uv's cached data. uv tool install ignores the
# CLI's uv.lock (astral-sh/uv#5815), so each dependency is the newest version that the CLI's pyproject.toml permits.
# Each beets-manager command that opens the library exits with code 2 when the system beets (the `beet` that the
# pacman list installs) is outside the beets version range in its pyproject.toml. `beets-manager doctor` prints
# both beets versions and said range.
# Each run then writes the output of `<cli> completion` to COMPLETIONS_DIR/<cli>, the user directory from which
# bash-completion loads the completion of <cli> on its first TAB when BASH_COMPLETION_USER_DIR is unset.
# Building beets-manager runs npm ci and npm run build in its web/ folder, so each run loads the node that
# 40-node installs first.
# With a user manager, each run then reloads it, enables and restarts beets-manager.service, which serves the
# beets-manager web app on 127.0.0.1 (systemd/.config/systemd/user/beets-manager.service), and enables
# lingering, which starts the user manager at boot and keeps the service running without a session.
# 91-local-sites serves the web app at http://beets-manager through Caddy on 127.0.0.1 port 80.
# <CLI>_REF (for example BEETS_MANAGER_REF=feat/web-ui) installs that branch, tag, or commit in place of HEAD.
# A run stops before it reinstalls beets-manager while the web app's import queue has a job that has not
# ended, because the restart empties the queue: it ends each such job and discards the choices of each one in
# review. BEETS_MANAGER_PORT names the app's port (default 8338).
readonly CLIS=(beets-manager)
readonly URL_BASE=https://github.com/exbotanical
readonly COMPLETIONS_DIR=${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions
readonly PORT=${BEETS_MANAGER_PORT:-8338}

# uv executes git to clone each git+https source.
module::applies () {
  [[ $DISTRO == arch ]] && has beet && has uv && has git
}

module::install () {
  local cli version
  work=
  trap 'rm -f "${work:-}"' EXIT

  set +u
  source "$HOME/.config/nvm/nvm.sh"
  set -u
  has npm || die '[!] npm is missing; 40-node installs it'
  ! queue_busy || die '[!] the beets-manager queue has jobs that have not ended; import or cancel them, then rerun ONLY=94-beets'

  for cli in "${CLIS[@]}"; do
    uv tool install --python 3.14 --reinstall "$(source_of "$cli")" || die "[!] uv tool install $cli failed"
    # `uv tool list` prints the line "<cli> v<version>" for each installed CLI
    version=$(uv tool list | grep "^$cli v") || die "[!] uv tool list does not list $cli"
    log "[+] $version"
    install_completion "$cli"
  done
  start_service
  enable_linger
}

# Install fetches the commit at the HEAD of each repository on every run, so there is no pin to compare.
module::outdated () {
  :
}

# Prints the uv source of CLI $1: its repository, at the ref that <CLI>_REF names when it is set.
source_of () {
  local name=${1^^}
  name=${name//-/_}_REF
  local ref=${!name:-}
  printf 'git+%s/%s%s' "$URL_BASE" "$1" "${ref:+@$ref}"
}

# Returns 0 when the running web app's queue lists a job whose state is not an ended one. GET /api/queue
# answers compact JSON in which only the jobs have a "state" key.
queue_busy () {
  local queue state
  queue=$(curl -fsS --max-time 2 "http://127.0.0.1:$PORT/api/queue" 2> /dev/null) || return 1
  while [[ $queue =~ \"state\":\"([a-z_]+)\" ]]; do
    state=${BASH_REMATCH[1]}
    queue=${queue#*"${BASH_REMATCH[0]}"}
    case $state in
      imported | skipped | error | cancelled) ;;
      *) return 0 ;;
    esac
  done
  return 1
}

# Reloads the user manager so that it sees the unit that 90-dotfiles linked, and restarts the service so that
# it serves the beets-manager just installed.
start_service () {
  if ! systemctl --user show-environment &> /dev/null; then
    log '[=] beets-manager.service skipped: no user manager'
    return
  fi
  systemctl --user daemon-reload
  systemctl --user enable --now beets-manager.service
  systemctl --user restart beets-manager.service
  log '[+] beets-manager.service'
}

enable_linger () {
  if [[ $(loginctl show-user "$USER" --property=Linger --value) == yes ]]; then
    log '[=] linger'
    return
  fi
  loginctl enable-linger "$USER"
  log '[+] linger'
}

# Writes the bash completion script that CLI $1 prints to COMPLETIONS_DIR/$1.
install_completion () {
  local cli=$1

  # Writes beside the destination so that the final mv is a rename, and an interrupted run
  # leaves no partial script for bash-completion to load.
  mkdir -p "$COMPLETIONS_DIR"
  work=$(mktemp "$COMPLETIONS_DIR/.$cli.XXXXXX")
  "$cli" completion > "$work" || die "[!] $cli completion failed"
  mv "$work" "$COMPLETIONS_DIR/$cli"
  log "[+] $cli bash completion"
}
