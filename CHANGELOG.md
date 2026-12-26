# Changelog

All notable changes to ZDX are recorded here, newest first. The `Unreleased` section lists changes that no tagged release contains yet.

## [Unreleased]

## [0.1.1] — 2026-12-25

### Overview

Maintenance release without new commands. ZDX now works with Zsh 5.8.1, in a Turkish locale and with the umask 002 that Debian and Ubuntu set for regular users. An interrupted command stops instead of continuing, and a plan with several steps still reports what ran. Cleanup keeps what it cannot check. Menus no longer run an `fzf` that any user can write, and the update steps run a package manager as root only from a root-owned path. The locked Python packages, the hooks and the GitHub Actions moved to their latest releases.

### Changed

#### Core and installer

- ZDX supports Zsh 5.8.1, which Ubuntu 22.04 ships, and newer. The documentation now states that minimum.
- ZDX accepts files that only you and your private group can write, as the umask 002 creates them, and files of the `admin` group in a Homebrew installation on macOS. It still refuses files that a shared group can write.
- `update-system`, `dev-update-all` and `dev-run-all-checks` run each step with your shell's options, so a function from `overrides.zsh` behaves as it does when called directly.
- The installer warns about the permissions of an existing configuration only when another account can read it.

#### System

- `update-system` reports macOS software updates as `done`, not `updated`, because ZDX does not read the installed versions afterwards.
- The `clean-system` mode prompt names the Cargo registry cache under quick mode, and rustup downloads and the Go module cache under deep mode. An answer that cannot be read is an error, not a cancellation.
- `sys-info --json` and `sys-wsl --json` inspect the host once instead of twice.
- `sys-info` writes sizes with a decimal point in every locale.

#### Developer

- A shell function or alias no longer counts as an installed Developer tool. A function can still wrap `fzf`.
- On WSL, Developer commands treat a Windows program on any drive letter and any `.exe`, also through a link, as missing, including one in `node_modules/.bin` or `.venv/bin`.
- `dev-update-deps` and `dev-update-precommit` change nothing when a requirement cannot be rewritten in place. After a failed PyPI query, the other packages stay eligible.
- `dev-update-actions` skips a pinned SHA whose release contradicts a short comment such as `# v5`.
- `dev-clean-*` commands stop before planning when they cannot check a private state directory, and plan nothing but OS junk inside a bare Git repository or a `.git` directory. A target whose parent directory was moved or closed is blocked, not reported as already absent.
- `dev-run-ruff` refuses `--add-ignore`, which newer Ruff versions use to edit files.
- `dev-run-audit` no longer calls every failure a vulnerability. Its status `1` means that pip-audit found vulnerabilities or could not finish.
- Developer pickers require a temporary directory with trusted ancestors. `DEV_BACKUP_DIR` and `DEV_REPORT_DIR` cannot contain control characters.

#### Contributor tooling

- The locked Python packages, the hooks, uv in CI and the GitHub Actions moved to their latest releases, among them Commitizen 4.21.1, ShellCheck 0.12.0, uv 0.14.0, CodeQL Action 4.39.7 and urllib3 2.8.1 with its security fixes. ShellCheck 0.12.0 no longer has a BATS dialect, so the BATS hook checks those files as Bash.
- Agent hooks count a shell call that finishes without its snapshot as a change, and refuse input that is not exactly one JSON document.
- `just surfaces` ignores entries that are commented out, and `just sync-primitives` stops at a generated block without its function instead of rewriting it.
- `just demo` finds the macOS tools in `/usr/sbin`.

### Fixed

#### All suites

- Interrupting a cleanup, a Developer update, `update-system` or a version, owner or checkout read in an `update-*` command stops it instead of continuing. A script receives status `130` or `143`.
- Ctrl-C in `update-system`, `update-apt`, `dev-update-all`, `dev-run-all-checks`, `dev-menu --multi`, `dev-update-lock`, `clean-system` or a `dev-clean-*` command still reports what ran and what did not. `update-apt` waits for APT to stop and then checks the package state.
- The time limits that ZDX enforces itself still apply when it cannot write its private marker file, as on a full disk, and a command that finishes in time keeps its status.
- Commands no longer use a shell function in place of the program they need. `update-brew` ignores a `brew` function, cleanup planning runs the programs on `PATH` rather than functions named `npm`, `find`, `head` or `snap`, `sys-services` never takes state from a function named like its service manager, and time limits never use a function named `timeout` or `gtimeout`.
- A tool behind a `PATH` entry such as `link/../bin`, where `link` is a symbolic link, is no longer refused or attributed to the wrong owner.
- Developer checks, `dev-clean-junk` and updates no longer fail for a user who sets the Zsh option `FORCE_FLOAT`.

#### Core and installer

- ZDX loads and registers all its commands in a Turkish locale, where loading failed. Names, settings, answers and letter case no longer depend on the locale.
- A suite module that loads without defining one of its commands counts as failed. ZDX reports it and can load it again in the same shell.
- `overrides.zsh` can call the command that it replaces, or copy it with `functions -c`, in lazy mode too. It also loads when your startup files set `KSH_ARRAYS`.
- The installer works below a directory that you can enter but not list, as `/home` often is on a shared Linux host. It refuses a `.zshrc` path that would sit above the plugin directory.
- A `TMPDIR` typed in another letter case works on macOS.

#### System

- `update-apt` also restores the previous signing key when the index update fails without naming a repository, because APT may not have verified the new key.
- `update-apt` stops before APT runs when an APT setting is invalid or empty, reports reinstalled and downgraded packages as changes, and no longer reports "no changes" without a complete summary. Its `--verbose` option works as documented.
- `update-system` no longer counts Zypper's reboot and restart statuses as failures, and names the cause when Zypper skips a repository or a package script fails.
- `update-snap` handles parallel instances, such as `name_key`.
- `clean-snaps` and `update-apt` read their lists correctly under a custom `IFS`.
- `update-brew` ignores Windows programs on WSL.
- `update-uv-system` skips a uv that another tool installed and names an installation receipt that it cannot read.
- `update-awscli` defers to Snap only when the active `aws` belongs to Snap. `update-rust` recognizes a new nightly or beta build as an update. `update-node` needs the `nvm` shell function, so a program named `nvm` no longer counts.
- `update-fzf` updates a Git checkout only when its `bin/fzf` is the active executable.
- `update-zsh-plugins` reports `skipped`, not `done`, when the custom directory does not exist.
- `update-omz`, `update-zsh-plugins`, `update-fzf`, `sys-ports` and the planning step of `clean-system` no longer consume input meant for the rest of a script.
- An unsafe `TMPDIR` is reported as such by every tool and Git update, instead of passing for a missing owner or an unsafe checkout.
- `clean-system` keeps the nvm runtime that `PATH` or the active `node` uses under any spelling of its path, keeps older runtimes when the nvm default has no working `node`, and recognizes an exact default written without its leading `v`.
- `clean-system` keeps the versions that unreadable global npm packages or Claude installer locks could protect, and no longer removes a version that was selected while it listed the running programs.
- `clean-system` protects older Node.js runtimes for repositories whose names start with a dot, and for your own project directories that cannot be opened.
- `clean-system` reports an empty Rust, Cargo or thumbnail cache as `current`, and fails the step when it cannot list one.
- Where GNU `timeout` is installed, System inspection no longer needs a writable temporary directory. A query ends at its time limit even when a child process of the tool keeps its output open.
- `sys-ports` confirms the listener and its only owner in one inventory before each signal, and reports a failed listing.
- `sys-processes` details always describe the selected process. Neither it nor the macOS zombie report cuts command names in a narrow terminal or when `COLUMNS` is set.
- `sys-wsl` handles invalid final values, long configuration files and piped input correctly.
- `sys-info` reports exhausted memory, missing swap, failed cask and Snap listings and npm counts correctly, and omits Snap when its client cannot be used.
- `sys-startup` no longer hangs when a startup file leaves a daemon running.
- `sys-telemetry` no longer records its own use, returns the status of a failed action and reports a log that it cannot reach instead of calling it empty. Its menu starts on an action, and its views accept braces in strings and an empty size limit.
- On macOS, a `pip` that links to Apple's Command Line Tools placeholder is not run, so it opens no installation dialog.

#### Developer

- An interrupted `dev-update-deps` no longer publishes `pyproject.toml` after the signal, stops its PyPI transfers and starts no more queries. An interrupted publication or sync is reported as interrupted instead of failed.
- `dev-update-deps` reads a parenthesized bound, such as `demo (>=1.0)`, and spaces before the name or its extras, and counts each changed declaration.
- `dev-update-deps` accepts exactly 1,000 dependencies and does not query a failed package twice.
- `dev-update-deps`, `dev-update-precommit` and `dev-update-actions` no longer fail in a Latin-1 locale on characters it cannot encode.
- `dev-update-precommit` reports a hook pinned to the commit of an annotated tag as `current`, and no longer reads a version from the comment beside a branch or tag. `dev-update-all` counts blocked pre-commit hooks in its step total.
- `dev-update-actions` uses a tag's commit date only when GitHub reports that the tag has no release. Any other failed age lookup leaves the reference unchanged.
- `dev-update-actions` recognizes uppercase SHA pins and keeps them in their major version, updates references written with a quoted `uses` key, and no longer blocks the other action updates on an action path that ends in a slash. Its tag queries ignore the settings of a repository that contains `TMPDIR`.
- Cleanup keeps a target when a repository appears above it during the confirmation, or when its dbt or Cargo project file is gone.
- `dev-update-terraform` and `dev-update-tflint` recognize a tool behind a relative `PATH` entry as managed by tfenv or Homebrew instead of calling it a manual installation.
- `dev-run-ruff` no longer rewrites files in projects that set `fix-only`. Both Ruff commands accept the files you name in a project without `.py` files.
- `dev-check-health` no longer hangs on a stalled lock, hook or compatibility probe, and reports the hooks as not checked when Git does not answer in time.
- A report or backup that is interrupted while it is saved keeps the interrupted status and leaves no second copy.
- `dev-run-coverage --fail-under 0` overrides the configured threshold.
- `dev-run-bandit` and `dev-run-markdownlint` report a batch of files that the tool could not check, even when another batch has findings.
- Developer commands no longer overwrite `REPLY` or match variables, and the `--multi` retry hint works with `KSH_ARRAYS`.

### Security

- The launcher, menus, browsers and confirmations no longer run an `fzf` that any user can write or, on WSL, a Windows one. A menu or browser reports it as missing and a confirmation asks for a line.
- The update steps run a native package manager, `snap` or `softwareupdate` as root only from a path that root owns and nobody else can write. Otherwise the step does not run.
- `sys-ports`, `sys-processes` and `sys-services` refuse a program that any user can write and, on WSL, a Windows one. `clean-system --deep` does the same for Homebrew, and `sys-startup` refuses a `zsh` that any user can write.
- `update-fzf` never runs `curl`, `tar` or a checksum tool from a directory that other users can write.
- Secret-looking upper-case names, such as `API_KEY`, are redacted in a Turkish locale too.

### Documentation

- The install guide and the README clone the repository first, trust the maintainer's signing keys for that checkout, verify the release tag, and only then switch to it. The update steps verify a new tag with `git verify-tag` before they switch to it.
- The key-setup block needs `curl` and `jq`. It fetches the maintainer's public SSH signing keys from the GitHub API into `~/.config/git/zdx-allowed-signers` when that file does not exist, and changes the Git settings of the checkout only. GitHub is the trust anchor for these keys, and the security assessment lists them as a residual risk.
- The install guide explains which group-writable checkouts the installer accepts and how to restrict one.
- The README and the user guide describe WSL the same way: keep the checkout and private files in the Linux filesystem if a Windows drive lacks Unix metadata.
- The engineering contract has a Write access section with the rule that ZDX applies before it reads or writes files that a user owns. The testing standard asks for BATS 1.8.0 or newer, which adds `BATS_TEST_TIMEOUT`.
- The changelog gives 0.1.0 the date of its tag, 2026-12-13.

## [0.1.0] — 2026-12-13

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

[Unreleased]: https://github.com/landerox/zdx-suite/compare/0.1.1...HEAD
[0.1.1]: https://github.com/landerox/zdx-suite/releases/tag/0.1.1
[0.1.0]: https://github.com/landerox/zdx-suite/releases/tag/0.1.0
