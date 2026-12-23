RootDir="$(dirname "$(readlink -f $BASH_SOURCE)")"

source "$RootDir/../../.test/shpec_utils.bash"
source "$RootDir/../.config/bash/lib/utils.bash"

InitUtilsLib="$RootDir/../.config/bash/lib/init_utils.bash"

describe 'init_utils'
  describe 'globals'
    it 'sets a global variable to cache all defined functions for cleanup'
      # sanity check
      [[ -v EphemeralFunctions ]]
      assert equal 1 $?
      source "$InitUtilsLib"
      [[ -v EphemeralFunctions ]]
      assert equal 0 $?
    ti

    it 'updates the global EphemeralVars variable to cache any defined variables for cleanup'
      EphemeralVars=( 1 )
      source "$InitUtilsLib"
      # assert not unset
      [[ -v EphemeralVars ]]
      assert equal 0 $?
      assert equal 3 ${#EphemeralVars[@]}
    ti

    alias setup='source $InitUtilsLib'

    it 'unsets the PreexistingFunctions list'
      [[ -v PreexistingFunctions ]]
      assert equal 1 $?
    ti

    it 'only includes namespaced functions in the EphemeralFunctions list'
      count=$( printf -- '%s\n' "${EphemeralFunctions[@]}" | grep -vc '^init.*' )
      assert equal 0 "$count"
    ti

  end_describe

  describe 'login?'
    it 'state is not manipulated by /etc/profile or system var'
      ret=$(env -i bash <<END
      source "$InitUtilsLib"
      init::login? && echo 1
END
  )
      assert equal 1 "$ret"
    ti

    it 'state is persistent'
      export ENV_SET=0
      source "$InitUtilsLib"
      init::login?
      assert equal 0 $?
      init::set_login
      init::login?
      assert equal 1 $?
    ti
  end_describe

  describe 'export'
    it 'exports the existing value if already exported'
      TestVariable=1
      [[ "${TestVariable@a}" == *x*  ]]
      assert equal 1 $?

      export TestVariable

      source "$InitUtilsLib"
      init::export TestVariable 2
      assert equal 1 "$TestVariable"

      [[ "${TestVariable@a}" == *x*  ]]
      assert equal 0 $?
    ti

    it 'exports the new value if not already exported'
      source "$InitUtilsLib"
      init::export TestVariable 2
      assert equal 2 "$TestVariable"
    ti
  end_describe

  describe 'contains?'
    alias setup='source $InitUtilsLib'

    it 'returns true if the first value contains the second'
      init::contains? "h:ell:o" "ell"
      assert equal 0 $?
    ti

    it 'returns false if the first value does not contain the second'
      init::contains? "el:hello:o" "ell"
      assert unequal 0 $?
    ti
  end_describe

  describe 'PATH helpers'
    it 'appends the value to the PATH if not already extant'
      test_val='TESTVALUE'

      [[ $PATH == *"$test_val" ]];
      assert equal 1 $?

      source "$InitUtilsLib"
      init::append_path "$test_val"

      [[ $PATH == *"$test_val" ]];
      assert equal 0 $?
    ti

    it 'ignores the append value if already extant in the PATH'
      test_val='TESTVALUE'

      source "$InitUtilsLib"

      init::append_path "$test_val"
      init::append_path "$test_val"

      [[ $PATH == *"$test_val:$test_val"* ]];
      assert equal 1 $?
    ti

    it 'prepends the value to the PATH if not already extant'
      test_val='TESTVALUE'

      [[ $PATH == "$test_val"* ]];
      assert equal 1 $?

      source "$InitUtilsLib"
      init::prepend_path "$test_val"

      [[ $PATH == "$test_val"* ]];
      assert equal 0 $?
    ti

    it 'ignores the prepend value if already extant in the PATH'
      test_val='TESTVALUE'

      source "$InitUtilsLib"

      init::prepend_path "$test_val"
      init::prepend_path "$test_val"

      [[ $PATH == *"$test_val:$test_val" ]];
      assert equal 1 $?
    ti

    it 'moves a value that the PATH has later on to the front'
      source "$InitUtilsLib"
      cases=(
        '/a:/b:/c|/c|/c:/a:/b'
        '/a:/b:/c|/b|/b:/a:/c'
        '/a:/b|/a|/a:/b'
        '/a|/a|/a'
        '/ab:/a|/a|/a:/ab'
      )
      for spec in "${cases[@]}"; do
        IFS='|' read -r before value expected <<< "$spec"
        result=$(PATH=$before; init::prepend_path "$value"; printf '%s' "$PATH")
        assert equal "$spec $expected" "$spec $result"
      done
    ti
  end_describe

  describe 'export_builtin'
    alias setup='source $InitUtilsLib'

    it 'exports the first viable builtin command value'
      builtin_path=$(type -p ls)
      init::export_builtin TESTVAR 'blablabla' 'doesntexist' 'ls' 'vim' 'pwd'
      assert equal "$builtin_path" "$TESTVAR"
    ti

    it 'doesnt export the value at all if no builtin extant in args'
      init::export_builtin TESTVAR 'blablabla' 'doesntexist' 'NOPEEE'
      [[ -v TESTVAR ]]
      assert equal 1 $?
    ti
  end_describe

  describe 'source?'
    alias setup='source $InitUtilsLib'

    it 'sources a the provided argument only if it is a file'
      file=$(mktemp)
      printf 'echo 2' > "$file"
      assert equal 2 $(init::source? "$file")
      rm "$file"
    ti

    it 'returns early if the provided argument is not a file'
      file=$(mktemp -d)
      $(init::source? "$file")
      assert equal 1 $?
      rmdir "$file"
    ti
  end_describe

  describe 'list_dir'
    alias setup='source $InitUtilsLib'

    it 'enumerates the directory contents as a single line'
      IFS=' '
      dir=$(mktemp -d)
      pushd "$dir"
      touch {a..z}
      result=$(init::list_dir "$dir")
      expected=$(echo {a..z})
      assert equal "$expected" "$result"
      rm -r "$dir"
    ti
  end_describe

  describe 'order_by_dependencies'
    alias setup='source $InitUtilsLib'

    it 'orders apps by dependencies'
      utils::splitspace off
      utils::globbing off

      dir=$(mktemp -d)
      pushd "$dir"
      mkdir {a..d}
      touch {a..d}/deps

      echo 'd' > a/deps
      echo 'b' > d/deps

      apps=$(init::list_dir $dir | init::order_by_dependencies)

      arr=($apps)

      assert equal 'a' ${arr[2]}
      assert equal 'b' ${arr[0]}
      assert equal 'c' ${arr[3]}
      assert equal 'd' ${arr[1]}

      rm -r "$dir"
    ti
  end_describe

  # The order_by_dependencies example turns word splitting and globbing off, so each setup below
  # restores them.
  SetupTempDir='source $InitUtilsLib; utils::splitspace on; utils::globbing on; dir=$(mktemp -d)'

  # make_app $1 [DETECT] [DEPS] creates the app directory $1 with a detect.bash file whose content
  # is DETECT, and a deps file whose content is DEPS, each only when given.
  make_app () {
    mkdir -p "$1"
    [[ -n ${2:-} ]] && printf '%s\n' "$2" > "$1"/detect.bash
    [[ -n ${3:-} ]] && printf '%s\n' "$3" > "$1"/deps
    return 0
  }

  describe 'install_scripts'
    alias setup="$SetupTempDir"
    alias teardown='rm -rf "$dir"'

    it 'copies each file without its extension and skips subdirectories'
      mkdir -p "$dir"/src/sub "$dir"/bin
      printf 'a\n' > "$dir"/src/one.bash
      printf 'b\n' > "$dir"/src/two
      touch "$dir"/src/sub/three.bash
      init::install_scripts "$dir"/bin "$dir"/src
      result=$(cd "$dir"/bin && printf '%s ' * && cat one two)
      assert equal $'one two a\nb' "$result"
    ti

    it 'succeeds and copies nothing when the directory does not exist'
      mkdir "$dir"/bin
      init::install_scripts "$dir"/bin "$dir"/missing
      assert equal '0 ' "$? $(ls -A "$dir"/bin)"
    ti
  end_describe

  describe 'enabled_apps'
    alias setup="$SetupTempDir"
    alias teardown='rm -rf "$dir"'

    it 'prints the apps that load, each after the apps it depends on'
      make_app "$dir"/on ':'
      make_app "$dir"/off 'false'
      make_app "$dir"/bash
      make_app "$dir"/no_such_command_app
      make_app "$dir"/dependent ':' 'on'
      touch "$dir"/file
      result=$(init::enabled_apps "$dir")
      assert equal $'bash\non\ndependent' "$result"
    ti
  end_describe

  describe 'install_all_scripts'
    alias setup="$SetupTempDir"
    alias teardown='rm -rf "$dir"'

    it 'copies the top-level scripts and the scripts of each app that loads'
      mkdir -p "$dir"/config/scripts "$dir"/bin
      touch "$dir"/config/scripts/top.bash
      make_app "$dir"/config/apps/on ':'
      make_app "$dir"/config/apps/off 'false'
      mkdir "$dir"/config/apps/{on,off}/scripts
      touch "$dir"/config/apps/on/scripts/enabled.bash "$dir"/config/apps/off/scripts/disabled.bash
      init::install_all_scripts "$dir"/bin "$dir"/config
      assert equal 'enabled top' "$(cd "$dir"/bin && echo *)"
    ti
  end_describe
end_describe
