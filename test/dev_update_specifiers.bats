#!/usr/bin/env bats
# Quoted programs execute in Zsh; each BATS test owns its exported mock state.
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT"
}

teardown() {
  cleanup_sandbox
}

run_specifier_update() {
  run run_zsh '
    source "$TEST_SUITE_ROOT/functions/dev-menu.zsh"
    cd "$DEV_PROJECT" || exit
    _dev_pypi_latest() {
      print -r -- "${MOCK_LATEST_VERSION:-2.0.0}"
      return "${MOCK_QUERY_STATUS:-0}"
    }
    _dev_update_specifier "${MOCK_PACKAGE:-target}" \
      "${MOCK_DRY_RUN:-0}" "${MOCK_BUMP_FILTER:-all}" 1
    result=$?
    print -r -- "$_DEV_UPDATE_RESULT"
    exit "$result"
  '
}

@test "dev specifier: inline arrays update only the requested dependency" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ["other>=1.0.0", "target>=1.0.0"]
EOF
  run_specifier_update
  [ "$status" -eq 0 ]
  [[ "$output" == *"updated|target|1.0.0|2.0.0|"* ]]
  [ "$(cat "$DEV_PROJECT/pyproject.toml")" = '[project]
dependencies = ["other>=1.0.0", "target>=2.0.0"]' ]
}

@test "dev specifier: single quotes and spaced operators preserve formatting" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ['target >= 1.0.0'] # Preserve this comment.
EOF
  run_specifier_update
  [ "$status" -eq 0 ]
  [[ "$(cat "$DEV_PROJECT/pyproject.toml")" == *"'target >= 2.0.0'] # Preserve this comment."* ]]
}

@test "dev specifier: normalized names update every eligible declaration only" {
  export MOCK_PACKAGE="target-pkg"
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
description = "Target_Pkg>=1.0.0"
dependencies = ["Target_Pkg>=1.0.0"]
[project.optional-dependencies]
extras = ["target.pkg[extra]>=1.5.0", "target-pkg>=1.0.0,<2"]
[dependency-groups]
dev = ['target-pkg >= 1.2.0', {include-group = "quality"}]
quality = ["target-pkg>=1.0.0; python_version >= '3.11'"]
[tool.demo]
value = "Target_Pkg>=1.0.0"
EOF
  run_specifier_update
  [ "$status" -eq 0 ]
  local python
  python=$(_zdx_test_python_path 11)
  run "$python" -B -I -S -c '
import pathlib, tomllib, os
data = tomllib.loads((pathlib.Path(os.environ["DEV_PROJECT"]) / "pyproject.toml").read_text())
assert data["project"]["description"] == "Target_Pkg>=1.0.0"
assert data["project"]["dependencies"] == ["Target_Pkg>=2.0.0"]
assert data["project"]["optional-dependencies"]["extras"] == ["target.pkg[extra]>=2.0.0", "target-pkg>=1.0.0,<2"]
assert data["dependency-groups"]["dev"][0] == "target-pkg >= 2.0.0"
assert data["dependency-groups"]["quality"] == ["target-pkg>=1.0.0; python_version >= '\''3.11'\''"]
assert data["tool"]["demo"]["value"] == "Target_Pkg>=1.0.0"
'
  [ "$status" -eq 0 ]
}

@test "dev specifier: unrelated constraints on the same line do not block an update" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ["other>=1.0.0,<2", "target>=1.0.0"]
EOF
  run_specifier_update
  [ "$status" -eq 0 ]
  [[ "$(cat "$DEV_PROJECT/pyproject.toml")" == *'"other>=1.0.0,<2", "target>=2.0.0"'* ]]
}

@test "dev specifier: a lower upstream version never weakens the current minimum" {
  export MOCK_LATEST_VERSION="1.9.0"
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ["target>=2.0.0"]
EOF
  cp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"
  run_specifier_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"skipped|target|2.0.0|1.9.0|"* ]]
  cmp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"
}

@test "dev specifier: query failure with output cannot publish a version" {
  export MOCK_QUERY_STATUS=7
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ["target>=1.0.0"]
EOF
  cp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"
  run_specifier_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed|target|1.0.0|—|PyPI query failed"* ]]
  cmp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"
}

@test "dev specifier: dry run preserves bytes and only includes the selected bump" {
  export MOCK_LATEST_VERSION="1.2.1"
  export MOCK_BUMP_FILTER=patch
  export MOCK_DRY_RUN=1
  printf '[project]\r\ndependencies = ["target>=1.2.0"]' > "$DEV_PROJECT/pyproject.toml"
  cp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"
  run_specifier_update
  [ "$status" -eq 0 ]
  cmp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"

  export MOCK_DRY_RUN=0
  export MOCK_BUMP_FILTER=minor
  run_specifier_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"filtered by --minor-only"* ]]
  cmp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"

  export MOCK_BUMP_FILTER=patch
  run_specifier_update
  [ "$status" -eq 0 ]
  printf '[project]\r\ndependencies = ["target>=1.2.1"]' > "$DEV_PROJECT/expected"
  cmp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/expected"
}

@test "dev specifier: repeated declarations retain newer minima and metadata keys" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ["target>=3.0.0", "target>=1.0.0"]
[tool.demo]
"target>=1.0.0" = "unchanged"
"ZDX dependency span" = "existing key"
threshold = nan
EOF
  run_specifier_update
  [ "$status" -eq 0 ]
  [[ "$output" == *"updated|target|1.0.0|2.0.0|"* ]]
  [[ "$(cat "$DEV_PROJECT/pyproject.toml")" == *'dependencies = ["target>=3.0.0", "target>=2.0.0"]'* ]]
  [[ "$(cat "$DEV_PROJECT/pyproject.toml")" == *'"target>=1.0.0" = "unchanged"'* ]]
}

@test "dev specifier: equivalent releases and prereleases do not cause downgrades" {
  export MOCK_LATEST_VERSION="2.0"
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ["target>=2.0.0"]
EOF
  run_specifier_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"latest|target|2.0.0|2.0|"* ]]

  export MOCK_LATEST_VERSION="2.0rc1"
  run_specifier_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"no downgrade"* ]]
  [[ "$(cat "$DEV_PROJECT/pyproject.toml")" == *'target>=2.0.0'* ]]
}

@test "dev specifier: matching span discovery is bounded without partial writes" {
  _zdx_test_python -c '
import os, pathlib
path = pathlib.Path(os.environ["DEV_PROJECT"]) / "pyproject.toml"
path.write_text("[project]\ndependencies = [" + ", ".join(["\"target>=1.0.0\""] * 65) + "]\n")
'
  cp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"
  run_specifier_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"more than 64 matching dependency strings"* ]]
  cmp "$DEV_PROJECT/pyproject.toml" "$DEV_PROJECT/original"
}

# Runs the whole dependency command with a fixed latest version and a
# recording uv; the planner itself is real.
run_dependency_update() {
  cat > "$TEST_MOCK_BIN/uv" <<'SH'
#!/usr/bin/env sh
printf '%s\n' "$*" >> "$HOME/uv.log"
SH
  chmod -- 755 "$TEST_MOCK_BIN/uv"
  cp "$DEV_PROJECT/pyproject.toml" "$HOME/original"
  run run_zsh '
    cd "$DEV_PROJECT" || exit 90
    eval "${DEPENDENCY_PRELUDE:-}"
    _dev_pypi_check_connectivity() { return 0; }
    _dev_pypi_prefetch() { return 0; }
    _dev_pypi_latest() { print -r -- 2.0.0; }
    dev-update-deps --yes
  '
}

@test "dev specifier: an unbound package aborts the whole dependency update" {
  _zdx_test_python -c '
import os, pathlib
path = pathlib.Path(os.environ["DEV_PROJECT"]) / "pyproject.toml"
copies = ", ".join(["\"target>=1.0.0\""] * 64)
path.write_text("[project]\ndependencies = [\"other>=1.0.0\", \"target>=1.0.0\"]\n"
                "[tool.example]\nvalues = [" + copies + "]\n")
'
  run_dependency_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"more than 64 matching dependency strings"* ]]
  [[ "$output" != *"Backup saved"* ]]
  cmp "$HOME/original" "$DEV_PROJECT/pyproject.toml"
  [ ! -e "$HOME/uv.log" ]
}

@test "dev specifier: a requirement that cannot be rewritten aborts the whole update" {
  # The TOML escape keeps the version from being replaced where it is written.
  printf '%s\n' '[project]' \
    'dependencies = ["other>=1.0.0", "target (>=\t1.0.0)"]' \
    > "$DEV_PROJECT/pyproject.toml"
  run_dependency_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"escaped dependency operator or version cannot be rewritten safely"* ]]
  [[ "$output" == *"the target specifiers could not be planned"* ]]
  [[ "$output" != *"Backup saved"* ]]
  cmp "$HOME/original" "$DEV_PROJECT/pyproject.toml"
  [ ! -e "$HOME/uv.log" ]
}

@test "dev specifier: a pre-commit requirement that cannot be rewritten stops the hook update" {
  cat > "$TEST_MOCK_BIN/uv" <<'SH'
#!/usr/bin/env sh
printf '%s\n' "$*" >> "$HOME/uv.log"
SH
  chmod -- 755 "$TEST_MOCK_BIN/uv"
  printf '%s\n' '[project]' 'dependencies = ["pre-commit (>=\t1.0.0)"]' \
    > "$DEV_PROJECT/pyproject.toml"
  printf 'repos: []\n' > "$DEV_PROJECT/.pre-commit-config.yaml"
  cp "$DEV_PROJECT/pyproject.toml" "$HOME/original"
  run run_zsh '
    cd "$DEV_PROJECT" || exit 90
    _dev_pypi_check_connectivity() { return 0; }
    _dev_pypi_latest() { print -r -- 2.0.0; }
    dev-update-precommit --yes
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"the pre-commit specifiers could not be planned (escaped dependency operator"* ]]
  [[ "$output" != *"Backup saved"* ]]
  cmp "$HOME/original" "$DEV_PROJECT/pyproject.toml"
  [ ! -e "$HOME/uv.log" ]
}

@test "dev specifier: a directory-change hook cannot alter a planning record" {
  printf '[project]\ndependencies = ["target>=1.0.0"]\n' > "$DEV_PROJECT/pyproject.toml"
  export DEPENDENCY_PRELUDE='chpwd() { print -r -- "entered $PWD"; }'
  run_dependency_update
  [ "$status" -eq 0 ]
  [ "$(cat "$DEV_PROJECT/pyproject.toml")" = '[project]
dependencies = ["target>=2.0.0"]' ]
}

@test "dev specifier: each changed declaration counts as one specifier" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'TOML'
[project]
dependencies = ["target>=1.0.0"]
[project.optional-dependencies]
web = ["target>=1.5.0"]
TOML
  run_dependency_update
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 specifiers applied to pyproject.toml."* ]]
  # The plan keeps both previous minima of the one package.
  grep -Eq '^  target +1\.0\.0, 1\.5\.0 +2\.0\.0 ' <<< "$output"
  grep -Fxq 'lock --upgrade-package target' "$HOME/uv.log"
}

@test "dev specifier: whitespace and parentheses around one lower bound are kept" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'TOML'
[project]
dependencies = [" requests>=1.0", "fastapi [standard] >= 1.0", "pydantic (>=1.0)", "attrs (>=1.0,<3)", "idna >=1.0) "]
TOML
  local package
  for package in requests fastapi pydantic; do
    MOCK_PACKAGE="$package" run_specifier_update
    [ "$status" -eq 0 ]
  done
  for package in attrs idna; do
    MOCK_PACKAGE="$package" run_specifier_update
    [ "$status" -eq 1 ]
    [[ "$output" == *"skipped|$package|"* ]]
  done
  [ "$(cat "$DEV_PROJECT/pyproject.toml")" = '[project]
dependencies = [" requests>=2.0.0", "fastapi [standard] >= 2.0.0", "pydantic (>=2.0.0)", "attrs (>=1.0,<3)", "idna >=1.0) "]' ]
}
