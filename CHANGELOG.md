# Changelog

This changelog covers the initial ZDX release.

## [0.1.0] — 2026-12-12

### Overview

First release of ZDX. It brings host maintenance and project checks into Zsh through three fzf menus: the `zdx` launcher, the System suite and the Developer suite. The two suites expose 51 public commands, each available from its menu, as `zdx <suite> <command>` and as a shell command of its own.

### Launcher

- `zdx` and `zdx-menu` open a launcher with two entries: **Maintain Project (dev)** and **Maintain System (sys)**.
- `zdx sys` and `zdx dev` route to a suite and forward the remaining arguments unchanged. `zdx --help` lists the routes. `zdx --version` prints the release and, in a Git checkout, the commit and whether tracked files are modified.
- Suites load on first use. `ZDX_EAGER_LOAD=1` loads everything at startup. In lazy mode, `ZDX_DIRECT_COMMANDS=0` registers only the menus and `zdx` until their first use. Repairing a failed module allows a retry in the same shell.
- Zsh completion covers `zdx`, both suite menus and every direct command.

### System suite (`sys-menu`, 25 commands)

- Inspection: `sys-info`, `sys-health`, `sys-wsl` for the WSL configuration, `sys-startup` for Zsh startup time and `sys-telemetry` for the local command history.
- Services and processes: `sys-services` on systemd or launchd, `sys-ports` and `sys-processes`, each with a browser and a confirmed action.
- Updates: `update-system` runs every applicable step under one reviewed plan, with `--dry-run`, `--yes` and `--fail-fast`. The `--safe-only` flag skips steps labeled `remote code`. Package managers and vendor updaters can still download and run software. Single steps cover APT, Homebrew and Snap packages and the Google Cloud SDK, AWS CLI, Node.js, Rust, uv, pipx, Starship, fzf, Oh My Zsh and Git-installed Zsh plugins.
- Cleanup: `clean-system` in quick or deep mode, `clean-journal` and `clean-snaps`, each with an exact plan, `--dry-run` and confirmation.

### Developer suite (`dev-menu`, 26 commands)

- Inspection: `dev-check-health` for a Python project's environment, lockfile, hooks and toolchain, with an optional Markdown report, and `dev-check-outdated`.
- Quality gates: type checking, Ruff lint and format, ShellCheck, Markdownlint, TFLint, pre-commit hooks and `dev-run-all-checks` with one result table.
- Tests and security: `dev-run-tests`, `dev-run-coverage`, `dev-run-audit` and `dev-run-bandit`.
- Updates: `dev-update-deps` raises dependency minimums in `pyproject.toml` and `dev-update-actions` pins GitHub Actions to newer release SHAs, each after a preview, a backup and confirmation. `dev-update-lock` refreshes `uv.lock` and syncs the environment. `dev-update-precommit` updates hooks after an explicit trust decision. `dev-update-all` combines host uv maintenance, project updates, tool inspections and cleanup in one reviewed plan. Run `dev-update-python` separately to update the uv-managed CPython installation selected by the project's `.venv`. Other projects can share that installation. `dev-update-terraform` and `dev-update-tflint` report how the tool was installed and its update route.
- Cleanup: `dev-clean-py` and `dev-clean-terraform` remove project artifacts. `dev-clean-junk` finds Windows and macOS metadata files, including in nested worktrees. `dev-clean-all` combines those scans with eligible Cargo build output. The junk scan can include tracked files. Removing `.terraform/` or a dbt project's root `dbt_packages/` can delete Git clones in those caches. All four commands offer `--dry-run`, display the targets and protect DuckDB data and the configured backup and report directories.
- `dev-menu --multi` runs several independent tasks in one batch. Remote installers are refused, and `uvx` or `npx` runners need `DEV_ALLOW_EPHEMERAL=1`.

### Installer

- `scripts/install.zsh`, or `scripts/install.sh` from Bash, links a reviewed local checkout into Oh My Zsh and publishes a private configuration template when none exists. `--dry-run` validates and prints the plan and `--yes` applies it without a prompt.
- The installer validates the runtime, completions and compiled companions before activation. It downloads nothing, leaves `.zshrc` intact and preserves an unrelated plugin entry.

### Output and automation

- Plans, prompts, progress and diagnostics go to standard error. Standard output is reserved for documented data.
- `sys-info --json` and `sys-wsl --json` print one JSON document with the schemas `zdx.sys-info.v1` and `zdx.sys-wsl.v1`. The `--list` forms of `sys-services`, `sys-ports` and `sys-processes` print tab-separated records.
- Update and cleanup batches show a plan before execution. `dev-run-all-checks` starts applicable checks immediately and summarizes their results. Project hooks can rewrite files. Captured tool output shows a bounded tail on failure and withholds lines that look like credentials. `--verbose` where supported or `ZDX_VERBOSE=1` streams output without redaction. Package-manager transactions stream live.
- `NO_COLOR` and `ZDX_FZF_PLAIN` select color-free and ASCII rendering.
- The System and Developer menus open on their first action, and Enter on a section row moves to that section's first action. These bindings require fzf 0.36.0 or newer. Older versions open on the first row. `ZDX_FZF_START_ROW` overrides the check.
- Local timing telemetry is opt-in with `ZDX_TELEMETRY=1`, stays on the machine and records only the suite, command, duration, exit status and time.

### Platforms

- Linux, WSL and macOS with its BSD userland. Commands check their own capabilities and report a step that does not apply to the host.
- The test suite runs on Ubuntu and on a macOS runner in CI. Operations that need a real host, such as package-manager transactions and privileged service control, are covered by mocks there.

[0.1.0]: https://github.com/landerox/zdx-suite/releases/tag/0.1.0
