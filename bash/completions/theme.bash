# shellcheck shell=bash
# Completes the commands of the theme script, then the palettes that `theme list` prints after set.
# bash/Makefile installs this file where bash-completion loads it on the first TAB after theme.
_theme () {
  local current=${COMP_WORDS[COMP_CWORD]}
  case $COMP_CWORD in
    1) mapfile -t COMPREPLY < <(compgen -W 'list render set' -- "$current") ;;
    2)
      [[ ${COMP_WORDS[1]} == set ]] || return 0
      mapfile -t COMPREPLY < <(compgen -W "$(theme list)" -- "$current")
      ;;
  esac
}

complete -F _theme theme
