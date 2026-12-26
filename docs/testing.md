# Testing standard

Tests enforce the [engineering contract](development.md), the [menu specification](menu-spec.md), the [output specification](output-spec.md) and the [System](sys-menu.md) and [Developer](dev-menu.md) contracts. This standard says how to write, run and gate them.

## Tooling boundary

Production commands run in Zsh. BATS supplies the harness, so test files and helpers are Bash, and every product path under test runs in a real Zsh process. A check that passes in Bash proves nothing about Zsh. The installer adds a minimal Bash 3.2 launcher and an isolated Python filesystem helper. Its tests run both entry points in a private home. The checkout integration test checks the preview, installation, repeat run, unchanged shell profile and lazy dispatch through the installed link. The loading tests run Zsh's `compinit` without writing a dump and check the bindings for all commands.

The harness needs Bash 4.1 or newer and BATS 1.8.0 or newer, which adds `BATS_TEST_TIMEOUT`. Older Bash does not apply `set -e` to a failing `[[ ]]` or `(( ))` that is not a test's last command, so most assertions would pass unchecked. `test/setup_suite.bash`, which BATS 1.7 or newer loads once per run, stops such a run, and `test/test_helper.bash` fails each test. On macOS, put a Homebrew `bash` ahead of `/bin/bash`.

For the complete local suite, install Git, Zsh, Bash 4.1 or newer, BATS, Just, uv, `jq`, Perl and Python 3.11 or newer on `PATH`. Install fzf to exercise real filtering and GNU parallel for parallel execution. See [local setup](../.github/CONTRIBUTING.md#local-setup) for the locked contributor environment.

Pre-commit, pip-audit and commitizen run in the locked uv environment that `pyproject.toml` and `uv.lock` define. `.python-version` selects its interpreter.

## Test layout

Tests live under `test/`. Add a case to the file that owns the behavior. Create a focused file when an area has its own mocks or safety model, not because a production file exists.

| Area | Files | Covers |
| --- | --- | --- |
| Core loading | `lazy_loading.bats`, `core_loading_trust.bats`, `launcher_loading.bats`, `user_code_trust.bats` | Lazy and eager loading, rollback and retry, plugin registration, compiled companions, configuration and overrides |
| Core probes | `core_execution_services.bats` and other `core_*.bats` | Bounded tool probes, log replay, the watchdog and shell-option boundaries |
| Shared primitives and tooling | `primitive_sync.bats`, `primitive_drift.bats`, `scaffold.bats`, `tooling_safety.bats` | Primitive parity, malformed blocks, command coverage, timed dispatch and concurrent or partial generator writes on disposable copies |
| Interruptions | `terminal_interruptions.bats` | Ctrl-C on a private terminal in an aggregate step, an APT phase, a dependency update, a cleanup and the publication of a report or backup |
| Output, JSON and telemetry | `output.bats`, `json_contract.bats`, `telemetry.bats` | Shared output services, jq emitters and the persisted telemetry contract |
| Menus | `menu_*.bats` | Shared layout, context blocks, availability marks, effective fzf options, themes, plain and `NO_COLOR` rendering, field templates and the start-row binding |
| Platform portability | `platform_paths.bats`, `platform_tools.bats` | Trusted temporary roots behind aliases, the timeout service and its Zsh watchdog |
| System | `sys.bats`, `sys_contract.bats`, `sys_interface.bats`, `sys_entry_routing.bats`, other `sys_*.bats` | Frozen surface, routing, capabilities, diagnostics, updates, cleanup, resources, privilege, the WSL review and state |
| Developer | `dev.bats`, `dev_contract.bats`, `dev_interface.bats`, `dev_cleanup_junk.bats`, other `dev_*.bats` | Frozen surface, routing, gates, dependency and hook updates, transactions, cleanup, reports and trust |
| Installer | `installer.bats` | Launcher grammar, plans, confirmation, refusal of unsafe paths and no-clobber publication |
| Launcher and release | `zdx_contract.bats` | Launcher loader, fixed routing, snapshot validation, release metadata and the shape of the local gate |
| README demo | `demo_recording.bats` | The recorder's closed environment, the two tours and the two read-only actions each one allows, GIF validation and publication, and cleanup, with mocked rendering tools and a real `uv` |
| Contributor tooling and PR checks | `agent_checks.bats`, `agent_policy.bats`, `agent_tools.bats`, `pr_checks.bats` | Focused checks and gate evidence, the mutation policy, client registration and session isolation, the pull-request validator, required jobs and release verification with a mocked GitHub CLI |
| Harness self-tests | `sandbox_isolation.bats`, `sandbox_cleanup.bats` | Sandbox guarantees, the `just test` session runner, the startup-file and assertion scans, portable helpers and PTY probe cleanup |

Shared helpers:

| File | Provides |
| --- | --- |
| `test_helper.bash` | The sandbox, the default mocks, the portable helpers, `run_zsh` and `cleanup_sandbox` |
| `setup_suite.bash` | The Bash floor, checked once per run, and the `BATS_TEST_TIMEOUT=300` default |
| `zsh_assertions.py` | A static guard against unchecked non-final assertions in literal Zsh programs |
| `core_*_test_helper.bash` | Fixtures for the core probe and option tests. Load one after `test_helper`, in the files that need it |
| `fixtures/` | The frozen `sys` and `dev` command inventories and the control input for `zsh_assertions.py` |

## Isolation requirements

Every test runs in a disposable sandbox. It neither reads nor changes the developer's environment. Load `test_helper` in `setup` and call `cleanup_sandbox` in `teardown`. A test that needs a cleared or pinned value, such as the C locale, `TERM=dumb`, `NO_COLOR` or a suite setting, exports it after setup. The helper provides:

- A sandbox root, `TEST_TEMP_DIR`, created with `mktemp` and resolved to its physical path. `HOME` is `$TEST_TEMP_DIR/home` and `TMPDIR` is a private mode-`700` directory. A test of a symlinked or hostile temporary root sets `TMPDIR` itself. The umask is `022`, whatever the caller uses.
- `TEST_MOCK_BIN` first on `PATH`, holding the default mocks listed under [Mocking rules](#mocking-rules).
- A cleared caller environment: every `GIT_*`, `ZDX_*`, `UV_*`, `PYTHON*`, `LC_*` and `FZF_DEFAULT_*` variable, the XDG base directories, `ZDOTDIR`, `BASH_ENV`, `ENV`, the suite settings, editors, the pager, the TFLint configuration, the Oh My Zsh directories, tool homes and color switches. It then exports `GIT_CONFIG_NOSYSTEM=1`, `ZDX_FZF_TEMPLATES=0` and `ZDX_FZF_START_ROW=0`, so a mocked `fzf` never sees a capability probe. A suite that starts reading a new environment setting adds it to the helper's list.
- A pinned locale and terminal: `LANG` is the first UTF-8 locale that works on the host (`TEST_UTF8_LOCALE`) and `TERM` is `xterm-256color`. A host without a UTF-8 locale fails setup instead of testing under C.
- Denied external actions: `sudo` fails with status `97` unless a test allows the command, `ssh` fails with `97` for anything but a local configuration query, `fzf` cancels and `pgrep` reports nothing.

Run product code through `run_zsh` or a direct `zsh -f -c` program that begins with `emulate -R zsh`. `run_zsh CODE` starts `zsh -f`, resets the options, sources `functions.zsh` from the checkout and runs `CODE` with stdin from `/dev/null`. Never source product Zsh into the Bash test process. `sandbox_isolation.bats` scans `test/*.bats` and `test/*.bash` and fails on a literal launch without `-f` or without `emulate -R zsh`. A test that must read startup files puts a `# reads startup files: REASON` comment directly above the command. The scan cannot read a program held in a variable, a heredoc or a file, so those rely on review. A PTY test that needs an interactive shell adds `-i` to `-f` and says why. util-linux `script` runs its command through `$SHELL -c`, so such a test exports `SHELL=/bin/sh`.

The core loads eagerly whenever `TEST_TEMP_DIR` or `BATS_TEST_DIRNAME` is set, so `run_zsh` exercises eager mode. A lazy-mode test starts Zsh through `env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1`.

A test may use real Git in a temporary repository inside the sandbox. It never uses the checkout under test as a mutation target; copy what it needs, as `scaffold.bats` does. `cleanup_sandbox` removes only the root the helper created. Before it restores owner access and removes the directory, it verifies the original path, device and inode. If another directory replaced the sandbox, teardown leaves it alone and fails.

## Portable test code

Test code runs unchanged on GNU/Linux and on macOS. BSD userland has no `stat -c`, `sha256sum`, `truncate` or `timeout`, its `sed -i` takes a suffix, its `wc` pads counts, its `chmod` stops parsing options at the mode and its `script` is not util-linux. Use the helpers:

| Helper | Result |
| --- | --- |
| `file_stat PATH ELEMENT...` | The named `zstat` elements of the path itself, joined by colons; `mode` prints octal permission bits |
| `file_mode PATH` | Octal permission bits, such as `600` |
| `file_owner_uid PATH`, `file_inode PATH` | Numeric owner; inode number |
| `file_identity PATH` | `device:inode`, which changes when the path is replaced |
| `file_links PATH`, `file_size PATH` | Hard-link count; size in bytes |
| `sha256_file PATH` | SHA-256 of the content through `sha256sum` or `shasum -a 256` |
| `make_sized_file PATH BYTES` | Creates the file or sets its exact size, like `truncate -s` |
| `has_util_linux_script` | Succeeds only for util-linux `script`, whose `-q -e -f -c` options the PTY tests use |
| `host_is_darwin`, `skip_on_darwin REASON` | The host kernel recorded at load, so a `uname` mock cannot change it |
| `use_test_accounts private\|shared` | Points `TEST_SUITE_ROOT` at a copy of the checkout whose write-access rule reads account files in the sandbox. The group of the sandbox files then has no other member, or has a second one, whatever the groups of the host |
| `use_zsh_locale NAME [CHARMAP]` | Sets `TEST_ZSH_LOCALE`, Zsh code that switches a `run_zsh` body to a locale such as `tr_TR` or `en_US ISO-8859-1`. The character map is UTF-8 by default. It uses the host's locale or builds a private copy in the sandbox, and skips the test when it can do neither |
| `normalized_function_body PREFIX BASE [NOUN...]` | A suite primitive's stored body with its prefix normalized, for drift comparisons |

Use `_zdx_test_python` for standard-library assertions. It runs a real interpreter with `-B -I -S`. For a nested shell, resolve `_zdx_test_python_path` first and pass the path as data. Specify a required Python 3 minor version when needed, such as `_zdx_test_python_path 11` for `tomllib`. Both helpers skip mocks under `TEST_MOCK_BIN` and the macOS Command Line Tools placeholder, including symlinks to either.

Elapsed-time tests call `_zdx_test_prepare_monotonic_clock` and sample `_zdx_test_monotonic_ns`. Developer preview-trust tests build a private interpreter with `_zdx_test_dev_preview_private_python`.

- Rewrite files with `perl -pi -e`, not `sed -i`. Use `grep -E` for alternation, write `chmod -- MODE FILE` and compare `wc` counts numerically. Build out-of-home fixtures inside the sandbox, not under `/tmp`.
- A generated mock that the product runs with a fixed `PATH` starts with `#!$BASH`. `#!/usr/bin/env bash` would select Bash 3.2 on macOS.
- Assert `$status` before output. `run -N COMMAND` asserts the status directly.
- A negated command never trips `set -e`, so `! cmd` checks nothing unless it is the test's last command. Write `! cmd || false`, use `run` and assert `$status`, or fold the negation into the condition. The pre-commit `bats-assertions` hook reports the bare form as SC2314 or SC2315.
- A chain such as `[ A ] && [ B ]` ignores a failing first check when another command follows. Split it.
- Inside a Zsh program, every non-final assertion propagates its failure, such as `[[ condition ]] || exit 31`, with a distinct status per check. Do not add `err_exit` to the launcher. `zsh_assertions.py` rejects a bare non-final top-level assertion in a literal `run_zsh` or `zsh -c` program. It does not inspect dynamic programs, heredocs or function and control-flow bodies.
- Coordinate races through observable checkpoints, not fixed sleeps. Poll for a process exit for a bounded time: a zombie still answers `kill -0`. Put an age fixture in the middle of its unit, such as `N` days and 12 hours, because WSL2 steps the clock. Leave slack for a fully loaded parallel host.
- Call `skip_on_darwin` only for a test that is Linux-only by design, such as APT, dpkg or `/proc` collectors. Never skip a test because the product fails on macOS. Gate util-linux PTY tests with `has_util_linux_script`. A test that needs an optional real tool, such as fzf, jq or GNU parallel, skips with its reason.

## Mocking rules

Mocks model an external boundary, not the implementation under test. Mock privilege, network clients, package managers, service managers, process signals and destructive tools at the command boundary.

- Put a recording executable in `$TEST_MOCK_BIN` for a tool the product resolves with `command` or `whence -p`. A shell-function mock is bypassed there. Override a function inside the Zsh program to replace a private suite service.
- Record every argument and targeted path in a sandbox file and assert the log. Return realistic stdout, stderr and statuses. Select failure modes through explicit environment variables.
- Never fall through to a real privileged, destructive or network command. Use a real binary only for sandbox-local behavior that is deliberately part of the test.
- Recording executables do not see lookup-only probes such as `command -v`. A test that forbids probes also stubs the suite's probe function, such as `_sys_capabilities_refresh`.
- An empty executable made with `touch` is not a mock when the caller reads its output or status.
- Keep operational failure, cancellation and interruption distinguishable. Do not depend on filesystem enumeration order.
- A fixture that shadows `rm`, `chmod` or another cleanup tool restores the original `PATH` and runs `hash -r` before `cleanup_sandbox`.

The helper installs these defaults in `$TEST_MOCK_BIN`:

| Mock | Behavior |
| --- | --- |
| `sudo` | Appends each call to `MOCK_SUDO_LOG`. Runs the command only when its basename is in the comma-separated `MOCK_SUDO_ALLOW`, where `sudo -v` has the name `__validate__`. Anything else fails with `97`. |
| `fzf` | Appends its arguments to `MOCK_FZF_ARGS_FILE` and saves its input in `MOCK_FZF_INPUT_FILE`. `MOCK_FZF_MODE` selects `cancel` (the default, with `MOCK_FZF_STATUS`, `130`), `match` (the first row containing `MOCK_FZF_MATCH`) or `response` (`MOCK_FZF_RESPONSE`). Another mode fails with `97`. |
| `ssh` | Answers only `ssh -G [--] HOST`, as for a host without configuration. Anything else fails with `97`. |
| `pgrep` | Reports no process, so no test observes the host's processes. |
| `gh`, `gcloud`, `df` | Inert stand-ins with fixed output and no network. |

### fzf pickers

A picker test selects a real action row. The first input row is usually a section sentinel, and selecting it gives a false menu success.

Use the shared mock to cancel or to dispatch one row through the real wrapper. Define `fzf()` inside the Zsh program to capture the rows or options of one call, or to return a forged or multi-row selection. Replace `$TEST_MOCK_BIN/fzf` in `setup` when a file needs an `--expect` key line or its own recording format. For behavior that depends on fzf's own matching, resolve the real binary before `load test_helper`, run it with `--filter` and skip with a reason when it is absent. Use a private PTY through `zpty` or util-linux `script` when a contract depends on a real terminal.

### Privilege and process mocks

Allow only the commands a test expects through `MOCK_SUDO_ALLOW` and assert `MOCK_SUDO_LOG`. For an authenticated mutation, model `sudo -v` and the final `sudo -n COMMAND` as separate calls and change the mocked resource between them. That proves revalidation after authentication fails closed. Mock process discovery and signaling together. `run_zsh` routes `kill` to `$TEST_MOCK_BIN/kill` when a test installs one. PID tests cover process exit, permission failure, the chosen signal and an identity change between selection and mutation.

## Required test layers

A change needs every layer it touches.

1. **Syntax and source safety.** Every changed Zsh file passes `zsh -n`. Sourcing it in a clean Zsh succeeds and is silent when repeated. Sourcing defines functions only: no menu, prompt, stdin read, capability probe, network access or file change. A failed mandatory module returns nonzero and leaves no loaded sentinel.
2. **Lazy and eager loading parity.** The lazy stub loads the right entry point on first call and the real function replaces it. Eager mode exposes the same public surface. `ZDX_DIRECT_COMMANDS=0` registers only the menu entry points. Each suite also sources standalone, without the core.
3. **Public-surface parity.** `sys_contract.bats` and `dev_contract.bats` compare `test/fixtures/<suite>-public-commands.tsv` with the defining modules, menu rows, dispatcher arms, `--help` and completion entries. `just surfaces` reports the same parity plus completion bindings, lazy stubs and documentation. `zdx_contract.bats` holds the launcher to its fixed routes. Change all of them together.
4. **Pure helpers.** Test parsers, formatters, capability maps, path-boundary checks and plan builders without a picker or a mutation. Include empty values, whitespace, newlines, delimiter characters, leading dashes, Unicode and malformed records.
5. **Direct CLI contract.** For each public command cover `--help`, valid options, unknown options and commands (status `2`, before any probe), missing arguments, a missing dependency or capability, success, cancellation, a failing backend with its real status, and non-interactive use. Test the direct CLI before the menu.
6. **Stream separation.** A data command prints only its documented records or one JSON document on stdout. Help, prompts, plans and progress go to stderr. Capture both streams in sandbox files: the `$output` of `run` merges them and cannot prove the contract. Cover zero, one and many items, and before-and-after evidence for an updated result.
7. **Interactive adapter.** Esc returns `0` and dispatches nothing. A section row dispatches nothing: it reopens the menu on the first action below it, or returns `0` when no start-row option applies. An action dispatches the canonical command once, with the arguments of the direct call. A row outside the invocation's snapshot is refused and a failed capture returns `125`. Unavailable rows say what is missing. Check the effective fzf options, and `NO_COLOR`, plain and C-locale rendering where the change affects them.
8. **Mutation safety.** Every destructive, privileged or multi-target workflow proves its exact plan, cancellation and decline before mutation, and a `--dry-run` that changes nothing. A headless call without its documented authorization fails closed, and `--yes` skips only the confirmation. Targets are revalidated after the prompt and after authentication. Protected roots, links and traversal are refused, and arguments that begin with `-` stay data. Partial failure and interruption keep their real status. Cleanup runs after success, failure and interrupt.
9. **Network and artifact integrity.** Network clients are mocked. Cover timeout, offline, HTTP failure, malformed or partial responses and rate limiting where they apply. A download test proves a pinned version, a digest checked before extraction or execution, a mismatch that publishes nothing, archive members that stay inside the staging root, and no downloaded code run through `sudo`. Persisted state tests cover record and byte bounds and an unterminated final line.
10. **Platform and capability branches.** Select each Linux, WSL and macOS adapter through capability mocks, never through the host. An unsupported branch returns promptly with a clear message. A mocked branch is not native evidence.

## Standard test shape

```bash
#!/usr/bin/env bats

setup() {
  load test_helper
}

teardown() {
  cleanup_sandbox
}

@test "sys interface: help is UI on stderr and stdout stays empty" {
  run run_zsh 'sys-menu --help >"$HOME/stdout" 2>"$HOME/stderr"'

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/stdout" ]
  grep -q "Usage:" "$HOME/stderr"
}

@test "sys interface: an unknown command returns 2" {
  run run_zsh 'sys-menu not-a-command >"$HOME/stdout" 2>"$HOME/stderr"'

  [ "$status" -eq 2 ]
  [ ! -s "$HOME/stdout" ]
  grep -q "Unknown command" "$HOME/stderr"
}
```

Name tests `<surface>: <behavior>`. A zero-match `grep -c` prints `0` and returns `1`, so assert that status deliberately. A cleanup test first proves that its resource existed, then checks the command status and the removal. A failing test prints enough captured state to diagnose the boundary, without secrets.

## Avoid command-string injection in the harness

`run_zsh` takes one command string and splices it into a Zsh program. Treat every interpolated value as test code, not data. Write the program in single quotes, pass dynamic values through exported variables or fixture files and expand them inside Zsh. A direct `zsh -f -c PROGRAM _ "$value"` passes them as positional parameters. Never build a product command line by concatenating test data.

## Running tests

| Goal | Command |
| --- | --- |
| Install the locked contributor environment | `just sync` |
| Parse-check Zsh sources, completions and the configuration template | `just lint` |
| Preview or apply formatting to the Bash launcher and test helpers with optional `shfmt` | `just fmt-check` or `just fmt` |
| Report public-command surface parity | `just surfaces [--strict] [SUITE...]` |
| Check the generated primitive copies | `just primitives-check`, repaired by `just sync-primitives` |
| Run selected files | `just test test/sys_contract.bats test/dev_contract.bats` |
| Run the whole suite | `just test` |
| Filter one file by test name | `bats test/sys_contract.bats --filter 'dispatcher'` |
| Run the complete gate | `just check` |
| Run the gate and record evidence | `just agent-check` |
| Record the README demo | `just demo` for the health tour or `just demo summary` for the inventory, described in the [demo guide](demo.md) |

`just test [FILE...]` runs BATS with `--print-output-on-failure`. With GNU parallel it adds `--jobs`: `BATS_JOBS`, or the online processor count capped at 8. `BATS_JOBS=1` runs serially and a value that is not a positive integer returns `2`. Without GNU parallel the recipe prints a notice and runs serially; the unrelated moreutils `parallel` does not count. The recipe starts BATS in a new session through `setsid` or Perl, with stdin from `/dev/null`, so a parallel worker cannot stop the run on a controlling terminal. It forwards INT, TERM and HUP and returns BATS' status. A plain `bats` call runs serially without that runner.

Parallel runs are safe because no test shares state: each has its own sandbox, no test uses `setup_file` and none opens a real network listener. New tests keep that property. `setup_suite.bash` bounds each test with `BATS_TEST_TIMEOUT=300` unless the caller sets a value.

`just check` runs, in order, `uv lock --check`, `just lint`, `just primitives-check`, every file-stage pre-commit hook over the whole tree, pip-audit on the exported lock and the whole BATS suite. The recipe passes tracked files and nonignored new files to the file hooks, so a new test or workflow receives the checks before it is staged. CI also runs the manual conflict, size and secret checks on the checkout. The audit needs network access. The Markdown hook uses `--fix`, so the gate can change files: inspect the diff and run it again. `just pre-commit-install` installs the commit, commit-message and pre-push hooks, and the pre-push hook runs `just check`. `zdx_contract.bats` pins the gate's recipe lines, hook stages and CI install line, so a gate change updates that test.

Run `just surfaces --strict` separately to catch inventory problems and missing user-guide coverage. `just agent-check` runs `just check` once and records its exit status against a digest of the tracked and new files, as [contributor tooling](agent-tools.md) describes. A file that changes during the gate fails it.

## Continuous integration

The [main ruleset](../.github/rulesets/main.json) requires four checks on a branch that is current with `main`. It also requires verified signatures, linear history and resolved review threads, and it allows squash and rebase merges.

| Check | Workflow | Runs |
| --- | --- | --- |
| `lint` | [Quality Gates](../.github/workflows/lint.yml) | `uv sync --locked`, `uv run --locked pre-commit run --hook-stage manual --all-files` and `just check` on `ubuntu-latest` with the distribution `bats`, `fzf`, `just`, `parallel` and `zsh`, under a 30-minute bound. Pushes and pull requests to `main`, manual dispatch, and daily at 08:00 UTC so that a new advisory fails the audit. |
| `bats (macOS)` | [macOS](../.github/workflows/macos.yml) | `just lint` for Zsh sources, completions and the configuration template, then `just test` with `BATS_JOBS=3` on an Apple Silicon `macos-latest` runner, under a 45-minute bound. Pushes and pull requests to `main` and manual dispatch. |
| `CodeQL` | [CodeQL](../.github/workflows/codeql.yml) | Analysis of the repository's Python without a build. Pushes and pull requests to `main`, Mondays at 09:30 UTC and manual dispatch. The ruleset also blocks on its error-level and high-severity alerts. |
| `DCO` | [DCO Check](../.github/workflows/dco.yml) | `.github/scripts/check-pr.py` from the base revision, on pull requests to `main`. It checks the title and, for every commit of the paginated comparison, a verified signature, a scoped Conventional Commit subject and a `Signed-off-by` trailer from the author or committer. `pr_checks.bats` covers it. |

The macOS job takes a current Bash, BATS, fzf, Just, GNU parallel and uv from Homebrew and puts Homebrew's `bin` first on `PATH`. GNU coreutils stays uninstalled, so a GNU assumption in product or test code fails there. Do not put GNU coreutils or sed ahead of the system tools in that job. It does not run `just check`: the lockfile, primitive, pre-commit and audit gates run only on Linux. Tests that are Linux-only by design skip. Both jobs install fzf, which enables the tests that need the real binary. Check a run's exit status and its skip count: a skipped test is not a pass.

[Dependabot](../.github/dependabot.yml) proposes GitHub Actions updates on Mondays as one grouped `ci(deps)` pull request that keeps the SHA pins, seven days after a release. That pull request runs the same checks. For a pull request opened by `dependabot[bot]`, the validator replaces the sign-off with a requirement that `dependabot[bot]` authored every commit. Dependabot does not update `uv.lock` or the pre-commit hook pins.

The other workflows gate no pull request. [Link Check](../.github/workflows/links.yml) runs Lychee over the Markdown files on Mondays at 07:00 UTC. [OpenSSF Scorecard](../.github/workflows/scorecard.yml) runs on Mondays at 09:30 UTC and on pushes to `main`, and is skipped while the repository is private. [Dependency Report](../.github/workflows/uv-upgrade.yml) runs `uv lock --check` on Tuesdays at 06:00 UTC and reports what `uv lock --upgrade --dry-run` would change, without changing anything. [Release](../.github/workflows/release.yml) verifies the signed tag and publishes the source archive with its checksum, as the [release procedure](release.md) describes. It runs no tests.

CI runs isolated tests against mocked boundaries on one Linux and one macOS runner. It is not a matrix of Zsh or fzf versions. Both runners have Zsh 5.9, and `core_execution_services.bats` simulates the open option that Zsh 5.8.1 lacks. After a change to how ZDX opens files or runs pipelines, run the suite under a real Zsh 5.8.1. A few interruption cases fail there because their mock replaces `command` with a function, which then ends a product pipeline. CI does not prove native Terminal.app or iTerm2 rendering, WSL facilities, real privileged operations or live package-manager transactions. Those need the host acceptance listed under [Platform acceptance](roadmap.md#platform-acceptance). Do not claim wider platform coverage than a dedicated test, a CI job or a recorded manual verification provides.

## Regression rule

Every bug fix starts with a test that fails for the reported behavior and passes with the fix. If reproducing the defect needs a live service, extract the decision behind a mockable boundary and keep one documented manual check for the integration.

## Definition of done for tests

- [ ] The production path executes in Zsh and the sandbox contains every write.
- [ ] External side effects use deterministic, deny-by-default mocks.
- [ ] Source safety and lazy and eager loading are covered.
- [ ] Public surfaces agree, and `just surfaces --strict` passes.
- [ ] stdout and stderr are asserted separately where the stream contract matters.
- [ ] Cancellation, interruption and non-interactive behavior are covered.
- [ ] Destructive and privileged controls are proven, not only mocked away.
- [ ] Network and platform failure branches are bounded.
- [ ] The regression test fails without the fix.
- [ ] Focused tests pass, then `just agent-check`.
