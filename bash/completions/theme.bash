# shellcheck shell=bash
# Completes the commands of the theme script, then the palettes that `theme list` prints after set
# and show, and a scheme file after import.
# bash/Makefile installs this file where bash-completion loads it on the first TAB after theme.
_theme () {
  local current=${COMP_WORDS[COMP_CWORD]}
  case $COMP_CWORD,${COMP_WORDS[1]:-} in
    1,*) mapfile -t COMPREPLY < <(compgen -W 'import list render set show' -- "$current") ;;
    2,set | 2,show) mapfile -t COMPREPLY < <(compgen -W "$(theme list)" -- "$current") ;;
    2,import) mapfile -t COMPREPLY < <(compgen -f -- "$current") ;;
  esac
}

complete -F _theme theme
