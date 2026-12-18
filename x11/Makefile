# Ensure shpec runs (shpec has no shebang).
SHELL := bash

.PHONY: all postinstall unit_test

all:

# Renders the selected theme, whose files the configs that make install links import; a shell that
# starts before they exist keeps oh-my-posh's fallback prompt. bash/Makefile installs the script
# first, because postinstall runs the packages in name order.
postinstall:
	$(HOME)/.local/bin/theme render

unit_test:
	shpec tests/*_shpec.bash
