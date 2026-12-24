.PHONY: all postinstall unit_test

all:

# Renders the selected theme, whose files the configs that make install links import; a shell that
# starts before they exist keeps oh-my-posh's fallback prompt. 46-releases installs theme.
postinstall:
	$(HOME)/.local/bin/theme render

unit_test:
