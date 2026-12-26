# Security assessment

ZDX runs local Zsh code with the caller's privileges. The trusted computing base includes the reviewed checkout, its configuration and overrides, Zsh, the chosen external tools and the host. A locally installed executable or project hook can exercise all rights of the account that invokes it.

ZDX ships no daemon or network listener and implements no cryptography. Signatures, checksums and TLS are checked by `gpg`, `curl`, Git, standard SHA-256 tools and GitHub. This document states what ZDX trusts, which controls exist today, where each is tested and what stays open. Report a vulnerability privately as the [security policy](../.github/SECURITY.md) describes.

## Scope

Three menus ship. `zdx-menu`, also `zdx`, is the launcher. `sys-menu` has 25 commands for host diagnostics, package and tool updates, services, ports, processes, cleanup and telemetry. `dev-menu` has 26 commands for project checks, dependency updates, reports, security scans and project-local cleanup. The [System fixture](../test/fixtures/sys-public-commands.tsv) and the [Developer fixture](../test/fixtures/dev-public-commands.tsv) give every command one risk class: `read-only`, `mutating`, `destructive`, `privileged` or `remote-code`. The [engineering contract](development.md) sets the minimum control for each class.

The assessment also covers the [local installer](installation.md), the core runtime, the [contributor tooling](agent-tools.md), the [README demo recorder](demo.md) and the [CI and release path](release.md). Supported platforms are Linux, WSL and macOS with BSD userland. Defects in Zsh, fzf, `sudo`, package managers, vendor updaters and project tools are out of scope: ZDX invokes them and inherits their behavior.

## Assets

- The caller's account: every file, credential and session that a command of that user can reach.
- Root authority obtained through `sudo`, and what System changes with it: packages, APT keyrings, services, processes, the journal and Snap revisions.
- Project trees: sources, manifests, lockfiles, hook and workflow pins, backups and reports.
- Credentials in tool output, Git origins, project manifests, backups and WSL configuration. A backup preserves the source file byte for byte, including any embedded secrets.
- ZDX state: `config.zsh`, `overrides.zsh` and `telemetry.json` under `$HOME/.config/zdx`, the update lock, private temporary directories, and project backups and reports.
- The publication path: `main`, release tags, workflow tokens and release assets.

## Trust boundaries

### Reviewed checkout

The checkout is trusted code that loads in every interactive shell. The core installs lazy stubs from a fixed registry. The plugin, core and suite loaders check each sourced runtime module and any adjacent `.zwc` companion for a canonical path, readability and a regular file without symbolic links. They allow the checkout itself to be reached through the plugin link. [System entry tests](../test/sys_entry_routing.bats) cover linked compiled modules and [launcher tests](../test/launcher_loading.bats) cover loading and retry across suites. A failed lazy load restores the public commands and removes newly set module guards so the next call can retry. Shipped code contains no `eval`. For each completion, the plugin requires a canonical file and directory that the caller owns and [no other user can write](development.md#write-access). When `compdef` is available, it binds the checked text directly. An earlier `fpath` entry or compiled completion cannot substitute a different body. The installer also checks the full runtime inventory, link counts, permissions, sizes and SHA-256 digests before activation. Nothing rechecks module owners or modes at load time, so anyone who can write the checkout controls the shell. The installer never pulls commits. `update-zsh-plugins` skips the installer's development link and fast-forwards a clone placed directly in the Oh My Zsh plugin directory under the Git controls of T5.

### Executable configuration and overrides

`$HOME/.config/zdx/config.zsh` and `overrides.zsh` are Zsh code, not data. They run at shell start with the caller's rights, and an override may replace any public function. Overrides load last and are applied again after a lazy suite load. ZDX sources either file only when it has one hard link, it and every symlink hop belong to the caller or root, and only the caller or root can write it and each directory on the way. A group without other members counts as the caller. The check reads mode bits and the local account files, not access control lists. The same checks cover any compiled companion that Zsh could source. A read-only, root-owned Nix store file is accepted. A refused file prints the reason and the remedy, and the shell continues with defaults. The check establishes who can change the file, not that its content is harmless.

### Project directory

Developer acts on the current project. Tests, hooks, `.venv` executables and `node_modules/.bin` tools are project-controlled code, and running a check runs them as the caller. Declared Python tools run only from the project's own `.venv`, never through `uv run` or the global `PATH`. A symlinked `.venv` and a wrapper with a `PATH` shebang are refused. Project metadata is data: an isolated interpreter (`-I -S`) parses it with size bounds and without following symlinks.

### External tools and services

ZDX finds tools through the caller's environment and trusts the ones it runs. System refuses a world-writable tool executable, a Windows executable reached through WSL interop and a macOS Command Line Tools placeholder. The launcher applies the first two rules to `fzf`. Developer runs the executable it checked, never a shell alias or function of the same name, and applies the Windows check to project `.venv/bin` and `node_modules/.bin` programs too. Like System, it does not open a menu or a confirmation picker with an fzf that any user can write. Git updates use the resolved Git executable for inspection, revalidation and the pull. Programs on the privileged package-update paths, such as `env`, `dpkg`, `gpg`, `curl`, `install`, `snap` and the native package managers, must be root-owned with root-owned ancestors that others cannot write. Tool output is data. It is read with time and size bounds and parsed, never evaluated or sourced.

### Privilege boundary

Only System calls `sudo`. The installer, the core, the launcher and Developer never do. A privileged step announces the exact operation, authenticates with `sudo -v`, revalidates its target and then runs through `sudo -n`, so no password prompt can appear inside a mutation. During `update-system` one invocation-owned worker refreshes the sudo timestamp and stops with the plan. Root and other processes of the same user sit inside the boundary. ZDX does not defend against them.

### Network and supply chain

ZDX's own requests use HTTPS. They go to the signing-key URLs of eight known APT publishers, GitHub release assets for fzf, `pypi.org` for package metadata, and GitHub for action tags and release dates. `update-fzf`, `update-omz` and `update-zsh-plugins` also fast-forward user-owned Git checkouts from their configured origins. All other traffic belongs to the delegated tool: package managers, vendor updaters, `uv`, pre-commit and linters select and verify their own artifacts. The installer makes no network request.

### Repository governance

The recorded [main ruleset](../.github/rulesets/main.json) requires pull requests, verified signatures, linear history, resolved threads and four current checks: `lint`, `bats (macOS)`, `CodeQL` and `DCO`. It blocks force pushes and deletion and grants no bypass. It requires zero approving reviews and protects only the default branch. The [release procedure](release.md) also requires settings that Git does not record: a read-only default workflow token, an action allowlist, approval for outside contributors' workflow runs, and secret scanning with push protection. Verify those in the repository settings. This checkout cannot prove them.

## Attack surface

| Surface | Control | Evidence |
| --- | --- | --- |
| Installation | The installer is local: no download, package installation, `sudo` or shell-startup edit. It does not install when piped, passed as a command string or sourced. It rejects relative paths, parent traversal and overlapping plugin and file destinations, checks up to 40 link hops and compares file identities and SHA-256 digests before publishing the private configuration and plugin link without clobbering. It never executes the candidate runtime to validate it. | [Installation contract](installation.md), [installer tests](../test/installer.bats) |
| Shell activation and configuration | A fixed lazy map, validated entrypoints and completion files, and idempotent sourcing. Configuration and overrides load only after the owner, link and write-permission check. | [Engineering contract](development.md), [loader tests](../test/lazy_loading.bats), [load trust tests](../test/core_loading_trust.bats), [plugin and retry tests](../test/launcher_loading.bats), [configuration tests](../test/user_code_trust.bats) |
| Menu input and dispatch | Fixed dispatch, literal argument forwarding, exact row membership in a private snapshot and fixed preview programs keep labels and paths as data. | [Menu specification](menu-spec.md), [launcher](../test/zdx_contract.bats), [System](../test/sys_contract.bats) and [Developer](../test/dev_interface.bats) picker tests |
| Command output and diagnostics | Captured child output stays in a private directory. A failure replays a bounded tail without credential-like lines. Probes run with closed stdin, a deadline and a size bound. | [Output specification](output-spec.md), [output tests](../test/output.bats), [execution service tests](../test/core_execution_services.bats), [timeout tests](../test/platform_tools.bats) |
| Privileged host actions | Announce, authenticate, revalidate, then run the exact operation without a prompt. Process, port and service targets are revalidated after confirmation and after authentication. | [System contract](sys-menu.md), [privilege tests](../test/sys_privilege_transactions.bats), [resource tests](../test/sys_resources.bats) |
| Host updates | One frozen plan under one lock. ZDX's own downloads are a checksum-verified fzf release and signing keys from a fixed publisher registry. Unverified installers are refused. Git checkouts fast-forward only after the origin and effective fetch URL are revalidated. | [System contract](sys-menu.md), [fzf integrity tests](../test/sys_fzf_integrity.bats), [APT key tests](../test/sys_apt_keys.bats), [updater trust tests](../test/sys_update_trust.bats) |
| Host cleanup | Plans name exact targets and execution revalidates them. Targets are caller-owned directories below HOME. Each removal rechecks version protection. An incomplete view of running programs, installer locks, project pins or global packages keeps the versions it could protect, and a path hidden by a closed directory or a broken link counts as incomplete, not as absent. Running programs are listed again after the slow nvm checks. Static cache directories must retain their planned device and inode. | [Cleanup scope tests](../test/sys_cleanup_scope.bats), [version retention tests](../test/sys_cleanup_versions.bats), [cleanup revalidation tests](../test/sys_cleanup_revalidation.bats) |
| Project maintenance | Cleanup is bound to a frozen project root, the identity of every directory between the root and a target, and the target identity. It never selects the configured backup and report directories, their contents or a directory that contains them. Backups and reports are owner-only. Updates use private staging and preview. Rollback checks the live file and preserves a concurrent edit for manual recovery. New remote code needs an explicit decision. | [Developer contract](dev-menu.md), [cleanup tests](../test/dev_cleanup_safety.bats), [cleanup revalidation tests](../test/dev_cleanup_revalidation.bats), [state tests](../test/dev_io_safety.bats), [update tests](../test/dev_update_safety.bats), [rollback tests](../test/dev_update_rollback.bats), [hook trust tests](../test/dev_precommit_trust.bats) |
| Telemetry | Off by default and local only. Five fixed fields, registered labels, an owner-only file, a lock and atomic replacement. | [Telemetry tests](../test/telemetry.bats), [state tests](../test/sys_state.bats) |
| Contributor tooling | Setup is explicit and has a dry run. Hooks treat tool input as data, never source the product, user configuration or overrides, and grant no permission. Private digests correlate sessions and calls without storing prompts, commands or credentials. The local gate covers tracked files and nonignored new files before staging. The policy parser is a lexical backstop, and the evidence digest detects stale validation only. | [Contributor tooling](agent-tools.md), [policy tests](../test/agent_policy.bats), [evidence tests](../test/agent_checks.bats), [setup tests](../test/agent_tools.bats) |
| README demo | The recorder starts the renderer with `env -i`, private `HOME`, `ZDOTDIR`, `TMPDIR` and XDG directories and a fixed path. The recorded session routes only to the two suites and lets two read-only commands run in a synthetic project. A failed or oversized recording keeps the previous GIF. The default tape records host health, which can include process and service names. The optional summary tape exposes host inventory. Review frames before sharing either one. | [Demo guide](demo.md), [recording tests](../test/demo_recording.bats) |
| Contributions and delivery | Full-SHA hook and action pins, read-only workflow tokens with per-job elevation, secret scanning, locked and audited dependencies, verified signatures, DCO, CodeQL and a signed release tag protect the path to publication. | [Release procedure](release.md), [main ruleset](../.github/rulesets/main.json), [workflows](../.github/workflows), [PR validator tests](../test/pr_checks.bats) |

## Threat register

Each entry names the threat, the controls that exist and the tests or configuration that show them.

### T1. Credential or private-data disclosure

A token, password or URL with user information could reach the terminal, a saved report, JSON output or telemetry. ZDX does not manage a credential store. A verbatim backup or a raw tool log can still contain credentials. Captured child output lives in a private directory, and a failure replays a bounded tail from the verified descriptor. It discards any partial first record, checks for credentials before folding progress output and refuses replay if the log size changed. Update plans show Git origins without user information, query or fragment, and a change that alters only the credential still invalidates the authorization. `sys-wsl` withholds credential-like values from its report and its JSON. Developer withholds credential-bearing lines from update diffs, queries action tags without credential helpers, askpass programs or inherited Git configuration, and keeps backups and reports owner-only. Telemetry records no arguments, paths or output.

Developer tries to create a `.gitignore` containing `*` in new and default state directories. Existing ignore files and existing custom directories keep their own rules. A warning about a failed ignore-file write does not stop a backup or report. Check the effective Git rules before staging or sharing files.

Evidence: [output tests](../test/output.bats), [capture tests](../test/core_execution_services.bats), [origin tests](../test/sys_update_git_origin.bats), [WSL review tests](../test/sys_wsl.bats), [transaction tests](../test/dev_update_transaction_boundaries.bats), [state tests](../test/dev_maintenance.bats), [telemetry tests](../test/telemetry.bats).

### T2. Shell injection through dispatch, previews or parsed output

A menu label, path, argument, tool record or configuration value could be interpreted as shell code. Dispatch is a fixed `case` over registered names, and arguments are forwarded literally. Picker rows reject delimiters and newlines, a selection is accepted only when it equals a row of the private snapshot that was shown, and previews are fixed programs. Tool output, WSL configuration, project metadata and workflow files are parsed as bounded data and never sourced.

Evidence: [launcher tests](../test/zdx_contract.bats), [System picker tests](../test/sys_contract.bats), [Developer picker tests](../test/dev_interface.bats), [WSL review tests](../test/sys_wsl.bats), [metadata reader tests](../test/dev_platform.bats).

### T3. Excessive or misdirected deletion

A cleanup could remove more than the user reviewed, follow a link out of scope or signal the wrong process. Destructive commands compute an exact plan, ask immediately before acting and fail closed without a terminal unless `--yes` is given. Cleanup commands also offer `--dry-run`. System's user-cache cleanup targets caller-owned directories below HOME. Journal and Snap cleanup have separate privileged plans. It refuses HOME itself, a path that crosses a symlink, and a path that is or contains the ZDX checkout or the current repository. It never sweeps shared `/tmp` or prunes Docker resources. System lists running programs and then rechecks protected versions immediately before each removal, keeps every version that an incomplete observation could protect and refuses a replaced cache directory. Developer refuses `/`, HOME and its ancestors as a project root, freezes the root, each target and every directory between them by device and inode, and revalidates all of them before every removal. Artifact discovery skips nested repositories. A repository created above a target after the plan blocks the removal of anything but OS junk, and dbt or Cargo output is kept once its project marker is gone. Removing a `.terraform/` module cache or the root `dbt_packages/` of a dbt project can remove Git clones inside that directory, including local changes. Inspect those caches before confirming.

The junk scan in `dev-clean-junk`, `dev-clean-all` and `dev-update-all` walks nested worktrees at any depth, including tracked files. It excludes Git metadata, dependency trees and protected state. It selects only regular files by the [documented names](dev-menu.md#deliberate-scope-decisions), and rechecks the AppleDouble signature before removing a `._*` file. All cleanup modes protect DuckDB data, backup and report directories and their contents and ancestors. A backup or report directory that cannot be looked up stops the plan. They cap the target count and stop at the first interrupted removal. Process and port actions recheck the target's fingerprint, protect PID 1 and the current shell, default to `TERM` and need `--force` for `KILL`. A port must resolve to exactly one process in the same inventory that still shows the selected socket, and a failed listing supplies no listeners. Service actions revalidate the unit state before and after authentication.

Evidence: [System scope tests](../test/sys_cleanup_scope.bats), [version retention tests](../test/sys_cleanup_versions.bats), [System revalidation tests](../test/sys_cleanup_revalidation.bats), [junk selection tests](../test/dev_cleanup_junk.bats), [Developer cleanup tests](../test/dev_cleanup_safety.bats), [Developer cleanup revalidation tests](../test/dev_cleanup_revalidation.bats), [process tests](../test/sys_resources.bats), [port tests](../test/sys_ports.bats).

### T4. Privilege escalation or confused deputy

Root authority could reach a target that changed after review, or a caller-controlled program or environment could run as root. Each privileged step prints the exact command, authenticates, revalidates the target and runs through `sudo -n`. APT runs under a fixed `env -i` with root-owned programs. The DNF, Pacman, Zypper, APK, Snap and `softwareupdate` updates resolve a root-owned program once and run exactly that path as root. A process owned by another user is revalidated before a minimal `sudo` signal, and an identity change during authentication aborts. System invokes the privileged command prefix through `command` so a shell function named `sudo` cannot answer authentication or receive the privileged operation. Service state comes from the resolved `systemctl` or `launchctl` program, never from a shell function. A privileged service action names `systemctl` and lets sudo resolve it by its own policy, normally `secure_path`, so a program that only the caller's `PATH` selects does not run as root. `update-apt` may send one `TERM` to the automatic `unattended-upgrade` run, and only when an exact root-process fingerprint validates; `SYS_APT_AUTOMATIC_TAKEOVER=0` disables that. Key renewal requires a dedicated keyring with verified consumers. Rollback checks the device, inode and SHA-256 of the installed keyring. If it changed, ZDX preserves the current file and reports the retained backup. On macOS, Homebrew steps replace an inherited `SUDO_ASKPASS` with a fixed program that always fails. The sudo timestamp refresher never renews for an exited caller.

Evidence: [privilege tests](../test/sys_privilege_transactions.bats), [process tests](../test/sys_resources.bats), [resource argument tests](../test/sys_browser_arguments.bats), [APT key tests](../test/sys_apt_keys.bats), [APT and refresher tests](../test/sys_maintenance.bats), [APT recovery tests](../test/sys_apt_recovery.bats), [update settlement tests](../test/sys_update_settlement.bats).

### T5. Compromised download, updater or remote code

An update could install or run code that the user did not review. No command pipes a downloaded installer to a shell. `update-fzf` fetches the release checksum file first, verifies SHA-256 before extraction, accepts one regular member and rejects redirects outside the publisher. It runs `curl`, `tar` and the checksum tool only when their files and directories pass the checks for installed updaters. APT key renewal uses a fixed registry of eight publishers, a bounded HTTPS download, a throwaway `gpg` home and the key ID that APT reported. It keeps the new keyring only if APT then verifies the repository. Otherwise it restores the previous one, provided that the installed keyring is unchanged. `update-awscli` and `update-starship` upgrade only through the installed owner, or refuse and print the manual procedure. Git-owned tools show the origin and commit, plus the effective fetch URL when a rewrite applies. They require a trust decision and revalidate both URLs after confirmation and before `git pull --ff-only`. Git credential prompts are disabled. Installed updaters are frozen by identity and SHA-256 and revalidated before delegation. In Developer, `uvx` and `npx` stay disabled unless `DEV_ALLOW_EPHEMERAL=1`. `dev-run-audit --fix` records the identity of the project directory, `.venv` and its interpreter before it validates them and compares that record after confirmation, so a project or environment replaced in the meantime is refused before anything in it runs. A PyPI metadata response is written under a 20 MiB file-size limit that the kernel enforces while the body arrives, whatever length the response declares. `dev-run-tflint --init` shows the configuration whose plugins TFLint would download, passes that file to initialization by its absolute path and starts only while the file is unchanged since it was shown; TFLint still opens the file by path after that check. `dev-update-precommit` needs an explicit trust decision before new hook code runs and freezes revisions to immutable object IDs without downgrades. `dev-update-actions` pins eligible references to commit SHAs. A known current version stays within its major unless `--major` is given. A branch such as `@main` has no known major and can be pinned to the newest eligible stable release. The cooldown uses an authenticated `gh` when available and leaves a reference unchanged when its release age cannot be read.

Evidence: [fzf integrity tests](../test/sys_fzf_integrity.bats), [APT key tests](../test/sys_apt_keys.bats), [updater trust tests](../test/sys_update_trust.bats), [Git updater tests](../test/sys_update_git_origin.bats), [active ownership tests](../test/sys_active_ownership.bats), [remote-code tests](../test/dev_maintenance.bats), [audit remediation tests](../test/dev_security_safety.bats), [PyPI response limit tests](../test/dev_remote_limits.bats), [gate selection tests](../test/dev_checks_selection.bats), [hook trust tests](../test/dev_precommit_trust.bats), [action update tests](../test/dev_update_actions.bats).

### T6. Malicious configuration or override code

Another local user, or a writable path, could plant code in `config.zsh` or `overrides.zsh`. The ownership, hard-link, write-bit and directory checks apply to the file and to every symlink hop before sourcing. A refusal names the remedy and leaves defaults active. A file that passes is still arbitrary code of the caller.

Evidence: [configuration tests](../test/user_code_trust.bats).

### T7. Persisted-state tampering or leakage

State files could be redirected through links, read by others or replaced between check and use. The telemetry writer uses a mode-700 directory, a mode-600 file, a lock and staged replacement. It refuses symlinks, hard links, unsafe ancestors and oversized logs. `sys-telemetry --clear` replaces the name of an owned regular log with an empty mode-600 file. It can clear a log the writer refuses for its mode, size or hard-link count. Other hard links keep their original data. It rechecks the directory's device, inode and write permissions and the identity of the lock, log and staged file before replacement, then verifies the published file's identity and zero length before announcing success.

The update lock lives in the owner-controlled canonical home directory. The trusted resolver checks aliases to HOME, and System never follows or replaces an unsafe lock. Developer backups and reports use owned mode-700 directories without symlink components, mode-600 single-link files and no-clobber publication to an exact name, where an existing entry of any type is a collision. An update rollback replaces `pyproject.toml` only while it is still the file that the update published. Temporary work happens in private directories below a validated `TMPDIR`. Both `dev-update-deps` and `dev-update-precommit` can recover `pyproject.toml` from the private original if another update prunes their shared backup. When rollback fails and the shared backup is missing or changed, they preserve the mode-700 workspace and print the path for manual recovery. The pre-commit update also keeps its original configuration when it detects a concurrent edit. Contributor-tooling evidence is owner-only.

Developer uses the same temporary root checks for picker captures, update workspaces and PyPI caches. A user-owned directory must be writable by that user alone. A shared directory must be root-owned, world-writable and sticky. Every directory above it must belong to the user or root, and one that others can write must be root-owned and sticky. `dev-update-deps` checks the root before its own Python and PyPI probes. The [update safety tests](../test/dev_update_safety.bats) cover both an unsafe root at entry and a change to an untrusted link during the connectivity check. Workspace creation repeats validation before creating files. A same-user process can still race a pathname check.

The source generators reject linked inputs and share a writer lock. Each generator compares a target's identity, mode and contents to its original snapshot before renaming a replacement. On failure it lists any files already replaced and preserves another writer's staging files. Editors can still save between a check and a rename. A multi-file change can be partial.

Evidence: [telemetry tests](../test/telemetry.bats), [telemetry state tests](../test/sys_state.bats), [clear and replacement tests](../test/sys_telemetry_integrity.bats), [update lock tests](../test/sys_maintenance.bats), [update settlement tests](../test/sys_update_settlement.bats), [Developer state tests](../test/dev_io_safety.bats), [Developer rollback tests](../test/dev_update_rollback.bats), [temporary path tests](../test/platform_paths.bats), [evidence tests](../test/agent_checks.bats), [generator publication tests](../test/tooling_safety.bats), [primitive sync tests](../test/primitive_sync.bats).

### T8. Malicious contribution

A change could add harmful code, a secret or an opaque binary. Changes to `main` need a pull request with verified signatures, a DCO sign-off in the final trailers from the author or committer of each human contribution, scoped Conventional Commit subjects, the complete `just check` gate on Linux, BATS on macOS and CodeQL. The pre-commit set includes gitleaks, shellcheck, actionlint, zizmor and a 1 MiB file limit. The README includes a generated GIF. Review its frames, size and provenance with the [recording procedure](demo.md). The DCO workflow runs the validator from the base revision. Only pull requests opened by `dependabot[bot]` with every commit authored by that bot and verified by GitHub qualify for the sign-off exception. The Linux job scans fetched commits for secrets and checks every tracked file for conflict markers and size, even with an empty index diff.

Evidence: [main ruleset](../.github/rulesets/main.json), [PR validator](../.github/scripts/check-pr.py) and its [tests](../test/pr_checks.bats), [DCO workflow](../.github/workflows/dco.yml), [lint workflow](../.github/workflows/lint.yml), [hook configuration](../.pre-commit-config.yaml).

### T9. Workflow token or GitHub Actions compromise

A compromised action or workflow could misuse repository credentials. Every action is pinned to a full commit SHA. Workflows default to read-only permissions and raise them per job: code scanning results for CodeQL and Scorecard, an OIDC token for Scorecard and the release job, and release contents and attestations for the release job. Every checkout sets `persist-credentials: false`, and no workflow uses `pull_request_target`. Dependabot proposes action updates weekly after a seven-day cooldown.

Evidence: [workflows](../.github/workflows), [Dependabot configuration](../.github/dependabot.yml).

### T10. Compromised contributor dependency

A development dependency or hook could run hostile code on a contributor's machine or in CI. Python tools install from `uv.lock` with hashes through `uv sync --locked` and `uv run --locked`. `just check` rejects a stale lockfile and audits the exported, hashed requirements with `pip-audit`. Hook repositories are pinned to full commit SHAs. The Linux workflows pin the `uv` version, and a weekly job reports available lockfile upgrades without writing. CI system tools such as BATS, fzf and `just` come unpinned from the runner's APT or Homebrew.

Evidence: [Justfile](../Justfile), [lockfile](../uv.lock), [hook configuration](../.pre-commit-config.yaml), [lint workflow](../.github/workflows/lint.yml), [upgrade report workflow](../.github/workflows/uv-upgrade.yml).

### T11. Tampered release artifact

The workflow requires the selected `X.Y.Z` tag, tag message and project version to match. It checks the annotated tag and commit signatures through GitHub, verifies ancestry on `main` and ties the event and checkout to the tagged commit. It archives that commit, computes the checksum and attests the public archive. Before creating the release it rechecks the remote tag object. The tag can still move later. Verify the download against the trusted workflow, tag ref and signed commit.

A retry checks release metadata, exactly two named assets, the archive's SHA-256 record, the complete decompressed tar stream and public build provenance. The rebuilt stream bounds the comparison. Any difference stops publication without replacing assets.

Evidence: [release workflow](../.github/workflows/release.yml), [asset checker](../.github/scripts/check-release-assets.py), [release verification tests](../test/pr_checks.bats), [release procedure](release.md), [artifact verification](../.github/SECURITY.md#verifying-release-artifacts).

### T12. Stale maintenance and security controls

Controls could decay while the code changes. The fixtures assign a risk class to each of the 25 System commands and 26 Developer commands, and tests compare the dispatcher, help and the update risk predicate with them. The complete gate runs daily. CodeQL, Scorecard, the link check and the lockfile report run weekly.

Evidence: [System contract tests](../test/sys_contract.bats), [Developer contract tests](../test/dev_contract.bats), [updater trust tests](../test/sys_update_trust.bats), [workflows](../.github/workflows).

### T13. Unbounded local diagnostic execution

A probe could hang the shell or read unbounded input. Core tool observations run with closed stdin under `timeout`, `gtimeout` or a Zsh watchdog. The reader has an independent deadline and refuses output over 1 MiB. System probes read into memory in the same way, each with its own limit. A timeout normally returns `124`, and an external backend forced to send `KILL` may return `137`. Installer dependency probes use three seconds and 4 KiB per call. A watchdog, a capture or a picker needs a private file, so an unsafe `TMPDIR` stops its command before it runs. `sys-startup` runs the user's own startup files in bounded subprocesses.

Evidence: [timeout tests](../test/platform_tools.bats), [diagnostics tests](../test/sys_diagnostics.bats), [temporary safety tests](../test/sys_temporary_safety.bats).

## Residual risks

- **Trusted code is not sandboxed.** Configuration, overrides, project hooks and installed tools run with the caller's rights. Structural checks show who can change a file, not what it does.
- **Same-user and root processes.** Fingerprints and revalidation narrow the window between review and action. They cannot close it against a process of the same user or root. Developer state fingerprints pair file metadata with a CRC, so they detect change, not forgery.
- **Delegated updaters.** Package managers, Homebrew, Snap and vendor self-updaters select and verify their own artifacts. `update-system` includes every applicable updater unless `--safe-only` is given, and that mode excludes only the five `remote-code` commands. `update-gcloud`, `update-uv-system`, `update-pipx`, `update-node` and `update-rust` are classified `mutating`: they still download upstream code and start without a confirmation when called directly. The [System contract](sys-menu.md) keeps that classification gap open. `dev-update-lock` lets `uv` resolve, build and install packages without a separate trust prompt.
- **Publisher keys and Git origins.** APT key renewal trusts the publisher's HTTPS endpoint, and no fingerprint is pinned. A fast-forward installs whatever the reviewed origin serves, without a signature check.
- **Maintainer signing keys.** The signer setup in [installation](installation.md#source-review-and-prerequisites) trusts the public SSH keys that GitHub lists for the maintainer's account. That trust is not independent of GitHub: whoever controls the account can add a key.
- **Unredacted output.** `ZDX_VERBOSE=1`, tools that write straight to the terminal and a suite sourced without the core show output as the tool prints it. Redaction matches keywords and `user:password@` URLs, so it can miss a secret.
- **External effects are not rolled back.** Developer restores the files it changed. Lockfile, environment and hook effects of `uv` and pre-commit stay. Publication is atomic per file, not across a plan, and the installer has the same limit.
- **Deadlines.** Timeouts bound probes, downloads and archive inspection. They never interrupt a mutation that has started. The watchdog compares process group and start time before escalating against a reparented descendant. Missing or ambiguous process data limits that protection. A descendant can outlive an external timeout, even when the reader stops on time.
- **Plaintext state.** Private modes protect configuration, telemetry, backups and reports only under filesystem permissions. Nothing is encrypted.
- **Governance.** The ruleset requires no approving review, release tags are not protected against moving or deletion, and the settings named under repository governance live outside Git. Authenticate a release by its signed tag and commit and by the archive's provenance attestation, not by the checksum alone. The attestation step runs only while the repository is public.

### Residual-risk priorities

Mocked package managers, sudo sessions and network tools establish command behavior, not host behavior. The priority is authorized acceptance on real hosts for the paths that tests can only simulate: privileged package and service operations with sudo timestamp renewal, a real WSL host, a real Mac with `softwareupdate`, Homebrew casks and Command Line Tools placeholders, and live PyPI and GitHub boundaries. The [roadmap](roadmap.md) lists the cases and the [testing standard](testing.md) defines what CI covers. Review the vendor updater classifications before relying on `--safe-only` to exclude software downloads.

## Maintenance triggers

Update this assessment and its evidence in the same change that:

- adds, removes or reclassifies a public command;
- changes what loads at shell start, the configuration trust check or a loader;
- adds or changes a `sudo` call, a privileged program or the authentication sequence;
- changes a cleanup scope, a protected path, or a confirmation or dry-run rule;
- adds a network destination, a download, an updater or a remote-code path;
- changes persisted state, temporary-file handling, logs, redaction or telemetry fields;
- changes workflow permissions, action or hook pins, release credentials, the ruleset or repository settings.

Record the threat, the implemented control, its test and the remaining risk. Do not describe a planned control as present.
