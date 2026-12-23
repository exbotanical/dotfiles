" Installs the VIM_PLUGIN of every palette in ~/.config/themes under its VIM_COLORSCHEME's name, so
" the theme script switches colorschemes without a PlugInstall.
if exists('g:vim_plug_installing_plugins')
  "  Plug 'arcticicestudio/nord-vim'
  "  Plug 'b4skyx/serenade'
  for s:palette in glob('~/.config/themes/*.env', 0, 1)
    let s:keys = {}
    for s:line in readfile(s:palette)
      let s:match = matchlist(s:line, '^\(VIM_PLUGIN\|VIM_COLORSCHEME\)=''\=\([^'']*\)''\=$')
      if !empty(s:match)
        let s:keys[s:match[1]] = s:match[2]
      endif
    endfor
    if has_key(s:keys, 'VIM_PLUGIN') && has_key(s:keys, 'VIM_COLORSCHEME')
      call plug#(s:keys.VIM_PLUGIN, {'as': s:keys.VIM_COLORSCHEME})
    endif
  endfor
endif
