# Fixtures for the secondary xcode-select probe, layered on
# core_probe_test_helper. Every executable is a sandbox mock; no native
# timeout or gtimeout is present.

secondary_probe_setup() {
  export SECONDARY_PROBE_REAL_SLEEP SECONDARY_PROBE_TRACE
  SECONDARY_PROBE_REAL_SLEEP=$(command -v sleep)
  SECONDARY_PROBE_TRACE="$TEST_TEMP_DIR/secondary-timeout-trace"
  : >"$SECONDARY_PROBE_TRACE"
  export SECONDARY_PROBE_STDIN_CANARY="Readable secondary probe input must remain untouched."
  printf '%s\n' "$SECONDARY_PROBE_STDIN_CANARY" >"$HOME/secondary-probe.stdin"
  make_core_probe_path
  mkdir -p "$HOME/developer"
  # Records the seconds and the program of every call to the real timeout
  # service, then delegates to its unchanged body.
  cat >"$HOME/secondary-trace.zsh" <<'ZSH'
emulate -R zsh
functions[_secondary_probe_actual_timeout]="${functions[_zdx_run_with_timeout]}"
_zdx_run_with_timeout() {
  print -r -- "$1"$'\t'"$2" >> "$SECONDARY_PROBE_TRACE"
  _secondary_probe_actual_timeout "$@"
}
ZSH
}

# SECONDARY_PROBE_XCODE_SLEEP makes the check hang and
# SECONDARY_PROBE_XCODE_RC makes it fail. The check refuses any argument
# other than -p and any readable standard input.
secondary_probe_xcode_select() {
  core_probe_program xcode-select <<'MOCK'
printf '%s\0' "$0" "$@" > "$HOME/xcode-select.argv"
[[ "$#" -eq 1 && "$1" == -p ]] || exit 97
if IFS= read -r unexpected; then exit 98; fi
if [[ "${SECONDARY_PROBE_XCODE_SLEEP:-0}" != 0 ]]; then
  "$SECONDARY_PROBE_REAL_SLEEP" "$SECONDARY_PROBE_XCODE_SLEEP"
  : > "$HOME/xcode-select-completed"
fi
printf '%s\n' "$HOME/developer"
exit "${SECONDARY_PROBE_XCODE_RC:-0}"
MOCK
}
