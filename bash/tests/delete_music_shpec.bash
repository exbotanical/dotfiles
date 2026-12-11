RootDir="$(dirname "$(readlink -f $BASH_SOURCE)")"

source "$RootDir/../../.test/shpec_utils.bash"
source "$RootDir/../.config/bash/apps/beets/scripts/delete_music.bash"

# A fake beets library in $dir: library.tsv has one album per line (ID, album artist, title, release
# type, year, folder under $dir/music), and the tracks of album ID are the files ID-*.flac in its
# folder. remove deletes the tracks and keeps every other file, as beets keeps the files that are
# neither a track nor the album art.
beet () {
  case $1 in
    config) printf '%s\n' 'library: /dev/null' "directory: $dir/music/" ;;
    remove) fake_remove "${!#}" ;;
    ls)
      shift
      case $1 in
        -a) fake_albums "$3" "${@:4}" ;;
        -p) fake_tracks_under "${2#path:}" ;;
        -f) fake_tracks "${3#album_id:}" ;;
      esac
      ;;
  esac
}

beets-manager () {
  printf '%s\n' "$*" >> "$dir/manager.log"
}

# Succeeds when album line $1 matches the beets query $2..., with substring terms joined by AND and
# the alternatives between "," joined by OR.
fake_matches () {
  local id artist album type year folder term value pattern matched=1
  IFS=$'\t' read -r id artist album type year folder <<< "$1"
  shift
  for term in "$@" ,; do
    if [[ $term == , ]]; then
      ((matched)) && return 0
      matched=1
      continue
    fi
    case ${term%%:*} in
      id)
        [[ $id == "${term#*:}" ]] || matched=0
        continue
        ;;
      albumartist) value=$artist ;;
      album) value=$album ;;
      albumtype) value=$type ;;
    esac
    pattern=${term#*:}
    [[ ${value,,} == *"${pattern,,}"* ]] || matched=0
  done
  return 1
}

fake_albums () {
  local format=$1 line id artist album type year folder
  shift
  while IFS= read -r line; do
    fake_matches "$line" "$@" || continue
    IFS=$'\t' read -r id artist album type year folder <<< "$line"
    if [[ $format == "$ALBUM_FORMAT" ]]; then
      printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$artist" "$album" "$year" "$dir/music/$folder"
    else
      printf '%s\n' "$id"
    fi
  done < "$dir/library.tsv"
}

fake_folder () {
  local line
  line=$(grep "^$1"$'\t' "$dir/library.tsv")
  printf '%s\n' "$dir/music/${line##*$'\t'}"
}

fake_tracks () {
  local track
  for track in "$(fake_folder "$1")/$1"-*.flac; do
    [[ -e $track ]] && printf "%s\n" "$track"
  done
  return 0
}

fake_tracks_under () {
  local id
  for id in $(cut -f1 "$dir/library.tsv"); do
    [[ $(fake_folder "$id") == "${1%/}"/* || $(fake_folder "$id") == "${1%/}" ]] && fake_tracks "$id"
  done
  return 0
}

fake_remove () {
  local id=${1#id:}
  rm -f "$(fake_folder "$id")/$id"-*.flac
  sed -i "/^$id"$'\t'"/d" "$dir/library.tsv"
}

# Adds album $1 with the given artist, title, type, year, and folder, two tracks, and a cover.
add_album () {
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >> "$dir/library.tsv"
  mkdir -p "$dir/music/$6"
  touch "$dir/music/$6/$1-1.flac" "$dir/music/$6/$1-2.flac" "$dir/music/$6/cover.jpg"
}

make_library () {
  dir=$(mktemp -d) || return
  export XDG_STATE_HOME=$dir/state
  : > "$dir/library.tsv"
  add_album 1 'DJ Crystl' 'Perpetual Motion' ep 1993 'DJ Crystl/Perpetual Motion'
  add_album 2 'DJ Crystl' 'DJ Crystl – The Remixes' album 1995 'DJ Crystl/The Remixes'
  add_album 3 'Christoph De Babalon' "If You're Into It" album 1997 'Christoph De Babalon/Into It'
  add_album 4 'Christoph De Babalon' "If You're Into It" album 2018 'Christoph De Babalon/Into It [2018]'
  add_album 5 'Below The Rule' 'Notes' album 2001 'Below The Rule/Notes'
  printf '%s\n' '- [ ] DJ Crystl EP' '- [x] Done Artist' '- [ ] Christoph De Babalon' \
    '- [ ] Big French' '- [ ]' '' '---' '' '- [ ] Below The Rule' > "$dir/REMOVALS.md"
  cp "$dir/library.tsv" "$dir/library.before"
  cp "$dir/REMOVALS.md" "$dir/REMOVALS.before"
}

describe 'delete_music'
  describe 'pending_entries'
    alias setup='make_library'
    alias teardown='rm -rf $dir'

    it 'prints the line and text of each unticked, non-empty entry above the rule'
      result=$(pending_entries "$dir/REMOVALS.md")
      assert equal $'1\tDJ Crystl EP\n3\tChristoph De Babalon\n4\tBig French' "$result"
    ti

    it 'reads an entry on a last line without a newline'
      printf '%s' '- [ ]   Moth Eggs  ' > "$dir/list"
      result=$(pending_entries "$dir/list")
      assert equal $'1\tMoth Eggs' "$result"
    ti
  end_describe

  describe 'run'
    alias setup='make_library'
    alias teardown='rm -rf $dir'

    it 'lists the albums of each entry by artist, and by artist and release type, by default'
      result=$(run "$dir/REMOVALS.md" 0 | grep -o '^  album [0-9]*' | tr -s ' \n' ' ')
      assert equal ' album 1 album 3 album 4 ' "$result"
    ti

    it 'changes nothing by default'
      run "$dir/REMOVALS.md" 0 > /dev/null
      cmp -s "$dir/library.tsv" "$dir/library.before" && cmp -s "$dir/REMOVALS.md" "$dir/REMOVALS.before"
      unchanged=$?
      [[ -e $dir/music/DJ\ Crystl/Perpetual\ Motion/1-1.flac && ! -e $dir/manager.log ]]
      assert equal '0 0' "$unchanged $?"
    ti

    it 'deletes the listed albums and their folders with --delete, without reading standard input'
      run "$dir/REMOVALS.md" 1 <<< $'n\nn\nn\nn' > /dev/null
      status=$?
      result=$(cut -f1 "$dir/library.tsv" | tr '\n' ' ')
      [[ ! -e $dir/music/DJ\ Crystl/Perpetual\ Motion && ! -e $dir/music/Christoph\ De\ Babalon \
        && -e $dir/music/DJ\ Crystl/The\ Remixes/2-1.flac ]]
      assert equal '0 2 5 0' "$status $result$?"
    ti

    it 'ticks each entry whose albums were deleted and changes no other line'
      run "$dir/REMOVALS.md" 1 > /dev/null
      expected=$(sed '1s/\[ \]/[x]/; 3s/\[ \]/[x]/' "$dir/REMOVALS.before")
      assert equal "$expected" "$(< "$dir/REMOVALS.md")"
    ti

    it 'syncs each share target and runs the doctor after deleting'
      run "$dir/REMOVALS.md" 1 > /dev/null
      assert equal $'share sync soulseek\nshare sync m21\ndoctor' "$(< "$dir/manager.log")"
    ti

    it 'syncs no share target when no album matches'
      printf '%s\n' '- [ ] Big French' > "$dir/REMOVALS.md"
      run "$dir/REMOVALS.md" 1 > /dev/null
      assert equal 'no-log' "$([[ -e $dir/manager.log ]] && printf log || printf no-log)"
    ti

    it 'keeps a folder that holds tracks of another album and leaves its entry unticked'
      add_album 6 'The Memories' 'Love Is The Law' album 2013 'Shared'
      add_album 7 'Someone Else' 'Shared Folder' album 2013 'Shared'
      printf '%s\n' '- [ ] The Memories' > "$dir/REMOVALS.md"
      (run "$dir/REMOVALS.md" 1) > /dev/null 2>&1
      status=$?
      result=$(cut -f1 "$dir/library.tsv" | tr '\n' ' ')
      [[ -e $dir/music/Shared/7-1.flac && ! -e $dir/music/Shared/6-1.flac ]]
      assert equal "1 1 2 3 4 5 7 0 - [ ] The Memories" "$status $result$? $(< "$dir/REMOVALS.md")"
    ti

    it 'stops without a change when another process holds the beets-manager lock'
      mkdir -p "$XDG_STATE_HOME/beets-manager"
      exec {held}<> "$XDG_STATE_HOME/beets-manager/mutate.lock"
      flock -n "$held"
      (run "$dir/REMOVALS.md" 1) > /dev/null 2>&1
      status=$?
      cmp -s "$dir/library.tsv" "$dir/library.before"
      assert equal '1 0' "$status $?"
    ti

    it 'stops without a change while an interrupted import has a journal'
      mkdir -p "$XDG_STATE_HOME/beets-manager/journal"
      touch "$XDG_STATE_HOME/beets-manager/journal/album.jsonl"
      (run "$dir/REMOVALS.md" 1) > /dev/null 2>&1
      status=$?
      cmp -s "$dir/library.tsv" "$dir/library.before"
      assert equal '1 0' "$status $?"
    ti
  end_describe

  describe 'main'
    it 'exits 2 on an unknown option'
      (main --dry-run) > /dev/null 2>&1
      assert equal 2 $?
    ti
  end_describe
end_describe
