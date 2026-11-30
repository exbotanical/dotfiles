# Installs the CLIs that work on the beets library, each from its repository at URL_BASE/<cli>:
#   beets-manager  checks Soulseek downloads, imports them into the beets library, and shares library albums
#   pura-manager   copies library albums onto the microSD card of the Shanling M0 Pura
# Each run executes `uv tool install --reinstall` per CLI, which installs the commit at the HEAD of its repository
# into ~/.local/bin from a uv tool environment. Per `uv tool install --help`, --reinstall reinstalls every package
# in said environment and implies --refresh, which refreshes all of uv's cached data. uv tool install ignores the
# CLI's uv.lock (astral-sh/uv#5815), so each dependency is the newest version that the CLI's pyproject.toml permits.
# Each beets-manager command that opens the library exits with code 2 when the system beets (the `beet` that the
# pacman list installs) is outside the beets version range in its pyproject.toml. `beets-manager doctor` prints
# both beets versions and said range. pura-manager's `doctor` prints the `sudo fsck.exfat -y` repair, from the
# exfatprogs package, for card names the player writes.
readonly CLIS=(beets-manager pura-manager)
readonly URL_BASE=https://github.com/exbotanical

# uv executes git to clone each git+https source.
module::applies () {
  [[ $DISTRO == arch ]] && has beet && has uv && has git
}

module::install () {
  local cli version
  for cli in "${CLIS[@]}"; do
    uv tool install --python 3.14 --reinstall "git+$URL_BASE/$cli" || die "[!] uv tool install $cli failed"
    # `uv tool list` prints the line "<cli> v<version>" for each installed CLI
    version=$(uv tool list | grep "^$cli v") || die "[!] uv tool list does not list $cli"
    log "[+] $version"
  done
}

# Install fetches the commit at the HEAD of each repository on every run, so there is no pin to compare.
module::outdated () {
  :
}
