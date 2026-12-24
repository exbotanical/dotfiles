# Installs the binary of each GitHub release in the releases list into ~/.local/bin. Each tarball
# holds the directory <name>-<tag>-x86_64-unknown-linux-musl with the binary <name>, and must match
# the SHA-256 that the list pins. A binary whose --version prints "<name> <tag without v>" is left
# in place. 64-themes and 90-dotfiles run theme, so this module runs before them.
readonly RELEASES=$PACKAGES_DIR/releases.txt
readonly RELEASE_TARGET=x86_64-unknown-linux-musl
readonly RELEASE_BIN_DIR=$HOME/.local/bin

module::applies () {
  [[ $(uname -m) == x86_64 && -n $(bootstrap::read_list "$RELEASES") ]]
}

module::install () {
  local repo tag sha256
  work=
  trap 'rm -rf "${work:-}"' EXIT
  while read -r repo tag sha256; do
    install_release "$repo" "$tag" "$sha256"
  done < <(bootstrap::read_list "$RELEASES")
}

module::outdated () {
  local repo tag
  while read -r repo tag _; do
    bootstrap::report_outdated "${repo#*/}" "$tag" "$(bootstrap::latest_tag "https://github.com/$repo")"
  done < <(bootstrap::read_list "$RELEASES")
}

# Downloads the tarball of release $2 of repository $1, checks it against the SHA-256 $3, and
# installs its binary.
install_release () {
  local repo=$1 tag=$2 sha256=$3 name=${1#*/}
  local archive=$name-$tag-$RELEASE_TARGET
  if [[ $("$RELEASE_BIN_DIR/$name" --version 2> /dev/null) == "$name ${tag#v}" ]]; then
    log "[=] $name $tag"
    return 0
  fi
  work=$(mktemp -d) || die '[!] mktemp failed'
  curl -fsSL -o "$work/$archive.tar.gz" "https://github.com/$repo/releases/download/$tag/$archive.tar.gz" \
    || die "[!] downloading $archive.tar.gz failed"
  printf '%s  %s\n' "$sha256" "$work/$archive.tar.gz" | sha256sum --check --quiet - \
    || die "[!] $archive.tar.gz does not match its SHA-256 in $RELEASES"
  tar -xzf "$work/$archive.tar.gz" -C "$work" || die "[!] extracting $archive.tar.gz failed"
  install -D -m 0755 "$work/$archive/$name" "$RELEASE_BIN_DIR/$name" || die "[!] installing $name failed"
  rm -rf "$work"
  log "[+] $name $tag"
}
