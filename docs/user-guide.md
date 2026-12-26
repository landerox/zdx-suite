# User guide

[Launcher](#launcher-zdx-menu) · [Controls and output](#menus-and-output) · [System](#system-suite-sys-menu) · [Developer](#developer-suite-dev-menu) · [All docs](README.md)

ZDX runs in Zsh on Linux, WSL and macOS.
[Install and activate the plugin](installation.md), then run `exec zsh` or open a new terminal that starts Zsh. Start
a fresh shell after updates too. Reloading your startup file can leave earlier
function definitions in place.

Run `zdx` to browse the two suites. If you know the command name, use it
directly. For example, `sys-info`, `sys-menu sys-info` and `zdx sys sys-info`
run the same report. Use `sys-menu --help` or `dev-menu --help` for the command
lists and `<command> --help` for flags.

On WSL, keep the checkout and private files in the Linux filesystem if a
Windows drive lacks Unix metadata. Windows drives mounted under `/mnt` often
lack Unix permissions, so Developer's private backups, reports and update
workspaces can fail there. Run `sys-wsl` to check the automount settings in
`/etc/wsl.conf`.

## Launcher (`zdx-menu`)

`zdx` and `zdx-menu` open the same launcher. Choose **Maintain Project (dev)**
or **Maintain System (sys)** to open a suite. After the action finishes, you
return to the shell.

```zsh
zdx sys                              # open System
zdx dev                              # open Developer
zdx sys update-system --dry-run      # pass arguments through to System
zdx dev dev-check-health             # inspect the current project
zdx --help                           # also -h or help
zdx --version                        # also -v or version
```

`zdx --version` prints one line on stdout,
`ZDX (Zsh Developer Experience) vX.Y.Z`. When Git can inspect the ZDX checkout,
the line includes the abbreviated commit and adds `modified` for changes to
tracked files. For example, it might end in `vX.Y.Z (1a2b3c4, modified)`.

Use `zdx` for suite routes and version information. The only arguments
`zdx-menu` accepts are `-h` or `--help` alone. Successful help, version output
and menu cancellation return `0`. Unknown routes, empty arguments in place of a
route and extra arguments after a help or version flag return `2`. A suite route
preserves the command's status. Opening a menu without fzf returns `1`. You can
still run commands such as `zdx sys sys-info`.

## Menus and output

### Menu controls

The three command menus use the same keys. Resource browsers and confirmation
dialogs show their own controls.

| Key | Action |
| --- | --- |
| Type | Filter by visible label. Try `sys` or `dev` in the launcher. Hidden commands and descriptions are excluded. |
| Up or Down | Move the pointer. |
| Enter | Open a suite or run the highlighted action. |
| Esc or Ctrl-C | Close the menu without running an action. |
| Ctrl-/ | Toggle the details pane below the list. |
| Tab, Ctrl-A, Ctrl-D | In `dev-menu --multi`, mark one row, all rows or none. |

The launcher shows your current directory. System identifies the OS,
environment, package manager and service manager. Developer shows the project,
stack, virtual environment and availability of temporary tool runners.

Section rows such as `── Inspection ──` show a description and never run a
command. With the start-row bindings available in fzf 0.36.0 and later, the
pointer starts on the first action. Pressing Enter on a section reopens the list
at its first action. For example, filter for `test` in `dev-menu` and choose
`── Tests ──` to reach **Run Tests**. Without those bindings the pointer starts
on the first row and choosing a section closes the menu. Developer ignores
marked sections in multi-select mode.

A circle marks an action with a missing requirement, such as
`○ Run Tests (missing: pytest in .venv)`. System also marks unavailable
backends. These checks are preliminary. The command checks its own requirements
when you select it and may report an error or skip an optional tool.

When a command asks for approval, **No** is the first choice. Select **Yes** to
confirm. Without a usable fzf, type `y` or `Y` at the text prompt. For unattended use,
check whether the command offers `--yes` and review its scope first. That flag
bypasses only the confirmation prompt.

### Colors and plain rendering

Interactive menus need a working terminal. Use fzf 0.31 or newer for the preview
layout. ZDX uses the terminal's foreground and background with a 16-color
palette. It ignores `FZF_DEFAULT_OPTS`, `FZF_DEFAULT_OPTS_FILE` and
`FZF_DEFAULT_COMMAND` for its own pickers.

```zsh
ZDX_FZF_PLAIN=1 zdx          # ASCII borders, pointer and marker
NO_COLOR=1 sys-health        # disable color in the report
```

Plain menus can still contain Unicode text. A `C` or `POSIX` locale also selects
ASCII controls. ZDX leaves its command messages uncolored when stderr is
redirected or `TERM=dumb`. Older fzf versions can show a trailing `|` after each
label. ZDX checks the installed executable for field templates and start-row
support.

### Command output

Plans, prompts, help, progress and diagnostics go to stderr. Documented data
goes to stdout, including JSON reports, tab-separated `--list` records and the
version line. `dev-check-outdated` writes only the matching
`uv pip list --outdated` rows for direct dependencies, without a header. An
empty result or a failed listing leaves stdout empty. `dev-run-audit` and
`dev-run-bandit` write the tool's own report to stdout and their messages to
stderr.

`update-system`, `clean-system` and `dev-update-all` show a numbered plan before
execution. `dev-run-all-checks` starts the applicable checks immediately. Run it
only in a trusted project because hooks can install tools and rewrite files. A
batch shows a banner and result for each step, then a summary table and a
verdict.

- `updated` and `current` require a comparison of the state before and after the
  operation. `done` means the step succeeded without that evidence.
- `passed` identifies a successful check. `delegated` identifies work handled by
  another owner.
- `planned`, `skipped` and `not run` distinguish previews, intentional omissions
  and steps the batch never reached.
- `failed`, `blocked`, `interrupted` and `timed out` explain why a step did not
  finish successfully.

ZDX captures noisy commands privately by default. On failure it replays the last
lines, replacing likely credentials with a notice. APT, Homebrew and Snap
transactions stream live. For more detail, use `ZDX_VERBOSE=1` or pass
`--verbose` to `update-system`, `update-apt`, `dev-run-all-checks`,
`dev-update-deps` or `dev-update-all`. **Verbose output is unredacted.** Output
suppressed to protect sensitive values stays hidden.

The outermost timed command prints a line such as
`sys:sys-health completed in 0.4s`. Commands run through a menu or a suite route
use that timer. System bypasses timing and telemetry for `-h` or `--help` alone.
Developer times command help reached through its suite. Calling a command by its
own name adds no suite timer. Inside an aggregate, each step shows its own
duration in the result line.

### Completion and settings

With the plugin loaded and Zsh completion active, Tab completes suite routes,
commands and flags. Put optional settings in `~/.config/zdx/config.zsh` and
start a new shell after editing it.

| Variable | Default | Effect |
| :--- | :--- | :--- |
| `NO_COLOR` | unset | Any non-empty value disables color in ZDX messages and menus. |
| `ZDX_FZF_PLAIN` | unset | Any non-empty value, including `0`, selects plain menus. |
| `ZDX_FZF_THEME` | unset | Supplies a custom fzf `--color` value. |
| `ZDX_FZF_TEMPLATES` | `auto` | `0` disables field templates and `1` forces them. |
| `ZDX_FZF_START_ROW` | `auto` | `0` disables start-row bindings and `1` forces them. |
| `ZDX_VERBOSE` | `0` | `1` streams eligible captured output live without redaction. |
| `ZDX_DIRECT_COMMANDS` | `1` | In lazy mode, `0` registers only `zdx`, `zdx-menu`, `sys-menu` and `dev-menu` at startup. Direct commands appear when their suite loads. |
| `ZDX_EAGER_LOAD` | unset | `1` loads both suites immediately at shell startup. |
| `ZDX_TELEMETRY` | unset | `1` records each timed command's suite, name, duration, exit status and UTC time in `~/.config/zdx/telemetry.json`, except `sys-telemetry` itself. Records stay on this host. |

---

## System suite (`sys-menu`)

Use `sys-menu` to inspect the host, manage services and processes, review
updates and clean up old files. All 25 commands are listed in the
[System contract](sys-menu.md#public-command-surface). The menu opens even when
optional tools are missing. An unknown command or option returns `2`.

### Inspection

- **Show System Info (`sys-info`)** reports the OS, kernel, architecture,
  memory, swap, CPU, disks, uptime, tool versions and package counts. Missing
  observations remain unavailable. On macOS the main disk is the Data volume and
  the kernel supplies the available-memory estimate. ZDX skips world-writable
  tools, Windows executables on WSL's appended path and macOS Git or Python
  placeholders when the Command Line Tools are absent.
- **Run Health Check (`sys-health`)** checks disk and inode use, memory, swap,
  zombie processes, service failures and platform-specific signals. The OOM
  count covers completed victims in the available kernel log. Unsupported checks
  are marked unavailable or inapplicable. On macOS only stopped launchd jobs
  with a positive last exit status count as failed. Signal exits are advisory.
  Set `SYS_HEALTH_INCLUDE_APPLE_JOBS=1` to include `com.apple.*` jobs. **Read
  the verdict.** The command returns `0` even when it finds problems.
- **Review WSL Configuration (`sys-wsl`)** inspects `/etc/wsl.conf`,
  `%UserProfile%\.wslconfig`, networking, DrvFs metadata, systemd, interop and
  memory limits. It reports settings and possible remedies without applying
  them. For example, if the default route uses MTU 1500 alongside a tunnel,
  measure the path MTU before changing anything. The report also describes
  manual disk compaction. ZDX never runs it. It parses both files as data and
  withholds credential-like values. With interop disabled it skips Windows
  profile queries. Outside WSL it returns `1`.
- **Measure Startup Time (`sys-startup`)** times ten interactive Zsh startups in
  milliseconds. If readable, `$ZDOTDIR/.zshrc` or the default `~/.zshrc` is also
  profiled in a separate Zsh process and checked for slow startup patterns.
  **Startup files run normally** and can have external effects. An interruption
  stops the series with status `130` or `143`.
- **Browse Command History (`sys-telemetry`)** opens a menu for the dashboard,
  browser and clear action. Use `--dashboard` or `--browse` to open a view
  directly. Recording is [opt-in](#completion-and-settings). The views skip
  malformed and incomplete records, show readable durations and keep raw JSON
  out of the preview. They refuse a history file above 5 MiB. Set
  `SYS_TELEMETRY_MAX_READ_BYTES` to change that limit, up to `134217728` bytes.
  A failed write warns once per shell and preserves the
  command's status. Before clearing history, review the path with
  `sys-telemetry --clear --dry-run`. Unattended clearing requires `--yes`.

If a telemetry warning persists after an interrupted shell, check for a leftover
`~/.config/zdx/.telemetry.lock`. Remove that empty directory manually only after
confirming no writer or clear operation is active. ZDX cannot tell whether
another writer's lock is stale.

`sys-info --json` and `sys-wsl --json` each write one JSON document to stdout
and require jq. The schemas are `zdx.sys-info.v1` and `zdx.sys-wsl.v1`. Unknown
values are `null`. `sys-info` reports `uptime_seconds`. Off WSL,
`sys-wsl --json` returns `1` with
`{"schema":"zdx.sys-wsl.v1","applicable":false,"reason":"not a WSL host"}`.

```zsh
sys-info --json | jq '.memory.available_bytes'
sys-wsl --json | jq -r '.findings[]?.id'
```

ZDX limits how long diagnostic and discovery probes can run. GNU timeout targets
the process group, but a detached child can survive. Once a package or cleanup
transaction starts changing state, ZDX lets it report its result. See the
[diagnostic contracts](sys-menu.md#diagnostics) for platform details.

### Services and Processes

Start by listing the resources you can see. Each command writes six
tab-separated fields per row to stdout.

```zsh
sys-processes --list
sys-ports --list
sys-services --list
```

| Browser | Fields in order | Keys after selecting a row |
| --- | --- | --- |
| **Manage Processes** (`sys-processes`) | `process`, PID, UID, CPU, memory, command | Ctrl-T requests SIGTERM and Ctrl-K requests SIGKILL. |
| **Resolve Locked Ports** (`sys-ports`) | `port`, protocol, port number, address, PID, command | Ctrl-T requests SIGTERM and Ctrl-K requests SIGKILL for the owner. |
| **Manage Services** (`sys-services`) | `service`, backend, identifier, state, detail, description | Ctrl-S starts, Ctrl-X stops, Ctrl-R restarts, Ctrl-E enables and Ctrl-D disables. |

Run a browser without `--list` to select a row. Enter inspects the resource and
Esc cancels. Action keys return the selection to Zsh for confirmation. They
never execute a command inside fzf.

- **Processes.** The list is sorted by CPU usage. `--terminate PID` requests
  SIGTERM. Adding `--force` selects SIGKILL. ZDX protects PID 1, the current
  shell and its parent. It rechecks the process identity before signaling, so a
  replacement that reuses the PID fails validation.
- **Ports.** Use `--kill-port PORT` or `--kill port:PORT`. An unqualified number
  or a `pid:` target after `--kill` returns `2`. Add `--protocol tcp` or
  `--protocol udp` in either letter case to narrow the match. Without that
  option both protocols match. ZDX requires exactly one visible owner and
  rechecks it before signaling. Linux prefers `ss`, which can report a hidden
  owner as `-` and let ZDX refuse the operation. Non-root `lsof`, used on macOS
  and as the Linux fallback, can omit other users' sockets entirely.
- **Services.** `--show ID` is read-only. `--start`, `--stop`, `--restart`,
  `--enable` and `--disable` require an exact service identifier. Use the ID
  that `--list` prints: a systemd unit with its suffix, such as `ssh.service`,
  or a launchd label. On macOS, launchd actions target your `gui/<uid>` or
  `user/<uid>` domain. Stopping a job sends SIGTERM and leaves the job loaded.
  Its `KeepAlive` policy may restart it.

For an approved operation on another user's process or a systemd service, ZDX
checks the target, authenticates with `sudo -v` and checks the target again.
Only the final `kill` or `systemctl` action uses `sudo -n`. ZDX runs the `sudo`
program selected by `PATH` and shows the exact command first. Passing `--yes`
skips only ZDX's confirmation and leaves identity and privilege checks in place.
See the [resource contract](sys-menu.md#resources).

### System Updates

Start with `update-system --dry-run` to see which steps apply. A dry run lists
the plan and gives detailed previews for APT, Snap, Homebrew and applicable
steps marked `remote code`. It installs nothing. Use the second command below to
compare the narrower plan.
[Review the limits of `--safe-only`](#steps-that-run-remote-code) before using
it.

```zsh
update-system --dry-run
update-system --safe-only --dry-run
```

#### One plan, one confirmation

- Run `update-system` without `--dry-run` to review and authorize the plan. ZDX
  considers APT, the native package backend, Snap, Homebrew, Starship, fzf,
  Google Cloud SDK, AWS CLI, uv, pipx, Node.js, Rust, Oh My Zsh and Zsh plugins
  in that order. It omits inapplicable entries. The separate AWS CLI step never
  runs in this plan.
- Choosing **Yes** or passing `--yes` authorizes all listed steps. ZDX adds no
  steps after confirmation. Each step still checks ownership, origin and
  targets. Package lists are snapshots. Package managers resolve the final
  transactions when they run.
- Declining returns `0`. A live run without a terminal needs `--yes` or returns
  `1`. A second live run for the same user fails immediately if the lock is
  held. A dry run takes no execution lock.
- By default, the run continues past a failed step. A completed run with both
  successes and failures reports partial failure. If every step fails, it
  reports failure. Both return `1` and show retry commands where available.
- `--fail-fast` stops on the first failure. Interruptions stop the run and
  preserve status `130` or `143`. Both early exits mark later steps `not run`
  and omit the usual retry hints.
- `--verbose` shows additional policy details, full APT invocations during
  execution and eligible tool output without redaction.

See
[Aggregate plan and authorization](sys-menu.md#aggregate-plan-and-authorization)
and [Aggregate output](sys-menu.md#aggregate-output).

#### What needs sudo

| Step | Privilege |
| :--- | :--- |
| APT, including repository signing-key renewal | sudo |
| DNF, Pacman, Zypper, APK and Snap | sudo |
| macOS `softwareupdate` | sudo when installing updates |
| Homebrew | Runs as you. A macOS cask may need sudo. |
| Other updaters | Run as you. |

When the plan needs elevation, ZDX reuses a valid sudo timestamp or announces
one `sudo -v` authentication attempt after authorization. Later ZDX operations
use `sudo -n`, which fails if a prompt would be required. Interrupting
authentication stops the plan before the first step. If authentication fails,
privileged steps fail but unprivileged steps can still run under the normal
continuation policy. If timestamp refresh fails, ZDX warns that a long step
could lose authorization. See
[Privilege and the sudo timestamp](sys-menu.md#privilege-and-the-sudo-timestamp).

#### Package managers

APT follows the same policy in `update-system` and `update-apt`.

- **Locks and package state.** APT tries once with zero lock wait. ZDX never
  deletes locks or attempts a dpkg repair. A pending dpkg journal or a failed
  `dpkg --audit` stops the step. ZDX can request that a verified automatic
  `unattended-upgrade` stop with one SIGTERM. Set `SYS_APT_AUTOMATIC_TAKEOVER=0`
  to disable that request.
- **Configuration files.** APT uses dpkg's default choice for a changed
  configuration file and keeps the installed copy when there is no default.
- **Environment.** Shell proxy variables and `APT_CONFIG` do not reach APT.
  Configure any required proxy in root-owned APT configuration.
- **Phased updates.** Ubuntu's rollout applies unless you pass
  `--include-phased-updates`.
- **Signing keys.** ZDX can renew dedicated keyrings for GitHub CLI, Google
  Cloud SDK, Charm, Docker, HashiCorp, Microsoft, NodeSource and Google Chrome.
  The dry run names locally detected expired keyrings. Missing or replaced keys
  may become known only during a live refresh. ZDX fetches supported keys over
  HTTPS and verifies the repository with APT. If another program changes a
  renewed keyring, ZDX preserves that change and reports where to find the old
  copy. Unsupported cases receive manual guidance. Set `SYS_APT_KEY_RENEWAL=0`
  for guidance only.
- **Reboots.** ZDX reports a pending reboot and leaves it to you.

DNF, Pacman, Zypper and APK run without prompts. ZDX limits lock waits and
network retries where the backend supports it. DNF4 keeps one network retry.
DNF5, Pacman and Zypper retain their own retry behavior. Configure a DNF5 proxy
in root-owned DNF configuration. When Zypper updates itself, ZDX asks you to
run the update again for the remaining patches.

These package managers, Snap and `softwareupdate` run as root. ZDX uses one
only if root owns the program and its directories and nobody else can write to
them. Otherwise the step is blocked.

Homebrew uses `brew upgrade --no-ask`, which needs Homebrew 6.0.0 or newer.
`update-brew` updates Homebrew first. A macOS cask that needs a password fails
instead of prompting mid-run. macOS `softwareupdate` installs only updates that
need no restart. Review skipped updates in System Settings. ZDX lets an active
package transaction finish.

See the contracts for [APT](sys-menu.md#apt),
[signing-key renewal](sys-menu.md#apt-signing-key-renewal),
[native backends](sys-menu.md#native-package-backends),
[Homebrew](sys-menu.md#homebrew) and
[macOS software updates](sys-menu.md#macos-software-updates).

#### Update settings

| Variable | Default | Effect |
| :--- | :--- | :--- |
| `SYS_APT_AUTOMATIC_TAKEOVER` | `1` | `0` disables the request to stop an automatic `unattended-upgrade`. |
| `SYS_APT_KEY_RENEWAL` | `1` | `0` disables signing-key renewal and retains manual guidance. |
| `SYS_COMMAND_CAPTURE_MAX_BYTES` | `262144` | Limits each step's privately captured output to between `4096` and `16777216` bytes. |

The two APT settings accept only `0` or `1`. Any other value, also an empty
one, stops the update with status `2` before APT runs.

### Developer Tools

#### Steps that run remote code

**`--safe-only` still allows downloads and software installation.** It removes
steps marked `remote code` from the aggregate. Package managers and the gcloud,
uv, pipx, Node.js and Rust updaters can still download and run software. For
example, Homebrew can upgrade its copies of Starship, fzf and AWS CLI.
`--include-remote-code` selects the default and cannot be combined with
`--safe-only`.

Five individual commands have the `remote-code` classification. Review them
separately with `--dry-run`. The aggregate warns about the applicable steps in
this group before you authorize it.

| Command | Source | Separate step in `update-system` |
| :--- | :--- | :--- |
| `update-fzf` | The Git checkout for the active fzf and the binary for its release | Only for a Git installation |
| `update-omz` | The Oh My Zsh checkout | When applicable |
| `update-zsh-plugins` | Git-installed plugins and themes under the Oh My Zsh custom directory | When applicable |
| `update-starship` | `cargo install --locked starship` or the Homebrew formula | Only for a Cargo installation |
| `update-awscli` | The Homebrew formula for AWS CLI | Never |

Git steps show the origin, current commit and effective fetch URL if a Git rule
redirects it. A change to the reviewed URLs stops the update. Pulls are
fast-forward only with credential prompts disabled. The checkout must be yours
and below your home directory, with no links below that boundary. ZDX skips the
verified plugin link to its own active checkout.

ZDX skips the fzf installer and Oh My Zsh's `tools/upgrade.sh`. It looks up the
release checksum, verifies the fzf binary and regenerates `~/.fzf.zsh` offline.
The direct AWS CLI updater skips a missing installation, delegates a Snap
installation to `update-snap` and blocks unsupported installations with manual
guidance.

See [Git-owned updates](sys-menu.md#git-owned-updates),
[AWS CLI and Starship](sys-menu.md#aws-cli-and-starship) and
[Owner discovery](sys-menu.md#owner-discovery).

#### Single updaters

| Command | What it runs | Options besides help |
| :--- | :--- | :--- |
| `update-apt` | Index refresh, full upgrade and autoremove | `--dry-run`, `--yes`, `--verbose`, `--include-phased-updates` |
| `update-snap` | `snap refresh` | `--dry-run`, `--yes` |
| `update-brew` | Homebrew update, upgrade, autoremove and cleanup | `--dry-run`, `--yes` |
| `update-awscli`, `update-starship`, `update-fzf`, `update-omz`, `update-zsh-plugins` | See [Steps that run remote code](#steps-that-run-remote-code) | `--dry-run`, `--yes` |
| `update-gcloud` | `gcloud components update --quiet` for an SDK that manages its own components | None |
| `update-node` | Current Node.js LTS through fnm or an nvm already loaded in your shell | None |
| `update-pipx` | `pipx upgrade-all` | None |
| `update-rust` | `rustup update` | None |
| `update-uv-system` | `uv self update` for a uv from its standalone installer, or the Homebrew formula when Homebrew owns the active uv | None |

**The last five commands start immediately.** They have no dry run or
confirmation. They skip a missing tool and return `0`. For commands that offer a
preview, `--dry-run` never applies the plan. A live run asks for approval unless
you pass `--yes`.

Each installation has one owner in the aggregate. Homebrew handles its own
installations of Starship, fzf, uv, AWS CLI and Google Cloud SDK. APT handles
its own SDK installation. ZDX skips a uv from another installer, such as pacman,
pipx or Cargo: update it with that tool. If uv's own `uv-receipt.json` is
unreadable or incomplete, ZDX names the file and does not update uv. On WSL the
tool steps ignore Windows programs on `PATH`. An inapplicable command such as
`update-apt` on macOS or `update-snap` without a running snapd returns `1` when
called directly. See
[One updater per installation](sys-menu.md#one-updater-per-installation) and the
[platform command matrix](sys-menu.md#platform-command-matrix).

If `update-node` installs a runtime but cannot activate it or make it the
default, it keeps the installation, prints the command that finishes the job and
returns `1`. With nvm, a new default without global npm packages receives the
previous default's packages at the same versions. The previous runtime stays
installed until it qualifies for [cleanup](sys-menu.md#cleanup-and-user-state).
See [Node.js](sys-menu.md#nodejs).

### Destructive Maintenance

Preview the targets before choosing a mode. All four examples leave them in
place.

```zsh
clean-system --quick --dry-run
clean-system --deep --dry-run
clean-journal --dry-run
clean-snaps --dry-run
```

- **Quick cleanup** covers common package and language caches, including the
  Cargo registry cache, unused pre-commit hook environments, superseded tool
  versions, the systemd journal where available, the Linux thumbnail cache and
  `~/.cache/tmp`.
- **Deep cleanup** adds slower Homebrew cleanup, rustup downloads and the Go
  module cache. Homebrew removes caches with `cleanup --prune=all`. Dependency
  removal belongs to `update-brew`.
- **Journal cleanup** removes systemd journal entries older than three days.
- **Snap cleanup** lists disabled Snap revisions individually for review.

Without `--quick` or `--deep`, `clean-system` asks for a mode on a terminal and
returns `2` otherwise. To proceed after a dry run, omit `--dry-run` and review
the new plan before confirming. The plan identifies steps that need sudo.
Unattended removal requires `--yes`. Declining makes no changes. A failed prompt
returns an error.

ZDX executes only the approved targets and rechecks them before removal. It
discovers caches from your tool configuration and environment. It skips unsafe
directories, uv or Go caches missing their layout markers, and cache roots that
contain the suite or your current repository. It leaves shared `/tmp` content
and Docker resources alone. If a directory is replaced after confirmation, that
step fails and the replacement stays intact.

The `Cleanup Summary` reports each outcome. A step marked `current` had nothing
to clean. If APT is busy, its cache step fails with APT's diagnostic and other
steps can continue. Partial failures return a nonzero status and include retry
guidance. Interrupting cleanup stops later steps.

**Older tool versions.** The plan lists eligible Codex, Cursor Agent and Claude
CLI releases, AWS CLI v2 bundles left by the bundled updater, and nvm runtimes
older than the default on the same major line. ZDX protects active and newer
versions, the previous CLI release, versions used by running programs and locked
Claude sessions. An incomplete process inventory protects all older versions,
and unreadable installer locks protect every Claude version.
ZDX rechecks each removal and stops if you interrupt the inventory.

For nvm, aliases, project pins, the current `PATH` and active `node`, and global
packages that are missing from the default or unreadable can protect an older
runtime. ZDX also checks nested aliases. It keeps runtimes when it cannot read
the complete alias inventory or the default has no working `node` of its own. Set
`ZDX_VERBOSE=1` to see why a candidate stays.

ZDX looks for `.nvmrc`, `.node-version` and `node` entries in `package.json`
under `<platform>/<identity>/<repo>` below `WS_BASE_DIR`, which defaults to
`~/workspaces`. For example, it checks `~/workspaces/github/me/app`. Set
`WS_BASE_DIR` in `config.zsh` if your checkouts live elsewhere. An unreadable,
binary or oversized pin file, or a directory of yours there that ZDX cannot
open or reach, protects all older runtimes on that line. If a different terminal
still points to a removed runtime, run `nvm use default` there.

**Disabled Snap revisions.** After authentication, ZDX checks each selected name
and revision again immediately before removal. Only the validated `snap remove`
runs with non-interactive sudo. Changed targets are refused and the command
returns `1`. The report distinguishes failed removals, refused targets and
targets never reached. `clean-journal` without an active systemd journal and
`clean-snaps` without Snap or a running snapd both report that they do not apply
and return `1`.

See [Cleanup and user state](sys-menu.md#cleanup-and-user-state) for the full
list of paths and safeguards.

---

## Developer suite (`dev-menu`)

Run Developer commands from the project root. The current directory determines
which files ZDX inspects, which environment it uses and where cleanup starts.
The [Developer contract](dev-menu.md#public-command-surface) lists all 26 commands.

```zsh
dev-menu                               # browse all 26 commands
dev-menu --multi                       # mark independent checks with Tab
dev-menu dev-clean-all --dry-run       # review the cleanup plan
dev-check-health --help                # show a command's options
```

> [!WARNING]
> Run checks only in a trusted checkout. Tests, plugins and project tools can
> execute code with your permissions. **Run All Checks** starts immediately.
> Configured hooks can install their own environments and rewrite files.

Use `-h` or `--help` alone. ZDX checks its own arguments before looking for
tools or contacting a service. Invalid suite options return `2`. Tools such
as pytest and TFLint validate the arguments ZDX forwards to them.

`dev-menu --multi` (or `-m`) offers health and outdated checks, Ruff lint,
ShellCheck, Markdownlint, TFLint, pytest, pip-audit and Bandit. It runs the
marked tasks in order, continues after a failed task and shows a `Task Summary`.
An interruption (`130` or `143`) stops the batch. Later tasks appear as
`not run`.

### Inspection

**Inspect Python Project Health (`dev-check-health`)** checks project metadata,
the virtual environment, Python version constraints, lockfile freshness,
installed hooks, tools and PyPI connectivity. It distinguishes DNS, connection
and stalled transfer failures and suggests what to check on your platform.

- If the project has no `pyproject.toml`, `.venv`, `uv.lock`, `.python-version`
  or discovered Python source, the check returns `0` without contacting PyPI.
  With any of those markers, a diagnostic issue returns `1`.
- The informational `Project markers` section lists root-level `dbt_project.yml`,
  `dags/`, `.sqlfluff`, `Chart.yaml`, `kustomization.yaml`, `Dockerfile`,
  `*.tf`, `*.tf.json`, `*.tofu` and `*.tofu.json` inputs. For dbt it also
  checks for `sqlfluff-lint` and `dbt-parse` hooks. These notes do not affect
  the result.

**List Outdated Dependencies (`dev-check-outdated`)** writes matching
`uv pip list --outdated` rows to stdout. It checks direct dependencies in
`project.dependencies`, `dependency-groups` and `project.optional-dependencies`
against `.venv/bin/python` with `UV_SYSTEM_PYTHON=0`. Use `--report` on either
inspection command to save a private, timestamped Markdown report.

ZDX uses Python 3.11 or newer with `tomllib` to parse project metadata. It
tries `python3`, then `python3.15` through `python3.11`, a Python found by uv
and the project's validated `.venv`. An older default `python3` can stay.
The limits are 2 MiB for `pyproject.toml` and 1,000 direct dependencies across
all groups. See [Metadata interpreter](dev-menu.md#metadata-interpreter) for
platform-specific checks and installation advice.

### Quality Gates

**Run All Checks (`dev-run-all-checks`)** runs the applicable checks, including
tests and configured pre-commit hooks, without a separate plan or prompt.
A failing step shows a short, filtered tail of the tool's output. The
`Check Results` table distinguishes passed, failed and skipped checks.
`--verbose` streams full output live, which may include secrets. Projects
with only `package.json` or `Cargo.toml` need their own JavaScript or Rust
checks.

| Menu action | Command | What to expect |
| --- | --- | --- |
| Check Types | `dev-check-types` | Runs each declared checker, `ty` or `pyright`. A regular, non-symlink `pyrightconfig.json` also selects Pyright. If neither is configured, the direct command looks for an installed checker. It takes no arguments. |
| Lint With Ruff | `dev-run-ruff` | Checks the supplied files as given, or the current directory if the project has `.py` files. It rejects write options, overrides project `fix` and `fix-only` settings and clears `RUFF_OUTPUT_FILE`. |
| Lint Shell Scripts | `dev-run-shellcheck` | Runs ShellCheck on `.sh` and `.bash` files and `zsh -n` on `.zsh` files. |
| Lint Markdown | `dev-run-markdownlint` | Checks Markdown by default. `--fix` rewrites files in place. |
| Lint Terraform | `dev-run-tflint` | Recursively checks `.tf` and `.tf.json`. It warns about OpenTofu `.tofu` and `.tofu.json` files, which TFLint skips. |
| Format With Ruff | `dev-run-ruff-format` | Formats files in place by default. |
| Run Pre-commit Hooks | `dev-run-hooks` | Uses the project's installed pre-commit runner. An explicit selection replaces the default `--all-files`. Hooks can rewrite files. |

`dev-run-tflint --init` can download plugins. Review the configuration ZDX
shows before confirming. A forwarded `--config` or `-c` takes precedence over
`TFLINT_CONFIG_FILE` and the default files. ZDX checks that the selection
and file contents still match before initialization. The recursive lint
then uses the original arguments. `--yes` is valid only with `--init`.

Bandit, ShellCheck and Markdownlint exclude generated trees, dependencies,
nested repositories and project-local ZDX state from discovery. Each inventory
can include up to 512 files, processed in batches of at most 64. An unreadable
directory produces a warning. Other discovery errors stop the check.

Declared Python quality tools must be installed in the project's `.venv`.
For an undeclared tool ZDX can use an installed executable, then `uvx`.
Markdownlint tries `node_modules/.bin`, an installed executable, then `npx`.
On WSL it skips a Windows launcher in either place.
The `uvx` and `npx` fallbacks can download and run code from a package index.
They require both the runner and an explicit `DEV_ALLOW_EPHEMERAL=1`.
See [Remote-code policy](dev-menu.md#remote-code-policy).

### Tests

- **Run Tests (`dev-run-tests`)** runs the project's pytest and forwards
  pytest arguments unchanged.
- **Run Tests With Coverage (`dev-run-coverage`)** requires `pytest-cov` or
  `coverage` in the same environment. Use `--html` to generate an HTML report
  and `--fail-under=N` to set a threshold from 0 to 100 in place of the
  configured one. If `coverage run` is interrupted, ZDX skips the reports and
  leaves an existing `htmlcov/` intact.

Both commands use the project's `.venv`. Neither installs missing packages.
Explicit pytest arguments bypass ZDX's test discovery and preserve pytest's
status `5` when it collects no tests. Without pytest arguments, ZDX returns success if it finds no tests.
A batch or aggregate counts that outcome as skipped for **Run Tests**.

ZDX looks first for `pytest.toml`, `.pytest.toml`, `pytest.ini` and
`.pytest.ini`, in that order. If none is present, it
checks `pyproject.toml`, `tox.ini` and `setup.cfg` in order for pytest settings.
Each file inspected must be readable, regular, at most 2 MiB and free of
symlinks. ZDX selects dedicated files by presence and parses shared files
through the first one with pytest settings. Without a Python 3.11+ metadata
interpreter, ZDX checks all shared files for safety and looks for
`test_*.py`, `*_test.py` or `conftest.py`. See [Tests](dev-menu.md#tests) for the fallback rules.

### Security

**Audit Dependencies (`dev-run-audit`)** checks packages installed in `.venv`.
It requires `pip_audit` to be importable through `.venv/bin/python` in isolated
mode. A global executable or ephemeral runner would inspect a different
environment. `--fix` asks before upgrading packages, then checks that the
project, environment and interpreter still match what you authorized.
`--yes` is valid only with `--fix`. Status `1` means that pip-audit found
vulnerabilities or could not finish, for example without network access. Read
its report before you use `--fix`.

**Scan Code With Bandit (`dev-run-bandit`)** checks Python source for insecure
patterns. `--high-only` selects high severity and high confidence. Bandit
uses the Python quality tool rules above.

### Dependencies and Tools

Start with a preview where available. Each invocation builds a fresh plan.
A preview can contact upstream services and create private temporary files.
ZDX leaves project files unchanged during the preview. `--yes` (or `-y`)
authorizes a command that would otherwise ask. ZDX still checks the inputs.

```zsh
dev-update-deps --dry-run --patch-only
dev-update-precommit --dry-run
dev-update-actions --dry-run
dev-update-python --dry-run
```

#### Update Project Dependencies (`dev-update-deps`)

Review the proposed changes to simple `>=` requirements in `pyproject.toml`.
Choose at most one of `--major-only`, `--minor-only` or `--patch-only`.
ZDX preserves comments, unrelated metadata, compound constraints, environment
markers and newer minimum versions. The summary distinguishes current
packages from skipped ones. A failed package query makes the preview fail.
If ZDX cannot plan one package's requirements, it changes none.

The plan compares private copies of the original and candidate, even outside
a Git checkout. It hides lines that may contain credentials. After confirmation
ZDX backs up the original, publishes the candidate, requests lock updates
only for the changed packages and syncs the environment. `--verbose` streams
tool output.

#### Update Lockfile and Environment (`dev-update-lock`)

This command starts `uv lock --upgrade` and then `uv sync --all-groups`
**without a prompt or dry run**. It can download, build and install packages.
It leaves `pyproject.toml` unchanged. The result lists changed locked versions
when ZDX can compare them. Otherwise it reports whether the commands completed.

#### Update Pre-commit Hooks (`dev-update-precommit`)

Review the configuration and project fingerprints, the upstream sources and
the risk of file rewrites before authorizing the update. A preview needs
an installed project runner, a trusted metadata interpreter and `sha256sum`
or `shasum`. It can query hook repositories through that runner. ZDX uses
a private cache and skips lock, sync, hook installation, hook execution and
publication during the preview.

After authorization ZDX can update the pre-commit requirement, sync the
environment and prepare `autoupdate --freeze` against a private configuration.
It keeps existing pins when a proposal is older, incomparable or moves a tag.
ZDX validates the candidate and installs all planned hook environments,
including those for `commit-msg` and `pre-push`, before publishing. It then
reinstalls Git hooks and runs the applicable file-stage hooks on all files.

A failed query or incompatible hook can leave usable proposals for other
repositories. Status `1` can mean that validated revisions were saved but
the update was incomplete or hooks reported findings. Review the summary
and the working tree before retrying. ZDX preserves a concurrent configuration
edit and keeps the original for comparison.

#### Update GitHub Actions (`dev-update-actions`)

ZDX inspects `*.yml` and `*.yaml` directly under `.github/workflows` and
`action.yml` or `action.yaml` anywhere under `.github/actions`. Run this
command directly for a project with only composite actions. It also recognizes
reusable workflow references. Local and `docker://` actions are skipped.

- ZDX queries stable tags over HTTPS without a Git credential prompt. It
  pins eligible `uses:` references to a commit SHA and adds the version in a
  comment. Review each proposed change before confirming, especially for
  complex YAML. No action code runs during the update.
- Versioned references stay within their current major unless you pass
  `--major`. A branch such as `@main` has no current major and can be pinned
  to the newest eligible stable release. A SHA's version comes from a
  matching tag or verified version comment.
- With an authenticated `gh`, ZDX normally holds back releases younger than
  seven days. Without it, ZDX reports that it skipped the age check. A failed
  tag or required age lookup leaves that action alone and returns `1` even
  if other actions were updated.
- ZDX backs up each changed file. When installed, `actionlint` checks workflows
  and `zizmor --offline` checks workflows and composite actions. A validator
  that passed before and fails after the update triggers rollback of the
  changes. Pre-existing failures leave the updates in place with status `1`.

See [GitHub Actions updates](dev-menu.md#github-actions-updates) for selection,
validation and recovery details.

#### Update Python Runtime (`dev-update-python`)

This command upgrades the **user-wide uv-managed CPython installation** for
the minor selected by the project's `.venv`. Other projects may share that
runtime. It requires `pyproject.toml`, `uv.lock` and an environment whose
`pyvenv.cfg` explicitly identifies CPython, as uv and virtualenv do. An exact
version pin, multiple pins or a conflict with the environment stops planning.

Review `uv python install --upgrade X.Y` before confirming. ZDX leaves
`.venv` in place and reports the version its metadata records after uv runs.
That version can stay unchanged. Run this command separately from
`dev-update-all`.

#### Inspect Terraform Installation and Inspect TFLint Installation

`dev-update-terraform` identifies tfenv, Homebrew or APT ownership when
it can verify the active executable. `dev-update-tflint` checks for Homebrew
ownership. Both commands are read-only. They identify the owning Homebrew installation
even when another `brew` comes first on `PATH`. A manual Terraform installation
gets an update procedure. An unverified TFLint installation gets verification
instructions and a failure status.

#### Recovering from a failed update

If publication cannot be verified or the next lock fails or is interrupted,
`dev-update-deps` and `dev-update-precommit` try to restore the original
`pyproject.toml` and its mode. They refuse to overwrite another program's
edit. A later sync failure leaves the new metadata and lockfile in place
and can leave the environment partly updated.

Two updates can share a backup directory. If one prunes the other's backup,
the affected update can still recover from its private original. If recovery
fails and the backup is missing or changed, ZDX prints the path to the
retained original. Compare it with the live file before restoring anything.
Remove the private copy once you resolve the conflict. Hook rewrites, package
installations and changes made by external tools may need separate recovery.
See [Update transactions](dev-menu.md#update-transactions-and-aggregate-authorization).

### Destructive Maintenance

Preview cleanup from the project root and check every listed path. ZDX can
clean its own checkout. It refuses `/`, your home directory, its ancestors
and a project root whose final component is a symlink.

```zsh
dev-clean-junk --dry-run             # list matching Windows and macOS files
dev-clean-all --dry-run --keep-build # preview while preserving build output
dev-update-all --dry-run             # preview eligible maintenance steps
```

**Clean Python Artifacts (`dev-clean-py`)** selects `__pycache__/`,
`.pytest_cache/`, `.mypy_cache/`, `.ruff_cache/`, `*.egg-info/`,
`.ipynb_checkpoints/`, `*.pyc` and `*.pyo`. At the project root it also selects
`.coverage`, `.coverage.*`, `htmlcov/`, `build/` and `dist/`. It keeps
`.hypothesis/`. A root `dbt_project.yml` adds dbt's root `target/` and
`dbt_packages/`, plus `logs/dbt.log` and `logs/dbt.log.*`.

**Clean Terraform Artifacts (`dev-clean-terraform`)** selects `.terraform/`,
`*.tfplan`, `crash.log`, `crash.*.log` and `*.tfstate.backup`, even after the
last Terraform source file is gone. It preserves `.terraform.lock.hcl`.

> [!WARNING]
> Artifact discovery skips nested worktrees, but deleting `.terraform/` or a
> dbt project's root `dbt_packages/` can also remove Git clones inside those
> caches. Check those clones for local changes before confirming.

**Clean Junk Files (`dev-clean-junk`)** searches regular files, including
**tracked files in nested worktrees at any depth**. It skips Git metadata,
dependency trees and protected state. The matching rules depend on the filename.

| Filename | Match |
| --- | --- |
| `*:Zone.Identifier` and `.DS_Store` | Exact letter case. The Windows sidecar needs the colon. |
| `._*` | Only files with the AppleDouble signature `00 05 16 07` |
| `Thumbs.db`, `ehthumbs.db`, `ehthumbs_vista.db` and `desktop.ini` | Any letter case |

**Clean Project Artifacts (`dev-clean-all`)** combines all three categories
in one plan and adds a root Cargo `target/` when `Cargo.toml` or
`target/CACHEDIR.TAG` identifies Cargo output. A selected directory covers
its contents once. Use `--keep-build` with `dev-clean-py` or `dev-clean-all`
to preserve root `build/`, `dist/` and `target/`, including junk inside them.

#### Reviewing and confirming cleanup

Every cleanup command offers `--dry-run`. Run the command again without that
flag to review the new plan and confirm. A plan from an earlier run grants
no authorization. Non-interactive cleanup requires `--yes`, which skips
the prompt and retains the safety checks.

- ZDX protects DuckDB data, configured backup and report directories, their
  contents and any directory that contains them. An incomplete check for
  protected data keeps the entire directory. These checks extend beyond the
  artifact discovery depth and repeat before removal.
- The plan records each target's type and identity, the root and all
  intermediate directories. A changed directory blocks removal below it. A
  repository created there after the plan blocks everything but OS junk. dbt
  and Cargo output needs its project marker until it is removed.
  A plan that exceeds the target limit stops before confirmation.
- Results follow plan order. An interruption returns `130` or `143` and marks
  the remaining targets as `not run`. See the
  [cleanup safety model](dev-menu.md#safety-model-for-cleanup) for exclusions
  and limits.

#### Run Full Maintenance (`dev-update-all`)

A preview runs only the applicable dependency, pre-commit, GitHub Actions
and cleanup previews. It skips host upgrades, lockfile refresh, hook
execution and Terraform or TFLint inspection. It may contact PyPI and
upstream repositories.

A real run shows the applicable steps before asking for authorization.
When `pyproject.toml` exists, ZDX checks PyPI reachability once before this
prompt and shares the result for that run. Declining starts no maintenance
step. Review the pre-commit configuration path and hash if the plan includes
hooks. They can install code and rewrite files.

| Step | When it applies |
| --- | --- |
| Update host uv through `sys-menu update-uv-system` | Always included. The Python runtime upgrade is separate. |
| Update dependency requirements | `pyproject.toml` exists |
| Refresh the lockfile and sync | `uv.lock` exists. The command also needs `pyproject.toml`. |
| Update pre-commit | Both `pyproject.toml` and `.pre-commit-config.yaml` exist. A change to the reviewed hook configuration blocks this step. |
| Update GitHub Actions | `.github/workflows` exists |
| Inspect Terraform and TFLint ownership | Each installed tool gets its own step |
| Clean project artifacts, including OS junk | Always included. If targets exist, interactive cleanup asks again after showing the exact paths. |

The first confirmation authorizes the included updates. `--yes` covers
that decision and the later cleanup prompt. Each step checks its own tools.
An unavailable PyPI prevents dependency queries, while lockfile and hook
updates still try their own backends and caches. Inconsistent dependency
metadata blocks hook updates unless a lockfile refresh resolves the problem.

The `Maintenance Summary` lists results and commands for retrying failed
steps. Independent steps can continue after a failure. An interruption stops
later work. Use `--verbose` or `-v` to stream tool output.

### Configuration

Set Developer options in `~/.config/zdx/config.zsh` and start a new shell.

| Variable | Default | Effect |
| --- | --- | --- |
| `DEV_ALLOW_EPHEMERAL` | `0` | Use `1` to allow `uvx` and `npx` as fallback runners. Only `0` and `1` are valid. |
| `DEV_BACKUP_DIR` | `.dev-suite-backups` | Backups of `pyproject.toml`, workflows and composite action files |
| `DEV_REPORT_DIR` | `dev-suite-reports` | Destination for `--report` |
| `DEV_BACKUP_RETENTION` | `5` | Backups per source file, from 1 to 100 |
| `DEV_CLEAN_DEPTH` | `12` | Artifact discovery depth, from 1 to 64. Junk discovery has no depth limit. |
| `DEV_CLEAN_MAX_TARGETS` | `10000` | Cleanup target limit, from 1 to 50000 |
| `DEV_SCAN_DEPTH` | `3` | Menu stack detection depth, from 1 to 32. Gate discovery and file inventories use 32 levels. |
| `DEV_PYPI_TIMEOUT` | `15` | Seconds per query, from 1 to 300. Also sets the Git HTTP stall window for hook updates. |
| `DEV_PYPI_RETRIES` | `2` | Retries per PyPI query, from 0 to 10 |
| `DEV_PYPI_JOBS` | `8` | Concurrent PyPI requests, from 1 to 32 |
| `DEV_ACTIONS_COOLDOWN_DAYS` | `7` | Release cooldown with authenticated `gh`, from 0 to 90 days. Zero disables it. |
| `DEV_ACTIONS_TIMEOUT` | `30` | Seconds per GitHub tag or age query, from 1 to 300 |
| `DEV_SUITE_DEBUG` | `0` | Use `1` for additional diagnostics on stderr |

#### Backups, reports and temporary files

Choose dedicated directories below the project or your home. Empty paths,
`..` components and symlinked state paths are refused. State directories use
mode `700` and backup and report files use mode `600`. Backups preserve
original file contents, **including any embedded credentials**. Keep them
private and check your ignore rules before sharing a checkout.

ZDX tries to create a `.gitignore` containing `*` in new and default state
directories. It leaves existing ignore files and the ignore rules of existing
custom directories alone. If writing the ignore file fails, a warning does
not prevent a backup or report from being saved. See
[Persisted state](dev-menu.md#persisted-state) for naming and retention.

Update workspaces and PyPI caches require a safe `TMPDIR`. Use a writable
directory of yours that no other user can write, or a root-owned,
world-writable directory with the sticky bit set, such as `/tmp`. Trusted
macOS aliases such as `/var/folders` are supported. Every directory above it
must belong to you or root, and one that others can write must be root-owned
and sticky. `dev-update-deps`
checks this directory before its own Python and PyPI probes and again when
creating its workspace. PyPI caches are private to one invocation. Each
response is limited to 20 MiB while it downloads.
