#!/usr/bin/env bash
# Deletes the albums that the checklist MUSIC_TO_DELETE names from the beets library and from disk.
# Each pending entry ("- [ ] TEXT" above the first "---" line) selects the albums whose album artist
# or title contains TEXT, and the albums whose album artist contains its first words and whose title
# or release type contains the rest, so that "DJ Crystl EP" selects the EPs of DJ Crystl.
# Without --delete it lists the albums of each entry and changes nothing. With --delete it takes the
# beets-manager mutation lock, runs `beet remove -a -d` on each listed album, deletes the files that
# beets leaves in the album's folder, and ticks each entry whose albums were all deleted. It then
# releases the lock and runs `beets-manager share sync` for each share target, because a target
# keeps its links to a deleted album until it is synced, and prints `beets-manager doctor`.
# Usage: delete_music [--delete]

readonly MUSIC_TO_DELETE=$HOME/repositories/autodidact/music/library/REMOVALS.md

# The share targets of ~/.config/beets-manager/config.toml.
readonly SHARE_TARGETS=(soulseek m21)

readonly ALBUM_FORMAT=$'$id\t$albumartist\t$album\t$year\t$path'
readonly ID_FORMAT=$'$id'
readonly PENDING_ENTRY='^- \[ \][[:space:]]+(.*[^[:space:]])'
readonly LIST_END='^---[[:space:]]*$'

die () {
  printf 'delete_music: %s\n' "$@" >&2
  exit 1
}

warn () {
  printf 'delete_music: %s\n' "$@" >&2
}

usage () {
  printf '%s\n' 'Usage: delete_music [--delete]' \
    "Lists the albums that each pending entry of $MUSIC_TO_DELETE names." \
    'With --delete, deletes them from the beets library and from disk, and ticks each entry.'
}

# Prints the text of the pending checklist line $1, and fails for any other line.
entry_text () {
  [[ $1 =~ $PENDING_ENTRY ]] || return 1
  printf '%s\n' "${BASH_REMATCH[1]}"
}

# Prints the line number and text of each pending entry of checklist $1, separated by a tab.
pending_entries () {
  local number=0 line text
  while IFS= read -r line || [[ -n $line ]]; do
    ((++number))
    [[ $line =~ $LIST_END ]] && break
    text=$(entry_text "$line") && printf '%s\t%s\n' "$number" "$text"
  done < "$1"
  return 0
}

# Prints the beets album query of entry text $1, one argument per line, with "," between the
# alternatives that beets joins with OR.
album_query () {
  local IFS=' ' index artist rest
  local -a words
  read -r -a words <<< "$1"
  printf '%s\n' "albumartist:${words[*]}" , "album:${words[*]}"
  for ((index = 1; index < ${#words[@]}; index++)); do
    artist=${words[*]:0:index}
    rest=${words[*]:index}
    printf '%s\n' , "albumartist:$artist" "album:$rest" , "albumartist:$artist" "albumtype:$rest"
  done
}

# Prints the ID, album artist, title, year, and folder of each album that entry text $1 selects,
# one album per line with the fields separated by tabs.
matching_albums () {
  local -a query
  mapfile -t query < <(album_query "$1")
  beet ls -a -f "$ALBUM_FORMAT" "${query[@]}"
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

# Prints album line $1 of matching_albums with its track count and the size of its folder.
describe_album () {
  local id artist title year folder tracks size
  local -a items=()
  IFS=$'\t' read -r id artist title year folder <<< "$1"
  tracks=$(beet ls -f "$ID_FORMAT" "album_id:$id") || return 1
  [[ -n $tracks ]] && mapfile -t items <<< "$tracks"
  size=$(du -sh -- "$folder" 2> /dev/null) && size=${size%%$'\t'*} || size='size unknown'
  printf '  album %s: %s - %s (%s)\n' "$id" "$artist" "$title" "$year"
  printf '    %s tracks, %s, %s\n' "${#items[@]}" "$size" "$folder"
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

# Removes album $1 from the beets library, then deletes its folder $2 under library directory $3.
delete_album () {
  local id=$1 folder=$2 library=$3 remaining
  printf '  deleting album %s\n' "$id"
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
  delete_leftovers "$folder" "$library"
}

# Ticks line $2 of checklist $1 when it is still the pending entry with text $3.
tick_entry () {
  local list=$1 line=$2 text=$3 current
  current=$(sed -n "${line}p" -- "$list") || return 1
  if [[ $(entry_text "$current") != "$text" ]]; then
    warn "line $line of $list changed during the run; '$text' was not ticked"
    return 1
  fi
  sed -i "${line}s/^- \[ \]/- [x]/" -- "$list" || {
    warn "ticking line $line of $list failed"
    return 1
  }
  printf '  ticked %s\n' "$text"
}

# Lists the albums of entry $3 on line $2 of checklist $1. When $5 is 1, it deletes them under library
# directory $4, adds the number deleted to the caller's variable deleted, and ticks the entry.
process_entry () {
  local list=$1 line=$2 text=$3 library=$4 delete=$5 output album id folder failed=0
  local -a albums
  printf '%s\n' "$text"
  output=$(matching_albums "$text") || {
    warn "the beets query for '$text' failed"
    return 1
  }
  if [[ -z $output ]]; then
    printf '  no album matches; the entry stays unticked\n'
    return 0
  fi
  mapfile -t albums <<< "$output"
  for album in "${albums[@]}"; do
    describe_album "$album" || {
      warn "the beets query for the tracks of '$text' failed"
      return 1
    }
  done
  ((delete)) || return 0
  for album in "${albums[@]}"; do
    IFS=$'\t' read -r id _ _ _ folder <<< "$album"
    if delete_album "$id" "$folder" "$library"; then
      ((++deleted))
    else
      failed=1
    fi
  done
  ((failed)) && return 1
  tick_entry "$list" "$line" "$text"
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
    || die "another beets-manager command holds $lock; run delete_music --delete after it ends"
}

unlock_library () {
  exec {LOCK_FD}>&-
}

# Fails when state directory $1 holds the journal of an import that a crash or signal interrupted,
# because the next beets-manager command that takes the lock completes or rolls back that import.
refuse_interrupted_imports () {
  if compgen -G "$1/journal/*.jsonl" > /dev/null; then
    die "an interrupted import has a journal in $1/journal; run 'beets-manager share sync ${SHARE_TARGETS[0]}', which settles it, then run delete_music --delete again"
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

# Lists the albums of each pending entry of checklist $1, and deletes them when $2 is 1.
run () {
  local list=$1 delete=$2 library='' state entry status=0 deleted=0
  local -a entries
  [[ -r $list ]] || die "cannot read $list"
  if ((delete)); then
    library=$(library_directory) || die 'beet config -d names no absolute library directory'
    state=$(beets_manager_state)
    lock_library "$state"
    refuse_interrupted_imports "$state"
  fi
  mapfile -t entries < <(pending_entries "$list")
  for entry in "${entries[@]}"; do
    process_entry "$list" "${entry%%$'\t'*}" "${entry#*$'\t'}" "$library" "$delete" || status=1
  done
  if ((!delete)); then
    printf 'Nothing was changed; delete_music --delete deletes the listed albums.\n'
    return "$status"
  fi
  unlock_library
  printf 'Albums deleted: %s\n' "$deleted"
  if ((deleted)); then
    sync_shares || status=1
  fi
  return "$status"
}

main () {
  local delete=0
  case ${1:-} in
    '') ;;
    --delete) delete=1 ;;
    -h | --help)
      usage
      return 0
      ;;
    *)
      usage >&2
      return 2
      ;;
  esac
  if (($# > 1)); then
    usage >&2
    return 2
  fi
  run "$MUSIC_TO_DELETE" "$delete"
}

# stop here if being sourced
return 2> /dev/null

set -euo pipefail

main "$@"
