init::feature_enabled? WMOnStartup && {
  init::debug 'WMOnStartup enabled'

  [ -z $DISPLAY ] && ((XDG_VTNR == 1)) && exec startx
}

init::feature_enabled? EnableEmscriptenEnv && {
  init::debug 'EnableEmscriptenEnv enabled'
  # Emscripten
  init::source? "/usr/src/emsdk/emsdk_env.sh"
}
