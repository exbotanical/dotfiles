RootDir="$(dirname "$(readlink -f $BASH_SOURCE)")"

source "$RootDir/../../.test/shpec_utils.bash"
source "$RootDir/../.config/bash/apps/beets/scripts/triage_music.bash"

# A fake beets library in $dir: library.tsv has one album per line (ID, album artist, title, year,
# original year, folder under $dir/music), and the tracks of album ID are the files ID-*.flac in its
# folder. remove deletes the tracks and keeps every other file, as beets keeps the files that are
# neither a track nor the album art.
beet () {
  case $1 in
    config) printf '%s\n' 'library: /dev/null' "directory: $dir/music/" ;;
    remove) fake_remove "${!#}" ;;
    ls)
      case $2 in
        -a) fake_albums "$4" "${5:-}" ;;
        -p) fake_tracks_under "${3#path:}" ;;
        -f) fake_tracks "${4#album_id:}" ;;
      esac
      ;;
  esac
}

beets-manager () {
  printf '%s\n' "$*" >> "$dir/manager.log"
}

# Prints each album of the library in format $1, or only album ID when $2 is "id:ID".
fake_albums () {
  local format=$1 query=$2 id artist album year original folder
  while IFS=$'\t' read -r id artist album year original folder; do
    [[ -z $query || $query == "id:$id" ]] || continue
    if [[ $format == "$ALBUM_FORMAT" ]]; then
      printf '%s\n' "$id$SEP$artist$SEP$album$SEP$year$SEP$original$SEP$dir/music/$folder"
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

# Adds album $1 with the given artist, title, year, original year, and folder, two tracks, and a cover.
add_album () {
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >> "$dir/library.tsv"
  mkdir -p "$dir/music/$6"
  touch "$dir/music/$6/$1-1.flac" "$dir/music/$6/$1-2.flac" "$dir/music/$6/cover.jpg"
}

make_library () {
  dir=$(mktemp -d) || return
  export XDG_STATE_HOME=$dir/state
  : > "$dir/library.tsv"
  add_album 1 'DJ Crystl' 'Perpetual Motion' 1993 1993 'DJ Crystl/Perpetual Motion'
  add_album 2 'DJ Crystl' 'The Remixes' 1995 1995 'DJ Crystl/The Remixes'
  add_album 3 'Christoph De Babalon' "If You're Into It" 1997 1997 'Christoph De Babalon/Into It'
  add_album 4 'Christoph De Babalon' "If You’re Into It" 2018 1997 'Christoph De Babalon/Into It 2018'
  add_album 5 'Moth Eggs' 'Lake' 2010 2010 'Moth Eggs/Lake'
  add_album 6 'Zach Phillips' 'New Cartoons' 2014 2014 'Zach Phillips/New Cartoons'
  add_album 7 'Zach Phillips' 'Personalizer' 2016 2016 'Zach Phillips/Personalizer'
  add_album 8 'Blanche Blanche Blanche' 'Papas Proof' 2012 2012 'BBB/Papas Proof'
  add_album 9 'Blanche Blanche Blanche' 'Wink With Both Eyes' 2010 2010 'BBB/Wink With Both Eyes'
  add_album 10 'Avant-Garde Trio' $'Kölner Nächte' 2001 2001 'Avant-Garde Trio/Nights'
  add_album 11 'Heat Wilson' 'Seersucker' 2014 2014 'Heat Wilson/Seersucker'
  add_album 12 'Twelve Cubic Feet' 'Straight Out The Fridge' 2009 1982 'Twelve Cubic Feet/Fridge'
  add_album 13 'E.S.G.' "Sailin' Da South" 1995 1995 'ESG/Sailin Da South'
  printf '%s\n' '- [ ] DJ Crystl - Perpetual Motion' '- [x] Done Artist' '- [ ] Christoph De Babalon' \
    '- [ ] Big French' '- [ ] Moth Eggs' $'- [ ] AVANTGARDE TRIO - kölner nächte' \
    '- [ ] ESG' '- [ ] DJ Crystl EP' '- [ ]' '' '---' '' '- [ ] Heat Wilson' > "$dir/REMOVALS.md"
  printf '%s\n' '# Taste test' '- [ ] Moth Eggs Lake 2010' '- [x] Zach Phillips Personalizer 2016' \
    '- [x] Sord Rebuking The Despoiler 2009' '- [x] Blanche Blanche Blanche Papas Proof 2012' '' \
    '- [ ] Heat Wilson Seersucker 2014' > "$dir/MUSIC_TO_TASTE_TEST.md"
  printf '%s\n' 'blanche blanche blanche - papas proof 2012' 'Zach Phillips New Cartoons 2014' \
    'Zach Phillips' 'Blanche Blanche Blanche Wink With Both Eyes 2011' \
    'Twelve Cubic Feet Straight Out The Fridge 1982' "E.S.G. Sailin' Da South 1995" '' \
    > "$dir/MUSIC_TO_DOWNLOAD.md"
  printf '%s' 'Hartley C. White This Is Not What You Expect 2014' >> "$dir/MUSIC_TO_DOWNLOAD.md"
  mkdir "$dir/before"
  cp "$dir"/*.md "$dir/library.tsv" "$dir/before"
}

triage () {
  run "$dir/REMOVALS.md" "$dir/MUSIC_TO_TASTE_TEST.md" "$dir/MUSIC_TO_DOWNLOAD.md" "$1"
}

library_ids () {
  cut -f1 "$dir/library.tsv" | tr '\n' ' '
}

describe 'triage_music'
  describe 'fold_rows'
    it 'removes case, Unicode form, punctuation, and spaces from each field'
      # \xcc\x88 is U+0308 in UTF-8; bash expands a \u escape only in a UTF-8 locale.
      result=$(fold_rows $'Avant-Garde\x1fIf You’re\x1fStraße\x1fＦＯＯ\x1fkölner\x1fko\xcc\x88lner\x1f!!!')
      assert equal $'avantgarde\x1fifyoure\x1fstrasse\x1ffoo\x1fkölner\x1fkölner\x1f' "$result"
    ti
  end_describe

  describe 'run'
    alias setup='make_library'
    alias teardown='rm -rf $dir'

    it 'deletes the albums of exact artist and artist-album entries with --apply'
      triage 1 > /dev/null
      status=$?
      [[ ! -e $dir/music/DJ\ Crystl/Perpetual\ Motion && ! -e $dir/music/Christoph\ De\ Babalon \
        && -e $dir/music/DJ\ Crystl/The\ Remixes/2-1.flac ]]
      assert equal '0 2 5 6 7 8 9 11 12 13 0' "$status $(library_ids)$?"
    ti

    it 'ticks each entry whose albums were deleted and changes no other line'
      triage 1 > /dev/null
      expected=$(sed '1s/\[ \]/[x]/; 3s/\[ \]/[x]/; 6s/\[ \]/[x]/' "$dir/before/REMOVALS.md")
      assert equal "$expected" "$(< "$dir/REMOVALS.md")"
    ti

    it 'skips entries without an exact match, and entries whose albums a list line matches'
      result=$(triage 0 | grep -A1 -e '^Big French' -e '^Moth Eggs' -e '^ESG' -e '^DJ Crystl EP' \
        | grep -v '^--$')
      expected=('Big French' '  skipped: no match'
        'Moth Eggs' '  skipped: conflict with MUSIC_TO_TASTE_TEST.md line 2: Moth Eggs Lake 2010'
        'ESG' "  skipped: conflict with MUSIC_TO_DOWNLOAD.md line 6: E.S.G. Sailin' Da South 1995"
        'DJ Crystl EP' '  skipped: no match')
      assert equal "$(printf '%s\n' "${expected[@]}")" "$result"
    ti

    it 'ignores ticked entries, empty entries, and the notes below the rule'
      result=$(triage 0 | sed -n '/^Removals/,/^$/p' | grep -v '^ ')
      expected=('Removals (REMOVALS.md)' 'DJ Crystl - Perpetual Motion' 'Christoph De Babalon'
        'Big French' 'Moth Eggs' $'AVANTGARDE TRIO - kölner nächte' 'ESG' 'DJ Crystl EP' '')
      assert equal "$(printf '%s\n' "${expected[@]}")" "$result"
    ti

    it 'moves checked taste-test lines, and drops those the download file has, with --apply'
      triage 1 > /dev/null
      expected=('# Taste test' '- [ ] Moth Eggs Lake 2010' '' '- [ ] Heat Wilson Seersucker 2014')
      assert equal "$(printf '%s\n' "${expected[@]}")" "$(< "$dir/MUSIC_TO_TASTE_TEST.md")"
    ti

    it 'removes download lines with one loose match, including moved ones, and keeps the rest'
      triage 1 > /dev/null
      expected=('Zach Phillips' 'Blanche Blanche Blanche Wink With Both Eyes 2011'
        "E.S.G. Sailin' Da South 1995" '' 'Hartley C. White This Is Not What You Expect 2014'
        'Sord Rebuking The Despoiler 2009')
      assert equal "$(printf '%s\n' "${expected[@]}")" "$(< "$dir/MUSIC_TO_DOWNLOAD.md")"
    ti

    it 'keeps the last line without a newline when it had none and no line follows it'
      printf '%s\n' '- [ ] Heat Wilson Seersucker 2014' > "$dir/MUSIC_TO_TASTE_TEST.md"
      printf '%s\n%s' 'Zach Phillips New Cartoons 2014' 'Sord Rebuking' > "$dir/MUSIC_TO_DOWNLOAD.md"
      printf '%s' 'Sord Rebuking' > "$dir/expected"
      triage 1 > /dev/null
      cmp -s "$dir/expected" "$dir/MUSIC_TO_DOWNLOAD.md"
      assert equal 0 $?
    ti

    it 'prints the candidates of an ambiguous line and keeps lines whose year matches no album'
      result=$(triage 0 | sed -n '/^Download/,/^$/p')
      expected=('Download (MUSIC_TO_DOWNLOAD.md)'
        '  remove, in beets: blanche blanche blanche - papas proof 2012'
        '    album 8: Blanche Blanche Blanche - Papas Proof (2012)'
        '  remove, in beets: Zach Phillips New Cartoons 2014'
        '    album 6: Zach Phillips - New Cartoons (2014)'
        '  keep, ambiguous: Zach Phillips'
        '    album 6: Zach Phillips - New Cartoons (2014)'
        '    album 7: Zach Phillips - Personalizer (2016)'
        '  remove, in beets: Twelve Cubic Feet Straight Out The Fridge 1982'
        '    album 12: Twelve Cubic Feet - Straight Out The Fridge (2009)'
        "  keep, conflicts with a removal: E.S.G. Sailin' Da South 1995"
        '  remove, in beets: Zach Phillips Personalizer 2016'
        '    album 7: Zach Phillips - Personalizer (2016)' '')
      assert equal "$(printf '%s\n' "${expected[@]}")" "$result"
    ti

    it 'changes nothing without --apply'
      triage 0 > /dev/null
      status=$?
      for file in REMOVALS.md MUSIC_TO_TASTE_TEST.md MUSIC_TO_DOWNLOAD.md library.tsv; do
        cmp -s "$dir/$file" "$dir/before/$file" || status=1
      done
      [[ -e $dir/music/DJ\ Crystl/Perpetual\ Motion/1-1.flac && ! -e $dir/manager.log ]]
      assert equal '0 0' "$status $?"
    ti

    it 'prints without --apply the changes that --apply makes'
      planned=$(triage 0 | sed '$d')
      made=$(triage 1 | grep -v '^    deleting the files that beets left in ')
      assert equal "$planned" "$made"
    ti

    it 'syncs each share target and runs the doctor after deleting, without reading standard input'
      triage 1 <<< $'n\nn\nn\nn' > /dev/null
      assert equal $'share sync soulseek\nshare sync m21\ndoctor' "$(< "$dir/manager.log")"
    ti

    it 'syncs no share target when no album is deleted'
      printf '%s\n' '- [ ] Big French' > "$dir/REMOVALS.md"
      triage 1 > /dev/null
      assert equal 'no-log' "$([[ -e $dir/manager.log ]] && printf log || printf no-log)"
    ti

    it 'keeps a folder that holds tracks of another album and leaves its entry unticked'
      add_album 14 'The Memories' 'Love Is The Law' 2013 2013 'Shared'
      add_album 15 'Someone Else' 'Shared Folder' 2013 2013 'Shared'
      printf '%s\n' '- [ ] The Memories' > "$dir/REMOVALS.md"
      (triage 1) > /dev/null 2>&1
      status=$?
      [[ -e $dir/music/Shared/15-1.flac && ! -e $dir/music/Shared/14-1.flac ]]
      assert equal "1 0 - [ ] The Memories" "$status $? $(< "$dir/REMOVALS.md")"
    ti

    it 'stops without a change when another process holds the beets-manager lock'
      mkdir -p "$XDG_STATE_HOME/beets-manager"
      exec {held}<> "$XDG_STATE_HOME/beets-manager/mutate.lock"
      flock -n "$held"
      (triage 1) > /dev/null 2>&1
      status=$?
      cmp -s "$dir/library.tsv" "$dir/before/library.tsv" \
        && cmp -s "$dir/MUSIC_TO_DOWNLOAD.md" "$dir/before/MUSIC_TO_DOWNLOAD.md"
      assert equal '1 0' "$status $?"
    ti

    it 'stops without a change while an interrupted import has a journal'
      mkdir -p "$XDG_STATE_HOME/beets-manager/journal"
      touch "$XDG_STATE_HOME/beets-manager/journal/album.jsonl"
      (triage 1) > /dev/null 2>&1
      status=$?
      cmp -s "$dir/library.tsv" "$dir/before/library.tsv" \
        && cmp -s "$dir/MUSIC_TO_DOWNLOAD.md" "$dir/before/MUSIC_TO_DOWNLOAD.md"
      assert equal '1 0' "$status $?"
    ti
  end_describe

  describe 'main'
    it 'exits 2 on an unknown argument'
      (main --delete) > /dev/null 2>&1
      assert equal 2 $?
    ti
  end_describe
end_describe
