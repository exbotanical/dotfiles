RootDir="$(dirname "$(readlink -f $BASH_SOURCE)")"
TestRoot=$(mktemp -d)
export SOULSEEK_CACHE=$TestRoot/cache
LIB=$TestRoot/Music
DOWNLOADS=$TestRoot/downloads
IMPORTS=$TestRoot/imports
export SOULSEEK_IMPORT_CONFIG=$TestRoot/soulseek-import.yaml SOULSEEK_REPLACED=$TestRoot/replaced
printf 'import:\n  move: yes\n  duplicate_action: skip\n' > "$SOULSEEK_IMPORT_CONFIG"

source "$RootDir/../../.test/shpec_utils.bash"
source "$RootDir/../.config/bash/apps/soulseek/scripts/soulseek_import.bash"

# A fake soulseek_check: in the given folders, it fails each file named bad.flac with a decode line
# and each .exe file with a type line
soulseek_check () {
  local lines
  [[ $1 == -- ]] && shift
  lines=$(find "$@" \( -name bad.flac -printf '%p: decode: ffmpeg cannot decode the file\n' \) \
    -o \( -name '*.exe' -printf '%p: type: neither audio nor artwork\n' \))
  [[ -z $lines ]] || {
    printf '%s\n' "$lines"
    return 1
  }
}

# A fake `file --mime-type`, which judges a file by its first line: "jpeg" or "png"
file () {
  case $(head -n 1 -- "${@: -1}") in
    jpeg) printf 'image/jpeg\n' ;;
    png) printf 'image/png\n' ;;
    *) printf 'text/plain\n' ;;
  esac
}

# A fake beets:
#   propose  fails a folder named "nomatch", proposes one missing track and no genres for a folder
#            named "partial", proposes the genres Minimalism and Classical for a folder named "one"
#            and Minimalism for the others, and proposes that a folder named "replacing" replaces
#            the old-library album 7 in $LIB/Old Artist/replacing
#   import   (beet -c CONFIG import) appends its arguments to IMPORTS, prefixed by "keep " if CONFIG
#            sets duplicate_action: keep, then moves the folder's FLAC files and cover.jpg (as
#            fetchart does) into the archive unless IMPORT_SKIP is set
#   modify, remove, move  append the command and its arguments to IMPORTS
#   ls       prints the category and genres values in use and the album's art path
#            for `ls -a -f`, and otherwise answers from the folders that import created
beet () {
  local output folder name status missing note genres replace_id replace_folder
  case $1 in
    config) printf 'directory: %s\n' "$LIB" ;;
    propose)
      output=$3
      shift 3
      [[ $1 == --id ]] && shift 2
      for folder; do
        name=${folder##*/} status=ok missing=0 note='' genres=Minimalism
        [[ $name == nomatch ]] && status=fail
        [[ $name == partial ]] && missing=1 note='missing 1 of 3: #3 100% $5 {x}' genres=''
        [[ $name == one ]] && genres='Minimalism; Classical'
        replace_id='' replace_folder=''
        [[ $name == replacing ]] && replace_id=7 replace_folder="$LIB/Old Artist/replacing"
        printf '%s\n' "$folder"
        printf '%s\x1f%s\x1f\x1frel-%s\x1f2\x1f%s\x1f%s\x1fother\x1fmusic_archive/Artist/%s\x1f%s\x1f%s\x1f%s\n' \
          "$folder" "$status" "$name" "$missing" "$note" "$name" "$genres" "$replace_id" "$replace_folder" >> "$output"
      done
      ;;
    -c)
      folder=${*: -1}
      grep -q 'duplicate_action: keep' "$2" && printf 'keep ' >> "$IMPORTS"
      printf '%s\n' "${*:4}" >> "$IMPORTS"
      [[ -n ${IMPORT_SKIP:-} ]] && return 0
      mkdir -p "$LIB/music_archive/Artist/${folder##*/}"
      mv "$folder"/*.flac "$folder/cover.jpg" "$LIB/music_archive/Artist/${folder##*/}/"
      ;;
    modify | remove | move) printf '%s\n' "$*" >> "$IMPORTS" ;;
    ls)
      if [[ $2 == -a && $3 == -f ]]; then
        [[ $4 == '$category' ]] && printf 'noise\nother\n'
        [[ $4 == '$genres' ]] && printf 'Classical\nMinimalism; Drone\n'
        name=${*: -2:1}
        name=${name#mb_albumid:=rel-}
        [[ $4 == '$artpath' && -f $LIB/music_archive/Artist/$name/cover.jpg ]] \
          && printf '%s\n' "$LIB/music_archive/Artist/$name/cover.jpg"
        return 0
      fi
      name=${*: -2:1}
      name=${name#mb_albumid:=rel-}
      [[ -d $LIB/music_archive/Artist/$name ]] || return 0
      if [[ $2 == -a ]]; then
        printf '%s\n' "$LIB/music_archive/Artist/$name"
      else
        printf '1\n2\n'
      fi
      ;;
  esac
}

# Writes two FLAC files, a cover, and a rip log into each given download folder name $@
make_folders () {
  local name
  for name; do
    mkdir -p "$DOWNLOADS/$name"
    printf '%s\n' "$name 1" > "$DOWNLOADS/$name/01.flac"
    printf '%s\n' "$name 2" > "$DOWNLOADS/$name/02.flac"
    printf 'jpeg\n' > "$DOWNLOADS/$name/cover.jpg"
    printf 'log\n' > "$DOWNLOADS/$name/rip.log"
  done
}

describe 'soulseek_import'
  describe 'template_literal'
    it 'escapes the characters beets templates give a meaning'
      assert equal '100$% $$5 {x$} a, b' "$(template_literal '100% $5 {x} a, b')"
    ti
  end_describe

  describe 'with_extension and free_path'
    it 'replace or add an extension, and number a path that a file already has'
      mkdir -p "$TestRoot/paths.d"
      touch "$TestRoot/paths.d/cover.jpg" "$TestRoot/paths.d/cover (2).jpg"
      result=$(for path in /a.b/c /a/back.JPEG /a/.hidden; do
        printf '%s|' "$(with_extension "$path" jpg)"
      done; free_path "$TestRoot/paths.d/cover.jpg"; free_path "$TestRoot/paths.d/back.jpg")
      assert equal "/a.b/c.jpg|/a/back.jpg|/a/.hidden.jpg|$TestRoot/paths.d/cover (3).jpg
$TestRoot/paths.d/back.jpg" "$result"
    ti
  end_describe

  describe 'main'
    alias setup='rm -rf "$DOWNLOADS" "$LIB" "$SOULSEEK_CACHE" "$IMPORTS"; touch "$IMPORTS"'

    it 'imports each proposed folder into the archive with the accepted classification'
      make_folders one two
      (main "$DOWNLOADS/one" "$DOWNLOADS/two") > /dev/null
      proposed=$?
      (main --apply "$DOWNLOADS/one" "$DOWNLOADS/two" <<< $'\n\nnoise\nDrone, Minimalism\ny\ny\n') > /dev/null 2>&1
      assert equal "0 0 --quiet --search-id rel-one --set archive=1 --set category=other --set missing=0 --set genres=Minimalism; Classical $DOWNLOADS/one
--quiet --search-id rel-two --set archive=1 --set category=noise --set missing=0 --set genres=Drone; Minimalism $DOWNLOADS/two" "$proposed $? $(< "$IMPORTS")"
    ti

    it 'moves the images into the album by content type, deletes the rest, and keeps a folder with audio'
      make_folders one two
      mkdir -p "$DOWNLOADS/one/Scans"
      printf 'jpeg\n' > "$DOWNLOADS/one/Scans/Back.JPEG"
      printf 'jpeg\n' > "$DOWNLOADS/one/inlay.png"
      printf 'jpeg\n' > "$DOWNLOADS/one/cover.jpeg"
      printf 'png\n' > "$DOWNLOADS/one/front.png"
      printf 'x\n' > "$DOWNLOADS/one/playlist.m3u"
      printf 'x\n' > "$DOWNLOADS/one/info.nfo"
      printf 'mp3\n' > "$DOWNLOADS/two/extra.mp3"
      (main "$DOWNLOADS/one" "$DOWNLOADS/two") > /dev/null
      (main --apply "$DOWNLOADS/one" "$DOWNLOADS/two" <<< $'\n\n\n\n') > /dev/null 2>&1
      album=$(cd "$LIB/music_archive/Artist/one" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | paste -sd '|')
      downloads=$(cd "$DOWNLOADS" && find . -type f | sed 's|^\./||' | LC_ALL=C sort | paste -sd '|')
      assert equal "01.flac|02.flac|Scans/Back.jpg|cover (2).jpg|cover.jpg|front.png|inlay.jpg
two/extra.mp3|two/rip.log" "$album"$'\n'"$downloads"
    ti

    it 'fails a folder with a failing check or without a match, but not for a non-audio file'
      make_folders good checked nomatch typed
      printf 'x\n' > "$DOWNLOADS/checked/bad.flac"
      printf 'x\n' > "$DOWNLOADS/typed/setup.exe"
      (main "$DOWNLOADS"/{good,checked,nomatch,typed}) > /dev/null 2>&1
      proposed=$?
      result=$(for folder in checked nomatch; do
        (main --apply "$DOWNLOADS/good" "$DOWNLOADS/$folder" < /dev/null) > /dev/null 2>&1
        printf '%s ' "$?"
      done)
      (main --apply "$DOWNLOADS/typed" <<< $'\n\ny\n') > /dev/null 2>&1
      assert equal "1 1 1 0 --quiet --search-id rel-typed --set archive=1 --set category=other --set missing=0 --set genres=Minimalism $DOWNLOADS/typed|absent" \
        "$proposed $result$? $(< "$IMPORTS")|$([[ -e $DOWNLOADS/typed ]] && echo present || echo absent)"
    ti

    it 'imports nothing when a file changed after the proposal'
      make_folders one two
      (main "$DOWNLOADS/one" "$DOWNLOADS/two") > /dev/null
      printf 'edited\n' >> "$DOWNLOADS/two/cover.jpg"
      (main --apply "$DOWNLOADS/one" "$DOWNLOADS/two" < /dev/null) > /dev/null 2>&1
      assert equal "1 " "$? $(< "$IMPORTS")"
    ti

    it 'imports nothing for a proposal saved with other record fields'
      make_folders one
      (main "$DOWNLOADS/one") > /dev/null
      file=$(proposal_file "$DOWNLOADS/one")
      printf '%s\x1fextra\n' "$(< "$file")" > "$file"
      (main --apply "$DOWNLOADS/one" <<< $'\n\ny\n') > /dev/null 2>&1
      assert equal "1 " "$? $(< "$IMPORTS")"
    ti

    it 'asks before importing an incomplete album and sets its missing fields with literal text'
      result=$(for answer in n y; do
        rm -rf "$DOWNLOADS" "$LIB" "$SOULSEEK_CACHE"
        : > "$IMPORTS"
        make_folders partial
        (main "$DOWNLOADS/partial") > /dev/null
        (main --apply "$DOWNLOADS/partial" <<< "$answer"$'\n\n\ny\n') > /dev/null 2>&1
        printf '%s[%s]' "$?" "$(< "$IMPORTS")"
      done)
      assert equal "0[]0[--quiet --search-id rel-partial --set archive=1 --set category=other --set missing=1 --set missing_note=missing 1 of 3: #3 100\$% \$\$5 {x\$} $DOWNLOADS/partial
modify -y -a -w -M mb_albumid:=rel-partial archive:1 genres!]" "$result"
    ti

    it 'asks again for a category no album has unless the user confirms it'
      make_folders one
      (main "$DOWNLOADS/one") > /dev/null
      (main --apply "$DOWNLOADS/one" <<< $'Noise\nn\nnoise\n\ny\n') > /dev/null 2>&1
      assert equal "0 --quiet --search-id rel-one --set archive=1 --set category=noise --set missing=0 --set genres=Minimalism; Classical $DOWNLOADS/one" "$? $(< "$IMPORTS")"
    ti

    it 'splits comma-delimited genres, trims them, drops repeats, and confirms each new genre'
      make_folders one
      (main "$DOWNLOADS/one") > /dev/null
      (main --apply "$DOWNLOADS/one" <<< $'\n Drone ,, Kosmische,Drone \nn\nDrone, Kosmische\ny\ny\n') > /dev/null 2>&1
      assert equal "0 --quiet --search-id rel-one --set archive=1 --set category=other --set missing=0 --set genres=Drone; Kosmische $DOWNLOADS/one" "$? $(< "$IMPORTS")"
    ti

    it 'clears the genres after the import on - and passes template characters in a category literally'
      make_folders one
      (main "$DOWNLOADS/one") > /dev/null
      (main --apply "$DOWNLOADS/one" <<< $'50% off\ny\n-\ny\n') > /dev/null 2>&1
      assert equal "0 --quiet --search-id rel-one --set archive=1 --set category=50\$% off --set missing=0 $DOWNLOADS/one
modify -y -a -w -M mb_albumid:=rel-one archive:1 genres!" "$? $(< "$IMPORTS")"
    ti

    it 'exits 1 and keeps the proposal and folder when beets does not import the album'
      make_folders one
      (main "$DOWNLOADS/one") > /dev/null
      (IMPORT_SKIP=1 main --apply "$DOWNLOADS/one" <<< $'\n\n') > /dev/null 2>&1
      first=$?
      (main --apply "$DOWNLOADS/one" <<< $'\n\ny\n') > /dev/null 2>&1
      assert equal '1 0' "$first $?"
    ti

    it 'replaces an old-library album only after the user confirms it, and moves the old folder aside'
      make_folders replacing
      mkdir -p "$LIB/Old Artist/replacing"
      printf 'mp3\n' > "$LIB/Old Artist/replacing/01.mp3"
      (main "$DOWNLOADS/replacing") > /dev/null
      (main --apply "$DOWNLOADS/replacing" <<< $'n\n') > /dev/null 2>&1
      refused="$? $(< "$IMPORTS")|$(find "$LIB/Old Artist" "$DOWNLOADS" -name 01.mp3 -o -name 01.flac | wc -l)"
      (main --apply "$DOWNLOADS/replacing" <<< $'y\n\n\n') > /dev/null 2>&1
      assert equal "0 |2|0 keep --quiet --search-id rel-replacing --set archive=1 --set category=other --set missing=0 --set genres=Minimalism $DOWNLOADS/replacing
remove -a -f id:7
move -a mb_albumid:=rel-replacing archive:1|$SOULSEEK_REPLACED/Old Artist/replacing/01.mp3|1" \
        "$refused|$? $(< "$IMPORTS")|$(find "$SOULSEEK_REPLACED" -name 01.mp3)|$(wc -l < "$SOULSEEK_REPLACED/REPLACED.log")"
    ti

    it 'exits 2 on --id with several folders or with --apply, an unknown option, or no folder'
      make_folders one two
      result=$(for args in "--id x $DOWNLOADS/one $DOWNLOADS/two" "--apply --id x $DOWNLOADS/one" "-x $DOWNLOADS/one" '--apply'; do
        (main $args) > /dev/null 2>&1
        printf '%s ' "$?"
      done)
      assert equal '2 2 2 2 ' "$result"
    ti
  end_describe
end_describe

rm -rf "$TestRoot"
