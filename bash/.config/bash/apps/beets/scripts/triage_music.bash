#!/usr/bin/env bash
# Triages the music lists MUSIC_TO_DELETE, MUSIC_TO_TASTE_TEST, and MUSIC_TO_DOWNLOAD against the beets
# library, in three steps:
# 1. Each pending entry of MUSIC_TO_DELETE ("- [ ] <album artist>" or "- [ ] <album artist> - <album>",
#    split at the first " - ", above the first "---" line) selects the albums whose album artist, and
#    title when the entry names one, fold to the entry's. The entry is skipped when one of its albums
#    loose-matches a line of MUSIC_TO_TASTE_TEST or MUSIC_TO_DOWNLOAD. Otherwise its albums are deleted
#    and the entry is ticked.
# 2. Each checked line of MUSIC_TO_TASTE_TEST ("- [x] <text>") leaves the file, and its text is appended
#    to MUSIC_TO_DOWNLOAD unless a line there folds to the same text.
# 3. Each line of MUSIC_TO_DOWNLOAD that loose-matches exactly one album of the library that step 1
#    leaves is removed, unless it loose-matches an album of an entry that step 1 skipped.
# A fold is the NFKC form, case-folded, without the characters that are not letters or digits. A line
# loose-matches an album when the fold of each word before its trailing four-digit year, if any, is
# part of the fold of "<album artist> <album>", and that year is the album's year or original year.
# Without --apply it prints the changes and makes none; each step reports against the state that the
# earlier steps leave, so the output equals that of --apply. With --apply it takes the beets-manager
# mutation lock, runs `beet remove -a -d` on each album, deletes the files that beets leaves in the
# album's folder, and ticks each entry whose albums were all deleted. It then releases the lock and
# runs `beets-manager share sync` for each share target, because a target keeps its links to a deleted
# album until it is synced, and `beets-manager doctor`. It rewrites each list file last.
# Usage: triage_music [--apply]

readonly MUSIC_TO_DELETE=$HOME/repositories/autodidact/music/library/REMOVALS.md
readonly MUSIC_TO_TASTE_TEST=$HOME/repositories/autodidact/music/library/MUSIC_TO_TASTE_TEST.md
readonly MUSIC_TO_DOWNLOAD=$HOME/repositories/autodidact/music/library/MUSIC_TO_DOWNLOAD.md

# The share targets of ~/.config/beets-manager/config.toml.
readonly SHARE_TARGETS=(soulseek m21)

# The field separator of the beet formats and the fold rows. read keeps the empty fields between two
# separators because the separator is not IFS whitespace, as a tab is.
readonly SEP=$'\x1f'
readonly ALBUM_FORMAT="\$id$SEP\$albumartist$SEP\$album$SEP\$year$SEP\$original_year$SEP\$path"
readonly ID_FORMAT=$'$id'
readonly PENDING_ENTRY='^- \[ \][[:space:]]+(.*[^[:space:]])'
readonly CHECKED_ITEM='^- \[x\][[:space:]]+(.*[^[:space:]])'
readonly ANY_ITEM='^- \[[ x]\][[:space:]]+(.*[^[:space:]])'
readonly NON_BLANK='^[[:space:]]*(.*[^[:space:]])'
readonly LIST_END='^---[[:space:]]*$'
readonly TRAILING_YEAR='^(.*[^[:space:]])[[:space:]]+([0-9]{4})$'

# Bash has no NFKC normalization or Unicode case folding, so Python folds each field of each row.
readonly FOLD_PROGRAM='
import sys
import unicodedata


def fold(text):
    normal = unicodedata.normalize("NFKC", text).casefold()
    return "".join(char for char in normal if char.isalnum())


for row in sys.stdin.buffer:
    fields = row.rstrip(b"\n").decode("utf-8", "surrogateescape").split("\x1f")
    folded = "\x1f".join(map(fold, fields))
    sys.stdout.buffer.write(folded.encode("utf-8", "surrogateescape") + b"\n")
'

die () {
  printf 'triage_music: %s\n' "$@" >&2
  exit 1
}

warn () {
  printf 'triage_music: %s\n' "$@" >&2
}

usage () {
  printf '%s\n' 'Usage: triage_music [--apply]' \
    "Triages $MUSIC_TO_DELETE," "$MUSIC_TO_TASTE_TEST, and" \
    "$MUSIC_TO_DOWNLOAD against the beets library and prints the changes." \
    'With --apply, makes them.'
}

# Prints each line of $1 with each SEP-separated field replaced by its fold.
fold_rows () {
  python3 -I -c "$FOLD_PROGRAM" <<< "$1"
}

# Reads list file $1 into the caller's array named $2, and records in the caller's checksums its
# checksum and in missing_newline, when its last line has no newline, the index of that line.
read_list () {
  local file=$1
  local -n into=$2
  [[ -r $file ]] || return 1
  mapfile -t into < "$file"
  checksums[$file]=$(cksum < "$file")
  [[ -z $(tail -c 1 -- "$file") ]] || missing_newline[$file]=$((${#into[@]} - 1))
}

# Replaces list file $1 with the elements of the caller's array named $2, through a temporary file in
# the same folder. Each line ends with a newline, except the last line of $1 when it had none and is
# still the last.
replace_list () {
  local file=$1 temporary
  if [[ $(cksum < "$file") != "${checksums[$file]}" ]]; then
    warn "$file changed during the run; it was not rewritten"
    return 1
  fi
  temporary=$(mktemp -- "${file%/*}/.${file##*/}.XXXXXX") || {
    warn "creating a temporary file beside $file failed"
    return 1
  }
  if ! write_lines "$2" "${missing_newline[$file]:-}" > "$temporary" \
    || ! chmod --reference="$file" -- "$temporary" || ! mv -- "$temporary" "$file"; then
    rm -f -- "$temporary"
    warn "rewriting $file failed"
    return 1
  fi
}

# Prints each element of the caller's array named $1 as a line, and element $2 without its newline
# when it is the last.
write_lines () {
  local -n elements=$1
  local -a indexes=("${!elements[@]}")
  local index
  for index in "${indexes[@]}"; do
    printf '%s' "${elements[index]}"
    [[ $index == "$2" && $index == "${indexes[-1]}" ]] || printf '\n'
  done
}

# Reads every album of the library into the caller's album_* arrays, with the folds of its album
# artist and title. An album is in the library while album_ids has its index.
load_albums () {
  local output folded index
  local -a rows keys
  output=$(beet ls -a -f "$ALBUM_FORMAT") || return 1
  [[ -n $output ]] || return 0
  folded=$(fold_rows "$output") || return 1
  mapfile -t rows <<< "$output"
  mapfile -t keys <<< "$folded"
  ((${#keys[@]} == ${#rows[@]})) || return 1
  for index in "${!rows[@]}"; do
    IFS=$SEP read -r 'album_ids[index]' 'album_artists[index]' 'album_titles[index]' \
      'album_years[index]' 'album_original_years[index]' 'album_paths[index]' <<< "${rows[index]}"
    IFS=$SEP read -r _ 'album_artist_keys[index]' 'album_title_keys[index]' _ <<< "${keys[index]}"
  done
}

# Prints the fold row of loose text $1: its trailing year or nothing, the text, and each word before
# the year.
loose_row () {
  local text=$1 body=$1 year='' word row
  local -a words
  if [[ $text =~ $TRAILING_YEAR ]]; then
    body=${BASH_REMATCH[1]}
    year=${BASH_REMATCH[2]}
  fi
  read -r -a words <<< "$body"
  row=$year$SEP$text
  for word in "${words[@]}"; do
    row+=$SEP$word
  done
  printf '%s\n' "$row"
}

# Prints the loose record of folded loose row $1: the year, the fold of the text, and the folds of the
# words that are not empty, separated by spaces.
loose_record () {
  local word
  local -a fields words=()
  IFS=$SEP read -r -a fields <<< "$1"
  for word in "${fields[@]:2}"; do
    [[ -n $word ]] && words+=("$word")
  done
  printf '%s%s%s%s%s\n' "${fields[0]:-}" "$SEP" "${fields[1]:-}" "$SEP" "${words[*]}"
}

# For each element of the caller's array named $1 that regex $2 matches, sets the same element of the
# caller's array named $3 to the regex's first group and of the array named $4 to its loose record.
index_lines () {
  local pattern=$2 index folded
  local -n lines=$1 texts=$3
  local -a indexes rows keys
  for index in "${!lines[@]}"; do
    [[ ${lines[index]} =~ $pattern ]] || continue
    texts[index]=${BASH_REMATCH[1]}
    indexes+=("$index")
    rows+=("$(loose_row "${texts[index]}")")
  done
  ((${#rows[@]})) || return 0
  folded=$(fold_rows "$(printf '%s\n' "${rows[@]}")") || return 1
  mapfile -t keys <<< "$folded"
  ((${#keys[@]} == ${#rows[@]})) || return 1
  for index in "${!indexes[@]}"; do
    printf -v "$4[${indexes[index]}]" '%s' "$(loose_record "${keys[index]}")"
  done
}

# Prints the index of each album in the library that loose record $1 matches.
loose_matches () {
  local year words index word haystack
  local -a list
  IFS=$SEP read -r year _ words <<< "$1"
  read -r -a list <<< "$words"
  ((${#list[@]})) || return 0
  for index in "${!album_ids[@]}"; do
    [[ -z $year || $year == "${album_years[index]}" || $year == "${album_original_years[index]}" ]] \
      || continue
    haystack=${album_artist_keys[index]}${album_title_keys[index]}
    for word in "${list[@]}"; do
      [[ $haystack == *"$word"* ]] || continue 2
    done
    printf '%s\n' "$index"
  done
}

# Records in the caller's conflicts, for each album that a line of a taste-test or download array
# loose-matches, the file, line number, and text of that line.
find_conflicts () {
  local index album
  local -a albums
  for index in "${!taste_records[@]}"; do
    mapfile -t albums < <(loose_matches "${taste_records[index]}")
    for album in "${albums[@]}"; do
      conflicts[$album]+="${taste##*/} line $((index + 1))$SEP${taste_texts[index]}"$'\n'
    done
  done
  for index in "${!download_records[@]}"; do
    mapfile -t albums < <(loose_matches "${download_records[index]}")
    for album in "${albums[@]}"; do
      conflicts[$album]+="${download##*/} line $((index + 1))$SEP${download_texts[index]}"$'\n'
    done
  done
}

# Prints the index of each album in the library whose album artist folds to $1 and, when $3 is 1,
# whose title folds to $2. A fold that is empty matches no album.
exact_matches () {
  local artist_key=$1 title_key=$2 named=$3 index
  [[ -n $artist_key ]] || return 0
  ((named)) && [[ -z $title_key ]] && return 0
  for index in "${!album_ids[@]}"; do
    [[ ${album_artist_keys[index]} == "$artist_key" ]] || continue
    ((named)) && [[ ${album_title_keys[index]} != "$title_key" ]] && continue
    printf '%s\n' "$index"
  done
}

# Prints album $2 after prefix $1.
print_album () {
  printf '%salbum %s: %s - %s (%s)\n' "$1" "${album_ids[$2]}" "${album_artists[$2]}" \
    "${album_titles[$2]}" "${album_years[$2]}"
}

# Prints album $1 with its track count, the size of its folder, and the folder.
describe_album () {
  local folder=${album_paths[$1]} tracks size
  local -a items=()
  tracks=$(beet ls -f "$ID_FORMAT" "album_id:${album_ids[$1]}") || return 1
  [[ -n $tracks ]] && mapfile -t items <<< "$tracks"
  size=$(du -sh -- "$folder" 2> /dev/null) && size=${size%%$'\t'*} || size='size unknown'
  print_album '  delete ' "$1"
  printf '    %s tracks, %s, %s\n' "${#items[@]}" "$size" "$folder"
}

# Prints the conflicts of albums $@ and marks the text of each conflicting line in the caller's
# conflicted. Fails when there are none.
report_conflicts () {
  local album item found=1
  local -a items
  local -A seen=()
  for album; do
    [[ -n ${conflicts[$album]:-} ]] || continue
    mapfile -t items <<< "${conflicts[$album]%$'\n'}"
    for item in "${items[@]}"; do
      [[ -n ${seen[$item]:-} ]] && continue
      seen[$item]=1
      printf '  skipped: conflict with %s: %s\n' "${item%%"$SEP"*}" "${item#*"$SEP"}"
      conflicted[${item#*"$SEP"}]=1
      found=0
    done
  done
  return "$found"
}

# Removes album ID $1 from the beets library and its files from disk.
remove_album () {
  local id=$1 remaining
  beet remove -a -d -f "id:$id" || {
    warn "beet remove of album $id failed"
    return 1
  }
  remaining=$(beet ls -a -f "$ID_FORMAT" "id:$id") || {
    warn "the beets query for album $id failed after its removal"
    return 1
  }
  if [[ -n $remaining ]]; then
    warn "album $id is still in the beets library"
    return 1
  fi
}

# Removes each empty directory from the parent of $1 up to library directory $2, which stays.
prune_parents () {
  local directory=${1%/*} library=$2
  while [[ $directory == "$library"/?* ]]; do
    rmdir -- "$directory" 2> /dev/null || return 0
    directory=${directory%/*}
  done
}

# Deletes the files that beets left in album folder $1 under library directory $2, unless the
# folder is outside the library or holds tracks of another album.
delete_leftovers () {
  local folder=$1 library=$2 others
  [[ -e $folder ]] || return 0
  if [[ $folder != "$library"/?* ]]; then
    warn "$folder is outside the library $library; the files in it were kept"
    return 1
  fi
  others=$(beet ls -p "path:$folder") || {
    warn "the beets query for the tracks in $folder failed; the files in it were kept"
    return 1
  }
  if [[ -n $others ]]; then
    warn "$folder holds tracks of another album; the files in it were kept"
    return 1
  fi
  printf '    deleting the files that beets left in %s\n' "$folder"
  rm -r -- "$folder" || {
    warn "deleting $folder failed"
    return 1
  }
  prune_parents "$folder" "$library"
}

# Deletes albums $@ when the caller's apply is 1, takes each deleted album out of album_ids, and adds
# the number deleted to the caller's deleted. Fails when any album or its files stay.
delete_albums () {
  local index folder failed=0
  for index; do
    folder=${album_paths[index]}
    if ((apply)); then
      remove_album "${album_ids[index]}" || {
        failed=1
        continue
      }
      delete_leftovers "$folder" "$library" || failed=1
    fi
    unset 'album_ids[index]'
    ((++deleted))
  done
  return "$failed"
}

# Triages pending entry $2 on line index $1 of removal_lines, whose album artist folds to $3 and, when
# $5 is 1, whose album folds to $4.
triage_entry () {
  local line=$1 text=$2 index
  local -a albums
  printf '%s\n' "$text"
  mapfile -t albums < <(exact_matches "$3" "$4" "$5")
  if ((${#albums[@]} == 0)); then
    printf '  skipped: no match\n'
    ((++skipped))
    return 0
  fi
  if report_conflicts "${albums[@]}"; then
    ((++skipped))
    return 0
  fi
  for index in "${albums[@]}"; do
    describe_album "$index" || {
      warn "the beets query for the tracks of album ${album_ids[index]} failed"
      return 1
    }
  done
  delete_albums "${albums[@]}" || return 1
  removal_lines[line]="- [x]${removal_lines[line]#- \[ \]}"
  ((++ticked))
}

# Prints the line index, the text, and the row of album artist and album of each pending entry of
# removal_lines, separated by SEP; the row ends in SEP1 when the entry names an album and SEP0 when not.
pending_entries () {
  local index text
  for index in "${!removal_lines[@]}"; do
    [[ ${removal_lines[index]} =~ $LIST_END ]] && break
    [[ ${removal_lines[index]} =~ $PENDING_ENTRY ]] || continue
    text=${BASH_REMATCH[1]}
    if [[ $text == *' - '* ]]; then
      printf '%s\n' "$index$SEP$text$SEP${text%% - *}$SEP${text#* - }${SEP}1"
    else
      printf '%s\n' "$index$SEP$text$SEP$text$SEP${SEP}0"
    fi
  done
}

# Step 1: triages each pending entry of removal_lines, then ticks the entries in the file when apply is 1.
triage_removals () {
  local entries folded index line text artist title named failed=0
  local -a rows keys
  printf 'Removals (%s)\n' "${removals##*/}"
  entries=$(pending_entries)
  [[ -n $entries ]] || return 0
  mapfile -t rows <<< "$entries"
  folded=$(fold_rows "$entries") || return 1
  mapfile -t keys <<< "$folded"
  for index in "${!rows[@]}"; do
    IFS=$SEP read -r line text _ _ named <<< "${rows[index]}"
    IFS=$SEP read -r _ _ artist title _ <<< "${keys[index]}"
    triage_entry "$line" "$text" "$artist" "$title" "$named" || failed=1
  done
  if ((apply && ticked)); then
    replace_list "$removals" removal_lines || failed=1
  fi
  return "$failed"
}

# Appends text $1, with loose record $2, to the download arrays.
append_download () {
  local next=${#download_lines[@]} key
  download_lines[next]=$1
  download_texts[next]=$1
  download_records[next]=$2
  IFS=$SEP read -r _ key _ <<< "$2"
  [[ -z $key ]] || download_keys[$key]=1
}

# Step 2: moves each checked line of taste_lines to the download arrays, unless a download line folds
# to the same text.
triage_taste_test () {
  local index key
  printf '\nTaste test (%s)\n' "${taste##*/}"
  for index in "${!taste_texts[@]}"; do
    [[ ${taste_lines[index]} =~ $CHECKED_ITEM ]] || continue
    IFS=$SEP read -r _ key _ <<< "${taste_records[index]}"
    if [[ -n $key && -n ${download_keys[$key]:-} ]]; then
      printf '  drop, already in %s: %s\n' "${download##*/}" "${taste_texts[index]}"
      ((++dropped))
    else
      printf '  move: %s\n' "${taste_texts[index]}"
      append_download "${taste_texts[index]}" "${taste_records[index]}"
      ((++moved))
    fi
    unset 'taste_lines[index]'
  done
}

# Step 3: removes each line of download_lines that loose-matches exactly one album in the library,
# unless it conflicts with a removal.
triage_download () {
  local index text album
  local -a albums
  printf '\nDownload (%s)\n' "${download##*/}"
  for index in "${!download_texts[@]}"; do
    text=${download_texts[index]}
    if [[ -n ${conflicted[$text]:-} ]]; then
      printf '  keep, conflicts with a removal: %s\n' "$text"
      ((++conflicting))
      continue
    fi
    mapfile -t albums < <(loose_matches "${download_records[index]}")
    if ((${#albums[@]} == 0)); then
      ((++absent))
    elif ((${#albums[@]} == 1)); then
      printf '  remove, in beets: %s\n' "$text"
      print_album '    ' "${albums[0]}"
      unset 'download_lines[index]'
      ((++removed))
    else
      printf '  keep, ambiguous: %s\n' "$text"
      for album in "${albums[@]}"; do
        print_album '    ' "$album"
      done
      ((++ambiguous))
    fi
  done
}

# Rewrites the download file and then the taste-test file, so that a failure leaves a moved line in
# both files rather than in neither.
write_lists () {
  if ((moved || removed)); then
    replace_list "$download" download_lines || return 1
  fi
  if ((moved || dropped)); then
    replace_list "$taste" taste_lines || return 1
  fi
}

print_summary () {
  printf '\nSummary: removals: %s albums deleted, %s entries ticked, %s skipped;' \
    "$deleted" "$ticked" "$skipped"
  printf ' taste test: %s moved, %s dropped;' "$moved" "$dropped"
  printf ' download: %s removed, %s ambiguous, %s conflicting, %s not in beets.\n' \
    "$removed" "$ambiguous" "$conflicting" "$absent"
}

# Prints the absolute library directory of the beets configuration, without a trailing slash.
library_directory () {
  local config directory
  config=$(beet config -d) || return 1
  directory=$(sed -n 's/^directory: //p' <<< "$config")
  directory=${directory/#\~/$HOME}
  [[ $directory == /?* ]] || return 1
  printf '%s\n' "${directory%/}"
}

beets_manager_state () {
  printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/beets-manager"
}

# Takes the exclusive flock(2) that beets-manager takes on mutate.lock in state directory $1 before
# it changes the library, and fails at once when another process holds it.
lock_library () {
  local lock=$1/mutate.lock
  mkdir -p -- "$1" || die "creating $1 failed"
  exec {LOCK_FD}<> "$lock" || die "opening $lock failed"
  flock -n "$LOCK_FD" \
    || die "another beets-manager command holds $lock; run triage_music --apply after it ends"
}

unlock_library () {
  exec {LOCK_FD}>&-
}

# Fails when state directory $1 holds the journal of an import that a crash or signal interrupted,
# because the next beets-manager command that takes the lock completes or rolls back that import.
refuse_interrupted_imports () {
  if compgen -G "$1/journal/*.jsonl" > /dev/null; then
    die "an interrupted import has a journal in $1/journal; run 'beets-manager share sync ${SHARE_TARGETS[0]}', which settles it, then run triage_music --apply again"
  fi
}

sync_shares () {
  local target status=0
  for target in "${SHARE_TARGETS[@]}"; do
    beets-manager share sync "$target" || {
      warn "beets-manager share sync $target failed"
      status=1
    }
  done
  beets-manager doctor || status=1
  return "$status"
}

# Reads the removal list $1, the taste-test list $2, and the download list $3, and the library.
load_state () {
  local record key
  read_list "$1" removal_lines || die "cannot read $1"
  read_list "$2" taste_lines || die "cannot read $2"
  read_list "$3" download_lines || die "cannot read $3"
  load_albums || die 'listing the albums of the beets library failed'
  index_lines taste_lines "$ANY_ITEM" taste_texts taste_records || die "folding $2 failed"
  index_lines download_lines "$NON_BLANK" download_texts download_records \
    || die "folding $3 failed"
  for record in "${download_records[@]}"; do
    IFS=$SEP read -r _ key _ <<< "$record"
    [[ -z $key ]] || download_keys[$key]=1
  done
}

# Triages removal list $1, taste-test list $2, and download list $3, and makes the changes when $4 is 1.
run () {
  local removals=$1 taste=$2 download=$3 apply=$4 library='' state status=0
  local deleted=0 ticked=0 skipped=0 moved=0 dropped=0 removed=0 ambiguous=0 conflicting=0 absent=0
  local -a album_ids album_artists album_titles album_years album_original_years album_paths
  local -a album_artist_keys album_title_keys removal_lines taste_lines taste_texts taste_records
  local -a download_lines download_texts download_records
  local -A checksums missing_newline conflicts conflicted download_keys
  if ((apply)); then
    library=$(library_directory) || die 'beet config -d names no absolute library directory'
    state=$(beets_manager_state)
    lock_library "$state"
    refuse_interrupted_imports "$state"
  fi
  load_state "$removals" "$taste" "$download"
  find_conflicts
  triage_removals || status=1
  if ((apply)); then
    unlock_library
    if ((deleted)); then
      sync_shares || status=1
    fi
  fi
  triage_taste_test
  triage_download
  if ((apply)); then
    write_lists || status=1
  fi
  print_summary
  ((apply)) || printf 'Nothing was changed; triage_music --apply makes these changes.\n'
  return "$status"
}

main () {
  local apply=0
  case ${1:-} in
    '') ;;
    --apply) apply=1 ;;
    *)
      usage >&2
      return 2
      ;;
  esac
  if (($# > 1)); then
    usage >&2
    return 2
  fi
  run "$MUSIC_TO_DELETE" "$MUSIC_TO_TASTE_TEST" "$MUSIC_TO_DOWNLOAD" "$apply" < /dev/null
}

# stop here if being sourced
return 2> /dev/null

set -euo pipefail

main "$@"
