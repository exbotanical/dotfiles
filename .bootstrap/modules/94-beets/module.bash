# Installs the CLIs that work on the beets library, each from a checkout in ~/repositories/personal:
#   beets-manager  checks Soulseek downloads, imports them into the beets library, and shares library albums
#   pura-manager   copies library albums onto the microSD card of the Shanling M0 Pura
# Each checkout is cloned from its URL once and fast-forwarded on each run. The checkout's scripts/install.bash
# installs the CLI into ~/.local/bin from a uv tool environment at the versions its uv.lock pins; said script is
# executed only when the checkout's HEAD differs from the commit in the CLI's installed-commit file or when the
# CLI is not on the PATH.
# Each beets-manager command that opens the library exits with code 2 when the system beets (the `beet` that the
# pacman list installs) is outside the beets version range in its pyproject.toml. `beets-manager doctor` prints
# both beets versions and said range. pura-manager's `doctor` prints the `sudo fsck.exfat -y` repair, from the
# exfatprogs package, for card names the player writes.
readonly CLIS=(beets-manager pura-manager)
readonly URL_BASE=https://github.com/exbotanical
readonly CHECKOUT_BASE=$HOME/repositories/personal
# ${XDG_STATE_HOME:-...} falls back to the XDG default when XDG_STATE_HOME is unset or empty
readonly STATE_DIR=${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles

module::applies () {
  [[ $DISTRO == arch ]] && has beet && has uv && has git
}

module::install () {
  local cli
  for cli in "${CLIS[@]}"; do
    install_cli "$cli"
  done
}

# Reports each checkout's HEAD commit when the HEAD commit at its URL differs from it.
module::outdated () {
  local cli checkout
  for cli in "${CLIS[@]}"; do
    checkout=$CHECKOUT_BASE/$cli
    [[ -e $checkout/.git ]] || continue
    bootstrap::report_outdated "$cli" "$(git -C "$checkout" rev-parse HEAD)" \
      "$(bootstrap::head_commit "$URL_BASE/$cli")"
  done
}

# Clones or fast-forwards the checkout of CLI $1, then executes its scripts/install.bash when the checkout's HEAD
# is not the installed commit, which $STATE_DIR/<cli>.commit contains as of the last run that succeeded.
install_cli () {
  local -r cli=$1 url=$URL_BASE/$1 checkout=$CHECKOUT_BASE/$1 installed_file=$STATE_DIR/$1.commit
  local head

  if [[ -e $checkout/.git ]]; then
    update_checkout "$cli" "$checkout"
  else
    git clone "$url" "$checkout" || die "[!] git clone $url failed"
    log "[+] $cli checkout in $checkout"
  fi

  head=$(git -C "$checkout" rev-parse HEAD) || die "[!] git rev-parse HEAD in $checkout failed"
  if has "$cli" && [[ $(cat "$installed_file" 2> /dev/null) == "$head" ]]; then
    log "[=] $cli $head"
    return 0
  fi
  "$checkout/scripts/install.bash" || die "[!] $checkout/scripts/install.bash failed"
  mkdir -p "$STATE_DIR" || die "[!] mkdir -p $STATE_DIR failed"
  printf '%s\n' "$head" > "$installed_file" || die "[!] writing $installed_file failed"
  log "[+] $cli $head"
}

# Fast-forwards the checkout of CLI $1 at $2 to its upstream branch with `git pull --ff-only`. A checkout with
# local changes (any line of `git status --porcelain`, untracked files included) or on a branch other than the
# default branch of its origin remote is left as it is, lest the pull alter work in progress.
update_checkout () {
  local -r cli=$1 checkout=$2
  local changes branch default

  changes=$(git -C "$checkout" status --porcelain) || die "[!] git status in $checkout failed"
  if [[ -n $changes ]]; then
    log "[-] $cli pull (local changes in $checkout)"
    return 0
  fi

  # symbolic-ref fails on a detached HEAD. The empty branch then matches no default branch, and
  # ${branch:-a detached HEAD} prints "a detached HEAD" in lieu of said empty branch.
  branch=$(git -C "$checkout" symbolic-ref --quiet --short HEAD) || branch=
  default=$(default_branch "$checkout") || die "[!] git ls-remote origin in $checkout failed"
  if [[ $branch != "$default" ]]; then
    log "[-] $cli pull ($checkout is on ${branch:-a detached HEAD}, not $default)"
    return 0
  fi

  git -C "$checkout" pull --ff-only || die "[!] git pull --ff-only in $checkout failed"
}

# Prints the default branch of the origin remote of the checkout at $1. `git ls-remote --symref origin HEAD`
# prints said branch in the line "ref: refs/heads/BRANCH<tab>HEAD", from which sed prints BRANCH alone.
default_branch () {
  local branch
  branch=$(git -C "$1" ls-remote --symref origin HEAD | sed -n 's|^ref: refs/heads/\(.*\)\tHEAD$|\1|p') \
    || return 1
  [[ -n $branch ]] && printf '%s\n' "$branch"
}
