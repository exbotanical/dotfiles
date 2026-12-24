" Installs the colorscheme plugin of every palette in ~/.config/theme/palettes, which theme lists
" in vim-plugins.vim, so switching themes needs no PlugInstall.
if exists('g:vim_plug_installing_plugins')
  "  Plug 'arcticicestudio/nord-vim'
  "  Plug 'b4skyx/serenade'
  silent! source ~/.cache/theme/vim-plugins.vim
endif
