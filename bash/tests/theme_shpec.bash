RootDir="$(dirname "$(readlink -f "$BASH_SOURCE")")"
RepoDir=$(readlink -f "$RootDir/../..")
Script=$RootDir/../.config/bash/scripts/theme.bash

TemplatesDir=$RepoDir/x11/.config/themes/templates

source "$RootDir/../../.test/shpec_utils.bash"

Fixtures=$(mktemp -d)

# Prints the path of a new home whose ~/.config has a themes directory with the repo's templates and
# no palette, and the real rofi, eww, dunst, and lsd directories that render writes into.
make_home () {
  local home
  home=$(mktemp -d "$Fixtures/home.XXXXXX")
  mkdir -p "$home/.config/themes" "$home/.config/rofi" "$home/.config/eww/css" "$home/.config/dunst"
  mkdir -p "$home/.config/lsd"
  ln -s "$TemplatesDir" "$home/.config/themes/templates"
  printf '%s\n' "$home"
}

# Prints, once each, the palette path that a placeholder of the templates $@ references and the
# filter it applies, if any, or those of every template when $@ is empty.
template_paths () {
  local -a templates=("$@")
  ((${#templates[@]} > 0)) || templates=("$TemplatesDir"/*.tmpl)
  grep -ho '%{[a-z0-9_.]*\( *| *[a-z]*\)\?}' "${templates[@]}" \
    | sed 's/^%{\([a-z0-9_.]*\) *|\? *\([a-z]*\)}$/\1 \2/' | sort -u
}

# Writes the palette $2 into the home $1, with a distinct #rrggbb value at each path that a template
# references, and a one-entry table at each path that a template passes to the tmux filter. Leaves
# out the path $3.
write_palette () {
  local home=$1 name=$2 omit=${3:-} path filter i=0
  local -a top=() keys=() tables=()
  while read -r path filter; do
    [[ $path == "$omit" ]] && continue
    i=$((i + 1))
    if [[ $filter == tmux ]]; then
      tables+=("$(printf '[%s]\n"@fixture" = "#%06x"' "$path" "$i")")
    elif [[ $path == *.* ]]; then
      keys+=("$(printf '%s %s #%06x' "${path%.*}" "${path##*.}" "$i")")
    else
      top+=("$(printf '%s = "#%06x"' "$path" "$i")")
    fi
  done < <(template_paths | sort -u -k1,1)
  {
    printf '%s\n' "${top[@]}"
    printf '%s\n' "${keys[@]}" 'vscodium theme vscodium_theme' | sort \
      | awk '$1 != table { table = $1; print "[" $1 "]" } { print $2 " = \"" $3 "\"" }'
    printf '%s\n' "${tables[@]}"
  } > "$home/.config/themes/$name.toml"
}

# Writes the palette $2 into the home $1, which extends the palette $3 with the TOML lines on stdin.
write_child () {
  {
    printf 'extends = "%s"\n' "$3"
    cat
  } > "$1/.config/themes/$2.toml"
}

# Prints the value at the jq path $2 of the palette $1, as theme show prints it.
palette_value () {
  theme show "$1" | jq -r ".$2"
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
      mapfile -t outputs < <(awk '!/^#/ && NF { sub(/^~\//, "", $2); print $2 }' \
        "$TemplatesDir/manifest")
      outputs+=(.cache/theme/vim-plugins.vim)

      for palette in "$RepoDir"/x11/.config/themes/*.toml; do
        name=${palette##*/}
        name=${name%.toml}
        printf '%s\n' "$name" > "$home/.config/theme"
        theme render
        assert equal "0 $name" "$? $name"
        for output in "${outputs[@]}"; do
          assert file_present "$home/$output"
        done
        rm -r -- "$home/.cache" "$home/.config/dunst/dunstrc.d"
      done
    ti

    it 'replaces every placeholder of each template with the palette value it names'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      theme render

      while read -r template destination; do
        output=$home/${destination#\~/}
        while read -r path filter; do
          value=$(palette_value fixture "$path")
          case $filter in
            rgb) value=$(printf '[%d, %d, %d]' "0x${value:1:2}" "0x${value:3:2}" "0x${value:5:2}") ;;
            channels) value=$(printf '%d, %d, %d' "0x${value:1:2}" "0x${value:3:2}" "0x${value:5:2}") ;;
            tmux) value="set -g @fixture $(palette_value fixture "$path.\"@fixture\"")" ;;
          esac
          grep -qF -- "$value" "$output"
          assert equal "0 $template $path" "$? $template $path"
        done < <(template_paths "$TemplatesDir/$template")
        grep -q '%{' "$output"
        assert equal "1 $template" "$? $template"
      done < <(grep -v -e '^#' -e '^$' "$TemplatesDir/manifest")
    ti

    it 'keeps the variables of the program syntaxes, such as the eww $name and the prompt {{ }}'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      theme render
      grep -q '^\$bar-bg: #' "$home/.config/eww/css/_palette.scss"
      assert equal 0 $?
      grep -qF '{{ .Path }}' "$home/.cache/theme/prompt.omp.json"
      assert equal 0 $?
    ti

    it 'writes a color through the rgb filter as its decimal [r, g, b] list'
      write_palette "$home" fixture
      write_child "$home" child fixture <<< $'[colors]\ncyan = "#0aff10"'
      printf 'child\n' > "$home/.config/theme"
      theme render
      grep -qxF 'user: [10, 255, 16]' "$home/.config/lsd/colors.yaml"
      assert equal 0 $?
    ti

    it 'writes a table through the tmux filter as one set -g line per entry, values as text'
      write_palette "$home" fixture
      write_child "$home" child fixture <<< $'[tmux.options]\n"@a" = 1\n"@b" = true'
      printf 'child\n' > "$home/.config/theme"
      theme render
      assert equal $'set -g @a 1\nset -g @b true' \
        "$(grep '^set -g @[ab] ' "$home/.cache/theme/tmux.conf")"
    ti

    it 'merges a palette over the one it extends, which keeps its own default flag'
      write_palette "$home" base
      sed -i '1i default = true' "$home/.config/themes/base.toml"
      write_child "$home" child base <<< $'[colors]\nbar_bg = "#abcdef"'
      assert equal '#abcdef false' \
        "$(palette_value child colors.bar_bg) $(palette_value child 'default // false')"
      assert equal "$(palette_value base colors.text)" "$(palette_value child colors.text)"
      printf 'child\n' > "$home/.config/theme"
      theme render
      assert equal 'theme.bar-bg: #abcdef' "$(grep '^theme.bar-bg: ' "$home/.cache/theme/xresources")"
    ti

    it 'fails for a palette that extends itself or a palette that does not exist'
      for extends in loop missing; do
        write_child "$home" loop "$extends" < /dev/null
        printf 'loop\n' > "$home/.config/theme"
        theme render
        assert equal "1 $extends" "$? $extends"
      done
    ti

    it 'selects the default palette when ~/.config/theme names none'
      write_palette "$home" other
      write_child "$home" chosen other <<< $'default = true\n[colors]\nbar_bg = "#abcdef"'
      printf 'missing\n' > "$home/.config/theme"
      theme render
      assert equal 'theme.bar-bg: #abcdef' "$(grep '^theme.bar-bg: ' "$home/.cache/theme/xresources")"
    ti

    it 'fails and writes nothing when the palette leaves out a path that a template references'
      for path in colors.bar_bg terminal.bright_white tmux.plugin tmux.options delta.theme wallpaper; do
        write_palette "$home" partial "$path"
        printf 'partial\n' > "$home/.config/theme"
        theme render
        assert equal "1 $path" "$? $path"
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

    it 'lists the vim plugin of every palette, once each'
      write_palette "$home" fixture
      for name in one two three; do
        plugin=${name/three/one}
        write_child "$home" "$name" fixture <<< "$(printf '[vim]\nplugin = "user/%s"' "$plugin")"
      done
      printf 'one\n' > "$home/.config/theme"
      theme render
      colorscheme=$(palette_value fixture vim.colorscheme)
      assert equal "$(printf 'call plug#("user/%s", {"as": "%s"})\n' one "$colorscheme" two \
        "$colorscheme")" "$(< "$home/.cache/theme/vim-plugins.vim")"
    ti

    it 'copies the Obsidian snippet into each vault that a registry lists and enables it once'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      native=$home/vaults/native flatpak=$home/vaults/flatpak bare=$home/vaults/bare
      mkdir -p "$native/.obsidian" "$flatpak/.obsidian" "$bare" "$home/.config/obsidian" \
        "$home/.var/app/md.obsidian.Obsidian/config/obsidian"
      printf '{"accentColor": "#123456", "enabledCssSnippets": ["other"]}\n' \
        > "$native/.obsidian/appearance.json"
      printf '{"vaults": {"a": {"path": "%s"}, "b": {"path": "%s"}}}\n' "$native" "$bare" \
        > "$home/.config/obsidian/obsidian.json"
      printf '{"vaults": {"c": {"path": "%s"}}}\n' "$flatpak" \
        > "$home/.var/app/md.obsidian.Obsidian/config/obsidian/obsidian.json"
      theme render
      theme render

      cmp -s "$home/.cache/theme/obsidian.css" "$native/.obsidian/snippets/palette.css"
      assert equal 0 $?
      assert equal '{"accentColor":"#123456","enabledCssSnippets":["other","palette"]}' \
        "$(jq -c . "$native/.obsidian/appearance.json")"
      assert equal '{"enabledCssSnippets":["palette"]}' "$(jq -c . "$flatpak/.obsidian/appearance.json")"
      assert file_present "$flatpak/.obsidian/snippets/palette.css"
      assert file_absent "$bare/.obsidian"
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

  describe 'import'
    alias setup='home=$(make_home)'

    it 'maps the slots of a base24 scheme onto the colors and terminal colors of a palette'
      printf 'system: "base24"\nname: "Fixture"\npalette:\n' > "$Fixtures/scheme.yaml"
      i=0
      for slot in 00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F 10 11 12 13 14 15 16 17; do
        i=$((i + 1))
        printf '  base%s: "#%06X"\n' "$slot" "$i"
      done >> "$Fixtures/scheme.yaml"
      theme import "$Fixtures/scheme.yaml" imported
      assert equal 0 $?
      cases=(
        'colors.bar_bg|#000001'
        'colors.text|#000006'
        'colors.red|#000009'
        'colors.red_dark|#000007'
        'colors.blush|#00000f'
        'colors.sapphire|#000017'
        'terminal.white|#000006'
        'terminal.bright_black|#000004'
        'terminal.bright_red|#000013'
        'terminal.bright_magenta|#000018'
        'terminal.bright_white|#000008'
      )
      for spec in "${cases[@]}"; do
        IFS='|' read -r path expected <<< "$spec"
        assert equal "$path $expected" "$path $(palette_value imported "$path")"
      done
    ti

    it 'falls back to the normal terminal colors for the bright ones of a base16 scheme'
      printf 'system: "base16"\nname: "Fixture"\npalette:\n' > "$Fixtures/scheme.yaml"
      for i in {0..15}; do
        printf '  base%02X: "#%06x"\n' "$i" "$((i + 1))"
      done >> "$Fixtures/scheme.yaml"
      theme import "$Fixtures/scheme.yaml" imported
      assert equal '#000009 #00000c' \
        "$(palette_value imported terminal.bright_red) $(palette_value imported terminal.bright_green)"
    ti

    it 'fails and keeps the palette that the name already has'
      printf 'default = true\n' > "$home/.config/themes/taken.toml"
      printf 'palette:\n  base00: "#000000"\n' > "$Fixtures/scheme.yaml"
      theme import "$Fixtures/scheme.yaml" taken
      assert equal 1 $?
      assert equal 'default = true' "$(< "$home/.config/themes/taken.toml")"
    ti
  end_describe

  describe 'set'
    alias setup='home=$(make_home)'

    it 'saves the selection and renders that palette'
      write_palette "$home" first
      write_child "$home" second first <<< $'[colors]\nbar_bg = "#abcdef"'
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
      for args in '' 'bogus' 'list extra' 'render extra' 'set' 'set a b' 'show a b' 'import a'; do
        read -ra argv <<< "$args"
        theme "${argv[@]}" > /dev/null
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

    it 'completes the commands, then the palettes after set and show'
      # shellcheck source=../completions/theme.bash
      source "$RootDir/../completions/theme.bash"
      write_palette "$home" beta
      write_palette "$home" alpha
      cases=(
        'theme |import list render set show'
        'theme s|set show'
        'theme set |alpha beta'
        'theme show b|beta'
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
