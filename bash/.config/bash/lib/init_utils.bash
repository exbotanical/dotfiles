PreexistingFunctions=$(compgen -A function | sort)

# login? returns true if the global `ENV_SET` flag has not been set, indicating
# this is the first shell login
init::login? () {
  ! ((ENV_SET))
}

# Set the `ENV_SET` flag to indicate we've logged in
init::set_login () {
  export ENV_SET=1
}

# contains? returns true if $1 contains $2
init::contains? () { (
  IFS=:
  [[ "$IFS$1$IFS" == *"$IFS$2$IFS"* ]]
); }

# append_path appends the given argument to the PATH
init::append_path () {
  init::contains? "$PATH" $1 && return
  declare -g PATH=$PATH:$1
}

# prepend_path puts the given argument first in the PATH, moving it there when the PATH already has
# it, as the PATH that an X session passes to its shells does
init::prepend_path () {
  local rest=":$PATH:"
  rest=${rest//:$1:/:}
  rest=${rest#:}
  rest=${rest%:}
  declare -g PATH=$1${rest:+:$rest}
}

# export exports the key value pair, only using the value $2 if the
# export key is not already set.
init::export () {
  export $1=${!1:-$2}
}

# export_builtin sets the variable $1 to the first verified builtin
# $2.. are variadic args that may or may not be builtin commands. export_builtin
# exports the first valid builtin and returns.
init::export_builtin () {
  local ref=$1
  shift
  local builtin_cmd

  for builtin_cmd; do
    ! type -p $builtin_cmd &> /dev/null && continue
    export $ref=$(type -p $builtin_cmd)
    return
  done
}

# source? sources the provided argument if it is a file
init::source? () {
  utils::file? $1 && source $1
}

# install_scripts copies each script in the directory $2 to the directory $1, named without its
# extension
init::install_scripts () { (
  local dest=$1 file name
  utils::globbing on

  for file in "$2"/*; do
    [[ -f $file ]] || continue
    init::debug "Loading script $file"

    chmod u+x "$file"
    name=${file##*/}
    rsync -u "$file" "$dest/${name%.*}"
  done
); }

# install_all_scripts copies the scripts of the bash config directory $2, and those of each app
# that loads on this host, to the directory $1
init::install_all_scripts () {
  local dest=$1 config_dir=$2 app

  init::install_scripts "$dest" "$config_dir/scripts"
  for app in $(init::enabled_apps "$config_dir/apps"); do
    init::install_scripts "$dest" "$config_dir/apps/$app/scripts"
  done
}

# enabled_apps prints each app in the directory $1 that loads on this host, one per line, with
# every app after the apps it depends on
init::enabled_apps () { (
  cd "$1" || return
  utils::splitspace off
  utils::globbing off

  init::list_dir . \
    | utils::filter utils::dir? \
    | utils::filter init::load_app? \
    | init::order_by_dependencies
); }

init::load_app? () {
  local dir=$1
  local detect_file=$dir/detect.bash

  # If it has a detect file, invoke it
  utils::file? $detect_file && {
    source $detect_file
    return
  }

  # Ensure the directory name matches that of an actual executable
  type $dir &> /dev/null
}

# list_dir lists the directory's contents without newlines
init::list_dir () { (
  local items=()
  cd $1
  utils::globbing on
  items=(*)
  echo "${items[*]}"
); }

# Write arguments to stdout only if the debug flag is set
init::debug () {
  ! ((INIT_DEBUG_MODE)) && return

  echo -e "[DEBUG: $(date +"%T.%3N")] $1"
}

# Toggle the debug flag
init::toggle_debug () {
  ((INIT_DEBUG_MODE ^= 1))
  :
  export INIT_DEBUG_MODE
}

# Turn on debug mode
init::enable_debug () {
  export INIT_DEBUG_MODE=1
}

# Wrapper; order app by dependencies
init::order_by_dependencies () {
  local -A satisfied=()

  init::_order_by_dependencies
}

# order_by_dependencies recurses a stream of apps
# and orders them by dependencies declared in app/deps
init::_order_by_dependencies () {
  local app
  local dep

  while read -r app; do
    ((${satisfied[$app]})) && continue

    # If the deps file exists for this app...
    ! utils::file? $app/deps && {
      echo $app
      satisfied[$app]=1
      continue
    }

    for dep in $(init::_order_by_dependencies < $app/deps); do
      ((${satisfied[$dep]})) && continue
      echo $dep
      satisfied[$dep]=1
    done

    echo $app
    satisfied[$app]=1
  done
}

# feature_enabled? indicates whether the feature represented
# by the supplied feature flag is enabled.
init::feature_enabled? () {
  local feature_flag=$1

  ((1 == feature_flag))
}

# in_vscodium? indicates whether we're running in the VSCodium integrated terminal.
# This is useful because the VSCodium integrated terminal doesn't behave like other
# terminals; for instance, it does not truly reload the shell environment when opening
# a new terminal.
init::in_vscodium? () {
  ((VSCODE_SHELL_INTEGRATION == 1))
}

# Diff the pre-existing functions against the ones declared in this file
# shellcheck disable=SC2034
EphemeralFunctions=($(comm -13 <(echo "$PreexistingFunctions") <(compgen -A function | sort)))
# Add the functions declared in this file to EphemeralVars for subsequent cleanup
EphemeralVars+=(EphemeralVars EphemeralFunctions)
# Cleanup
unset -v PreexistingFunctions
