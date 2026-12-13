#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  PRESENTATION_REAL_FZF=$(command -v fzf || true)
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

@test "launcher presentation: real label filtering finds every built-in route" {
  [ -n "$PRESENTATION_REAL_FZF" ] || skip "real fzf is not installed"
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit
    model=$(_zdx_menu_model) || exit
    local route="" filtered=""
    for route in dev sys; do
      filtered=$(env -u FZF_DEFAULT_OPTS -u FZF_DEFAULT_OPTS_FILE \
        -u FZF_DEFAULT_COMMAND "$2" --delimiter="[|]" --with-nth=1 \
        --filter="$route" <<< "$model") || exit 1
      [[ "$filtered" == *"|$route|"* ]] || exit 1
    done

    local candidate="Visible label|private-route-token|private-description-token"
    filtered=$(env -u FZF_DEFAULT_OPTS -u FZF_DEFAULT_OPTS_FILE \
      -u FZF_DEFAULT_COMMAND "$2" --delimiter="[|]" --with-nth=1 \
      --filter=Visible <<< "$candidate") || exit
    [[ "$filtered" == "$candidate" ]] || exit 1
    local query="" filter_rc=0
    for query in private-route-token private-description-token; do
      filter_rc=0
      filtered=$(env -u FZF_DEFAULT_OPTS -u FZF_DEFAULT_OPTS_FILE \
        -u FZF_DEFAULT_COMMAND "$2" --delimiter="[|]" --with-nth=1 \
        --filter="$query" <<< "$candidate") || filter_rc=$?
      (( filter_rc == 1 )) && [[ -z "$filtered" ]] || exit 1
    done
  ' _ "$TEST_SUITE_ROOT" "$PRESENTATION_REAL_FZF"
  [ "$status" -eq 0 ]
}

@test "launcher presentation: compact details distinguish sections from commands" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit
    cd "$HOME" || exit
    zdx-menu >"$HOME/stdout" || exit
    local preview="" option="" route=":" description="Section overview"
    for option in "${(@f)$(<"$MOCK_FZF_ARGS_FILE")}"; do
      [[ "$option" == --preview=* ]] && preview="${option#--preview=}"
    done
    [[ -n "$preview" ]] || exit 1
    preview="${preview//\{2\}/${(q)route}}"
    preview="${preview//\{3\}/${(q)description}}"
    command zsh -f -c "$preview" >"$HOME/section-preview" || exit
    [[ "$(<"$HOME/section-preview")" == "$description" ]]
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/stdout" ]
  grep -Fxq -- '--height=80%' "$MOCK_FZF_ARGS_FILE"
  grep -Fxq -- '--with-nth=1' "$MOCK_FZF_ARGS_FILE"
  grep -Fxq -- '--preview-window=down:4:wrap' "$MOCK_FZF_ARGS_FILE"
  grep -Fxq -- '--bind=ctrl-/:toggle-preview' "$MOCK_FZF_ARGS_FILE"
  grep -Fxq -- "--header=Directory: ~" "$MOCK_FZF_ARGS_FILE"
  grep -Fxq 'Type to filter | Enter open | Esc cancel | Ctrl-/ details' "$MOCK_FZF_ARGS_FILE"
}
