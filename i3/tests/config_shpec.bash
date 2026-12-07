RootDir="$(dirname "$(readlink -f $BASH_SOURCE)")"

source "$RootDir/../../.test/shpec_utils.bash"

describe 'i3 config'
  it 'validates the config'
    if [[ "$OSTYPE" == 'linux-gnu' ]]; then
      i3 -C -c $RootDir/../.config/i3/config
      assert equal $? 0
    else
      echo 'Skipping i3 test as it can only run on linux machines'
    fi
  ti

  # The config includes machines/<name>.conf for the name in ~/.config/machine, so each run
  # names one machine file in a temporary HOME and checks that i3 included and accepted it.
  it 'validates the config with each machine file'
    if [[ "$OSTYPE" == 'linux-gnu' ]]; then
      local file home log failures=0
      for file in "$RootDir"/../.config/i3/machines/*.conf; do
        home=$(mktemp -d)
        mkdir -p "$home/.config"
        basename "$file" .conf > "$home/.config/machine"
        log=$(HOME=$home i3 -C -V -c "$RootDir/../.config/i3/config" 2>&1) || ((failures += 1))
        grep -qF "Including config file $(readlink -f "$file")" <<< "$log" || ((failures += 1))
        rm -rf "$home"
      done
      assert equal "$failures" 0
    else
      echo 'Skipping i3 test as it can only run on linux machines'
    fi
  ti
end_describe
