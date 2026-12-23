# Installs the GTK, icon, cursor, and delta themes that every palette in x11/.config/themes names,
# so the theme script switches palettes without a download. A theme without a URL ships with GTK, a
# package, or delta; neither distro packages the others under these names. Cursors go to ~/.icons
# because libXcursor searches ~/.icons:/usr/share/icons:/usr/share/pixmaps by default; icons go
# to ~/.local/share/icons, which GTK searches.
readonly GTK_THEMES_DIR=$HOME/.themes
readonly ICONS_DIR=$HOME/.local/share/icons
readonly CURSORS_DIR=$HOME/.icons

module::applies () {
  [[ $PROFILE == desktop ]]
}

module::install () {
  work=
  trap 'rm -rf "${work:-}"' EXIT

  local kind theme top url build dir
  local -a delta_themes=()
  while IFS=$'\t' read -r kind theme top url build; do
    case $kind in
      gtk) dir=$GTK_THEMES_DIR ;;
      icons) dir=$ICONS_DIR ;;
      cursor) dir=$CURSORS_DIR ;;
    esac
    install_theme "$dir/$theme" "$top" "$url" "$build"
  done < <(desktop_themes)

  while IFS=$'\t' read -r theme url; do
    install_bat_theme "$theme" "$url"
    delta_themes+=("$theme")
  done < <(delta_themes)
  ((${#delta_themes[@]} == 0)) || build_bat_cache "${delta_themes[@]}"
}

# Reports each theme URL that downloads a GitHub release asset whose release tag is not the
# newest. The other URLs name a branch or an attachment, which have no version.
module::outdated () {
  local url repo tag
  while read -r url; do
    [[ $url =~ ^https://github\.com/([^/]+/[^/]+)/releases/download/([^/]+)/ ]] || continue
    repo=${BASH_REMATCH[1]}
    tag=${BASH_REMATCH[2]}
    bootstrap::report_outdated "$repo" "$tag" "$(bootstrap::latest_tag "https://github.com/$repo")"
  done < <(desktop_themes | cut -f4 | sort -u)
}

# Prints, once each, the kind, name, directory in its zip, zip URL, and build command of every GTK,
# icon, and cursor theme that a palette downloads, separated by tabs.
desktop_themes () {
  bootstrap::palettes | jq -r '[.[] | ("gtk", "icons", "cursor") as $kind | .[$kind] | select(.url)
    | [$kind, .theme, .dir, .url, (.build // "")]] | unique[] | @tsv'
}

# Prints, once each, the name and tmTheme URL of every delta theme that a palette downloads,
# separated by a tab.
delta_themes () {
  bootstrap::palettes | jq -r '[.[] | .delta | select(.url)] | unique[] | [.theme, .url] | @tsv'
}

# Downloads the zip at $3 and moves its directory $2 to $1, unless $1 exists or the theme has no
# URL. A theme whose zip holds its source names in $4 the script in $2 that builds it, plus its
# arguments; the script builds into a directory beside $2, from which the theme moves to $1.
install_theme () {
  local dest=$1 top=$2 url=$3 build=${4:-}
  local -a command
  local name=${dest#"$HOME"/}

  [[ -n $url ]] || return 0
  if [[ -d $dest ]]; then
    log "[=] $name"
    return
  fi

  # Extracts beside the destination so that the final mv is a rename, and an interrupted run
  # leaves no partial theme at $dest for the next run to skip.
  mkdir -p "${dest%/*}"
  work=$(mktemp -d "${dest%/*}/.theme.XXXXXX")
  curl -fsSLo "$work/theme.zip" "$url"
  unzip -q "$work/theme.zip" -d "$work"
  if [[ -n $build ]]; then
    read -ra command <<< "$build"
    mkdir "$work/built"
    bash "$work/$top/${command[0]}" "${command[@]:1}" --dest "$work/built" > /dev/null
    top=built/${dest##*/}
    [[ -d $work/$top ]] || die "[!] $url built no ${dest##*/}"
  fi
  mv "$work/$top" "$dest"
  rm -rf "$work"
  log "[+] $name"
}

# Prints the bat command, which Ubuntu installs as batcat.
bat_command () {
  command -v bat || command -v batcat
}

# Downloads the tmTheme at $2 into bat's themes as the theme $1, unless it is there.
install_bat_theme () {
  local name=$1 url=$2 dir
  dir="$("$(bat_command)" --config-dir)/themes"
  if [[ -f $dir/$name.tmTheme ]]; then
    log "[=] bat theme $name"
    return
  fi
  mkdir -p "$dir"
  curl -fsSLo "$dir/$name.tmTheme.part" "$url"
  mv "$dir/$name.tmTheme.part" "$dir/$name.tmTheme"
  log "[+] bat theme $name"
}

# Rebuilds bat's cache, from which delta reads the themes $@. delta embeds an older bat than the
# distro packages and reads the cache without a version check, so a cache it misreads leaves it
# warning on every diff; the cache is then cleared, and delta keeps the themes it ships.
build_bat_cache () {
  local bat name errors
  bat=$(bat_command)
  "$bat" cache --build > /dev/null
  for name; do
    errors=$(printf -- '--- a/x.py\n+++ b/x.py\n@@ -1 +1 @@\n-a = 1\n+a = 2\n' \
      | delta --syntax-theme "$name" 2>&1 > /dev/null)
    if [[ -n $errors ]] || ! delta --list-syntax-themes | grep -qF "$name"; then
      "$bat" cache --clear > /dev/null
      log "[!] delta cannot read the bat cache; it keeps its own themes, without $name"
      return
    fi
  done
  log "[+] bat cache with ${*}"
}
