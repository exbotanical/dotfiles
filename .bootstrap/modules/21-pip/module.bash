# Installs the pinned Python CLIs of the pip package lists into ~/.local, unless that version is
# there.
readonly PYPI_API=https://pypi.org/pypi

module::applies () {
  [[ -n $(bootstrap::packages pip) ]]
}

module::install () {
  local package name pin
  while IFS= read -r package; do
    name=${package%%==*}
    pin=${package##*==}
    if [[ $(installed_version "$name") == "$pin" ]]; then
      log "[=] $package"
    else
      python3 -m pip install --user --quiet "$package"
      log "[+] $package"
    fi
  done < <(bootstrap::packages pip)
}

# Reports each pinned package whose latest PyPI release differs from its pin.
module::outdated () {
  local package name
  while IFS= read -r package; do
    name=${package%%==*}
    bootstrap::report_outdated "$name" "${package##*==}" \
      "$(curl -fsS "$PYPI_API/$name/json" | jq -r '.info.version // empty')"
  done < <(bootstrap::packages pip)
}

# Prints the version of the package $1 that pip has installed, or nothing.
installed_version () {
  python3 -m pip show "$1" 2> /dev/null | sed -n 's/^Version: //p'
}
