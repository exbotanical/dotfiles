RootDir="$(dirname "$(readlink -f "$BASH_SOURCE")")"
RepoDir=$(readlink -f "$RootDir/../..")
Script=$RootDir/../.config/bash/scripts/theme.bash

TemplatesDir=$RepoDir/x11/.config/themes/templates

source "$RootDir/../../.test/shpec_utils.bash"

Fixtures=$(mktemp -d)

# Prints the path of a new home whose ~/.config has the repo's machine selection, a themes
# directory with the repo's templates and no palette, and the real rofi, eww, dunst, and lsd
# directories that render writes into.
make_home () {
  local home
  home=$(mktemp -d "$Fixtures/home.XXXXXX")
  mkdir -p "$home/.config/themes" "$home/.config/rofi" "$home/.config/eww/css" "$home/.config/dunst"
  mkdir -p "$home/.config/lsd"
  ln -s "$TemplatesDir" "$home/.config/themes/templates"
  ln -s "$RepoDir/x11/.config/machines" "$home/.config/machines"
  printf '%s\n' "$home"
}

# Prints, once each, the keys that the templates $@ reference, or every template when $@ is empty.
template_keys () {
  local -a templates=("$@")
  ((${#templates[@]} > 0)) || templates=("$TemplatesDir"/*.tmpl)
  grep -ho '\${[A-Z][A-Z0-9_]*}' "${templates[@]}" | sed 's/^\${\(.*\)}$/\1/' | sort -u
}

# Writes the palette $2 into the home $1, with a distinct #rrggbb value for each key that a template
# references, other than the _RGB keys that render derives, and leaves out the key $3.
write_palette () {
  local home=$1 name=$2 omit=${3:-} key i=0
  {
    for key in $(template_keys | sed 's/_RGB$//' | sort -u); do
      i=$((i + 1))
      [[ $key == "$omit" ]] || printf "%s='#%06x'\n" "$key" "$i"
    done
    printf 'VSCODIUM_THEME=vscodium_theme\n'
  } > "$home/.config/themes/$name.env"
}

theme () {
  HOME=$home DISPLAY='' bash "$Script" "$@" 2> /dev/null
}

describe 'theme'
  describe 'render'
    alias setup='home=$(make_home)'

    it 'writes every destination of the manifest for each palette in the repo'
      rm -r "$home/.config/themes"
      ln -s "$RepoDir/x11/.config/themes" "$home/.config/themes"
      mapfile -t destinations < <(awk '!/^#/ && NF { sub(/^~\//, "", $2); print $2 }' \
        "$TemplatesDir/manifest")

      for palette in "$RepoDir"/x11/.config/themes/*.env; do
        name=${palette##*/}
        printf '%s\n' "${name%.env}" > "$home/.config/theme"
        theme render
        assert equal "0 $name" "$? $name"
        for output in .cache/theme/palette.sh "${destinations[@]}"; do
          assert file_present "$home/$output"
          rm "$home/$output"
        done
      done
    ti

    it 'replaces every key that each template references with the palette value'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      theme render

      while read -r template destination; do
        output=$home/${destination#\~/}
        for key in $(template_keys "$TemplatesDir/$template"); do
          value=$(source "$home/.config/themes/fixture.env"; printf '%s' "${!key:-}")
          [[ $key == *_RGB ]] && value=$(source "$home/.config/themes/fixture.env"
            hex=${!key%_RGB}; hex=${!hex:-}
            printf '[%d, %d, %d]' "0x${hex:1:2}" "0x${hex:3:2}" "0x${hex:5:2}")
          grep -qF -- "$value" "$output"
          assert equal "0 $template $key" "$? $template $key"
        done
        grep -q '\${[A-Z]' "$output"
        assert equal "1 $template" "$? $template"
      done < <(grep -v -e '^#' -e '^$' "$TemplatesDir/manifest")
    ti

    it 'keeps the $name references of the program syntaxes and the comments of the templates'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      theme render
      grep -q '^\$bar-bg: #' "$home/.config/eww/css/_palette.scss"
      assert equal 0 $?
      grep -q '"\$schema": ' "$home/.cache/theme/prompt.omp.json"
      assert equal 0 $?
    ti

    it 'converts each #rrggbb key into the [r, g, b] list of its _RGB key, in decimal'
      write_palette "$home" fixture
      printf "CYAN='#0aff10'\n" >> "$home/.config/themes/fixture.env"
      printf 'fixture\n' > "$home/.config/theme"
      theme render
      grep -qxF 'user: [10, 255, 16]' "$home/.config/lsd/colors.yaml"
      assert equal 0 $?
    ti

    it 'writes each line of a multi-line value'
      write_palette "$home" fixture
      printf "TMUX_OPTIONS='set -g @a 1\nset -g @b 2'\n" >> "$home/.config/themes/fixture.env"
      printf 'fixture\n' > "$home/.config/theme"
      theme render
      assert equal $'set -g @a 1\nset -g @b 2' "$(grep '^set -g @[ab] ' "$home/.cache/theme/tmux.conf")"
    ti

    it 'selects the default palette when ~/.config/theme names none'
      write_palette "$home" other
      write_palette "$home" chosen
      printf 'DEFAULT=1\n' >> "$home/.config/themes/chosen.env"
      printf 'missing\n' > "$home/.config/theme"
      theme render
      cmp -s "$home/.config/themes/chosen.env" "$home/.cache/theme/palette.sh"
      assert equal 0 $?
    ti

    it 'fails and writes nothing when the palette omits a key that a template references'
      for key in BAR_BG COLOR15 CYAN TMUX_PLUGIN DELTA_THEME; do
        write_palette "$home" partial "$key"
        printf 'partial\n' > "$home/.config/theme"
        theme render
        assert equal "1 $key" "$? $key"
        assert file_absent "$home/.config/rofi/palette.rasi"
        assert file_absent "$home/.cache/theme"
      done
    ti

    it 'fails and writes nothing into a destination directory that links out of the home'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      for dir in rofi eww dunst; do
        target=$(mktemp -d "$Fixtures/repo.XXXXXX")
        mkdir -p "$target/css"
        mv "$home/.config/$dir" "$home/.config/$dir.real"
        ln -s "$target" "$home/.config/$dir"
        theme render
        assert equal "1 $dir" "$? $dir"
        assert equal "0 $dir" "$(command find "$target" -mindepth 1 -not -name css | wc -l) $dir"
        rm "$home/.config/$dir"
        mv "$home/.config/$dir.real" "$home/.config/$dir"
      done
    ti

    it 'sets only the colorTheme line of the VSCodium settings, through their link into the repo'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      repo_settings=$Fixtures/settings.json
      printf '{\n  "a": 1,\n  "workbench.colorTheme": "Old Theme",\n  "b": 2\n}\n' > "$repo_settings"
      mkdir -p "$home/.config/VSCodium/User"
      ln -s "$repo_settings" "$home/.config/VSCodium/User/settings.json"
      theme render

      assert symlink "$home/.config/VSCodium/User/settings.json" "$repo_settings"
      assert equal $'{\n  "a": 1,\n  "workbench.colorTheme": "vscodium_theme",\n  "b": 2\n}' \
        "$(< "$repo_settings")"
    ti

    it 'fails when the VSCodium settings set no colorTheme'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      mkdir -p "$home/.config/VSCodium/User"
      printf '{\n  "a": 1\n}\n' > "$home/.config/VSCodium/User/settings.json"
      theme render
      assert equal 1 $?
    ti
  end_describe

  describe 'set'
    alias setup='home=$(make_home)'

    it 'saves the selection and renders that palette'
      write_palette "$home" first
      write_palette "$home" second
      printf "BAR_BG='#abcdef'\n" >> "$home/.config/themes/second.env"
      theme set second
      assert equal 0 $?
      assert equal second "$(< "$home/.config/theme")"
      grep -qxF '  bar-bg: #abcdef;' "$home/.config/rofi/palette.rasi"
      assert equal 0 $?
    ti

    it 'fails and keeps the selection for a name without a palette'
      write_palette "$home" first
      printf 'first\n' > "$home/.config/theme"
      theme set missing
      assert equal 1 $?
      assert equal first "$(< "$home/.config/theme")"
    ti
  end_describe

  describe 'main'
    alias setup='home=$(make_home)'

    it 'exits 2 for an unknown command or a wrong argument count'
      for args in '' 'bogus' 'list extra' 'render extra' 'set' 'set a b'; do
        # shellcheck disable=SC2086
        theme $args > /dev/null
        assert equal "2 [$args]" "$? [$args]"
      done
    ti

    it 'lists each palette by name'
      write_palette "$home" beta
      write_palette "$home" alpha
      assert equal $'alpha\nbeta' "$(theme list)"
    ti
  end_describe

  describe 'completion'
    alias setup='home=$(make_home)'

    it 'completes the commands, then the palettes after set'
      # shellcheck source=../completions/theme.bash
      source "$RootDir/../completions/theme.bash"
      write_palette "$home" beta
      write_palette "$home" alpha
      cases=(
        'theme |list render set'
        'theme s|set'
        'theme set |alpha beta'
        'theme set b|beta'
        'theme list |'
        'theme set alpha |'
      )
      for spec in "${cases[@]}"; do
        IFS='|' read -r line expected <<< "$spec"
        read -ra COMP_WORDS <<< "$line"
        [[ $line == *' ' ]] && COMP_WORDS+=('')
        COMP_CWORD=$((${#COMP_WORDS[@]} - 1))
        COMPREPLY=()
        _theme
        assert equal "[$line] $expected" "[$line] ${COMPREPLY[*]}"
      done
    ti
  end_describe
end_describe

rm -rf "$Fixtures"
