RootDir="$(dirname "$(readlink -f "$BASH_SOURCE")")"
RepoDir=$(readlink -f "$RootDir/../..")
Script=$RootDir/../.config/bash/scripts/theme.bash

source "$RootDir/../../.test/shpec_utils.bash"
# Sourcing defines ROLES, TERMINAL_COLORS, and NAMES, which the fixtures below fill in.
# shellcheck source=../.config/bash/scripts/theme.bash
source "$Script"

Fixtures=$(mktemp -d)

# Prints the path of a new home whose ~/.config has the repo's machine selection, an empty themes
# directory, the real rofi, eww, dunst, and lsd directories that render writes into, the tmux theme
# tmux_theme, which write_palette names, and the repo's prompt template.
make_home () {
  local home
  home=$(mktemp -d "$Fixtures/home.XXXXXX")
  mkdir -p "$home/.config/themes" "$home/.config/rofi" "$home/.config/eww/css" "$home/.config/dunst"
  mkdir -p "$home/.config/lsd" "$home/.ohmyposh"
  ln -s "$RepoDir/ohmyposh/.ohmyposh/prompt.omp.json" "$home/.ohmyposh/prompt.omp.json"
  mkdir -p "$home/.config/tmux/themes"
  printf "set -g @plugin 'user/theme'\n" > "$home/.config/tmux/themes/tmux_theme.conf"
  ln -s "$RepoDir/x11/.config/machines" "$home/.config/machines"
  printf '%s\n' "$home"
}

# Writes the palette $2 into the home $1, with a distinct color for each role and terminal color,
# and the name <key> for each name; it leaves out the key $3.
write_palette () {
  local home=$1 name=$2 omit=${3:-} key i=0
  for key in "${ROLES[@]}" "${TERMINAL_COLORS[@]}"; do
    i=$((i + 1))
    [[ $key == "$omit" ]] || printf "%s='#%06x'\n" "$key" "$i"
  done > "$home/.config/themes/$name.env"
  for key in "${NAMES[@]}"; do
    [[ $key == "$omit" ]] || printf '%s=%s\n' "$key" "${key,,}"
  done >> "$home/.config/themes/$name.env"
}

theme () {
  HOME=$home DISPLAY='' bash "$Script" "$@" 2> /dev/null
}

describe 'theme'
  describe 'render'
    alias setup='home=$(make_home)'

    it 'writes every output for each palette in the repo'
      rm -r "$home/.config/themes"
      ln -s "$RepoDir/x11/.config/themes" "$home/.config/themes"
      rm -r "$home/.config/tmux/themes"
      ln -s "$RepoDir/tmux/.config/tmux/themes" "$home/.config/tmux/themes"
      outputs=(.cache/theme/palette.sh .cache/theme/xresources .cache/theme/alacritty.toml
        .cache/theme/vim.vim .config/rofi/palette.rasi .config/eww/css/_palette.scss
        .config/dunst/dunstrc.d/50-theme.conf .cache/theme/gitconfig .cache/theme/tmux.conf
        .config/lsd/colors.yaml .cache/theme/prompt.omp.json)

      for palette in "$RepoDir"/x11/.config/themes/*.env; do
        name=${palette##*/}
        printf '%s\n' "${name%.env}" > "$home/.config/theme"
        theme render
        assert equal 0 $?
        for output in "${outputs[@]}"; do
          assert file_present "$home/$output"
          rm "$home/$output"
        done
      done
    ti

    it 'writes each role and terminal color in the syntax of each program'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      theme render

      cases=(
        ".cache/theme/xresources|theme.bar-bg: #000001"
        ".cache/theme/xresources|theme.blush: #000014"
        ".config/rofi/palette.rasi|  subtext-bright: #000007;"
        ".config/eww/css/_palette.scss|\$red-dark: #00000a;"
        ".cache/theme/alacritty.toml|  background = '#000001'"
        ".cache/theme/alacritty.toml|  blue = '#000019'"
        ".cache/theme/alacritty.toml|  white = '#000024'"
        ".config/dunst/dunstrc.d/50-theme.conf|    icon_theme = \"icon_theme, Adwaita\""
        ".config/dunst/dunstrc.d/50-theme.conf|    frame_color = \"#000009\""
        ".cache/theme/vim.vim|colorscheme vim_colorscheme"
        ".cache/theme/vim.vim|let g:airline_theme = 'airline_theme'"
        ".cache/theme/palette.sh|WALLPAPER=wallpaper"
        ".cache/theme/gitconfig|syntax-theme = delta_theme"
        ".cache/theme/tmux.conf|set -g @plugin 'user/theme'"
        ".config/lsd/colors.yaml|user: [0, 0, 15]"
        ".config/lsd/colors.yaml|  write: [0, 0, 26]"
        ".cache/theme/prompt.omp.json|    \"bg_base\": \"#000014\","
      )
      for spec in "${cases[@]}"; do
        IFS='|' read -r output line <<< "$spec"
        grep -qxF -- "$line" "$home/$output"
        assert equal "0 $spec" "$? $spec"
      done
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

    it 'fails and writes nothing when the palette omits a role, a terminal color, or a name'
      for key in BAR_BG BLUSH COLOR0 COLOR15 WALLPAPER; do
        write_palette "$home" partial "$key"
        printf 'partial\n' > "$home/.config/theme"
        theme render
        assert equal "1 $key" "$? $key"
        assert file_absent "$home/.config/rofi/palette.rasi"
      done
    ti

    it 'fails and writes nothing into a config directory that links out of ~/.config'
      write_palette "$home" fixture
      printf 'fixture\n' > "$home/.config/theme"
      for dir in rofi eww; do
        target=$(mktemp -d "$Fixtures/repo.XXXXXX")
        mkdir -p "$target/css"
        mv "$home/.config/$dir" "$home/.config/$dir.real"
        ln -s "$target" "$home/.config/$dir"
        theme render
        assert equal "1 $dir" "$? $dir"
        assert equal "0 $dir" "$(command find "$target" -type f | wc -l) $dir"
        rm "$home/.config/$dir"
        mv "$home/.config/$dir.real" "$home/.config/$dir"
      done
    ti

    it 'fails when the palette names a tmux theme without a file'
      write_palette "$home" fixture
      printf 'TMUX_THEME=missing\n' >> "$home/.config/themes/fixture.env"
      printf 'fixture\n' > "$home/.config/theme"
      theme render
      assert equal 1 $?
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
      printf 'BAR_BG=#abcdef\n' >> "$home/.config/themes/second.env"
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
