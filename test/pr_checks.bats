#!/usr/bin/env bats

setup() {
  load test_helper
  PR_CHECK="$TEST_SUITE_ROOT/.github/scripts/check-pr.py"
  PR_EVENT="$TEST_TEMP_DIR/event.json"
  PR_PAGES="$TEST_TEMP_DIR/pages.json"
  jq -n '{
    pull_request: {
      title: "fix(sys): restore preview status", user: {login: "owner"},
      head: {sha: ("b" * 40)}, commits: 2
    }
  }' > "$PR_EVENT"
  jq -n '["a", "b"] | map({
    commits: [{
      sha: (. * 40), author: {login: "owner"},
      commit: {
        verification: {verified: true}, author: {name: "Owner", email: "owner@example.invalid"},
        committer: {name: "Owner", email: "owner@example.invalid"},
        message: "fix(sys): restore preview status\n\nSigned-off-by: Owner <owner@example.invalid>"
      }
    }]
  })' > "$PR_PAGES"
}

teardown() {
  cleanup_sandbox
}

check_pages() {
  local filtered="$TEST_TEMP_DIR/filtered.json"
  jq "$1" "$PR_PAGES" > "$filtered" || return 1
  _zdx_test_python "$PR_CHECK" "$PR_EVENT" < "$filtered"
}

@test "PR checks: validate all pages, commit signatures, subjects and terminal sign-offs" {
  run check_pages '.'
  [ "$status" -eq 0 ]
  local filter
  for filter in '.[0:1]' '.[1].commits[0].commit.verification.verified = false' \
    '.[1].commits[0].commit.message |= sub("fix\\(sys\\)"; "fix")' \
    '.[1].commits[0].commit.message |= sub("Signed-off-by: Owner"; "Signed-off-by: Unrelated")' \
    '.[1].commits[0].commit.message += "\n\nThis paragraph follows the trailer."' ; do
    run check_pages "$filter"
    [ "$status" -eq 1 ]
  done
  jq '.pull_request.title = "unscoped title"' "$PR_EVENT" > "$TEST_TEMP_DIR/event-bad.json"
  run _zdx_test_python "$PR_CHECK" "$TEST_TEMP_DIR/event-bad.json" < "$PR_PAGES"
  [ "$status" -eq 1 ]
}

@test "PR checks: only verified Dependabot commits qualify for the bot sign-off exception" {
  jq '.pull_request.user.login = "dependabot[bot]"' "$PR_EVENT" > "$TEST_TEMP_DIR/bot.json"
  PR_EVENT="$TEST_TEMP_DIR/bot.json"
  local bot='map(.commits[0].author.login = "dependabot[bot]" | .commits[0].commit.message = "ci(deps): bump actions")'
  run check_pages "$bot"
  [ "$status" -eq 0 ]
  run check_pages "$bot | .[1].commits[0].author.login = \"owner\""
  [ "$status" -eq 1 ]
  run check_pages "$bot | .[1].commits[0].commit.verification.verified = false"
  [ "$status" -eq 1 ]
}

@test "PR checks: a sign-off must be a complete Git trailer at the end of the commit" {
  local filter
  for filter in \
    '.[0].commits[0].commit.message |= sub("Signed-off-by:"; "Note: review\u2028Signed-off-by:")' \
    '.[0].commits[0].commit.message |= sub("Signed-off-by:"; "Note: review\rSigned-off-by:")' \
    '.[0].commits[0].commit.message += "\n\n---\nFurther discussion."'; do
    run check_pages "$filter"
    [ "$status" -eq 1 ]
    [[ "$output" == *"missing DCO trailer"* ]]
  done
  run check_pages '.[0].commits[0].commit.message += "\nReviewed-by: Reviewer <reviewer@example.invalid>"'
  [ "$status" -eq 0 ]
}

# The two checks below read the workflows as this repository writes them:
# block-style YAML with four-space indentation. A different but valid layout
# makes them fail, never pass.
workflow_files() {
  local workflow=""
  for workflow in "$TEST_SUITE_ROOT"/.github/workflows/*.yml \
    "$TEST_SUITE_ROOT"/.github/workflows/*.yaml; do
    [ -f "$workflow" ] && printf '%s\n' "$workflow"
  done
  return 0
}

# Prints how many jobs report the check name $1: the job's `name`, or its ID
# when it has none.
count_jobs_named() {
  awk -v target="$1" '
    function unquote(value) {
      sub(/[[:space:]]+#.*$/, "", value)
      sub(/[[:space:]]+$/, "", value)
      if (value ~ /^".*"$/ || value ~ /^'\''.*'\''$/) value = substr(value, 2, length(value) - 2)
      return value
    }
    function finish() {
      if (job != "" && (job_name != "" ? job_name : job) == target) count++
      job = ""
      job_name = ""
    }
    /^jobs:[[:space:]]*$/ { in_jobs = 1; next }
    /^[^[:space:]#]/ { if (in_jobs) finish(); in_jobs = 0; next }
    in_jobs && /^    [A-Za-z0-9_-]+:[[:space:]]*$/ {
      finish()
      job = $1
      sub(/:$/, "", job)
      next
    }
    in_jobs && job != "" && /^        name:/ {
      value = $0
      sub(/^        name:[[:space:]]*/, "", value)
      job_name = unquote(value)
    }
    END { if (in_jobs) finish(); print count + 0 }
  ' "$2"
}

# Succeeds when the workflow runs on pull requests that target main for
# new and updated commits.
runs_on_pull_requests_to_main() {
  awk '
    function unquote(value) {
      sub(/[[:space:]]+#.*$/, "", value)
      sub(/[[:space:]]+$/, "", value)
      if (value ~ /^".*"$/ || value ~ /^'\''.*'\''$/) value = substr(value, 2, length(value) - 2)
      return value
    }
    /^on:[[:space:]]*$/ { in_on = 1; next }
    /^[^[:space:]#]/ { in_on = 0; in_pr = 0; next }
    in_on && /^    [A-Za-z_]+:/ { in_pr = ($0 ~ /^    pull_request:[[:space:]]*$/); if (in_pr) found = 1; list = ""; next }
    in_pr && /^        (branches-ignore|paths|paths-ignore):/ { ignored = 1 }
    in_pr && /^        branches:/ { filtered = 1; list = "branches"; next }
    in_pr && /^        types:[[:space:]]*\[/ {
      value = $0
      sub(/^        types:[[:space:]]*\[/, "", value)
      sub(/\].*$/, "", value)
      gsub(/[[:space:]]/, "", value)
      typed = 1
      types = "," value ","
      next
    }
    in_pr && /^        types:[[:space:]]*$/ { typed = 1; types = ","; list = "types"; next }
    in_pr && /^        [A-Za-z_-]+:/ { list = ""; next }
    in_pr && list == "branches" && /^            - / {
      value = $0
      sub(/^            - /, "", value)
      if (unquote(value) == "main") main = 1
    }
    in_pr && list == "types" && /^            - / {
      value = $0
      sub(/^            - /, "", value)
      types = types unquote(value) ","
    }
    END {
      if (!found || ignored || (filtered && !main)) exit 1
      if (typed && (index(types, ",opened,") == 0 || index(types, ",synchronize,") == 0 \
        || index(types, ",reopened,") == 0)) exit 1
    }
  ' "$1"
}

@test "PR checks: every required status check is exactly one job that runs on pull requests to main" {
  local ruleset="$TEST_SUITE_ROOT/.github/rulesets/main.json"
  local context="" workflow="" jobs=0 producers=0
  local -a contexts=() workflows=()
  while IFS= read -r workflow; do
    workflows+=("$workflow")
  done < <(workflow_files)
  [ "${#workflows[@]}" -gt 0 ]
  while IFS= read -r context; do
    contexts+=("$context")
  done < <(jq -r '.rules[] | select(.type == "required_status_checks")
    | .parameters.required_status_checks[].context' "$ruleset")
  [ "${#contexts[@]}" -gt 0 ]
  for context in "${contexts[@]}"; do
    producers=0
    for workflow in "${workflows[@]}"; do
      jobs=$(count_jobs_named "$context" "$workflow")
      if [ "$jobs" -gt 0 ]; then
        runs_on_pull_requests_to_main "$workflow"
        producers=$((producers + jobs))
      fi
    done
    [ "$producers" -eq 1 ]
  done
}

@test "PR checks: required-check parsing rejects duplicate jobs, other targets and skipped events" {
  local workflow="$TEST_TEMP_DIR/workflow.yml"
  printf '%s\n' 'on:' '    pull_request:' '        branches:' '            - "main"' 'jobs:' \
    '    first:' '        name: "Gate" # quoted' '    Gate:' '        runs-on: x' > "$workflow"
  [ "$(count_jobs_named Gate "$workflow")" -eq 2 ]
  runs_on_pull_requests_to_main "$workflow"
  printf '%s\n' 'on:' '    pull_request:' '        branches:' '            - integration' > "$workflow"
  run runs_on_pull_requests_to_main "$workflow"
  [ "$status" -eq 1 ]
  printf '%s\n' 'on:' '    pull_request:' '        paths:' '            - "docs/**"' > "$workflow"
  run runs_on_pull_requests_to_main "$workflow"
  [ "$status" -eq 1 ]
  printf '%s\n' 'on:' '    pull_request:' '        types: [opened, edited]' > "$workflow"
  run runs_on_pull_requests_to_main "$workflow"
  [ "$status" -eq 1 ]
  printf '%s\n' 'on:' '    push:' '        branches:' '            - main' > "$workflow"
  run runs_on_pull_requests_to_main "$workflow"
  [ "$status" -eq 1 ]
}

# Run one literal shell step under the test sandbox. Fail if the workflow
# moves to another layout instead of accidentally executing an empty script.
release_step() {
  local script="$TEST_TEMP_DIR/release-step.bash"
  awk -v target="$1" '
    /^            - name: / {
      if (active) exit
      active = ($0 == "            - name: " target)
    }
    active && /^              run: \|$/ { body = 1; next }
    body && /^                  / { print substr($0, 19); lines++ }
    END { if (!lines) exit 1 }
  ' "$TEST_SUITE_ROOT/.github/workflows/release.yml" > "$script" || return 98
  (cd "$TEST_TEMP_DIR" && "$BASH" "$script")
}

release_fixture() {
  export TAG=0.1.0 GITHUB_REPOSITORY=example/project GITHUB_REF=refs/tags/0.1.0
  export VIEW_ERROR="" GITHUB_EVENT_NAME=push REQUESTED_TAG=""
  export RUNNER_TEMP="$TEST_TEMP_DIR/runner" GITHUB_OUTPUT="$TEST_TEMP_DIR/output"
  export EXPECTED_TAG_OID=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
  mkdir "$RUNNER_TEMP"
  : > "$GITHUB_OUTPUT"
  {
    printf '#!%s\n' "$BASH"
    cat <<'SH'
set -eu
case "$1 $2" in
  "release view")
    if [[ -n "${VIEW_ERROR:-}" ]]; then
      printf '%s\n' "$VIEW_ERROR" >&2
      exit 1
    fi
    cat "$HOME/release.json" ;;
  "release download")
    touch "$HOME/download"
    [[ "$3" == "$TAG" && "$6" == --dir && "$7" == "$RUNNER_TEMP/published" ]] || exit 92
    cp -R "$HOME/assets" "$7" ;;
  "api repos/$GITHUB_REPOSITORY/git/ref/tags/$TAG")
    [[ "$3" == --jq && "$4" == .object.sha ]] || exit 93
    printf '%s\n' "$REMOTE_TAG_OID" ;;
  "release create") printf '%s\n' "$@" > "$HOME/create" ;;
  *) exit 97 ;;
esac
SH
  } > "$TEST_MOCK_BIN/gh"
  chmod -- 700 "$TEST_MOCK_BIN/gh"
}

@test "release: dispatch requires the same numeric version in the tag ref and input" {
  release_fixture
  local step="Require a numeric version tag as the workflow ref"
  run release_step "$step"
  [ "$status" -eq 0 ]
  export GITHUB_EVENT_NAME=workflow_dispatch REQUESTED_TAG=0.1.1
  run release_step "$step"
  [ "$status" -eq 1 ]
  export REQUESTED_TAG="$TAG"
  run release_step "$step"
  [ "$status" -eq 0 ]
  export GITHUB_REF="refs/heads/$TAG"
  run release_step "$step"
  [ "$status" -eq 1 ]
  for TAG in 01.2.3 1.2.3-rc.1 v1.2.3 1.2; do
    export GITHUB_REF="refs/tags/$TAG" REQUESTED_TAG="$TAG"
    run release_step "$step"
    [ "$status" -eq 1 ]
  done
}

@test "release: an ambiguous lookup failure never authorizes creation" {
  release_fixture
  export VIEW_ERROR="upstream failed: release not found during lookup"
  run release_step "Verify an existing release"
  [ "$status" -eq 1 ]
  [ ! -s "$GITHUB_OUTPUT" ]
  export VIEW_ERROR="release not found"
  run release_step "Verify an existing release"
  [ "$status" -eq 0 ]
  [ "$(cat "$GITHUB_OUTPUT")" = published=false ]
}

@test "release: an unrelated tag or missing publication flags stop before asset download" {
  release_fixture
  local change
  for change in '.tagName = "0.0.1"' 'del(.isDraft)' 'del(.isPrerelease)' '.isDraft = true'; do
    jq -n '{
      tagName: "0.1.0", name: "0.1.0", body: "", isDraft: false, isPrerelease: false,
      assets: [{name: "zdx-0.1.0.tar.gz"}, {name: "zdx-0.1.0.tar.gz.sha256"}]
    }' | jq "$change" > "$HOME/release.json"
    run release_step "Verify an existing release"
    [ "$status" -eq 1 ]
    [ ! -e "$HOME/download" ]
    [ ! -s "$GITHUB_OUTPUT" ]
  done
}

@test "release: a rerun marks the tag published only after checking both downloaded files" {
  release_fixture
  local archive="zdx-$TAG.tar.gz"
  mkdir -p "$HOME/assets" "$TEST_TEMP_DIR/dist" "$TEST_TEMP_DIR/.github/scripts"
  cp "$TEST_SUITE_ROOT/.github/scripts/check-release-assets.py" "$TEST_TEMP_DIR/.github/scripts/"
  jq -n --arg tag "$TAG" --arg archive "$archive" '{
    tagName: $tag, name: $tag, body: "", isDraft: false, isPrerelease: false,
    assets: [{name: ($archive + ".sha256")}, {name: $archive}]
  }' > "$HOME/release.json"
  printf 'release\n' | gzip -c > "$HOME/assets/$archive"
  cp "$HOME/assets/$archive" "$TEST_TEMP_DIR/dist/$archive"
  printf '%s  %s\n' "$(sha256_file "$HOME/assets/$archive")" "$archive" > "$HOME/assets/$archive.sha256"
  run release_step "Verify an existing release"
  [ "$status" -eq 0 ]
  [ "$(cat "$GITHUB_OUTPUT")" = published=true ]
  [ ! -e "$HOME/create" ]
  : > "$GITHUB_OUTPUT"
  mv "$RUNNER_TEMP/published" "$HOME/first-download"
  printf 'invalid\n' > "$HOME/assets/$archive.sha256"
  run release_step "Verify an existing release"
  [ "$status" -eq 1 ]
  [[ "$output" == *"checksum does not match"* ]]
  [ ! -s "$GITHUB_OUTPUT" ]
  [ ! -e "$HOME/create" ]
}

@test "release: the remote tag must still name the verified object immediately before publication" {
  release_fixture
  export REMOTE_TAG_OID=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  run release_step "Publish the version and its assets"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/create" ]
  export REMOTE_TAG_OID="$EXPECTED_TAG_OID"
  run release_step "Publish the version and its assets"
  [ "$status" -eq 0 ]
  grep -Fxq -- '--verify-tag' "$HOME/create"
  grep -Fxq 'dist/zdx-0.1.0.tar.gz' "$HOME/create"
  grep -Fxq 'dist/zdx-0.1.0.tar.gz.sha256' "$HOME/create"
}

@test "release: a rerun verifies the named checksum and complete tar stream across compression changes" {
  local archive="$TEST_TEMP_DIR/zdx-0.1.0.tar.gz" rebuilt="$TEST_TEMP_DIR/rebuilt.tar.gz"
  local checker="$TEST_SUITE_ROOT/.github/scripts/check-release-assets.py"
  _zdx_test_python - "$archive" "$rebuilt" <<'PYTHON'
import gzip, sys
from pathlib import Path
for mtime, path in enumerate(sys.argv[1:]):
    Path(path).write_bytes(gzip.compress(b"release content", mtime=mtime))
PYTHON
  printf '%s  %s\n' "$(sha256_file "$archive")" "${archive##*/}" > "$archive.sha256"
  run _zdx_test_python "$checker" "$archive" "$rebuilt"
  [ "$status" -eq 0 ]
  printf 'extra checksum record\n' >> "$archive.sha256"
  run _zdx_test_python "$checker" "$archive" "$rebuilt"
  [ "$status" -eq 1 ]
  printf '%s  other.tar.gz\n' "$(sha256_file "$archive")" > "$archive.sha256"
  run _zdx_test_python "$checker" "$archive" "$rebuilt"
  [ "$status" -eq 1 ]
  _zdx_test_python -c 'import sys; from pathlib import Path; p = Path(sys.argv[1]); p.write_bytes(p.read_bytes()[:-6])' "$archive"
  printf '%s  %s\n' "$(sha256_file "$archive")" "${archive##*/}" > "$archive.sha256"
  run _zdx_test_python "$checker" "$archive" "$rebuilt"
  [ "$status" -eq 1 ]
  printf '%s' 'different content' | gzip -c > "$archive"
  printf '%s  %s\n' "$(sha256_file "$archive")" "${archive##*/}" > "$archive.sha256"
  run _zdx_test_python "$checker" "$archive" "$rebuilt"
  [ "$status" -eq 1 ]
  cp "$rebuilt" "$archive"
  printf '%s' 'appended content' | gzip -c >> "$archive"
  printf '%s  %s\n' "$(sha256_file "$archive")" "${archive##*/}" > "$archive.sha256"
  run _zdx_test_python "$checker" "$archive" "$rebuilt"
  [ "$status" -eq 1 ]
  # Reserved DEFLATE block type after the ten-byte gzip header.
  _zdx_test_python - "$archive" <<'PYTHON'
import gzip, sys
from pathlib import Path
data = bytearray(gzip.compress(b"broken block"))
data[10] = 7
Path(sys.argv[1]).write_bytes(data)
PYTHON
  printf '%s  %s\n' "$(sha256_file "$archive")" "${archive##*/}" > "$archive.sha256"
  run _zdx_test_python "$checker" "$archive" "$rebuilt"
  [ "$status" -eq 1 ]
  [[ "$output" != *Traceback* ]]
}

@test "PR checks: every workflow sets restrictive top-level token permissions" {
  local workflow=""
  local -a workflows=()
  while IFS= read -r workflow; do
    workflows+=("$workflow")
  done < <(workflow_files)
  [ "${#workflows[@]}" -gt 0 ]
  for workflow in "${workflows[@]}"; do
    # A top-level key, not a blanket grant, and no write scope at that level.
    grep -Eq "^[\"']?permissions[\"']?:" "$workflow"
    run awk '
      /^["'\'']?permissions["'\'']?:/ {
        top = 1
        if ($0 ~ /(read-all|write-all|: *["'\'']?write)/) bad = 1
        next
      }
      /^[^[:space:]#]/ { top = 0 }
      top && /:[[:space:]]*["'\'']?write/ { bad = 1 }
      END { exit bad }
    ' "$workflow"
    [ "$status" -eq 0 ]
  done
  run grep -En "^[[:space:]]*[\"']?permissions[\"']?:[[:space:]]*[\"']?(read-all|write-all)" \
    "${workflows[@]}"
  [ "$status" -eq 1 ]
}
