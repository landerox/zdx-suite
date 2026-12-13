### Justfile for zdx
# Common tasks for linting and validating Zsh sources.
# Run `just` (no args) to list available recipes.

set shell := ["zsh", "-cu"]
# Pass recipe arguments as positional parameters, so `"$@"` keeps arguments
# with spaces intact. The global setting works with just 1.21 (Ubuntu 24.04),
# which predates the per-recipe `[positional-arguments]` attribute.
set positional-arguments := true

# Default recipe: show the recipe list.
default:
    @just --list

# Parse-check runtime, completion and contributor Zsh in the working tree.
lint:
    #!/usr/bin/env zsh
    set -u
    typeset inventory=""
    typeset -a files
    if ! inventory=$(git ls-files -z --cached --others --exclude-standard -- '*.zsh' 'completions/_*-menu' '.config/zdx/config.zsh.example'); then
        print -u2 "git ls-files failed; just lint needs the repository's Git index"
        exit 1
    fi
    files=("${(@0)inventory}")
    typeset -i failed=0 checked=0
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        (( checked++ ))
        if ! zsh -fn -- "$f" 2>&1; then
            print -u2 "FAIL: $f"
            (( failed++ ))
        fi
    done
    if (( failed > 0 )); then
        print -u2 "$failed of $checked files failed the parse check"
        exit 1
    fi
    if (( checked == 0 )); then
        print -u2 "no Zsh sources found to parse-check"
        exit 1
    fi
    print "$checked files OK"

# Runs the given files, or the whole suite, with BATS_JOBS parallel jobs:
# by default the online processor count, at most 8. BATS_JOBS=1 runs
# serially. Parallel runs need GNU parallel (moreutils ships an unrelated
# `parallel`); without it the suite runs serially with a notice.
#
# Usage: just test [FILE...]
# Run the BATS test suite, in parallel when GNU parallel is available.
test *args:
    #!/usr/bin/env zsh
    if ! command -v bats >/dev/null 2>&1; then
        print -u2 "bats is not installed; install bats-core (apt install bats, or brew install bats-core on macOS)."
        exit 1
    fi
    typeset job_count="${BATS_JOBS:-}"
    if [[ -n "$job_count" ]]; then
        if [[ "$job_count" != <1-> ]]; then
            print -u2 "BATS_JOBS must be a positive integer, not '$job_count'."
            exit 2
        fi
    else
        job_count=$(getconf _NPROCESSORS_ONLN 2>/dev/null)
        [[ "$job_count" == <1-> ]] || job_count=1
        (( job_count <= 8 )) || job_count=8
    fi
    typeset -a bats_options=(--print-output-on-failure)
    if (( job_count > 1 )); then
        if [[ "$(command parallel --version 2>/dev/null </dev/null)" == "GNU parallel"* ]]; then
            bats_options+=(--jobs "$job_count")
        else
            print -u2 "GNU parallel is not installed; running the BATS suite serially."
        fi
    fi
    (( $# > 0 )) || set -- test/
    # A parallel worker's read -d can otherwise stop its entire process
    # group with SIGTTOU, including BATS' timeout, on a controlling terminal.
    typeset -a session_runner
    if command -v setsid >/dev/null 2>&1; then
        session_runner=(setsid)
    elif command -v perl >/dev/null 2>&1; then
        session_runner=(perl -MPOSIX -e 'POSIX::setsid() >= 0 or die "setsid: $!\n"; exec { $ARGV[0] } @ARGV or die "exec $ARGV[0]: $!\n"')
    else
        print -u2 "Neither setsid nor Perl is installed; BATS keeps the controlling terminal and parallel jobs may stop."
        exec bats "${bats_options[@]}" "$@" </dev/null
    fi
    # A background job of this non-interactive shell is not a process-group
    # leader, so setsid does not fork and $! remains the session leader PID.
    typeset -i bats_pid=0 bats_rc=0
    typeset bats_signal=""
    _zdx_forward_bats_signal() {
        bats_signal="$1"
        (( bats_pid > 0 )) || return 0
        kill -0 "$bats_pid" 2>/dev/null || return 0
        if kill -s "$bats_signal" -- -$bats_pid 2>/dev/null; then
            bats_signal=""
        else
            # Before setsid, only the exact child PID exists. Keep the signal
            # pending too: a pre-exec launcher can inherit an ignored INT.
            kill -s "$bats_signal" -- "$bats_pid" 2>/dev/null || true
        fi
    }
    trap '_zdx_forward_bats_signal INT' INT
    trap '_zdx_forward_bats_signal TERM' TERM
    trap '_zdx_forward_bats_signal HUP' HUP
    zmodload -F zsh/zselect b:zselect || exit 1
    "${session_runner[@]}" bats "${bats_options[@]}" "$@" </dev/null &
    bats_pid=$!
    # Do not enter wait while session creation can still hide a pending
    # signal. The traps retain signals from before PID assignment as well.
    while ! kill -0 -- -$bats_pid 2>/dev/null; do
        kill -0 "$bats_pid" 2>/dev/null || break
        zselect -t 1
    done
    [[ -z "$bats_signal" ]] || _zdx_forward_bats_signal "$bats_signal"
    while true; do
        wait "$bats_pid"
        bats_rc=$?
        if ! kill -0 "$bats_pid" 2>/dev/null; then
            bats_pid=0
            break
        fi
    done
    exit "$bats_rc"

# Run the complete local and CI quality gate.
check: lock-check lint primitives-check pre-commit-run audit test

# Run the same gate and record evidence for the agent Stop hook.
agent-check:
    @zsh -f agent-tools/check.zsh

# Refuse a suite copy of a core primitive that differs from functions.zsh.
primitives-check:
    @zsh -f scripts/sync-primitives.zsh --check

# Refuse stale project metadata without rewriting the committed lockfile.
lock-check:
    uv lock --check

# Format the Bash installer launcher and test helpers when shfmt is available.
fmt: (_format-bash "-w")

# Show the changes that just fmt would make.
fmt-check: (_format-bash "-d")

_format-bash mode:
    #!/usr/bin/env zsh
    set -eu
    [[ "$1" == -w || "$1" == -d ]] || exit 2
    if ! command -v shfmt >/dev/null 2>&1; then
        print -u2 "shfmt not installed; skipping"
        exit 0
    fi
    typeset inventory="" file=""
    typeset -a files=()
    inventory=$(git ls-files -z --cached --others --exclude-standard -- scripts/install.sh 'test/*.bash') || exit 1
    for file in "${(@0)inventory}"; do
        [[ -f "$file" && "${file:a}" == "${file:A}" ]] || continue
        files+=("./$file")
    done
    (( ${#files} )) || exit 0
    shfmt -ln=bash -i 2 -ci -bn "$1" -- "${files[@]}"

# Scan committed history with gitleaks (skipped if missing).
secrets:
    #!/usr/bin/env zsh
    if ! command -v gitleaks >/dev/null 2>&1; then
        print -u2 "gitleaks not installed; skipping"
        exit 0
    fi
    gitleaks git --no-banner --redact .

# Checks, per public command, the function, dispatcher arm, menu record,
# --help entry, completion entry and binding, lazy stub, contract and user
# guide, plus each suite's registrations.
# The table goes to stdout; each missing surface goes to stderr with a file
# hint. A user-guide gap is a warning unless --strict is given.
#
# Usage: just surfaces [--strict] [SUITE...]
# Report which public-command surfaces exist (read-only parity check).
surfaces *args:
    @zsh -f scripts/command-surface.zsh check "$@"

# Adds the fixture row, a function stub in MODULE, and the dispatcher arm,
# menu record, --help entry, completion entry and binding,
# and lazy stub where the suite uses them, after --after COMMAND (default:
# the module's last menu command). Then prints the manual checklist with
# file:line hints. --dry-run prints the planned edits and writes nothing.
# See docs/development.md, "Adding a public command".
#
# Usage: just new-command [--dry-run] SUITE COMMAND MODULE RISK
#          --label TEXT --description TEXT [--after COMMAND]
#          [--capability VALUE | --owner VALUE]
# Scaffold a public command across its uniform surfaces.
new-command *args:
    @zsh -f scripts/command-surface.zsh new "$@"

# The suite common files keep generated copies of the core primitives.
# Copy core primitives into the suite copies (--check only reports drift).
sync-primitives *args:
    @zsh -f scripts/sync-primitives.zsh "$@"

# Install / refresh dev dependencies via uv (commitizen, pre-commit, pip-audit).
sync:
    uv sync --locked

# Install commit, commit-message, and pre-push hooks into .git/hooks.
pre-commit-install:
    uv run --locked pre-commit install --install-hooks

# Include new files in the local gate before the first commit. Pre-commit's
# --all-files uses the index, which omits new, unstaged files.
pre-commit-run:
    #!/usr/bin/env zsh
    set -eu
    typeset inventory="" file=""
    typeset -a files=()
    inventory=$(git ls-files -z --cached --others --exclude-standard --) || exit 1
    for file in "${(@0)inventory}"; do
        [[ -n "$file" && ( -f "$file" || -L "$file" ) ]] || continue
        files+=("./$file")
    done
    (( ${#files} )) || { print -u2 "no files found for pre-commit"; exit 1; }
    uv run --locked pre-commit run --files "${files[@]}"

# Smoke-run a GitHub Actions workflow locally with `act` (skipped if act or
# Docker are missing). Catches syntactic and runtime errors in workflows
# before pushing — useful when modifying anything under .github/workflows/.
# Sends a synthetic pull_request event, or workflow_dispatch when the workflow
# does not run on pull requests, so a workflow that needs real context (the
# DCO commit list, GITHUB_TOKEN scopes) may behave differently than in CI.
# Treat it as a smoke test, not a guarantee. Workflows that a local container
# cannot run are refused with status 2: macos needs a macOS runner, release
# needs a pushed signed tag that GitHub verifies, and scorecard publishes
# results with the repository's identity.
#
# Usage:
#   just check-ci            # runs lint.yml (default)
#   just check-ci dco        # runs dco.yml
#
# Requires: nektos/act + a running Docker daemon.
check-ci workflow="lint":
    #!/usr/bin/env zsh
    set -euo pipefail
    typeset workflow="${1:-lint}" wf="" event="" reason=""
    if [[ ! "$workflow" =~ '^[a-z0-9-]+$' ]]; then
        print -u2 "invalid workflow name: $workflow"
        exit 2
    fi
    wf=".github/workflows/$workflow.yml"
    if [[ ! -f "$wf" ]]; then
        print -u2 "workflow not found: $wf"
        exit 1
    fi
    case "$workflow" in
        macos) reason="it needs a macOS runner" ;;
        release) reason="it needs a pushed signed tag that GitHub verifies" ;;
        scorecard) reason="it publishes results with the repository's identity" ;;
    esac
    if [[ -n "$reason" ]]; then
        print -u2 "check-ci cannot run $wf locally: $reason"
        exit 2
    fi
    if command grep -Eq '^    pull_request:' "$wf"; then
        event=pull_request
    elif command grep -Eq '^    workflow_dispatch:' "$wf"; then
        event=workflow_dispatch
    else
        print -u2 "check-ci cannot run $wf locally: it accepts neither pull_request nor workflow_dispatch"
        exit 2
    fi
    if ! command -v act >/dev/null 2>&1; then
        print -u2 "act not installed (https://github.com/nektos/act); skipping"
        exit 0
    fi
    if ! docker info >/dev/null 2>&1; then
        print -u2 "Docker daemon not reachable; skipping"
        exit 0
    fi
    print "running act $event on $wf"
    act "$event" -W "$wf" --pull=false

# The exported requirements are fully pinned and hashed, so `--disable-pip`
# audits them directly: no throwaway virtualenv, no unpinned download of
# `pip`/`setuptools`/`wheel`, and the vulnerability service is the only
# network dependency. `--quiet` keeps the 400-line export off the gate log.
# Audit Python dev dependencies for known CVEs (pip-audit on exported reqs).
audit:
    #!/usr/bin/env zsh
    set -euo pipefail
    req=$(mktemp "${TMPDIR:-/tmp}/pip-audit.XXXXXX")
    trap 'rm -f "$req"' EXIT
    uv export --locked --quiet --format requirements-txt --output-file "$req"
    uv run --locked pip-audit --disable-pip --requirement "$req"

# See docs/demo.md for prerequisites, isolation, and the visible sequence.
# The default health tour runs sys-health. The optional summary tour runs
# sys-info and displays the host inventory.
#
# Usage: just demo [summary|health]
# Regenerate the README GIF from real menus in a private workspace.
demo *args:
    #!/usr/bin/env -S zsh -f
    zsh -f .demo/record.zsh "$@"

# Uses Homebrew on macOS, or the charm.sh apt repository on Debian and Ubuntu,
# which requires sudo. Does nothing when the three tools are already installed.
# Install the demo recording tools: vhs, ttyd and ffmpeg.
demo-install:
    #!/usr/bin/env zsh
    set -euo pipefail

    if command -v vhs >/dev/null 2>&1 \
        && command -v ttyd >/dev/null 2>&1 \
        && command -v ffmpeg >/dev/null 2>&1; then
      print "All demo tools already installed:"
      print "  vhs:    $(vhs --version 2>&1 | head -1)"
      print "  ttyd:   $(ttyd --version 2>&1 | head -1)"
      print "  ffmpeg: $(ffmpeg -version 2>&1 | head -1)"
      exit 0
    fi

    if [[ "$OSTYPE" == darwin* ]]; then
      if ! command -v brew >/dev/null 2>&1; then
        print -u2 "Homebrew is required on macOS; see https://brew.sh, then retry."
        exit 1
      fi
      print "Installing vhs, ttyd and ffmpeg with Homebrew..."
      brew install vhs ttyd ffmpeg
      exit 0
    fi
    if ! command -v apt-get >/dev/null 2>&1; then
      print -u2 "This recipe supports Homebrew and APT; install vhs, ttyd, and ffmpeg with your package manager."
      exit 1
    fi

    print "Adding charm.sh apt repo (one-time)..."
    sudo mkdir -p /etc/apt/keyrings
    curl -fsSL https://repo.charm.sh/apt/gpg.key \
      | sudo gpg --dearmor --yes -o /etc/apt/keyrings/charm.gpg
    echo "deb [signed-by=/etc/apt/keyrings/charm.gpg] https://repo.charm.sh/apt/ * *" \
      | sudo tee /etc/apt/sources.list.d/charm.list >/dev/null

    print "Installing vhs, ttyd and ffmpeg..."
    sudo apt update
    sudo apt install -y vhs ttyd ffmpeg

    print ""
    print "Installation complete:"
    print "  vhs:    $(vhs --version 2>&1 | head -1)"
    print "  ttyd:   $(ttyd --version 2>&1 | head -1)"
    print "  ffmpeg: $(ffmpeg -version 2>&1 | head -1)"
