#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  load test_helper
  cat > "$TEST_MOCK_BIN/fzf" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$MOCK_FZF_ARGS_FILE"
cat > "$MOCK_FZF_INPUT_FILE"
exit 130
MOCK
  chmod +x "$TEST_MOCK_BIN/fzf"
}

teardown() { cleanup_sandbox; }

@test "menu presentation: telemetry actions have details without changing compact selection" {
  run run_zsh 'sys-telemetry >"$HOME/stdout"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/stdout" ]
  grep -Fxq -- '--height=50%' "$MOCK_FZF_ARGS_FILE"
  grep -Fxq -- '--bind=ctrl-/:toggle-preview' "$MOCK_FZF_ARGS_FILE"
  grep -Fxq -- '--prompt=sys telemetry > ' "$MOCK_FZF_ARGS_FILE"
  grep -Fq 'Type to filter | Enter run | Esc cancel | Ctrl-/ details' "$MOCK_FZF_ARGS_FILE"
  grep -Fq 'case {2} in :)' "$MOCK_FZF_ARGS_FILE"
  # The last preview wins; it names the direct command that the row runs.
  grep -e '--preview=' "$MOCK_FZF_ARGS_FILE" | tail -n 1 \
    | grep -Fq 'printf "Command: sys-telemetry %s\n\n%s\n" {2} {3}'
  [ "$(cut -d '|' -f 2 "$MOCK_FZF_INPUT_FILE" | LC_ALL=C sort)" = $'--browse\n--clear\n--dashboard\n:' ]
}
