# Security assessment

This document is the consolidated threat model and assurance case for ZDX. It
supports OpenSSF Best Practices Baseline-2 criterion `osps_sa_03_01` and the
commitments in [`SECURITY.md`](../.github/SECURITY.md).

The engineering controls required for new code are normative in
[`development.md`](development.md). This assessment distinguishes implemented
controls from residual gaps.

## Scope

ZDX consists of:

- the core, sourced into a long-lived interactive shell: `functions.zsh`
  (configuration, lazy loading, output services, opt-in telemetry, the plugin
  loader, and overrides), `zdx-common`, the `zdx-menu` launcher, the
  `zdx-status` dashboard, the `zdx-doctor` dependency doctor, the
  `zdx-plugins` manager, and the `zdx-widgets` command-line insert widgets;
- eight suites with interactive menus, direct commands, and completions that
  invoke local and remote tools: Workspace, Git, Developer, File, Environment,
  Python, System, and VPN;
- privileged system-maintenance and VPN workflows;
- a local Zsh installer with a minimal Bash compatibility launcher;
- user configuration, overrides, plugins, backups, and opt-in telemetry;
- the README demo recorder;
- the GitHub CI and release pipeline, its repository governance settings, and
  the Python-based contributor tooling.

ZDX does not ship a daemon or network server and does not implement its own
cryptography. It can nevertheless exercise the user's full account privileges
and can request `sudo`, so shell integrity and target validation are primary
security properties.

## Assets to protect

- The user's interactive shell and account integrity.
- Source repositories, uncommitted work, branches, tags, and remote resources.
- Home-directory configuration, SSH/GPG material, tokens, and environment
  secrets.
- System packages, services, processes, ports, logs, and privileged paths.
- Plugin and update provenance.
- CI tokens, the protected `main` branch, release tags, release artifacts,
  and project reputation.
- Local telemetry and backups that may reveal behavior or configuration.

## Trust boundaries

### Trusted repository code

Tracked ZDX source is trusted after review and repository quality gates. It
runs with the user's privileges when sourced.

### Local executable configuration

`~/.config/zdx/config.zsh` and `overrides.zsh` are executable Zsh. They are
trusted local code, not inert configuration data. An attacker who can modify
them can execute code on the next shell load, so the core sources each one
only when it is a regular file owned by the user or root, with one hard link
and no group or other write permission, in directories that only the user or
root can write; otherwise it refuses the file, prints the remedy, and keeps
loading with defaults.

### User plugins

Plugin entrypoints are arbitrary code sourced into the same shell without a
sandbox. Trusting the origin and reviewed commit is the security boundary;
syntax checks do not establish safety.

### External commands and services

Git, GitHub CLI, package managers, systemd, WireGuard, cloud CLIs, language
toolchains, pagers, editors, and network utilities have their own
configuration, credentials, and security posture. ZDX passes validated
arguments to them but does not replace their authorization model.

### Privilege boundary

Commands invoked through `sudo` cross from the user account into root
authority. Selection, parsing, downloads, and preview rendering remain
unprivileged. A suite contract may allow disclosed, bounded protected-read
probes through narrow, non-prompting `sudo`, as VPN does after access is
unlocked. Mutations elevate only exact, validated transaction primitives.

### Network and supply chain

Remote APIs, Git repositories, release archives, installer scripts, GitHub
Actions, pre-commit hooks, and Python dependencies can change or be compromised.
TLS protects transport but does not by itself prove artifact identity.

### Repository governance

Rulesets, merge policy, the Actions policy, and GitHub security features are
enforced by GitHub but configured outside Git. Review cannot see them in a
diff, so they must be verified periodically in the repository settings.

## Attack surface

| Surface | Exposure | Location |
| --- | --- | --- |
| Core and suite Zsh | Executes in the current shell with user privileges | `functions.zsh`, `functions/**/*.zsh` |
| Interactive shell adapters | Converts selected rows, keys, previews, and user input into commands | `functions/**/*menu*.zsh`, `fzf` calls |
| Command-line insert widgets | Inserts a picked branch, pull request, PID, port, or path into the user's edit buffer | `zdx-suite.plugin.zsh`, `functions/zdx-widgets.zsh` |
| Privileged workflows | Packages, services, processes, networking, logs, and system files | primarily `functions/sys/`, `functions/vpn/` |
| VPN path MTU probe | Sends at most 16 bounded ICMP echo requests to one validated IPv4 target and reads routes and interface MTUs, unprivileged | `functions/vpn/vpn-mtu.zsh` |
| Destructive local/remote workflows | Deletes or rewrites files, Git history, stashes, branches, tags, caches, and plugins | multiple suites |
| Installer | Integrates reviewed local source and publishes initial user configuration; prints manual shell activation instructions | `scripts/install.sh`, `scripts/install.zsh`, `scripts/install_fs.py` |
| Tool updaters and installers | Runs vendor self-updaters, Git-owned installers, and package managers | System update workflows, `zdx-doctor` batch installer |
| APT signing-key renewal | Downloads a publisher's OpenPGP key over HTTPS and installs it as root into that repository's dedicated APT keyring | `functions/sys/sys-update-apt-keys.zsh` |
| Local configuration and overrides | Executes user-controlled Zsh at shell load | `~/.config/zdx/*.zsh` |
| Opt-in directory hook | With `ZDX_GIT_IDENTITY_GUARD=1`, runs a read-only Git identity check when `cd` first enters a workspace repository | `zdx-suite.plugin.zsh`, `functions/git/git-identity.zsh` |
| Project dotenv files | Reads attacker-controllable bytes, such as a cloned project's `.env.example`, as bounded data and reports key names; never loads them into the shell | `functions/env/env-dotenv.zsh` |
| Plugin loader and manager | Sources third-party code and updates Git origins | core loader and `zdx-plugins` |
| Local persistence | Telemetry, profiles, caches, backups, plugin trees, and trashed files | `~/.config/zdx`, `~/.cache/zdx`, `${XDG_DATA_HOME:-~/.local/share}/zdx/trash`, suite-specific paths |
| CI and release workflows | Executes repository and third-party automation with GitHub tokens | `.github/workflows/*.yml` |
| GitHub Actions updates | Reads release tags from github.com and rewrites the `uses:` references that a project's CI executes | `functions/dev/dev-update-actions.zsh` |
| Workspace clones and fetches | Clones a user-supplied URL into a new directory below `WS_BASE_DIR`, resolves workspace SSH aliases, and on request fetches every workspace repository's remote | `functions/ws/ws-clone.zsh`, `functions/ws/ws-status.zsh` |
| Contributor tooling | Executes pinned hooks and locked Python dependencies | `.pre-commit-config.yaml`, `.config/markdownlint.yaml`, `pyproject.toml`, `uv.lock` |
| Release distribution | Publishes archives, checksums, and attestations | `release.yml`, GitHub Releases |
| Demo recorder | Runs real menus in a synthetic workspace and publishes README media | `.demo/record.zsh`, `.demo/session.zsh`, `.demo/demo.tape` |
| Repository governance | Decides what can merge, run, and publish | GitHub rulesets and repository settings |

## Required security invariants

Every conforming implementation preserves these properties:

1. No selected label, path, identifier, config value, or remote response is
   evaluated as shell code.
2. Sourcing is idempotent and performs no workflow side effect.
3. UI output cannot contaminate machine-readable stdout.
4. Destructive targets are exact, bounded, previewed, and confirmed.
5. Non-interactive destructive execution fails closed without explicit intent.
6. `sudo` wraps only contract-authorized protected probes or exact, validated
   transaction primitives.
7. Downloaded executable content is pinned and integrity-verified before use.
8. Secrets never enter previews, telemetry, logs, tests, demos, or errors.
9. Plugins and executable local configuration are presented as trusted code,
   never as sandboxed data.
10. A partial failure is visible and returns non-zero when the requested
    operation is incomplete.
11. Timeouts bound probes and transfers, not an already-started mutating
    transaction that may continue after the caller returns.

## Threat register

### T1. Credential or private-data disclosure

**Risk.** A secret is committed, printed in a preview, captured in telemetry,
included in a backup, or exposed through an error log.

**Current controls.**

- Workspace validates names, URL host/user/path components, `.ws-hostname` and
  SSH host/alias data with existing ASCII patterns in a local C locale, keeping
  caller regex results and the SSH child's locale unchanged. Owned read-only
  status/metadata/remote/configuration probes and the fixed jump preview pass
  `core.fsmonitor=false`, preventing a repository's configured monitor from
  running during an index read. Mutable fetch/clone remain separate operations;
  the installed Git/configuration parser and user SSH settings remain trusted.

- VPN provider queries send escaped URL configuration through curl stdin,
  retaining fixed HTTPS/time/size bounds and suppressing URL-bearing child
  diagnostics. Display and persisted failures name only validated authorities.
  Invocation-local WireGuard key hiding has an independent line filter for
  private/preshared material, including commented and split assignments.
  Backup and undo copies remain private credentials: reviewed removal can
  include both, rename follows both, restore discloses undo replacement and
  safe orphan names are visible without contents. Protected orphan reads
  keep their existing explicit bounds and publish no partial inventory.
  Default protected reads and cached-access queries bound each selected
  local external program to three seconds without requesting credentials.
  Strict private fixtures cover these controls without native host or
  real-key acceptance. Provider globbing is disabled and literal path/query
  glob syntax is refused without rejecting bracketed IPv6 authorities.

- Git identity status and review plans show only the SSH program and an
  identity-selection label from the configured command. SSH arguments and
  leading environment assignments are masked by the same suite-owned
  redactor. `git_identity_safety.bats` places canaries in those fields and
  checks both surfaces; it does not certify arbitrary shell grammar.

- `gitleaks` runs through pre-commit and the CI quality gate. GitHub secret
  scanning and push protection are enabled for the repository.
- GitHub private vulnerability reporting provides a non-public disclosure
  channel, with the address in `SECURITY.md` retained as a fallback.
- `.gitignore` excludes local assistant state, backups, logs, and scratch
  directories.
- Developer state directories that the suite creates, and the default
  `.dev-suite-backups` and `dev-suite-reports`, receive an exclusive,
  non-following, mode-600 `.gitignore` containing `*`, so backups and reports
  cannot be committed by accident; an existing ignore file and a pre-existing
  custom directory are never written.
- Environment browsing publishes names plus only `********` or `<hidden>`.
  Raw values never enter rows, previews, diagnostics, plans, or fallback
  output. An explicit copy sends one frozen value directly to a supported
  clipboard backend and never prints it on failure. WSL `clip.exe` receives a
  fully validated UTF-16LE conversion, so invalid UTF-8 reaches no clipboard.
  Its fallback is the fixed Windows system path, used only when WSL is
  detected.
- `env-dotenv` quarantines literal uppercase BEGIN/END PEM spans before any
  key publication; malformed or unterminated blocks disclose start lines only.
  Both files withhold encoded-looking names longer than 32 ASCII characters
  with mixed letter case and a digit but no underscore, including comparison,
  count and duplicate records. Valid names can match that heuristic, and other
  secret shapes remain outside its recognition; values are never disclosed.
- Env captures exported scalar types/values before its implementation locals,
  keeps snapshots only in invocation-local memory, and revalidates visible
  selections before copying. Only ordinary scalar exports hidden by known,
  active, non-exported owned locals use the frozen snapshot; hidden tied or
  special values and missing/corrupt state fail closed with direct-copy advice.
  The core lazy-load scope returns before the public call; direct master routers
  add no local collision, and interactive selection uses a bounded unoccupied
  non-exported local. Caller overrides retain current-shell option changes.
  Backend selection and encoded stdin remain covered without a real clipboard.
- `env-dotenv` reports a dotenv file and its example by key name and line
  number only. A value's single exposed fact is whether it is set or empty;
  no value, example value, value length, or digest reaches its text report,
  JSON report, errors, or warnings, and a malformed line is identified by its
  number alone. The parser emits key and line-number records, and the file
  bytes are discarded once parsed. `test/env_dotenv.bats` plants canary
  values in both files, including comments, multi-line values, and malformed
  lines, and asserts that none reaches stdout or stderr in text or JSON mode
  or the menu's rows and previews. A tracked, unignored, foreign-owned, or
  group- or world-accessible dotenv file is reported as an issue with a
  printed remedy. Its sops facts test file names only: `.sops.yaml`, searched
  upward from the file's canonical directory and ending at the first `.git`
  entry, the filesystem root, or 64 directories, and the encrypted
  counterparts are never opened, nothing is decrypted, and `sops` never runs.
  Static object-storage credential keys are reported by name only, and the
  canary tests cover `.sops.yaml`, counterpart contents, and those values.
  The upward walk performs one `stat` per ancestor, like Git discovery, and
  does not honor `GIT_CEILING_DIRECTORIES`, so an automounter wildcard parent
  may attempt a mount lookup.
- README demo regeneration uses an explicit `env -i` allowlist, private
  HOME/ZDOTDIR/XDG/TMPDIR paths, and a synthetic project. Git receives only the
  reserved `.invalid` identity fixture, disabled system configuration, and a
  ceiling at the private runtime root, so a temporary directory inside another
  repository cannot expose that ancestor's Git state. Canonical temporary
  parent paths containing `:` are refused because Git uses that character to
  separate ceiling directories. Inherited credentials, startup settings, fzf
  options, telemetry, and plugin-directory overrides are not passed to the
  recorded process. The tour opens the Git, System, and Developer menus and
  runs only three argument-free actions inside the synthetic project; every
  other dispatch is denied, so no personal repository or host state changes.
- `git-auth` reports identity, remote alignment, and authentication state
  without printing tokens. Git remote rendering strips URL user information,
  query strings, and fragments before the value reaches UI output. Userinfo
  and hostname parsing operate on the authority, preserving literal at-signs
  in repository paths. Ambiguous non-URI credential-shaped values remain
  conservatively masked even when they do not describe a valid transport.
  Workspace facts require the repository root below an
  absolute, nonroot base and its platform/identity directory. Inside the
  `WS_BASE_DIR` layout it also shows the workspace SSH alias and only the
  public key's fingerprint. `git-identity-check`, its `--json` document, and
  the opt-in guard name mismatching identity fields with email addresses and
  signing formats only; signing keys, key IDs, and SSH key paths never reach
  their output.
- Timing footers and newly written telemetry use command identifiers from
  the core registry with their owning suite. Unregistered and mismatched
  labels become a fixed unknown identifier before display or persistence,
  including direct logger calls. The registered `zdx-status` command permits
  the explicit compatibility spelling `zdx:status`; plugin labels absent from
  the registry receive no separate exemption. Arguments and command output
  never enter a new record. Existing history is not rewritten; System readers
  retain their documented schema and size checks.
- `sys-wsl` withholds any `/etc/wsl.conf` or `.wslconfig` value that contains
  a common credential indicator, such as `password=` in a `[boot]` mount
  command, from its report and its JSON document, and names only the key.
  Authorization, signature and spaced private-key indicators use the same
  policy. A withheld networking mode remains absent from derived facts and
  jq arguments; unknown key names still follow the value-based policy.
  Withheld boot commands and automount roots cannot reappear as MTU pins or
  Windows profile/configuration paths.
- System Git-owned update plans redact URL user information, queries and
  fragments in fzf, Oh My Zsh and plugin displays, including aggregate plans.
  SSH authorities that contain a percent sign or cannot be separated safely
  use a fixed withheld label rather than exposing decoded user information.
  Full raw origins remain private authorization fingerprints, so changing only
  credentials still invalidates consent. Disposable stream and jq-argument
  canaries cover these boundaries; arbitrary secrets in URL path segments or
  values without a recognized indicator remain outside this heuristic.
- The telemetry writer validates its five fields, excludes arguments and
  output, enforces owner-only state, and bounds record retention.
- Git, Developer, Py, System, and VPN commands capture child-tool output
  through the core `_zdx_run_captured` service when it is available: a
  byte-bounded tail in an owner-only, identity-checked directory below an
  owner-private or root-owned sticky `TMPDIR`. Failure replay is line-bounded,
  color-stripped, and control-escaped, and it replaces lines containing
  credential indicators, including URL credentials, with a redaction notice.
  The current-shell `_zdx_run_captured_here` variant bounds only readback and
  is intended for small output. `ZDX_VERBOSE=1` or an aggregate's `--verbose`
  streams the output live and unredacted as an explicit operator choice.
  System checks for `_zdx_run_captured` or `_zdx_run_captured_here` at call
  time. If the respective service is absent, as when `sys-menu.zsh` is sourced
  standalone without `functions.zsh`, its logging wrapper announces the
  command and sends both child streams raw and live to stderr, even without
  verbose mode. That fallback closes stdin and preserves the command's status,
  but does not bound, escape or redact its output. Capture-limit validation
  still occurs; it does not bound this stream. Load System through the normal
  plugin/core path when bounded, redacted failure replay is required.
- A failed APT index refresh is diagnosed from a 64 KiB in-memory copy of
  APT's output, which is relayed unchanged as it runs. Displayed sources have
  URI credentials removed and are escaped. The diagnosis itself downloads and
  installs nothing; key renewal for known repositories is a separate,
  disclosed transaction described under T5.
- APT planning does not inspect generic package-manager process arguments or
  use a process-name scan as a lock oracle. Only the bounded fields required by
  the exact automatic-updater fingerprint are read to authorize a cooperative
  yield; APT itself arbitrates locks with its native zero-timeout acquisition.
  Homebrew process arguments are not inspected, and suite-owned Homebrew calls
  disable per-run analytics.
- `ws-clone` refuses URLs that carry credentials: any user information in an
  HTTPS URL and a password in an SSH or scp-like URL. `ws-status --json` never
  includes remote URLs, and `ws-status --fetch` discards fetch output, which
  can contain them.

**Residual requirements.**

- Masking must remain effective across every suite preview and diagnostic
  surface and be tested against case, delimiters, multiline values, and common
  token names. Preview and diagnostic code must never display raw credential
  files.
- The demo's System information scene shows the recording host's real OS,
  kernel, architecture, and resource facts. Review the frames before
  publishing new media.

### T2. Shell injection through dispatch, previews, or parsed output

**Risk.** A branch, filename, plugin name, URL, process row, or config value is
embedded into `eval`, a computed function name, `sh -c`, or an `fzf` shell
snippet and executes unintended code.

**Current controls.**

- VPN WSL DNS hardening and IPv6 rewriting interpret bounded captured profile
  text with local C locale and case-insensitive WireGuard field semantics.
  Ordered Interface DNS declarations are validated together under existing
  IP/count/byte bounds before a resolver is selected. Invalid, empty or
  NUL-obscured declarations cannot authorize fallback or staged publication;
  diagnostics do not echo the untrusted DNS text. Comments, non-target fields,
  exact owned hooks and prior backups are preserved. Confined parser/backend
  fixtures cover these controls without native WSL or DNS acceptance.

- VPN IP, DNS-list and provider URL validators use a local C locale, retaining
  strict ASCII protocol operands regardless of the caller's collation.
  Profile-directory paths reject the complete control class, including NUL
  and DEL. Disposable validator and public-path fixtures exercise refusal
  before staging, network or privilege; human Unicode labels remain data.

- The four Python metadata starts use `-B -I -S`, excluding bytecode writes,
  ambient Python import configuration and site startup. PyPI curl starts with
  `-q` so default curlrc options cannot alter the private query. The metadata
  readers and stdlib creation version probes use a resolved interpreter and
  15-second deadlines with stdin closed. A marker must be read successfully
  to establish presence or absence. Timeouts and interruptions remain
  visible through immediate callers. Genuine picker
  cancellation has a separate invocation-local marker. Private startup-hook
  fixtures model real Python flags and standard-library site behavior without
  writing installed runtimes; they do not sandbox a compromised interpreter
  or certify native installed-hook acceptance.

- Top-level Git and System dispatchers use explicit `case` arms.
- Owned core probe adapters resolve executable files with `whence -p`, freeze
  their absolute paths, and exclude WSL Windows programs using Linux/WSL
  evidence. Functions and aliases do not prove a binary is installed. Doctor,
  status, widget, version, and plugin-manager consumers use these paths with
  literal argument vectors. This binds the selected path, not its inode against
  replacement by its owner between validation and execution.
- The Git command menu additionally requires the complete selected row to
  match its current snapshot. Suite capture wrappers call the core
  `_zdx_picker_capture` or their generated copies in a shell without the core.
  VPN's manager captures into its own private, bounded result file. Its
  profile and interface pickers use the canonical capture through the complete
  foreground owner chain, validate the complete returned row against the
  offered snapshot before name normalization, and clear failed selections.
  The core capture uses a private mode-700 directory and mode-600 result file
  below the validated temporary root, identity checks before and after the
  picker, a byte limit (64 KiB for Git), refusal of data returned with a
  failed picker status, a read through the Zsh `sysread` builtin, never an
  external `cat`, that must return exactly the size checked after the picker
  exits, and removal of only the unchanged objects. Before, the read went
  through `cat`, and on a host whose `cat` reports a failed read as an empty
  success (uutils on Ubuntu 26.04) the capture failed open to an empty
  selection, not to forged data. The size limit is checked after the picker exits; only the
  Developer suite also caps writes while the picker runs. The local-change
  pickers (`git-unstage`, `git-discard`, `git-stash`, the `git-amend` and
  stash action dialogs, and the `git-pull` mode dialog) and the branch pickers
  (`git-switch` with its change dialog, and `git-recover`) use the same
  foreground private capture and snapshot check, and their previews are
  constant programs that receive fzf-quoted placeholders, hexadecimal object
  IDs and validated private snapshot paths. Unstage, discard and stash-file
  previews map numeric row IDs to raw paths in an invocation-owned mode-700
  directory with mode-600 files below the trusted temporary root. The snapshot
  directory reaches the fixed preview through scoped environment data, so
  literal fzf placeholders in that path are not template text. The snapshot
  stays alive while its foreground picker uses it; a successful read plus a
  sentinel preserves trailing newlines without decoding display labels.
  Missing, linked or empty entries fail before Git receives a pathspec.
  Cleanup checks owned directory and file identities before removal and
  retains replacements rather than following them. `git-identity-check`
  splits `core.sshCommand` into words with
  Zsh's `(z)` flag to find the selected key and never runs it. The nested
  identity and scope, pull-request, tag, tag-action, branch-cleanup,
  sync-action, and `git-undo-commit` reset-mode pickers and the No/Yes
  confirmation dialog use the same foreground private capture: a failed or
  cancelled picker that still returns data is refused, and only a complete row
  from the displayed snapshot, or an exact `Yes` or `No`, is accepted. The
  reset mode is checked against the three listed modes before `git reset`
  runs.
- The Git loader accepts only the exact readable, non-symlink modules below its
  source-derived root. Git dispatch, previews, the fixed `less -R` stash diff
  pager, and mutation targets use fixed cases, argument arrays, typed records,
  and validated opaque identifiers rather than `eval` or computed shell text.
  Pull-request SSH alias resolution runs the SSH program Git itself would run,
  through `/bin/sh` for `GIT_SSH_COMMAND` or `core.sshCommand` as Git does,
  only as `-G -- HOST` with a validated host passed as an argument and stdin
  closed; that command is the user's own Git configuration.
- The idempotent core lazy loader uses an explicit command-to-file map below
  one source-derived module root and installs stubs through Zsh's function
  table; it does not use `eval`.
- The master router loads one exact adjacent common module, routes built-in
  suites through fixed `case` arms, and forwards arguments as literal array
  elements. Dynamic plugin dispatch requires a bounded identifier, exact
  membership in `ZDX_LOADED_PLUGINS` or `ZDX_DISCOVERED_PLUGINS`, and an
  already-defined matching function. Registered lazy stubs complete activation
  before their real plugin command runs; intentional current-shell function
  replacements remain callable. Row text distinguishes available from loaded.
  Its foreground picker captures into a private bounded file, distinguishes
  cancellation from failure, and accepts only an exact row from the current
  menu snapshot.
- Master parsing distinguishes zero operands from an explicit empty first
  word and refuses colon-containing first route words. Empty doctor operands
  are diagnosed before any scan. Remaining operands after a valid route stay
  literal input for the owner's parser; the master adds no timing layer.
- Canonical contributor routing templates put timing in fixed action arms.
  Unknown route tokens and private section no-ops never enter a timer or select
  an arbitrary function. Direct and interactive adapters share that dispatcher;
  a known action still uses its own operand parser. The scaffold clones only
  a matching literal wrapper, canonical label and fixed target, refusing
  unsupported timed shapes before publication. Adoption by existing owner
  menus is tracked separately in the suite contracts.
- Private core delegation invokes exact quoted argv with inherited descriptors
  and returned status in the current shell. Only its depth unwinds; intentional
  callback options, working directory, globals, `REPLY`/`reply` and regex changes
  remain visible. Authorization and trust decisions stay with the action owner;
  actual timers and aggregate result slots retain their existing owners. The
  helper stays outside plugin API v1's closed 19-service list.
- The `zdx-plugins` menu and its uninstall picker capture the same way,
  through a private 64 KiB-bounded file below the validated temporary root;
  they refuse data returned with a failed picker status and dispatch only an
  exact row of the current snapshot. The uninstall picker offers only valid
  plugin directory names, and a selection outside its snapshot is refused.
- The unified command-menu preview uses a constant `case` and `printf` with
  fzf-quoted fields. Sections display explanatory text instead of an executable
  sentinel. The details toggle changes presentation only. Master plugin
  completion applies loaded-or-discovered membership, identifier,
  reserved-name, and function-availability checks without sourcing plugins or
  executing their menus.
- Built-in suite, master, and plugin-manager picker wrappers locally empty
  `FZF_DEFAULT_OPTS`, `FZF_DEFAULT_OPTS_FILE`, and `FZF_DEFAULT_COMMAND`. This
  prevents ambient fzf settings from injecting executable bindings, hiding
  records, or changing the selection protocol. The parent environment remains
  intact. This is an integration boundary, not a sandbox for trusted user
  configuration, replaced helpers, or custom plugins.
- Picker previews use invocation-local `SHELL=/bin/sh` with fixed POSIX
  programs. VPN's validated private preview-directory path uses POSIX-safe
  single quoting, including for paths containing quotes and newlines. Its
  selected row contributes only fzf's integer index. Terminal plain mode
  changes picker controls without rewriting selected data.
- The Developer dispatcher calls the public parser before any authoritative
  dependency or project probe. Menu availability metadata is advisory; the
  command checks it dynamically at first operational use. A missing backend
  required by one aggregate step does not gate independent steps. The absence
  of a shallow missing-tool annotation is not a readiness or provenance claim.
  Advisory probes are cached only for one rendered snapshot. `--multi` uses
  one explicit batch-eligibility allowlist and revalidates a selected row
  before dispatch, excluding destructive, source-rewriting, and nested
  orchestration commands. The Developer menu, `--multi`, and confirmation
  pickers run `fzf` synchronously in the terminal foreground and capture
  selection stdout in a private, bounded, invocation-owned result file below a
  validated temporary root; a failed picker cannot carry selection data. A
  child file-size limit caps the file during picker output, followed by
  identity and size validation before reading. A selected record must belong
  to the invocation's row snapshot before its command field is used.
- Developer argument-free commands share one exact-arity parser: only zero
  arguments or one help flag is accepted before operational probes. Menu row
  builders reject pipe, newline, and NUL delimiters before emitting fzf data.
- Developer confirmation consumers call the shared outcome helper in the
  current shell and copy its decision immediately, retaining trust disclosures,
  post-consent leases and auto-yes restoration. Prompts visibly escape
  user-derived text before fzf or the terminal fallback, preventing control
  characters in a path from changing the authorization UI.
- `dev-update-actions` treats every workflow value, tag listing line, and
  `gh api` reply as data. Workflow files are read as bytes by an isolated
  (`-I -S`) parser; owners, repositories, action paths, refs, versions, and
  SHAs must match strict patterns in the parser and again in the shell before
  they reach a `https://github.com/<owner>/<repo>` URL, a `git` argument
  after `--`, or a `gh api` path, and `gh` output must be a plain integer. An
  invalid reference value is listed as refused and never queried or rewritten.
  Display text from workflows is escaped, and the rewriter accepts only an
  `owner/repo[/path]@<40-hex>` value and a `vX.Y.Z` comment. Container context
  limits references to genuine workflow job/step and composite positions;
  nested inputs, environment values and block-scalar content stay data. Block
  anchor declarations do not expand aliases or execute YAML metadata.
- Many external calls quote targets and use arrays for complex commands.
- `zsh -n` parses tracked Zsh files.
- System telemetry browsing derives fzf rows from validated fields and never
  sends raw persisted JSON to a preview. Its fixed preview receives a
  precomputed duration label while retaining the numeric machine fields and
  exact offered-row membership.
- Checkout diagnostics abbreviate HOME only at its path boundary and leave
  actual paths, authorization identities and command arguments unchanged;
  the logger escapes control bytes once.
- `sys-wsl` parses `/etc/wsl.conf` and `.wslconfig` as data with a fixed INI
  grammar into TAB-separated records whose fields cannot contain control
  characters. Values reach only escaped UI and jq `--arg` values: nothing is
  sourced, expanded, evaluated, or executed, and the `[boot]` command is split
  into words only to recognize an `ip link set … mtu` pin. The `--json`
  documents of `sys-info` and `sys-wsl` are built by compact, monochrome jq,
  never by concatenating text, and are captured before publication so a
  failed producer cannot emit partial public stdout.
- System resource collectors emit typed TSV, preserve opaque identifiers, and
  revalidate the selected process, listener, or service state before mutation.
- Every System picker, including the nested telemetry, process, listener, and
  service selectors, runs `fzf` synchronously in the terminal foreground and
  captures selection stdout in a private, bounded, invocation-owned result
  file that is identity-checked before reading and removed on every path. A
  selected nested row must belong to the invocation's snapshot before its
  fields are used.
- File and Py loaders source only fixed, exact-root modules and route through
  explicit `case` dispatchers. Their top-level menus accept only a row from the
  fixed suite-owned snapshot; user paths, remote metadata, and environment
  records never become shell preview text or computed commands. Foreground
  picker results are captured in private bounded files and revalidated before
  dispatch.
- Dotenv Git probes explicitly disable `core.fsmonitor`, so reading a copied
  project's index cannot invoke its configured monitor. Fatal refusal or
  damaged repository metadata yields unknown facts with a warning. A known
  outside-work-tree result requires absence inside Git's actual discovery
  scope, respecting ceilings and filesystem boundaries. Each input's physical
  parent is resolved once without following its final leaf; reads, Git/sops
  facts, encrypted-copy observations and JSON paths share that binding.
  Installed Git and its configuration parser remain trusted; userspace path
  checks do not eliminate a final same-EUID replacement race.
- Environment uses an exact-root module loader, explicit dispatch, fixed
  menu previews, foreground private picker capture, and snapshot membership
  checks. It reads no profile files. `env-dotenv` reads a dotenv file and its
  example as bytes through a no-follow, non-blocking descriptor whose device
  and inode must match the inspected regular file, and parses them with Zsh
  patterns only: no line is sourced, evaluated, expanded, or exported, and
  only keys matching `[A-Za-z_][A-Za-z0-9_]*` leave the parser. Its Git
  probes run a resolved absolute `git` with fixed arguments after `--`, a
  literal pathspec for the tracking probe, and repository-locating variables
  such as `GIT_DIR` cleared; Apple's placeholder and a Windows `git` on the
  WSL `PATH` are never run. Remedies such as `git rm --cached` and
  `chmod -- 600` are printed as quoted display text and never executed. The
  JSON report is built by `jq` from `--arg` values and typed stdin records,
  never by shell string concatenation.
- The Oh My Zsh wrapper does not assume that adding a nested completion
  directory after `compinit` is sufficient. It validates owned, canonical
  completion files, accepts only safe `#compdef` command tokens, loads the
  functions without executing them, and binds them explicitly without rerunning
  global completion initialization. The master wrapper delegates nested
  completion to the registered suite completion.
- No product code uses `eval`.
- The VPN suite never builds a preview program from selected data. Preview
  panes are rendered in Zsh before `fzf` opens, written to one file per row in
  an owner-only private directory, and addressed by `fzf`'s integer row index
  `{n}`. The program text is therefore a constant, no record field reaches a
  shell, and no preview process holds privileges.
- VPN menu rows keep data out of the command token. A documented fourth
  field carries the target profile as an opaque value, which the entrypoint
  revalidates with the interface-name validator immediately before dispatch.
  Interface names must begin with an alphanumeric, so a validated name cannot be
  parsed as an option by `wg-quick`, a filename, or a device name.
- The command-line insert widgets only edit the line: the chosen branch,
  pull-request number, PID, port, or path is appended to `LBUFFER` quoted with
  `${(q)…}`, and nothing is executed or accepted. Their picker goes through
  the core `_zdx_core_fzf` wrapper with the inherited fzf settings emptied. Each row
  is `<index><TAB><label>`; the selection must be a digit-only index whose
  complete row matches the invocation's snapshot before the value is read
  from a separate array, so a label is never parsed back into data and a
  forged result is never evaluated arithmetically. Labels are escaped with
  `${(V)…}`, `gh` titles arrive through `jq @tsv`, and pull-request numbers
  must be decimal. The plugin wrapper loads `zdx-widgets.zsh` only from the
  core function root as a regular, non-symlink, readable file, and binds a
  chord only when the main keymap reports it unbound.
- `zdx status --json` builds its one-line document with one constant
  `jq -c -n -M` filter; repository paths, branch names, and the user email enter only
  through `--arg`, and numbers and booleans are validated before `--argjson`.
  The document carries no environment values: the active virtual environment
  is reported only as booleans.
- `vpn-mtu-probe` accepts a target from `--target` or `VPN_MENU_MTU_TARGET`
  only as a dotted-quad IPv4 literal without leading zeros or a host name of
  letters, digits, and hyphens whose last label starts with a letter.
  Option-like values, shell metacharacters, IPv6 literals, and other numeric
  notations are refused with status `2` before any program runs, and the
  accepted value reaches `ping` as one argument after `--`. Interface names
  parsed from `ip`, `route`, and `wg` output are validated before they are
  displayed or passed back to `ip` or `ifconfig`. Its recommendations are
  printed text that nothing executes, and its JSON is built by `jq` from
  `--arg` and validated `--argjson` values.
- The Workspace loader sources only fixed, exact-root modules, and `ws-menu`
  dispatches through a fixed `case`. Its menu and pickers capture in the
  foreground into private bounded files and accept only an exact snapshot row.
  The `ws-jump` preview is a constant program: fzf supplies only the integer
  row index `{n}`, which selects a line of an owner-only snapshot file, so no
  directory name, however hostile, reaches program text; names with control
  characters or `|` are skipped. The preview first unsets the
  repository-local Git variables, so an inherited `GIT_DIR` cannot make it
  describe another repository. `ws-clone` passes the validated URL to
  `git clone` after `--`, and resolves workspace SSH aliases with the SSH
  program Git would run, as `-G -- ALIAS` with the alias as an argument and
  stdin closed; a `GIT_SSH_COMMAND` or global `core.sshCommand` runs through
  `/bin/sh` exactly as Git runs that user configuration.

**Residual gaps.**

- ShellCheck is configured for `.sh` and `.bash`, not `.zsh`; it is not a Zsh
  injection control. Zsh safety depends on review, BATS, explicit dispatch, and
  the absence of dynamic shell construction.

**Required treatment.** Use fixed `case` dispatch, argument arrays, opaque
validated identifiers, option terminators, and post-selection revalidation.
Keep `eval` out of interactive and configuration paths.

### T3. Excessive or misdirected deletion

**Risk.** An empty variable, broad glob, traversal, symlink, archive member, or
wrong base directory causes deletion or overwrite outside the intended scope.

**Current controls.**

- VPN report retention narrows candidates to the publisher's reserved ASCII
  filename grammar and renews the directory, just-published report and each
  candidate fingerprint before unlinking. Similar user names and changed
  candidates remain untouched. A hand-made file in the exact reserved grammar
  is still eligible: shape is not provenance, and the final pathname race
  remains. Default-pointer clearing refuses unsafe/unknown cache observations
  and stops after interrupted inspection before consent or mutation. External
  report values escape Markdown link/emphasis delimiters literally. Private
  state/report fixtures establish these controls, without native host evidence.

- Public VPN profile rename/removal, configuration restore and default-clear
  have isolated transaction tests for reviewed scope, authorization,
  post-authentication revalidation, rollback and partial state publication.
  Allowlisted privilege recorders reject targets outside their disposable
  root. These tests exercise the existing T3/T4/T7 controls and do not change
  runtime policy or replace native VPN acceptance.

- Developer directory cleanup performs complete bounded protected-data checks
  independently of target-discovery prunes/depth, recognizing nested and bare
  repositories and retaining every DuckDB-bearing candidate across categories.
  The check repeats before removal, with renewed target/root identities; HOME
  and its ancestors are refused before discovery. Generated repository-cache
  exceptions do not exempt databases. Backup names use a new reserved stem
  namespace and injective escaping; ambiguous legacy names are never pruned
  as new copies. Private fixtures cover data preservation and consent-time
  changes. Final pathname/content races and installed tool trust remain.

- Python mutation-layer fixtures exercise existing pin/package/tool
  authorization, reviewed-fact revalidation, exact backend arguments,
  unrelated-data preservation and PyPI failure cleanup. Strict recording
  managers and response writers are constrained to their disposable scope,
  with escape canaries. This is additional T3/T5/T8 test evidence and does
  not certify native package transactions or add a new runtime control.

- Poetry package mutations bind an existing validated project-local `.venv`,
  its interpreter/configuration, project metadata and the installed manager.
  Fixed project arguments, a child-only environment and scrubbed location
  selectors prevent cached/system environment redirection. The environment
  path query runs after consent because it can execute project Python.
  Malformed Poetry tables cannot fall through to uv, and distribution names
  are ASCII before probes. Confined backend recorders exercise these controls;
  installed managers/libraries and concurrent pathname replacement remain
  trusted or residual boundaries, without native package acceptance.

- File operations bind literal `PWD`, physical path and kernel cwd identity
  before discovery and review. Raw traversal is refused before normalization;
  canonical ancestor trust and reviewed immediate-parent identities are
  renewed before later mutation, including captured archive execution.
  Private inventory staging is validated before opening, writing or cleanup;
  descriptors match the reviewed object and only complete bounded NUL records
  can publish targets. Size and exact junk-name criteria are checked before
  planning. Confined fixtures cover these controls, while final pathname
  races and the separate general producer-status mapping gap remain.

- Git publication and cleanup proofs ignore replacement refs and disable
  legacy grafts for each proof invocation. Explicit force
  leases require integration of the leased tip into the current local branch
  or its reflog, repeated after review; remote-tracking observations alone
  cannot authorize rewriting. Rebase disables automatic updates of other
  branches. Branch publication refuses observable server aliases before
  review and immediately before push, and fails closed without protocol v2.
  `git_remote_proofs.bats` exercises these boundaries with disposable remotes.
  A server alias created after the last query remains a check-to-write race.
  The protocol also hides dangling server aliases; an absence lease can
  create an unseen alias target. That server-operator trust limit is recorded
  separately from observable alias refusal.

- GitHub write tests use a strict complete-argv recorder with NUL-delimited
  evidence and a file-only disposable transport. They exercise exact head
  publication, creation and verification partial failures, changed repository
  identity, and pinned checkout. Disposable remote tests cover exact forced
  leases, moved refs, cancellation, nonterminal refusal, merge and rebase
  conflicts and dirty files. These tests do not replace live GitHub or native
  pinentry acceptance.

- Git cleanup revalidates current/default/conventional branch protection and
  selected upstreams immediately before deleting a reviewed target. Remote
  selection and protected configuration reads fail closed on failed
  observations, including detached-HEAD cleanup. Read interruptions retain
  their status and report partial progress before stopping later targets.
  Remote cleanup renews the server HEAD binding. Explicit tag scope flags remain
  authoritative, and interrupted local ref deletion stops later targets.
  Pull refuses unprovable file/directory side files before promotion or
  worktree changes. `git_scope_safety.bats` covers the late protection changes
  and preserved ignored-file victims; old-Git behavior is capability-mocked.
  Final check-to-mutation races remain, and an uncomputable historical
  conversion may require a manual merge or rebase after preserving local data.

- Git fetch-prune and exact fetch run leased temporary-ref cleanup through
  `always` after native interruption. Missing explicit targets cannot turn an
  empty inventory into successful authorization, and stopped remote batches
  name unrun refs without performing later writes. Post-deletion tracking
  reports distinguish observed absence, retained or changed refs, and unknown
  state; URL-push side effects are Git-version dependent. Optional branch
  configuration cleanup warns on ordinary failure while preserving the
  completed deletion. Selected-file discard excludes modified submodule
  checkouts, and both Git JSON emitters publish only a successfully completed
  jq document. `git_sync_results.bats`, `git_cleanup_results.bats`, and
  `git_output_results.bats` cover these boundaries with confined repositories,
  positive controls and failed producers. These observations do not remove
  the final ref-check-to-write race or replace native transport acceptance.

- System runtime cleanup requires a complete recursive nvm alias inventory,
  retains versions on failed observations and renews protection before every
  removal. Both HOME spellings enforce inner-link refusal. Homebrew cleanup
  removes caches only; dependency removal remains an updater operation.
  Cleanup and updater mutation phases preserve interruption statuses and stop
  later targets with partial progress reported. Isolated cleanup-scope tests
  cover these controls; final path-check-to-removal races and package-manager
  transaction ownership remain residual boundaries.

- High-risk workflows commonly request confirmation.
- `zdx-plugins` removal accepts only a validated identifier, so no name can
  leave the canonical plugin root, and refuses a linked or foreign plugin
  directory. It prints an exact plan, supports `--dry-run`, fails closed
  without a terminal unless `--yes` is given, revalidates the root and plugin
  directory identities after confirmation, renames the directory into private
  staging under the manager lock before deleting it by identity, and reports
  a partial deletion with the remaining path.
- Several Git cleanup paths protect default branches.
- Git mutations build typed plans from canonical refs, object IDs,
  repository and remote identity, then confirm and revalidate before execution.
  Broad operations support dry-run; normal and forced pushes use exact
  OID-or-absence leases; pulls fetch into invocation-owned temporary refs and
  promote reviewed object IDs with compare-and-swap updates. GitHub writes
  re-fetch selected state after confirmation and report partial failure.
  Tag publication and deletion inspect and mutate the same single frozen push
  URL; remote branch cleanup also rejects multiple push destinations. Every
  push disables `push.followTags` and submodule recursion so configuration
  cannot publish unplanned refs, and multi-ref plans never print raw push URLs.
  Path commands run from the repository root so a subdirectory cannot redirect
  a root-relative selection to another file; discard refuses untracked or
  ignored obstacles, compared without letter case under `core.ignorecase` so a
  restore cannot replace a case variant on APFS or a Windows drive, and new
  tags, stash branches, and tracking refs that collide by letter case are
  refused instead of shadowing an existing ref; `git-discard --all` plans
  every tracked change back to HEAD, deletes untracked files only with
  `--include-untracked` and through `git clean` without `-x` so ignored files
  and nested repositories are never deleted, and revalidates the complete
  reviewed state after confirmation;
  local obstacle matching indexes target path components without truncating or
  collapsing the complete untracked and ignored inventories. The invocation-local
  index preserves literal names, directory boundaries and case folding, and does
  not replace post-confirmation discovery or close the final check-to-write race;
  `git-unstage` requires confirmation or `--yes` before dropping a staged
  version that is not in the working tree, and it judges that risk from the
  index and working tree its picker listed: `git-unstage` and `git-amend` take
  their snapshot before the inventory, repository-wide even below the root
  with `diff.relative`, keep the index and working-tree parts apart, and refuse
  a plan whose state changed while the picker or the action dialog was open
  (`git_local_changes.bats`). The window between the final check and the
  write remains. History-rewriting plans bind the
  symbolic branch as well as the commit. Discard, stash deletion, multi-ref
  pushes, tag publication, tag deletion, and remote branch cleanup stop before
  later targets on interruption. A local identity profile writes explicit
  signing and SSH overrides instead of silently inheriting another profile's
  key; it removes only the inherited command's key selection and keeps its
  SSH program and agent options.
- `git-switch` creates a branch only as the local branch that tracks a chosen
  remote-tracking ref, at the reviewed object ID, and refuses a local branch
  of that name that differs instead of moving it. Git silently replaces
  ignored files, so `git-switch`, `git-stash branch`, `git-pull`, and
  `git-pr-checkout` refuse, and list, the untracked or ignored paths that the
  target tree would overwrite or remove, while planning and after
  confirmation. A rebase also checks the paths that its replayed commits
  write, read with plumbing (`git rev-list`, `git diff-tree`) that
  `log.showSignature` cannot change, and both merges and rebases check the
  paths of the result that `git merge-tree` computes with the merge's own
  labels, so rename and directory-rename detection and a file/directory side
  file such as `p~HEAD` cannot write an unchecked path; a Git without that
  support runs the merge or rebase with `merge.directoryRenames=false`. A
  rebase pull is refused when `rebase.rebaseMerges` is enabled or the
  effective `pull.rebase` or `branch.<name>.rebase` is `merges`, because
  recreated merges can reset to older trees that the check does not cover.
  `git switch`, fast-forward merges, and the PR checkout and its restore pass
  `--no-overwrite-ignore`; a restore that would replace such a file is refused
  and leaves HEAD at the PR head; and `git-switch` refuses a change made while
  its picker was open. `git-pr-checkout` no longer runs `gh pr checkout`: it
  fetches `refs/pull/<N>/head` into an invocation-owned temporary ref from the
  first remote whose first URL, the one `git fetch` uses, names the reviewed
  repository, checks out only the reviewed head OID, detached, removes the
  temporary ref on every exit, and returns non-zero when it cannot; an
  interrupt keeps its status. Residual risk: an ignored file created between
  the final check and a rebase, a true merge, or `git stash branch` is still
  replaced, and a rebase's file/directory side file (`p~<abbrev> (<subject>)`)
  is not checked, nor a merge's on Git before 2.38. Uncommitted changes need a
  reviewed plan and an explicit carry
  or stash choice, and HEAD, the index and working tree, the stash list, and
  the target ref are compared again after authorization. `git-recover` only
  adds a branch through `git update-ref --no-deref` with an empty old value.
  It refuses a name that a branch or a symbolic ref holds, even a dangling
  alias that `for-each-ref` and `show-ref` skip; Git refuses the write if a
  branch appeared in the meantime, and the write never follows an alias to
  create another ref. It never moves, resets, or deletes a branch.
- No Git deletion or local ref write follows a symbolic ref to the ref it
  names. Cleanup and tag inventories skip refs whose `%(symref)` is set;
  deletions and tracking-ref updates use `git update-ref --no-deref`
  (`option no-deref` before every command of a transaction); and
  `git-recover`, `git-switch`, `git-stash branch`, and `git-tag-create` refuse
  a new name that a symbolic ref holds, even a dangling one, while planning
  and after confirmation. Because a server deletes the target of a symbolic
  ref that a push deletes, `clean-remote-merged` and `git-tag-delete` read the
  remote's symbolic refs (a read-only protocol v2 `git ls-remote --symref`,
  bounded to 30 seconds and never prompting) while planning and before each
  push, refuse a remote deletion when the remote does not answer with
  protocol v2, and stop the whole run with its status when that query is
  interrupted. Because recent Git releases update or delete, through any
  alias, the local ref that the first matching fetch refspec maps a pushed
  ref to (releases differ on that update and on negative refspecs, so the
  check assumes it), every pushing command (`git-push`, `git-pr-create`,
  `git-tag-push`, `git-tag-create --push`, `clean-remote-merged`, and
  `git-tag-delete`) maps each pushed ref through every fetch refspec and
  refuses a symbolic or uninspectable result, or a destination outside
  `refs/remotes/` (a tag that maps to itself may still be published), while
  planning and before each push; an interrupted check stops the whole run
  with its status. `git_remote.bats`, `git_tag_recovery.bats`,
  `git_branches.bats`, `git_local_changes.bats`, and `git_github_safety.bats`
  cover local and remote aliases, refs swapped after review, mapped
  destinations, and interrupts. Residual risk: `git switch -c`,
  `git stash branch`, and `git tag` have no `--no-deref`; a ref that turns
  symbolic between the last check and the push is still followed; remotes
  without protocol v2 (OpenSSH without `AcceptEnv GIT_PROTOCOL`, `plink`,
  dumb HTTP) cannot be cleaned remotely; and `git-push` does not check
  aliases on the server.
- System cleanup displays an applicable plan, supports dry-run, fails closed
  non-interactively, executes only unique typed confirmed records, revalidates
  cache scopes, reports partial failure, and excludes shared `/tmp` and Docker
  resources. It names the steps that use `sudo` before authorization and
  leaves lock arbitration to the package manager: no process-name scan gates
  it, and a held APT lock fails only the APT cache step.
- System cleanup resolves the npm, uv, pip, and Go caches and runs their
  cleans from `/` in a subshell, and Go with `GOTOOLCHAIN=local`, so project
  configuration in the working directory (`uv.toml` or `[tool.uv]`, `.npmrc`,
  `go.mod`) never chooses a deletion target. A uv cache must be uv's default
  directory or carry uv's `CACHEDIR.TAG` signature, read through the timeout
  service so a FIFO cannot block it, and a Go module cache must have a
  `cache/download` directory that no symbolic link reaches; otherwise the plan
  omits it with one warning. No cache path, release root, or store may be or
  contain the ZDX suite root or a directory of the repository that contains
  the working directory: the nearest `.git` holder or Git directory, as in a
  bare repository, plus the Git directory and top level that a bounded
  `git rev-parse --absolute-git-dir --show-toplevel` reports, resolved once
  per run. `sys_maintenance.bats` covers project configuration, the toolchain
  pin, the layout signatures, and the protected roots. Residual risk: the
  user's environment and own tool configuration still choose these caches,
  the tools run by name from `PATH` rather than as the validated executable,
  and `pre-commit gc` still runs in the caller's directory.
- Superseded tool versions (CLI release stores, AWS CLI v2 bundles, and nvm
  runtimes) are planned by exact name below a validated root. Execution
  resolves them again and removes only planned names that are still
  superseded. Selected, newer, and previous releases, Claude versions with a
  live installer lock, versions that a running process uses (from
  `/proc/<pid>/exe`, or a bounded `lsof` where `/proc` is absent), pinned or
  aliased nvm runtimes, and runtimes whose global packages the default lacks
  are kept; when running programs cannot be inspected nothing is removed. The
  only privileged deletion, of a root-owned AWS CLI installation, requires a
  root-owned, non-group/world-writable directory chain from `/`, bundles owned
  like their `v2` directory, and the disclosed privilege prefix.
- Developer cleanup freezes the literal and resolved project root plus its
  device, inode, and type, and matches it to the open working-directory anchor.
  Each reviewed target is stored as a relative path plus device, inode, and
  type; root and target identities are revalidated after authorization and
  around each relative removal. Discovery is bounded and NUL-delimited, does
  not follow links, and prunes `.git`, `*.git`, `.venv`, `node_modules`,
  `vendor`, `vendored`, installed-package trees of any virtual environment
  (`site-packages`, `dist-packages`, `.tox`, `.nox`), and nested repositories
  discovered from `.git` markers; a directory target containing a nested
  repository is skipped, except `.terraform/` and the dbt category's root
  `dbt_packages/`, whose clones `dbt deps` recreates. An unreadable directory is
  skipped with a warning because nothing below it can be discovered or
  removed; other discovery errors fail closed. Each discovery stream and
  marker inventory stops at one above the configured plan bound; each category is capped after its streams are
  combined, and associative first-seen deduplication caps the final plan at
  10,000 unique targets by default. An excess fails before display,
  authorization, or mutation. The filesystem root, home directory, symlinked
  or replaced roots, and changed targets are refused. Root `build/`, `dist/`,
  and Cargo `target/` are the only build directories selected (`target/` only
  with a root `Cargo.toml` or `target/CACHEDIR.TAG`), `.terraform.lock.hcl` is
  preserved, and `--keep-build` preserves all three, and the dbt `target/`,
  including their contents. The dbt category applies only beside a regular,
  non-symlinked root `dbt_project.yml`, selects root `target/`,
  `dbt_packages/`, and `logs/dbt.log*` only, and skips any dbt directory that
  contains `*.duckdb*` or `duckdb_temp*` entries; no pattern selects DuckDB
  data. `.ipynb_checkpoints` joins the Python category; `.hypothesis` is never
  selected. The complete bounded plan is shown before consent. Ordered target
  results distinguish observed removals, absent targets and work not run after
  a stop; failed post-removal root validation retains the observed effect.
  Partial timing requires a fully completed target plus an ordinary failure.
- Developer dependency updates construct and fingerprint a private plan before
  authorization. Specifier edits bind to parsed dependency-array elements and
  verify the complete resulting TOML, preserving unrelated strings, comments,
  and formatting. Normalized-name matching supports repeated declarations;
  compound constraints, markers, and newer existing minima are not rewritten.
  Publication requires the exact invocation-owned backup;
  a lock failure restores and verifies that backup and original mode. A later
  sync failure leaves the published metadata and lockfile visible and reports
  that the environment may be partial. Pre-commit autoupdate runs with
  `--freeze` against a private candidate. Its guard accepts only revision-line
  changes to immutable objects, preserves an existing object ID when the
  proposed version regresses, is incomparable, or moves the same tag, and
  installs every planned hook environment before atomic publication. Following
  an ordinary partial autoupdate failure, those same checks may publish usable
  proposals left by the updater while retaining the incomplete result and
  retry guidance. A Git transport failure may prevent candidate generation
  entirely. A failed
  environment installation or interrupted autoupdate prevents publication.
  After publication and Git hook installation it runs the applicable file-stage
  hooks with the published configuration and reports their findings; a hook
  finding returns a failure status without discarding the validated
  publication, so a repository cannot be held on stale hook revisions by a
  lint finding. A mutable non-version reference is frozen only when the
  candidate retains its exact original provenance label. If the live config
  changes during the external update,
  the command refuses to overwrite it and retains its original snapshot rather
  than risking loss of a concurrent edit. Pre-commit execution after
  synchronization uses only the exact project environment.
- Backup pruning is best effort: an owned, singly linked, regular stale copy
  is removed even when it predates the private-mode rule, and a copy that
  cannot be proven prunable is retained with a warning. Restore never relaxes
  the private-mode requirement, and pruning never fails the update whose
  backup was just published.
- `dev-update-all` freezes project-file and infrastructure applicability and
  reuses one PyPI reachability probe within its authorized invocation. It
  reports inapplicable steps as skipped and failed specifier queries as
  failures, and prints a per-step summary with direct retry commands. Chatty
  backends run with privately captured, bounded output that is replayed
  redacted only on failure; the lockfile evidence reads `uv.lock` through a
  no-follow descriptor with a 16 MiB bound, and the hook revision table is
  built from the guard's validated records. A PyPI
  failure does not block uv's configured index/cache or independent Git hook
  repositories. The probe distinguishes DNS, TCP,
  and stalled-TLS failures so an MTU mismatch behind a VPN is named instead of
  reported as a generic network error. Pre-commit skips only its public-PyPI
  package query when that probe fails. Its child Git processes use native HTTP
  low-speed limits scoped to the invocation; these are not total transaction
  or SSH deadlines and never justify terminating a mutating child. The
  aggregate blocks the pre-commit step when its configuration cannot be
  bound to the reviewed identity or dependency publication left
  `pyproject.toml` and `uv.lock` inconsistent. A decline starts no step and non-interactive use requires
  `--yes`. Interactive cleanup independently previews and confirms its exact
  targets immediately before removal; `--yes` bypasses both prompts without
  bypassing validation.
- Developer pre-commit lock interruptions restore the exact invocation metadata
  backup and original mode while retaining `130`/`143`; stage interruptions stop
  later effects, with concurrent configuration edits preserved for recovery.
  Dependency/pre-commit diffs bind bounded nofollow private snapshots before
  publication, independent of Git/index/pagers. Conservative credential terms
  and URL userinfo/query/fragment checks visibly withhold potentially sensitive
  lines before rendering; package summaries remain separate, and matching
  legitimate context can be withheld too.
- Developer temporary update workspaces freeze both the configured temporary
  root and workspace identities. Cleanup renames the proven inode to an
  unpredictable quarantine path, checks it again, and only then removes it.
  Changed paths are retained for recovery rather than recursively deleted.
  Cleanup names use the actual worker PID so forked parallel queries do not
  inherit identical quarantine names; same-EUID final pathname races remain.
  All canonical ancestors are checked for root/current-user ownership and
  safe write modes, with only the root-owned sticky exception, on setup and
  revalidation. PyPI and update temporary roots must be safely owned by the current EUID or
  root-owned and sticky; non-sticky group/world-writable roots and sticky roots
  owned by another non-root UID are refused.
- Developer restore and update publication validate the direct write
  directory owner, identity, and mode. A group/world-writable parent without
  sticky protection is refused before a pathname-based temporary is created.
- `dev-update-python` confirms before any mutating uv command when `.venv`
  exists. It requires current metadata and lock state, a CPython `.venv`, and
  a loaded `py-menu`, and selects either the sole simple `X.Y` project pin or
  the current `.venv` minor; multiple, exact, complex, or ambiguous pins, and a
  pin of another minor than `.venv`, fail before mutation. It fingerprints
  `pyproject.toml` and `uv.lock`, rechecks those inputs plus the project and
  `.venv` identities, the interpreter implementation/version, and the pin
  selection after authorization, runs `uv python install --upgrade X.Y`,
  checks the inputs again, and delegates the rebuild to
  `py-menu venv-rebuild --yes`, which owns the staged `.venv` transaction.
  `--dry-run` runs neither uv nor `py-menu`. Without `.venv`, Dev performs no
  runtime mutation and delegates selection, preview, and authorization to the
  owning `py-menu venv-python-install` workflow.
- `dev-run-audit --fix` discloses that it upgrades the project environment and
  confirms before remediation. Non-interactive remediation requires
  `--fix --yes`.
- Developer read-only gates reject known writing flags. Ruff also removes
  `RUFF_OUTPUT_FILE`, and TFLint refuses `--fix`. `dev-check-types` accepts no
  arguments, so no caller option reaches its type checkers. Project discovery
  prunes the suite's report/backup roots and eligible custom descendants by
  literal path, without preparing directories or changing permissions/ignore
  files. Invalid unused overrides cannot prune the project itself. This
  discovery scope does not attest that a state directory is safe to write.
- Developer persisted state is validated on every use rather than at load time.
  Dedicated state directories must be literal, owned, mode `700`, identity
  stable, inside the project or home, and free of symlink components. State
  files must be owned, singly linked regular files with no group or other
  access. Backups and reports use private no-clobber publication. Readers
  require exact mode `700`; a writer may restrict an already owner-controlled
  dedicated directory to that exact mode. Automatic restore accepts only the
  exact invocation backup.

- Every destructive or multi-object VPN workflow computes its plan first,
  prints it, and only then confirms. `vpn-off-all`, `vpn-profile-rename`,
  `vpn-config-restore`, and `vpn-profile-remove` support `--dry-run` and
  `--yes`; a declined confirmation changes nothing and returns `0`, while a
  missing terminal without `--yes` fails closed with a non-zero status.
  `--yes` skips only the prompt: `vpn-profile-remove --yes` keeps the backup
  unless `--with-backup` is also given, so the flag can never widen the target
  set. Rename follows its matching backup and cached pointers and reports any
  partial failure. Restore publishes one bounded
  `<name>.conf.pre-restore` undo copy and the restored profile through
  same-directory atomic operations.
- VPN rename/removal inspect live Interface `SaveConfig`; restore also checks
  the selected incoming backup. Enabled values require proven inactivity
  before an executable plan or authorization and again after authorization
  before family/pointer mutation. Unknown state fails closed, including dry
  runs and `--yes`. The nonprompting reader checks complete bounded raw bytes
  and before/after leases; this is not an atomic snapshot. Disabled/absent
  values retain ordinary activity/consent policy. Reviewed retained hooks
  remain allowed. Generated DNS hooks must belong to the actual Interface
  section; a misplaced existing block refuses publication, and strip success
  is not general configuration validation.
- VPN tunnel up and down execute the exact absolute validated profile path,
  binding its directory and file identity across authentication. Their
  `wg-quick` output goes to the core's private, bounded, identity-checked
  capture directory and is replayed, with credential-like lines redacted,
  only when the transition fails. A missing or
  unsafe profile refuses disconnection rather than selecting a same-name file
  from another directory. On macOS, where a profile's tunnel runs on a
  `utunN` device, a disconnect freezes the device and the identity of
  wg-quick's root-only `.name` record before authentication and aborts when
  either changed; a device without such a record is reported but never
  targeted, and an ambiguous pairing is read through sudo or reported as
  locked rather than guessed. Reconnection and default connection fail when live
  state is unreadable. Interrupted sudo authentication and WireGuard probes
  do not trigger fallback work; protected profile existence, metadata, and
  checksum reads retain their interruption status through tunnel control.
  Tunnel interruptions stop later batch targets
  and exit the manager while cleaning its private preview state.
- File mutations are confined below an owned, non-group/world-writable current
  directory, which may be reached only through trusted aliases (the core
  trusted-directory rule) and is checked by its canonical path. Exact plans
  reject links, special files, hard-linked regular files, overlapping trees,
  unsafe destination parents, and mount crossings. Linux and WSL compare
  paths with a bounded `/proc/self/mountinfo` snapshot per pass, which also
  lists bind mounts; macOS compares device numbers, which suffices without
  bind mounts; other kernels fail closed. Where `mv` lacks `-T` (BSD), the
  post-move identity checks detect a destination directory that appeared
  after review, and nothing is deleted.
  Output overwrites freeze both metadata and SHA-256 content. Archive creation
  and extraction verify publication postconditions. Every archive tool, the
  tar capability probes, and the extraction listing and extraction run
  without the option variables those tools read (the list in `file-menu.md`
  § Archive boundary, such as `TAR_OPTIONS`, `ZIPOPT`, `GZIP`, and `LZOP`),
  read-only ones included, so an inherited `TAR_OPTIONS=--remove-files`
  cannot delete the inputs. When the inputs change after the tool ran, the
  unpublished archive stays in its private staging directory, is reported as
  a recovery path, and the command returns 1 (`file_recovery.bats`); the user
  removes that directory. Large-file and junk-file
  deletion rename the exact reviewed object to a sibling quarantine and delete
  only that identity, retaining and reporting recovery data on failure. Junk
  discovery matches only exact regular-file names, never follows links, prunes
  `.git` directories and generated, vendored, and installed-package trees, is
  bounded to 12 levels and the File inventory limits, and skips an unreadable
  directory with a warning. Each candidate is screened against the per-target
  boundary first: a foreign-owned, group- or world-writable, or hard-linked
  junk file is skipped with a counted warning instead of refusing the plan. An
  untrusted or changed directory above any candidate still refuses the whole
  run, and revalidation after authorization stays strict. TAR extraction
  first matches a private source snapshot, then uses that same object for
  preflight and extraction; it limits names, exact file sizes, total bytes,
  entries, types, traversal, links, and realized members before a new
  destination is published. Validation compares decoded high-byte octal
  listing escapes with the realized member bytes and refuses unsupported
  escapes. File capability probes close stdin and use ten-second deadlines.
  zstd TAR archives (`.tar.zst`, `.tzst`) take the
  same path with explicit `--zstd`; every compressed extension similarly binds
  its one codec to both listings and extraction. Plain `.tar` reads the frozen
  snapshot on stdin and refuses compressed magic without an autodetected
  decoder. They meet the same snapshot, preflight, bounds and realized-member
  checks. Root directory members cannot overwrite staging metadata, and
  cleanup reports retained original-identity data or an unverified replacement
  or inaccessible path without deleting that replacement or repairing
  permissions recursively. Absence requires a searchable canonical parent.
  Creating or extracting one requires a GNU tar that accepts `--zstd`,
  confirmed by a bounded `--zstd --version` probe that starts no compressor,
  and an executable `zstd` on `PATH` that is not below a WSL Windows drive; a
  missing requirement is refused before planning. As with gzip, xz, and
  bzip2, GNU tar runs `zstd` from `PATH`, so the decompressor shares the
  user's `PATH` trust boundary. 7-Zip used to match a literal `*` or `?` in a
  reviewed input as a wildcard, so unplanned files that skipped the link,
  mount, and ownership checks could enter an archive. 7z creation now requires
  a 7-Zip that accepts `-spd` and `-sae` (for example p7zip 16.02 or `7zz`),
  confirmed by a bounded `7z i -spd -sae` probe before planning, and runs
  `7z a -spd -t7z -sae --`; zip runs with `-nw` under the fixed private
  staging name `archive.zip`. Every format is published under exactly the
  reviewed output name, and `--format` alone selects the format
  (`file_platform.bats`). Real 7-Zip and Info-ZIP binaries are verified only
  by hand.
- Trash publication binds the exact record inode/content and private `files/`
  identity before and after each rename. Lost reservations refuse success;
  no-clobber compensation requires the unchanged parent and vacant original
  path, and reports verified retained data when it cannot restore it. Record
  publication, withdrawal and cleanup retain `130`/`143` and stop later targets.
  All selected purge trees validate before the plan and again after consent
  before deletion. Owner read/write/search is required on every trash directory
  without automatic chmod; ordinary owned `644` payloads remain valid inside
  private `700` containers. Bounded reserved-quarantine inventory reaches only
  their direct `files/` and `info/` children, names them on stderr without new
  IDs/schema fields, and adds exact safe targets to a reviewed `purge --all`.
  A reserved name is not proof of origin; same-EUID final races remain.
- `file-trash` is the one File mutation outside the current directory. `put`
  plans its targets under the same per-target boundary, plans a symbolic link
  as the link itself below a canonical trusted parent and never follows it,
  refuses the trash, a directory containing it, and paths inside it, and
  accepts a directory only when the deletion engine's recursive check passes,
  so each reviewed tree is eligible for later purge. Items move only by the
  no-clobber `mv` adapter after the source and destination match by device
  number and, on Linux and WSL, by nearest mount point, so a cross-filesystem
  or bind-mount move is refused instead of becoming a copy and delete.
  `restore` never replaces an existing path or recreates a missing parent,
  and writes only to a recorded absolute, normalized path whose parent is a
  canonical directory that the user owns and others cannot write, below
  trusted ancestors. `purge` deletes through the same quarantine engine,
  which removes a reviewed link as the link itself. Every plan supports
  `--dry-run`, fails closed without a terminal or `--yes`, and revalidates
  items, records, parents, and absent destinations after authorization and
  before each move.
- Py lifecycle mutations accept only `.venv`, `venv`, or one safe direct child
  of `.virtualenvs` below an owned project. Creation freezes the absent target.
  Discovery validates literal NUL-delimited paths and skips unsafe candidates.
  An incomplete inventory fails closed. Environment creation, Python pinning,
  and package mutations mask group and other write bits in their child
  processes while retaining stricter caller permissions.
  Failed creation reports a partial target inside the reviewed project.
  A verified rebuild publication remains distinguishable from workspace cleanup
  failure, which calls for inspection of any partly removed old data.
  `venv-rebuild` replaces only the project `.venv` of a uv project: it
  freezes the project root, the `.venv` and interpreter identities, and the
  `pyproject.toml`, `uv.lock`, and `.python-version` fingerprints, refuses
  mounts at or below `.venv` and a uv workspace above the project, builds a
  relocatable replacement with a uv-managed CPython of the same minor in a
  private mode-`700` workspace below the project without downloading a
  runtime, locked-syncs it with project redirection variables removed,
  verifies the staged identity and interpreter, revalidates every identity
  before swapping by rename, restores the exact original after a failed
  publication, and keeps a reported recovery workspace after an interrupt or
  an unverifiable rollback; every other target fails closed. Removal fingerprints the target and parent,
  rejects nested mounts (a bounded mount-table read on Linux and WSL, an
  `lstat` device walk on macOS, refusal elsewhere), renames into a private
  same-parent quarantine, and
  revalidates the exact environment before recursive deletion. Package
  mutations freeze project metadata, lock state, backend, or the exact local
  environment interpreter after authorization. That interpreter must not be
  group-writable, except a root-owned python.org framework interpreter on
  macOS whose only group writer is `admin`, the administrators who can
  already act as root; the exception is limited to
  `/Library/Frameworks/Python.framework/Versions/<version>/bin` below
  ancestors that pass the ordinary rule. Poetry detection fails closed and
  ambient `pip` is never a fallback.
- Environment changes no user files. Its private picker capture paths must
  prove that they are owned direct children of the expected root before
  permission changes or cleanup can touch them; malformed multiline output from
  a single-select picker fails closed.
- Workspace deletes no user data. `ws-clone` refuses any existing
  destination, including a symbolic link, and never creates `WS_BASE_DIR`
  itself. It clones into a mode-`700` staging directory next to the
  destination, publishes with a no-clobber rename followed by an identity
  check, and recursively removes only that staging directory, after a failed
  or interrupted clone and only while its name, owner, device, and inode still
  match the directory it created. A destination that appears during
  publication leaves everything in place for inspection.

**Residual gaps.**

- `dev-run-hooks` and `dev-run-ruff-format` rewrite files without a separate
  confirmation. That is their documented purpose, but it means a
  `dev-run-all-checks` run on a project with formatting hooks can modify the
  working tree.
- System cleanup, File, and Py deletion controls have focused BATS coverage
  in the repository gate; real macOS, DrvFs, and cross-filesystem behavior is
  verified manually. The trash's cross-filesystem refusal is tested with a
  mocked device change and a fixture bind mount, not a second real
  filesystem.
- The trash's same-filesystem check and its rename are separate steps. A
  same-EUID process that mounts over the trash or a source in between, such
  as with a user FUSE mount, could let `mv` fall back to copying; the
  post-move identity check reports it, and the data stays in the trash.
  `file-trash restore` writes outside the current directory by design, to
  the recorded original path under the checks above.
- Developer identity checks narrow but cannot eliminate the final race between
  the last userspace comparison and `rm` or atomic rename when a hostile process
  runs with the same EUID. Portable Zsh does not expose a common
  handle-relative unlink API for every supported host.
- External package managers, hook runners, runtimes, and linters retain their
  own transaction semantics. Developer can restore the project files it owns
  and propagate failure, but cannot generically reverse every external-tool
  side effect. In particular, `uv python install --upgrade X.Y` can change
  uv-managed global Python installations and is not part of the recoverable
  `.venv` transaction that `dev-update-python` delegates to
  `py-menu venv-rebuild`; it remains in place when that rebuild fails or is
  refused.

**Required treatment.** Build an immutable plan, canonicalize targets, reject
protected roots, show exact scope, support dry-run for broad operations, fail
closed non-interactively, and report partial failure.

### T4. Privilege escalation or confused-deputy behavior

**Risk.** Unvalidated input, a downloaded file, or a broad command is executed
through `sudo`, or a keepalive outlives its operation.

**Current controls.**

- VPN treats hidden profile paths below an unsearchable existing ancestor as
  unsafe, rather than absent. Missing-directory creation requires actual parent
  search access before consent and after authentication, without permission repair.

- VPN validates supplied create/rename/remove names before runtime access.
  Missing directory creation freezes the complete absent chain and nearest
  existing parent, then renews both after authentication. Executable trust
  follows every literal link hop and its parents, bounded to 40 hops, while
  preserving the existing root/user and Darwin admin-group policy. Unsafe
  profile directories expose no runtime or completion inventory. Rename and
  removal disclose frozen platform-mapped argv, including conditional
  rollback, before credentials or active-tunnel authentication. Exact private
  recorders cover refusals and safe controls; these pathname observations
  retain final replacement races and do not establish native host acceptance.

- System confirmation consumers distinguish deliberate decline, operational
  prompt failure and returned interruptions before mutation. Snap refresh
  discovery bounds stdout and stderr independently, counts only a complete
  successful data inventory, and uses the existing capture policy for failure
  diagnostics. Core-loaded default logging escapes and redacts them; verbose
  and standalone output retain their existing streaming behavior. The private capture directory and
  files retain owner-only modes and their recorded identities through final
  consumption. These pathname checks retain final replacement races, and the
  existing standalone watchdog mixed-lifetime residual remains unchanged.
  Static unsafe cleanup targets are omitted individually; dynamic inventory
  failures still refuse work. Snap and telemetry plans name every target,
  preserve dry-run identities, and report actual effects separately from
  refusals and commands that failed. Confined finite fixtures and a Linux PTY
  exercise these controls; they do not establish native package transactions
  or physical signal acceptance.

- System update-lock release scopes the fallback descriptor-close stderr
  redirect. Failure cannot silently discard later session diagnostics, and
  the owned descriptor state is cleared. `sys_session_safety.bats` exercises
  the failed-unlock branch with separate streams; it performs no host update.

- The process browser freezes native start identity in its private snapshot;
  public list records retain their six fields. Port signaling rescans socket
  ownership after authentication and before the final process fingerprint.
  Direct Snap, journal, APT-cache and foreign-owner AWS cleanup announce and
  authenticate once, then perform resource-specific revalidation before
  nonprompting elevation. Aggregate cleanup retains independent user work
  after ordinary authentication failure and stops after `130` or `143`.
  AWS and Starship Homebrew calls clear inherited askpass, require the fixed
  failing Darwin guard and release it through `always` while preserving
  child status. Both reviewed executable fingerprints are renewed after
  guard setup and before execution. These are confined fixture controls; native start-time
  resolution, final signal races and external package transactions remain
  residual boundaries.

- Privileged operations generally call `sudo` only when required.
- System resource actions retain per-operation authentication without a
  keepalive. The update aggregate is the bounded exception: after
  authorization it reuses a valid non-interactive sudo timestamp or announces
  and performs one `sudo -v` when an interactive prompt is required. During
  the initial consecutive privileged entries, an invocation-owned child runs
  only `sudo -n -v` with closed stdin, once at start and then every 30
  seconds. On macOS this scope includes the adjacent Homebrew entry because
  casks can require sudo. The refresher cannot prompt, and every privileged
  command constructed by ZDX uses `sudo -n`. Because sudo's default timestamps
  are per terminal session, the worker is a process substitution of the
  invoking shell: it shares that session and controlling terminal, stays out
  of the caller's job table, and so produces no asynchronous
  `[n] ... terminated` or `done` UI. A refresher that cannot renew the
  timestamp in that session (for example under `timestamp_type=ppid`) is
  stopped with a visible warning instead of failing silently, and a worker
  whose caller has exited stops without refreshing. Its handle binds the
  worker PID to the caller's descriptor for a private status pipe and that
  pipe's device and inode. Cleanup signals the PID only while that open pipe
  proves the worker still runs, so a reused PID cannot be signaled, then
  requires a bounded acknowledgement and the end of the pipe after the last
  privileged entry; an `always` block performs the same ownership-scoped
  lifecycle on early failure, return, or interruption. Renewal of a real sudo
  timestamp is verified only through session and terminal identity and a sudo
  mock. A direct `update-apt` invocation
  authenticates once; its refresher uses only `sudo -n -v`, every later signal
  or package operation that requires elevation uses `sudo -n`, and the worker
  is owned only for that APT sequence with the same `always` cleanup.
- `update-system` validates and displays the single stable
  `${HOME:A}/.zdx-update-system.lock` path while planning. The canonical home
  must be effective-user-owned, symlink-free, searchable, and not group/world
  writable. Neither shared `/tmp` nor runtime/cache availability can select a
  second lock domain. The persistent mode-`0600` file is a single-link regular
  file whose descriptor/path identity is checked.
  After authorization, it opens the persistent mode-`0600` file and
  `zsystem flock -t 0` refuses overlap immediately before any update entry.
  Descriptor cleanup releases the lock on every exit path while the file is
  never unlinked and remains reusable. A nested invocation refused because
  this shell already holds the lock leaves the outer descriptor untouched.
- System process, listener, and service actions show an exact target, confirm
  it, and revalidate identity or state before the final operation.
- APT signing-key renewal elevates only the exact announced
  `sudo -n <trusted install> -m 0644 -o 0 -g 0 <staged-key> <keyring>`
  argv, and its rollback the same argv with the keyring's previous mode and a
  private copy of the previous content. Download, parsing, conversion, and
  key-ID binding run unprivileged; the trusted `install` program is resolved
  to an absolute, root-owned path that group and other users cannot write.
- Foreign-process signals and systemd mutations scope `sudo` to the final
  validated `kill` or `systemctl` call. They revalidate before `sudo -v`,
  revalidate after authentication, and execute the final action with
  `sudo -n`. Launchd uses the current user domain.
- APT is the first entry immediately after aggregate authorization and
  pre-authentication. Planning never calls the generic package-manager busy
  detector: its only process discovery is the exact unattended fingerprint,
  and the single native APT attempt remains the sole lock arbiter.
  Before any signal, a non-link dpkg journal must be empty and a bounded
  `dpkg --audit` must be clean. The audit resolves absolute `env` and `dpkg`
  programs whose files and directory chains are root-owned and not
  group/world-writable, then runs them under fixed `env -i`. A dirty or
  unverifiable state fails without signaling the current owner, avoiding
  abandonment of the process that may be able to finish the transaction. Only
  after that check, immediately before the single mutation sequence, a
  root-owned pidfile, exact command, stable start identity, automatic apt-daily
  cgroup, safe packaged program, and enabled minimal-step behavior permit one
  cooperative `SIGTERM` through the validated root-owned `/usr/bin/kill`.
  An argv containing the `--no-minimal-upgrade-steps` opt-out, including any
  abbreviation accepted by `optparse`, makes the process ineligible.
  The real process's `/proc/<pid>/status` must also contain a valid `SigCgt`
  mask with SIGTERM marked as caught. Every fingerprint reconstruction and
  revalidation checks that bit; a missing, malformed, or cleared mask prevents
  the signal rather than trusting package version alone.
  Both supported `MinimalSteps` spellings are queried and revalidated by
  bounded, fixed-`env -i` calls to absolute `env` and `apt-config` programs
  whose files and directory chains are root-owned and not group/world writable.
  Caller `APT_CONFIG`, `PATH`, proxies, and exported-function state cannot
  authorize the signal. A separate bounded, single-record package query uses
  trusted absolute `env`, `dpkg-query`, and `dpkg`, fixed `env -i`/`PATH`, and
  closed stdin to prove the package is installed and compare its Debian
  version. A validated leading numeric Debian epoch is removed before the
  upstream-version comparison, preventing an epoch from falsely satisfying the
  feature gate. TERM is allowed only at normalized 0.94 or newer. The 0.94
  line implements OR/default-false semantics, requiring at least one supported
  `MinimalSteps` spelling to be explicitly true. Version 0.95 and newer use
  AND/default-true semantics: both effective values must be true, with each
  absent key treated as true. Missing, old, or ambiguous package state cannot
  authorize a signal. The gates encode upstream commits `5f013f8`
  (TERM support in tag 0.94) and `16fb837` (true-by-default `MinimalSteps` in
  tag 0.95), and are repeated immediately before signaling.
  Identity is checked before and after `sudo -v`, and the signal uses
  `sudo -n`; every other owner is left untouched. A validated opt-out disables
  the signal without selecting a wait. The single APT entry uses
  `DPkg::Lock::Timeout=0`, `Acquire::Retries=0`, `Dpkg::Use-Pty=0`,
  `Dpkg::Options::=--force-confdef`, and
  `Dpkg::Options::=--force-confold`. Simulation and mutation use a validated,
  absolute, root-owned, non-group/world-writable `env -i` with only fixed
  nonexistent HOME/XDG roots, locale, system path, terminal, debconf, and
  apt-listchanges settings, plus closed stdin. `APT_CONFIG`, proxy variables,
  exported-function encodings, and all other caller or post-sudo state cannot
  reach APT; required proxies must live in root-owned APT configuration. These
  controls prevent terminal, debconf, apt-listchanges, and conffile prompts.
  There is no polling, sleep, or lock retry; the only repeated APT call is the
  single index refresh that verifies a renewed signing key. A native lock
  refusal therefore fails that entry immediately; the default aggregate then continues with its
  subsequent authorized entries. The path never stops timers, deletes lock
  files, or automatically repairs an uncertain dpkg state. Normal APT phased
  policy remains the default. Explicit `--include-phased-updates` consent adds
  only `APT::Get::Always-Include-Phased-Updates=true` to the APT simulation and
  every APT mutation; the aggregate does not forward it to other entries.
  After the mutation sequence, including when a failed mutation skips later
  phases, the trusted dpkg journal and audit checks run again. Failure
  suppresses the completion message and reboot-marker inspection and returns
  non-zero. A clean post-audit permits advisory inspection of the safe
  `/run/reboot-required` marker even after a mutation failure; ZDX does not
  reboot or alter the transaction result.
- DNF5 elevation always runs the same fixed wrapper under a trusted root-owned
  Zsh. Bounded version and main-config probes separately use a validated
  absolute, root-owned, non-group/world-writable `env -i` executable with
  non-existent HOME/XDG
  roots, a fixed system `PATH`, `LC_ALL=C`, `TERM=dumb`,
  `DNF5_FORCE_INTERACTIVE=0`, and `PYTHONNOUSERSITE=1`; inherited plugin,
  loader, Python, and user-config inputs cannot affect those probes. The
  version parser selects a fixed compatibility path. DNF5 5.0/5.1 deliberately
  do not depend on or run the main-config probe, including on 5.1 builds that
  provide it, and pass no persist directory. DNF5 5.2/5.3
  require one `installroot=/` and normalized absolute `persistdir`, with no
  lock capability. DNF5 5.4+ additionally requires one unambiguous boolean
  `skip_system_repo_lock` capability or fails closed. The privileged command
  starts the trusted absolute `env -i` with only the fixed environment, then
  invokes Zsh. Wrapper positional argv contains only mode, lock path, optional
  frozen persist directory, and validated absolute DNF and `env` programs; no
  secret assignment appears in argv or UI. No inherited environment reaches
  Zsh; root-owned `/etc/zshenv` is the remaining system startup-file trust
  boundary. The wrapper revalidates both programs, then a second trusted
  `env -i` starts DNF with the same fixed environment. This discards all caller
  and post-sudo variables, including proxies and exported-function encodings
  with names that Zsh cannot enumerate through `$parameters`. Required proxy
  policy must live in root-owned DNF configuration. DNF5 5.0/5.1 use sanitized wrapper mode `0`
  with only `--installroot=/`; DNF5 5.2/5.3 use mode `0` with the frozen persist
  directory. Their transaction locks remain non-blocking.
  Wrapper mode `1` for DNF5 5.4+ revalidates the path, its components, lock
  file, and absolute DNF5 program, acquires the same whole-file `fcntl` write
  lock through `zsystem flock -t 0` before starting DNF5, and holds it while
  passing only `skip_system_repo_lock=True`; the separate transaction lock
  remains enabled. The outer wrapper and inner DNF process both receive closed
  stdin. The exact fixed wrapper path and resolved `sudo -n` prefix are shown
  without elevating computed shell text or environment values.
- Homebrew performs its own resource-lock arbitration; ZDX does not infer a
  lock from process-name or argument substrings. A native Homebrew failure is
  isolated to that aggregate step. `update-brew` resolves one absolute
  executable path and invokes it directly; retry, analytics, askpass, and
  no-auto-update policy use local exports, not an `env` command that a caller
  function could intercept. On Darwin, the validated fixed
  `SUDO_ASKPASS=/usr/bin/false`, or when that file fails the root-owner, link,
  and mode validator a private mode-`0700` script below the validated
  temporary root that only exits `1` and is removed after the run, makes
  Homebrew's internal `sudo -A` fail instead of prompting when the shared
  timestamp is unavailable. Without either, the Homebrew run is refused. The
  mandatory
  `brew upgrade --no-ask` avoids Homebrew ask mode silently skipping an
  authorized non-TTY mutation while returning success. Linuxbrew does not use
  the Darwin-only askpass guard. Every Homebrew phase receives closed stdin.
- System package operations resolve direct-root versus narrow `sudo`
  execution immediately before the final package-manager command. Their UI
  renders the exact resolved prefix: `sudo -n` when escalation is required and
  no prefix for direct-root execution.
- `zdx-doctor` installs only package names from its fixed dependency table
  that match a strict name pattern. It resolves the package manager and
  `sudo` to absolute paths that must be root-owned and not writable by group
  or other users (Homebrew may belong to the user and never runs through
  `sudo` or as root), shows the exact numbered command lines, and prints them
  without running anything under `--dry-run`. After an interactive
  confirmation it rebuilds the plan and requires it to be identical, with
  every planned command still missing, authenticates once with an announced
  `sudo -v`, revalidates again, and runs each line with `sudo -n` and closed
  stdin. When `sudo -n` stops working after `sudo -v`, as with
  `timestamp_timeout=0`, it prints the remaining commands instead of
  prompting again; a failed step stops the plan. Without a terminal it
  installs nothing.
- The doctor keeps unknown probe results separate from verified missing
  commands. An uncertain version or secondary check never contributes an
  inferred package. Independent verified missing commands may still form a
  safe plan; dry runs retain a nonzero diagnostic verdict while unknown facts
  remain. Explicit declines remain successful public outcomes. Returned
  `130`/`143` from confirmation, privilege, or install execution is preserved.

**Residual gaps.**

- A PID or service can still change after the final userspace comparison and
  before the kernel or service manager receives the operation; the smallest
  possible command scope limits but cannot eliminate that race.

**Required treatment.** Keep discovery unprivileged, validate twice, display the
exact operation, scope `sudo` narrowly, clean keepalives on every path, and
never elevate downloaded or user-computed shell text.

**VPN privilege controls.**

- The VPN suite elevates through four primitives with one sequence: announce the
  exact privileged operation, authenticate once with `sudo -v`, revalidate the
  target, then run each narrow transaction primitive with `sudo -n --`, which
  cannot prompt. Revalidation after authentication is tested by removing the
  profile between the two calls. Directly readable paths never escalate:
  listing profiles, checking backups, and rendering previews record no `sudo`
  call at all.
- `vpn-config-edit` uses `sudoedit`, which copies the file, runs the editor as
  the invoking user, and reinstalls the result as root, so an editor shell
  escape such as `:!sh` in Vim never yields a root shell and `$EDITOR` is not
  word-split into a root command. There is deliberately no fallback to
  `sudo $EDITOR`; when sudoers forbids `sudoedit` the command reports the
  failure and changes nothing.
- Imported profiles cannot introduce commands that `wg-quick` would
  execute as root. Import accepts only a private, singly linked, current-user
  regular file no larger than 1 MiB. The validator reads it once and parses it
  in Zsh the way `wg-quick` does, under `emulate -L zsh` and the C locale, with
  no pipeline status deciding a rule: it strips `#` comments, takes the key
  before the first `=`, trims whitespace including carriage returns, and
  compares keys and section headers without letter case. It requires exactly
  one `[Interface]` and at least one `[Peer]` section and refuses every
  `PreUp`, `PostUp`, `PreDown`, or `PostDown` key in any section. The earlier
  `head | grep -q` check passed a padded profile whose lower-case `[interface]`
  carried a `PreUp` hook when the caller's shell set `PIPE_FAIL`;
  `vpn_hardening.bats` now runs the validator under default options,
  `PIPE_FAIL`, and `emulate sh`, and imports end to end with `PIPE_FAIL` set.
  NUL and other control bytes are refused first, because wg-quick's bash
  `read` drops NUL bytes and `Post<NUL>Up` would otherwise evade the text check
  and still run as root. Import fingerprints the source around a private
  staging copy, validates the staged copy again, and atomically installs
  validated mode-`600` content without replacing an existing profile. Residual
  risk: the macOS `wg-quick` from Homebrew `wireguard-tools` is assumed to
  parse like the Linux script.
- Every VPN public command, the `vpn-menu` router, and the `_vpn_dispatch`
  dispatcher start with `emulate -L zsh`, so once the suite is loaded, options
  inherited from the calling shell, such as `KSH_ARRAYS`, `PIPE_FAIL`,
  `NO_UNSET`, `SH_WORD_SPLIT`, or `emulate sh`, cannot redirect a target, skip
  a validation, or change a reported result. `vpn_interface.bats` checks each
  entry point after lazy and eager loading and compares safe paths, dry runs,
  and a clean import across such callers. Core lazy stubs retain literal
  command identities, and owned-module parsing isolates caller aliases and
  options. `core_option_boundaries.bats` also exercises a cold
  `vpn-menu --help` under `KSH_ARRAYS` and `emulate sh`.
- The WSL DNS hooks the VPN suite writes are executed by root on every tunnel
  transition, and their resolver address comes from an imported profile's
  `DNS =` line. The value is validated as a strict comma-separated list of at
  most eight semantically valid IP literals and refused otherwise, so a
  downloaded profile cannot inject code into the root-executed `sh -c` body;
  each configured fallback must be exactly one valid IP.
  A sentinel is trusted only when its exact complete generated hook block is
  present, so a partial or imitated marker cannot bypass hardening.
  Patching fingerprints the profile and directory, builds an owner-only staged
  result, asks `wg-quick strip` to parse it through the announced sudo
  boundary (wg-quick escalates itself for `strip`) before publication,
  revalidates after authentication, and replaces the live profile atomically.
  A symlinked `/etc/resolv.conf`, which `chattr` cannot pin, is refused. The
  original remains untouched on validation or parse failure. The IPv6
  compatibility rewrite is also staged and parsed, keeps a one-time backup, and
  prevents `wg-quick up` when no required IPv4 value can be retained.
- VPN reads protected profile metadata with one fixed program,
  `zsh -f -c <program> zdx-vpn-stat <path>`, run by a root-owned zsh whose
  file and directories only root can change. The path is a positional
  argument, never program text, and the record has the unprivileged
  fingerprint format without GNU-only `find -printf` or `-perm /` probes.
  Privileged installs use `install -o 0 -g 0`.
- The WSL IPv6 compatibility rewrite strips `::/0` only when
  `wslinfo --networking-mode` reports NAT or the host has no IPv6 default
  route; under mirrored networking with IPv6 it would otherwise send IPv6
  outside the tunnel. When the resolver pin cannot hold (no `chattr`, or a
  filesystem without Linux attributes such as WSL1's), hardening warns instead
  of letting the hook's `chattr … || true` fail silently.
- **macOS trust boundary.** Homebrew installs `wg-quick`, `wg`,
  `wireguard-go`, and Bash owned by the user, and root runs them on every
  tunnel transition; a user-owned Homebrew profile directory likewise lets the
  user's processes add `PostUp` hooks that root runs. Any process running as
  the user can therefore obtain root on the next VPN transition. The suite
  narrows this to the user account and makes it explicit: it runs
  `sudo -n -- <bash 4+> <wg-quick> up|down <profile>` with absolute paths and
  announces that exact argv; it resolves `wg` and `wireguard-go` beside
  `wg-quick`, because wg-quick prepends its own directory to `PATH`; it refuses
  each of these files when the file, a link on its path, or any directory
  above them is owned by another account, writable by other users, or
  writable by a group other than `wheel` or `admin` (Homebrew's prefix is
  group-writable by `admin`, whose members can already use sudo); and
  because the default macOS sudoers keeps the caller's `PATH` instead of a
  `secure_path`, it runs its fixed file primitives from `/bin` and `/usr/bin`
  and refuses any other bare command name before sudo. The preferred profile
  directory is the root-owned `/private/etc/wireguard`; a Homebrew directory
  is selected only when it already holds profiles and the system directory
  does not exist. A user who needs a root-only boundary must install the
  tools and profiles where only root can change them.
- On macOS, `sudoedit` refuses a user-writable directory, so a profile there is
  edited as a private copy by the user's editor, never through sudo, and
  published atomically only after it is revalidated; a root-owned profile in
  such a directory is read and reinstalled through the announced
  `install -m 600 -o 0 -g 0` path.
- `vpn-mtu-probe` is unprivileged by construction. It lists WireGuard devices
  with `wg show interfaces` directly, never through the suite's warm-`sudo`
  fallback, reads no profile file, and only prints the MTU changes it
  recommends, including the WSL `[boot]` line; the `sudo` recorder proves no
  elevation in its tests.

**Residual requirement.** On Linux and WSL, VPN privileged helpers pass fixed
command names and validated arguments to `sudo -n`. They rely on the host
retaining sudo's normal trusted `secure_path`; a sudoers policy that preserves
an attacker-controlled `PATH` is outside the suite's trust model. On macOS the
pinned primitives and validated absolute tool paths remove that dependency,
but not the user-account trust boundary above. The VPN smoke workflow brings
one real test tunnel up and down through the suite on Ubuntu and macOS runners
with passwordless sudo, which exercises the macOS runtime record, device
pairing, and routes; WSL networking, the DNS hardening, and interactive or
password-protected sudo remain verified only through mocks.

### T5. Compromised remote installer or artifact

Developer pre-commit maintenance is a remote-code action. Direct execution
prints configuration/project hashes, dynamic package and configured-hook
scope, fixed operations and file-rewrite effects before explicit consent;
`--yes` skips only confirmation. Aggregate consent includes a configuration
identity/content fingerprint that the child revalidates before its first
mutation. Unknown or changed facts block that child. The passive preview
passively validates installed metadata interpreters and runner paths before
capability, environment, module or script qualification, including cached
candidates. It freezes invocation links, executable/ancestor identities,
ownership, modes and bytes through a validated installed hash utility, then
rechecks before reuse. Legitimate project interpreter links keep their argv
identity. UV metadata discovery is offline, forbids Python downloads and skips
unavailable Apple placeholders. Missing safe interpreters, runners or hash
utilities refuse without installing them. Its candidate and cache are private,
with no new builds, hook installation/run or project publication.
Repository display labels omit URL credentials. Installed dependencies,
upstream Git behavior and same-EUID races remain trust boundaries; revision
pins do not review upstream code. `dev-update-lock` remains unchanged: its
configured package resolution/builds and sync can execute code without the
pre-commit trust prompt.

**Risk.** A moving `latest` archive or installer script is replaced upstream or
in a compromised release channel and then installed, potentially as root.

**Current controls.**

- APT key renewal requires a complete bounded source inventory. Multi-valued
  keyring paths and physical aliases count as consumers. Unresolved consumer
  identities, unreadable, changed, oversized or truncated
  observations cannot establish a dedicated keyring. deb822 type words include
  tabs. Unsupported one-line quote/escape/comment/encoding syntax and unusual
  ASCII control whitespace fail closed before parsing can hide consumers;
  ordinary CRLF and valid fingerprint selectors have positive controls.
  Unparsed deb822 lines and orphan continuations cannot be silently
  omitted to authorize a renewal.
  Verification interrupted with `130` or `143` restores the prior key
  rather than accepting earlier fetch output, and source-read interruptions
  stop planning/refresh work. Confined key-scope fixtures cover these controls.
  The source snapshot and final file checks retain concurrent configuration
  and replacement races; publisher transport, GPG and installed tools remain
  trusted.

- System binds fzf checkout ownership and AWS CLI/Starship package ownership
  to the canonical active executable. Trusted manager inventories cannot let
  an inactive formula claim an unrelated binary. Executable identity, write
  mode and SHA256 are checked before manager observations and renewed before
  a reviewed fzf pull; refused cleanup tools never execute. Active-ownership
  fixtures exercise changed targets, unsafe managers and interrupted discovery.
  Installed managers, their libraries and upstream artifacts remain trusted;
  these checks retain a final revalidation-to-execution race.

- System safe-only derives its bounded policy from the five current
  remote-code fixture entries, including AWS CLI and Starship. Their installed
  owner updates require an explicit trust decision and passive dry-run plans.
  Homebrew retains its native mutation classification with reviewed dynamic
  package, dependency and cache scopes. Program paths, canonical targets,
  ownership, write modes, file identities, SHA256 and installation roots are
  frozen before review and checked again before delegation. After consent,
  frozen executable comparisons precede owner observations as well as mutation,
  so a replaced manager cannot execute its prefix or inventory query first.
  Failed previews or identity observations block execution. Trust fixtures cover substitution,
  failed probes and interrupted phases. Installed managers retain artifact,
  transport, library and interpreter trust; a final check-to-execution race
  remains. Legacy vendor self-updaters classified as mutating retain a
  classification/control audit gap: this bounded change grants no exemption
  from the development remote-code delegation contract.

- System never executes fzf's installer. Its tracked version selects an exact
  official release; a unique matching upstream checksum is required before
  any executable archive request. SHA256 precedes archive inspection or
  staged version execution. Only one regular `fzf` archive member is accepted,
  and reviewed binary/integration targets use revalidated staged replacement.
  New stage paths, parent and file identities, ownership, single-link regular
  type, empty size and private mode are proved before descriptor writes or
  cleanup authority; an unexpected allocation result is left untouched.
  Zsh integration is generated offline. Integrity fixtures cover malformed
  proofs, redirect boundaries, unexpected allocation paths, changed stages and
  truthful partial publication.
  The checksum metadata is not an independently signed attestation: the
  authorized Git origin, release publisher, disclosed GitHub/CDN transport and
  installed tools remain trusted. Separate file publications retain a final
  race and are not one kernel-atomic transaction.

- Developer network-response tests exercise malformed PyPI fields and JSON,
  failed/partial transfers, malformed or oversized Git tag listings and invalid
  GitHub age data through the public update paths. They assert unchanged
  project bytes on refusal and exact recording-backend publication for valid
  controls. These bounded cases do not attest live upstream metadata or every
  representation affected by line normalization; that validation limit
  remains separate from artifact provenance and installer trust.

- Downloads use HTTPS and generally fail on HTTP errors.
- Without a Homebrew or Snap owner, `update-awscli` refuses automatic bundle
  installation and points to AWS's detached-signature verification procedure.
- `update-starship` updates only an installation owned by Homebrew or Cargo and
  refuses an unknown owner instead of executing the upstream installer.
- The aggregate deduplicates Homebrew-owned AWS CLI, Starship, fzf, uv, and
  Google Cloud SDK installations under `update-brew`. uv ownership is
  bound to the canonical active executable below the resolved Homebrew prefix;
  the mere presence of a second Homebrew uv formula cannot suppress the active
  self-managed updater. Direct self-update uses that same resolved path. Google
  Cloud SDK ownership is bound to its active executable in the same way: the
  `gcloud-cli` or `google-cloud-sdk` cask path below the Homebrew prefix, or
  the APT package path, never merely an installed package. Every tool step
  uses the executable that `PATH` selects, refuses a world-writable one, and on
  WSL never runs a Windows program from the appended Windows `PATH`. Native
  macOS `softwareupdate` remains a separate operating-system scope: it installs
  only listed labels that need no restart, by exact validated label with
  `--no-scan`, and never passes credentials, `--all`, or `--restart`; restart
  and macOS updates are left to System Settings.
  A direct Homebrew-owned uv update targets only its formula with
  `upgrade --no-ask uv`, child-local Homebrew controls, and closed stdin. It
  resolves the launcher again after a possible Cellar replacement and verifies
  the resulting version; self-managed uv updates also require a successful
  bounded post-update version probe.
- Node updates resolve external fnm once, or require nvm to be already loaded
  from an existing installation. Discovery does not source `nvm.sh`. When an
  nvm update replaces the default with a runtime that has no global npm
  packages of its own, `nvm reinstall-packages` installs the previous default's
  packages at their installed versions from the npm registry, running their
  install scripts as the user; a default with its own packages is never
  changed, and no runtime is uninstalled.
  Installation, default selection, activation, and current-version checks have
  independent failure handling. A later failed phase preserves the installed
  runtime and returns nonzero instead of claiming a complete update. NVM
  activation stays in the invoking shell to preserve its intended session
  changes.
- The aggregate freezes the applicable entry set before authorization and
  executes only those exact records without rediscovery, substitution, or
  insertion. By default each authorized entry is attempted once;
  `--fail-fast` stops at the first failure.
- Package candidate lists are advisory snapshots. The package manager refreshes
  metadata and resolves the final transaction at execution, so confirmation
  authorizes that documented dynamic scope rather than a frozen candidate set.
  An unavailable APT simulation does not bypass authorization or dpkg guards:
  execution can still attempt its own index refresh, while dry-run reports
  failure without mutation. The refresh uses `--error-on=any`; any index error
  prevents full-upgrade and autoremove, preserves post-transaction audit, and
  makes the entry fail. Older APT versions without this option fail visibly
  instead of falling back to accepting incomplete indexes.
- The maximum aggregate includes mutable Git-owned updates by default;
  `--safe-only` excludes them. Direct Git-owned fzf, Oh My Zsh, and
  custom-plugin updates require owned, symlink-free checkouts below `HOME`,
  display origin and HEAD, fingerprint the repository and `.git` directory,
  revalidate after authorization, and pull fast-forward only. The fzf installer
  must also match its tracked blob and pass file-identity checks immediately
  before execution. One aggregate authorization — the interactive plan
  confirmation or `--yes` — pre-authorizes every applicable mutable origin,
  and the dry run is the review path before unattended execution.
- Local installation may expose the active ZDX source root through the exact
  Oh My Zsh `plugins/zdx-suite` symbolic link created by the installer. Update
  discovery derives that active root from the validated `_ZDX_FUNCTIONS_DIR`,
  verifies the link's owner and stable `lstat` identity around canonical
  resolution, and requires owner-bound, symlink-free source markers and a real
  `.git` directory below `HOME`. Only an exact target match is classified as
  an externally managed development checkout, and no Git operation runs
  through the link. The exception is non-mutating and exact: an unknown link
  or the same basename targeting another checkout remains a visible safety
  failure. It does not weaken the no-symlink plugin loader or generic
  Git-checkout contracts.
- APT signing-key renewal downloads a publisher's OpenPGP key and installs it
  into an APT keyring, which decides what APT trusts. Its controls are:
  - **Curated registry.** Only eight repositories are renewed: GitHub CLI,
    Google Cloud SDK, Charm, Docker (Debian and Ubuntu paths), HashiCorp,
    Microsoft, NodeSource, and Google Chrome. A source matches on its `https`
    scheme, exact host, and path prefix; a URI with credentials, a port, or
    percent-encoding never matches. Each entry names one fixed HTTPS key URL
    on the publisher's own domain; no URL comes from a source file or from
    APT output.
  - **HTTPS transport.** The trusted, root-owned curl runs as the user with
    `-q` (no curlrc), `--proto =https --proto-redir =https --tlsv1.2`, at most
    five redirects, 30 seconds, and 1 MiB, enforced again by a byte-bounded
    pipe, into a private directory below the validated temporary root.
  - **Key-ID binding.** gpg parses the key unprivileged with
    `--show-keys --with-colons` in a private throwaway home, never the user's
    keyring. A key is accepted only when it holds a currently valid,
    signing-capable key or subkey whose fingerprint ends with a key ID that
    APT reported (`NO_PUBKEY`, `EXPKEYSIG`, or sqv's `Missing key`, at least
    16 hexadecimal digits). Proactive renewal of a keyring whose signing keys
    have all expired, before APT reports anything, requires a valid signing
    key that the old keyring does not hold as valid; HTTPS on the
    publisher's domain is then the only anchor. Secret-key material, an
    unparsable file, and a revoked key are refused.
  - **Dedicated keyring only.** The target is the absolute `signed-by` file
    of the failing source: a `.gpg` or `.asc` regular file, not a link,
    singly linked, root-owned, and not group- or world-writable, directly in
    a root-owned `/etc/apt/keyrings` or `/usr/share/keyrings`. Global
    `trusted.gpg.d` trust, inline deb822 key blocks, fingerprints, several
    keyrings, a keyring shared with another publisher's repository, and
    unknown repositories are never changed. Armored input is converted with
    `gpg --dearmor` for a `.gpg` path; an `.asc` path keeps armored text.
  - **APT re-verification and rollback.** A private copy of the current
    keyring is kept. After installation the index refresh runs once more (or,
    for a proactive renewal, the first refresh follows it); the key is kept
    only when that refresh succeeds or fetches every repository of the
    keyring without a failure. Otherwise, and when the phase is interrupted
    before that check, the previous keyring is reinstalled through the same
    argv. A failed restore keeps the private copy and names its path.
  - **Disclosure and opt-out.** The `update-system` plan shows
    `key renewal for known repositories` in the APT scope that its single
    authorization covers; standalone `update-apt` shows it, and every expired
    keyring it would renew, before its confirmation; `--dry-run` reads only
    local sources and keyrings and downloads and installs nothing.
    `SYS_APT_KEY_RENEWAL=0` keeps diagnosis only; any value other than `0` or
    `1` fails closed before APT runs.
- `dev-update-actions` updates the GitHub Actions a project's CI runs
  without executing any action code. It reaches github.com only through
  `git ls-remote --tags` over HTTPS and, for the optional release-age
  cooldown, `gh api --hostname github.com`. Tag-query Git runs in an empty
  private workspace with private HOME/XDG roots, disabled system/global
  configuration and cleared inherited `GIT_*` parameters, including inline
  settings and traces. Unset/readonly failure refuses execution. Fixed
  arguments disable prompts, askpass and credential helpers, reset extra
  headers and allow only HTTPS to the literal github.com URL, so caller Git
  rewrites/headers cannot alter it. Installed Git and ambient proxy/TLS
  behavior remain transport trust boundaries. Every query and API call is
  bounded by `DEV_ACTIONS_TIMEOUT` through the core timeout service, Git's
  HTTP low-speed limit, and a 16 MiB listing limit, and a timed-out batch stops
  later queries. Each updated reference is pinned to a release's commit SHA
  (annotated tags are peeled) with the release named in a comment; moving
  tags, branches, and prereleases are never pinned as such, nothing is
  downgraded, and newer majors need `--major`. With an authenticated `gh`, a
  release younger than `DEV_ACTIONS_COOLDOWN_DAYS` (default 7) is held back,
  and an unreadable age fails that reference closed; without `gh` the plan
  says once that ages were not checked. The rewritten files are built and
  re-parsed in a private workspace, shown as an exact plan, confirmed or
  authorized with `--yes`, backed up, and published by compare-and-swap.
  `actionlint` and `zizmor --offline` then validate the changed files when
  installed; a validator that passed before and fails after restores every
  file from its private original.
- The Developer suite never pipes a remote installer to a shell. The
  `dev-update-all` host toolchain step calls the targeted public
  `sys-menu update-uv-system` owner directly. Developer maintenance never
  invokes ambient Python or `pip`, so PEP 668 externally managed environments
  remain intact. `dev-update-terraform` binds tfenv, Homebrew, and APT claims
  to the resolved active binary. tfenv additionally requires its canonical
  launcher to be the active Terraform launcher's sibling and ignores inherited
  `TFENV_ROOT` for attribution. Developer reports the proven owner workflow
  without executing the dynamic `tfenv install latest` path;
  `dev-update-tflint` applies the same rule to Homebrew and reports
  `sys-menu update-brew`. A separately installed package cannot claim a
  different active executable. An unproven owner gets the documented
  download-and-verify procedure and no host mutation. No flag enables an
  installer pipe.
- TFLint plugin initialization is not an implicit part of linting.
  `dev-run-tflint` runs recursive linting by default; the caller must select
  `--init`, review the remote-code effect, and confirm or pass `--yes`.
  Initialization status is propagated before linting proceeds.
- Ephemeral runners are an explicit trust decision. Declared Python quality
  gates must resolve inside the exact project `.venv`; they never fall through
  to a local binary or opt-in `uvx`. Only undeclared Python tools retain those
  fallbacks. Markdownlint, the only Node gate, uses the project binary, then a
  local binary, then opt-in `npx`. Project-local Node executables remain
  project-controlled code; their presence avoids the `npx` fallback but is not
  an integrity guarantee. Installed-package inventories use only an
  importable module through `.venv/bin/python -I -m`; global,
  declared-but-unsynchronized, isolated, overlay, and ephemeral backends are
  refused. The project interpreter must report that exact non-symlink
  environment as `sys.prefix`; isolated probes exclude the current directory,
  `PYTHONPATH`, and the user site. Runnable modules and executable fallbacks
  are confined to `.venv`, and a script fallback must name the exact project
  interpreter in its shebang. Every index-selected ephemeral step requires
  `DEV_ALLOW_EPHEMERAL=1` and the actual `uvx` or `npx` runner executable.
- Developer pytest, coverage, and pre-commit hook invocations use that exact
  project-environment boundary. A missing installed dependency fails visibly;
  global pytest, coverage, and pre-commit binaries cannot manufacture success.
  Tests and configured hooks remain deliberate project-controlled-code
  boundaries; effect labels do not claim to sandbox them.
- Developer metadata readers (`pyproject.toml`, `uv.lock`, pytest
  configuration, PyPI JSON, the hook revision guard, and update
  fingerprints) run one host interpreter that provides the standard `tomllib`:
  `python3`, then `python3.14` through `python3.11` on `PATH`, then the uv
  installation that `uv python find --system --no-project` reports, then the
  project `.venv` interpreter after the runners' `sys.prefix` validation.
  Every reader and the qualification probe run with `-I -S`, so the working
  directory, `PYTHONPATH`, the user site, and `.pth` files cannot execute code
  while project files are parsed. The choice is remembered only within one
  command run. On macOS the Command Line Tools placeholders for `git` and
  `python3` are never executed, and uv is then limited to its own
  installations so it cannot query the placeholder either. On WSL, a program
  that resolves to a Windows drive is not accepted as a Linux tool, so a
  Windows launcher on the appended `PATH` cannot stand in for a missing
  backend. A project or state directory on a DrvFs drive without metadata
  reports mode `777` and stays refused as private state.
- Developer pytest discovery rejects linked root configuration. Content
  inspection opens a no-follow descriptor, limits the complete read to 2 MiB,
  and compares the named file and descriptor identities before and after the
  read. Dedicated pytest configuration retains its precedence and explicit
  pytest operands bypass discovery. These checks constrain metadata reads;
  running the selected tests remains a project-code trust decision.
- Captured Developer quality checks carry a completed skip outcome through
  their own result file in the existing identity-checked temporary workspace.
  The file must remain owned, mode `600`, regular, single-link and bound to its
  original device/inode; the workspace remains mode `700`. The bounded reader
  accepts one complete framed record of at most 512 bytes, with control-free
  detail. Invalid or missing results and failed cleanup fail an otherwise
  successful check.
  Primary command failures, timeouts and interruptions remain authoritative.
  Core capture, closed stdin, isolation and redacted replay stay in force.
  This is a check/use identity control, not a sandbox against same-user code.
- System cleanup runs every pip probe (`--version`, `cache dir`) and the pip
  cache purge from `/` in a subshell, and runs `python3 -m pip` with
  `PYTHONSAFEPATH=1`, so a `pip.py` or `pip/` package in the caller's working
  directory is never imported, not even by `clean-system --dry-run`. The
  module form keeps the user site, because the `python3 -m pip` fallback
  exists for hosts where pip lives only there, so it does not use `-I`; on
  Python older than 3.11 only the neutral directory protects it.
  `sys_maintenance.bats` plants pip code next to a real pip-less interpreter
  and records the directory and environment of every pip call.
- System cleanup never downloads or switches a Go toolchain: every Go probe
  and `go clean -modcache` runs from `/` with `GOTOOLCHAIN=local`, so a
  `toolchain` line in a `go.mod` cannot fetch and run another toolchain, not
  even during `--dry-run`.
- The Py suite never bootstraps a package backend or invokes ambient `pip`.
  Project package and isolated-tool mutations disclose that index content is
  executable code, require an explicit reviewed plan, and bind execution to the
  frozen uv, Poetry, pipx, or project-environment scope. Poetry metadata or
  backend ambiguity fails closed.
- The dependency doctor treats `timeout`/`gtimeout`, `sha256sum`/`shasum`,
  `ip`, and GNU `tar` (as `tar` or `gtar`) as semantic capabilities; none of
  these capabilities is silently added to the batch installer. Rows that
  cannot apply on the host, such as `ip` on macOS, are shown as not
  applicable. A resolved, bounded `xcode-select` check must explicitly clear
  Apple's possible Command Line Tools placeholders for `git` and `python3`
  before their version probes run. A classifier timeout or missing backend
  leaves the result unknown and the primary program unexecuted. The optional
  `fd`, or Debian's `fdfind`, is reported for faster
  workspace discovery but never counted as an issue or installed.
- `ws-clone` contacts only the host of a validated `https://`, `ssh://`, or
  scp-like URL; local paths, `file://`, `ext::` transport helpers, and other
  schemes are refused before Git runs. It downloads a repository but executes
  none of its content: a clone carries no hooks and recurses into no
  submodules. The plan names the host and states that its content is not
  reviewed, and the clone needs confirmation or `--yes`. `ws-status --fetch`
  is the suite's only other network access; it is opt-in, disclosed, limited to
  each repository's own configured remote, and updates only remote-tracking
  refs.

**Residual gap.** The vendor self-updaters and package managers that System
runs (`uv self update`, `rustup update`, `gcloud components update`,
`pipx upgrade-all`, `cargo install`, the Node version managers, and the host
package managers) and the `zdx-doctor` batch installer rely on those tools'
own artifact verification; ZDX does not pin or verify what they download.
Enabling `DEV_ALLOW_EPHEMERAL=1` permits unpinned, unverified remote
execution by the user's own decision: an ephemeral runner resolves whatever the
index currently publishes. TFLint initialization is explicit, but its plugin
artifacts and trust policy belong to TFLint; authorization is not provenance
verification. The manual TFLint update path tells the user to choose a pinned
release and verify its checksum, but the suite does not download or verify that
artifact on the user's behalf. Git-owned updates are mutable remote code even
when their origin and current commit are displayed.
APT signing-key renewal trusts each registry publisher's own HTTPS domain
exactly as following its official installation instructions would: a
compromised publisher domain or a mis-issued TLS certificate for it can serve
a key that APT then trusts for that repository. Key-ID binding limits a
reactive renewal to the key APT asked for, but the repository's signatures
come from the same publisher, so binding cannot detect a compromise of both.
A proactive renewal has no key ID to bind. Renewal replaces the whole keyring
file with the publisher's published keyring, and a keyring owned by a
publisher package can differ from that package's copy until the package
next updates it.
`dev-update-actions` trusts github.com's tag listing over TLS at resolution
time: a SHA pin prevents later tag movement, but a release that was already
compromised when it was resolved is pinned faithfully, and the cooldown
applies only when an authenticated `gh` can read GitHub's release or commit
date. Advisory review of the pinned actions remains manual.
Py package and tool installation executes mutable index content by the
user's explicit decision. A package built from source during such an
installation, or a packaged project that uv builds while the Developer update
commands synchronize it, can resolve isolated PEP 517 backend requirements
outside the project's `uv.lock`, so reviewing `uv.lock` alone does not cover
that build-time supply chain.
A repository cloned by `ws-clone` is mutable remote content that ZDX does not
verify, and the user's own Git configuration still applies during the clone:
an `init.templateDir` hook, a Git LFS filter, or a credential helper runs as
it would for any clone. Fetches through SSH can still ask for a key
passphrase on the terminal, because the user's SSH command is not changed.

**Required treatment.** Pin versions, verify an upstream checksum or signature,
use a private temporary directory, validate archive members and expected files,
and elevate only the verified final install step. If upstream provides no
verifiable artifact, show official manual instructions instead of executing it.

### T6. Malicious or compromised plugin and override code

**Risk.** A plugin Git origin, plugin update, `config.zsh`, or `overrides.zsh`
executes arbitrary code in the user's shell.

**Current controls.**

- The runtime loader resolves the plugin root through trusted aliases only and
  requires an owned, non-symlink canonical root that group and other users
  cannot write, below trusted ancestors, plus an owned, singly linked regular
  entrypoint that remains an exact child of that root. Scanning and sourcing
  use only the canonical root.
- The plugin directory and its entrypoint must not be writable by group or
  other users either, and `zdx-plugins` clones with umask `022` so a
  permissive caller umask cannot produce a plugin the loader refuses. Files a
  plugin sources on its own are not checked.
- `config.zsh` and `overrides.zsh` load only after
  `_zdx_trusted_source_file`: every symbolic link on the way, hop by hop as a
  dotfile manager chains them, must be owned by the user or root in a trusted
  directory, and the target must be a readable regular file owned by the user
  or root, with one hard link, no group or other write permission, and trusted
  directories up to `/`. A root-owned file below `/nix/store` that nobody can
  write is accepted without the link-count rule, because the store optimizer
  hard-links identical files; `/nix/store` itself must be root-owned and
  sticky. A refused file is announced with a `chmod go-w` remedy, ZDX keeps
  loading with its defaults, and `zdx doctor` lists it under User Files.
- Plugin directory names and required entrypoint/function names are checked.
  Names reserved for built-in suites and `zdx` routes, and names that begin
  with them followed by `-` or `_`, are refused by the loader, the installer,
  and activation.
- Custom namespace checks compare the complete filesystem and registered
  owner set before new registration or source. Hyphens normalize to
  underscores; equality and underscore-boundary ancestry refuse both
  participants. Observable unsafe, linked, dangling, and wrong-type matching
  entries still reserve their namespace independently of execution trust.
  Loaded/discovered names and stub owners survive filesystem disappearance;
  disjoint candidates may proceed, and order never selects a winner.
- Physical GNU/BSD `find` producers each have a ten-second core timeout and
  provide complete NUL records and an explicit status. Failed, malformed, missing-tool, timed-out,
  or partial observations refuse custom activation and managed publication.
  Metadata and directory identities are checked explicitly; first lazy use,
  managed prefetch, publication, and reload renew the observation. Builtins,
  previous loaded state, help, and removal remain usable. The core's narrow
  startup exception permits only this read-only inventory and the existing
  trusted private capture/watchdog resources needed to bound it.
- A namespace guard around every plugin source records the function table
  first. A plugin that adds a function outside `<name>-*` and `_<name>_*`
  (new autoload stubs excepted) or replaces or removes an existing function
  outside its namespace is refused. Its additions are removed, and replaced
  definitions are restored, also after a failed source. Aliases, widgets,
  hooks, options, and parameters are outside the guard. Owned parsing and registry bookkeeping
  isolate their options and all six regex-result parameters; entrypoint
  sourcing and arbitrary caller execution remain outside ZDX wholesale
  option-restoring scopes. The source-time plugin restrictions still apply.
- Runtime loading performs a Zsh syntax check, and path validation repeats
  immediately before source. A lazy shell, the default, defers that chain to
  the first call of a plugin's stub: startup only validates the root, the
  name, the complete namespace inventory, and the entrypoint rule, so no
  plugin code runs and a plugin changed after discovery is refused on first
  use. The optional command manifest (`<plugin>/commands`) must be an owned,
  singly linked file that group and other users cannot write, of at most 16 KiB and 128
  `<plugin>-<action>` names; an invalid entry refuses the whole manifest, and
  a name that is already a function is never replaced by a stub.
- An optional plugin completion (`<plugin>/_<plugin>-menu`) follows the same
  file rule, may bind only the plugin's own commands on its `#compdef` line,
  and is autoloaded from its absolute path, so it runs only when completion
  calls it.
- Plugins reach the core only through the plugin API v1: the read-only
  `ZDX_PLUGIN_API=1` and a closed list of services that a contract test keeps
  in step with the documentation. Other core and suite helpers stay private.
- `zdx-plugins` installs and updates as one locked, staged transaction (see
  [`plugins.md`](plugins.md#plugin-manager-lifecycle)). An exclusive `fcntl`
  lock that the kernel releases on exit refuses concurrent and nested runs.
  Each transaction clones into a private mode `700` staging directory inside
  the canonical plugin root, with Git prompts, askpass helpers, unusual
  transports, and submodule recursion disabled and a stalled HTTP transfer
  aborted. The staged tree must pass the loader's own entrypoint rule with
  the staging directory as its root, contain no symbolic link, and pass
  `zsh -n`; a bad commit signature is refused.
- Before activation the manager renews the trust decision. It shows the
  credential-redacted origin, the branch, the installed and new commits with
  escaped subjects, the full new object ID, the commit count and whether the
  history fast-forwards or was rewritten, the Git signature verdict (unsigned
  is a verdict, not a failure), up to ten incoming subjects, and the
  arbitrary-code warning. `--dry-run` stops there. A terminal prompt or an
  explicit `--yes` is required; a non-interactive run without `--yes` is
  refused before any fetch.
- After the decision the root, staging, staged tree, reviewed commit, clean
  staged files, and, for an update, the installed checkout's identity, commit,
  and clean state are revalidated. Publication is a verified same-filesystem
  rename to an absent destination; an update first renames the installed
  version into staging, so it stays intact until the new one is active.
- Activation repeats the loader's checks, clears the conventional
  `_<NAME>_MENU_SOURCED` sentinel, and sources the entrypoint with its output
  on stderr. A non-zero `source` status or a missing menu function rolls the
  files back by verified renames, restores the replaced menu function and
  sentinel, reports the failure, and never announces a reload. An
  interruption after publication or between the renames rolls back the same
  way, and the next run restores a previous version that a hard kill left in
  staging without ever deleting one automatically.
- An update refuses a checkout with modified, untracked, or ignored files, a
  detached `HEAD`, or no usable `origin`, so replacing it cannot discard
  local work.
- The local installer accepts a reviewed checkout, validates its exact plugin
  destination, and preserves an identical source or owned link. It refuses an
  unrelated destination instead of deleting or replacing it. It performs no
  download, Git update, dependency installation, or `.zshrc` rewrite. Its
  side-effect-free preview precedes confirmation; non-interactive mutation
  requires explicit `--yes`.
- The installer creates new private configuration directories with mode `700`
  and publishes the initial executable `config.zsh` with mode `600` through a
  local Python 3.8+ no-clobber filesystem helper. Existing configuration is
  preserved only after ownership, regular-file, single-link, readability, and
  no-group-or-other-write checks; one that other users can read is kept with a
  `chmod 600` warning. Unsafe objects are refused, with the remedy, rather
  than silently adopted or chmodded. Publication is per object: partial progress
  is reported on failure and can be reused by a subsequent exact rerun.
  The tracked template and README present configuration, overrides, and
  plugins as trusted Zsh rather than passive data. See
  [`installation.md`](installation.md) for paths, activation, and update
  ownership.
- Loader diagnostics preserve useful plugin stderr instead of hiding every
  source-time error.
- Failed trusted overrides warn and allow startup to finish, retaining their
  recorded function definitions for lazy reapplication. Trusted configuration
  failure remains fatal. A repaired partial core source preserves established
  API constants, real commands and discovered/loaded plugin records instead
  of replaying accepted plugin entrypoints. Neither behavior rolls back prior
  user-code shell effects; loading and user-code trust tests cover the boundary.
- Plugin removal follows the exact-plan, revalidation, and quarantine model
  described under T3. Successful quarantine clears exact discovered/loaded
  membership and every owned stub record even for a never-loaded plugin.
  Only unchanged recorded lazy stubs are removed; replacements of those stubs
  and unregistered same-prefix functions survive. A loaded menu is
  unregistered, while its documented other helpers remain.
- The plugin contract requires namespacing and source safety.
- `zdx-plugins` is the single lifecycle owner; no suite maintains a second
  implementation or a delegating bridge.
- The BATS helper unsets every `ZDX_*` variable before a test runs, so a
  contributor's `ZDX_PLUGINS_DIR` cannot make the suite load, install into,
  or remove from the contributor's real plugin root; the root resolves inside
  the sandbox `HOME` (`sandbox_isolation.bats`).

**Residual risk.** There is no sandbox. Obtaining a checkout from mutable
`main` does not by itself authenticate its source; review, the release
checksum and attestation described in `SECURITY.md`, or other independently
trusted verification happen before local installation. The installer cannot
prove that the selected code is harmless or exclude every same-user filesystem
race. Its fixtures run on Linux and on the macOS CI runner but do not install
into a real Oh My Zsh or shell startup file.
The runtime loader sources plugins at shell load, and structural validation
cannot identify malicious behavior.
The core `zdx-plugins` manager installs, updates, and sources user plugin code
by design. Its staged lifecycle makes the trust decision informed and the
rollback exact, but the decision itself remains the control: the manager
cannot judge whether a reviewed commit is benign. `--yes` trusts every
reviewed change without a prompt, a rewritten history is disclosed rather
than refused, and an unsigned or unverifiable commit is shown, not blocked.
Signature verdicts depend on the user's own Git and GnuPG or SSH signer
configuration. The clone has no wall-clock deadline; prompts are disabled and
stalled transfers abort, as in System's Git updates (T14). Rollback restores
files and the menu function, not every definition a failed source made in the
running shell. A process with the same user ID can still race the final path
operations between revalidation and rename. Removal and staging cleanup run
`rm -rf` on an identity-checked directory, which narrows but cannot close that
same-user race. Complete inventories are not atomic snapshots and cannot close
the final check-to-source window. The ten-second deadline covers each external
producer, while complete disk capture, regular-file reads, in-memory records,
and O(N²) owner comparisons have no fixed capacity or whole-operation deadline.
Large finite inventories retain disk, memory, and startup costs. Nonblocking
descriptor opens reject replacement FIFOs before validation but do not solve
arbitrary kernel I/O stalls. After successful removal, retained helpers
no longer have registered ownership; neither they nor arbitrary preexisting
functions inside an incoming plugin's own namespace acquire perpetual
reservation. The catalog describes current availability or loaded membership;
it does not claim an audit.

**Required treatment.** Present plugins as arbitrary code, stage and validate
updates before activation, show origin and commit, require trust, preserve the
previous version on failure, and maintain one owning plugin manager. The
`zdx-plugins` lifecycle implements this treatment; keep its tests current
when the loader rule, the Git boundary, or the transaction changes.

### T7. Local persisted-state tampering or leakage

**Risk.** Telemetry, profiles, backups, or caches are readable by other users,
grow without bound, contain malformed records, or are replaced with links to
unintended targets.

**Current controls.**

- Git identity rollback checks configuration removals and restores, reporting
  incomplete recovery on a failed unset instead of a false restoration claim.
  Grouped SSH option selection is parsed as data by the same scanner for
  profile application and checking. `git_identity_safety.bats` exercises
  persistent locks, recoverable failures and option operands; concurrent
  configuration mutation remains a residual risk.

- Git record capture, change and stash fingerprints, stash diffs, and amend
  messages validate the canonical temporary root and every ancestor before
  allocation, including standalone loading and message staging after review.
  `git_temporary_safety.bats` covers unsafe leaves and ancestors, trusted
  aliases, kept commit identity after refused staging, and cleanup. These
  pathname checks do not eliminate a concurrent replacement after validation.

- System-owned public/router logic restores caller options, and internal
  regex matching localizes scalar and array state, including initially unset
  values. `sys_session_safety.bats` covers direct and nested resource paths,
  regex helpers and public telemetry without changing generic child-command
  execution policy.

- System validates the canonical temporary root and every ancestor before
  allocating diagnostic captures, watchdog markers, APT key staging, private
  askpass programs or picker files. Bounded probes fail before allocation or
  child execution on refusal. `sys_temporary_safety.bats` records allocations
  and probes and covers standalone loading and trusted aliases. These
  pathname checks retain a final concurrent-replacement risk.

- Python environment removal observes actual surviving quarantine state in
  `always`, including interruption between a completed rename and its caller
  flag. Recovery guidance distinguishes original-identity retained data,
  unverified replacements and directory-only leftovers, warns of partial
  deletion and requires an absent original target before manual restoration.
  The reporter performs no rollback or extra deletion. A private terminal
  Ctrl-C proof and strict filesystem recorders cover this boundary; returned
  TERM statuses do not establish native SIGTERM acceptance.

- State is generally kept under the user's home.
- Telemetry is opt-in.
- The opt-in Git identity guard persists nothing: it remembers checked
  repository roots only in the shell's memory for the session, runs only in an
  interactive shell, skips subshells, and never prompts.
- Several writers use suite-specific directories.
- Every suite resolves `TMPDIR` before trusting it. A symbolic link on the
  literal path is accepted only as a root-owned system alias, such as macOS
  `/var` and `/tmp`, or above the final component when the current user owns
  it inside a directory that group and other users cannot write; a `TMPDIR`
  that is itself an owned link stays refused. The core capture and master
  picker apply ownership, sticky-bit, and ancestor checks to the canonical
  directory, using the UID reported for `/` as the root owner. The master
  keeps an identical standalone ancestor helper with parity coverage.
  Suite-specific temporary validators retain their separate contracts;
  remaining ancestor-check gaps are assigned to their suite audit work. A
  root-owned alias is trusted platform configuration; the residual risk is a
  system administrator or compromised root account.
- System telemetry readers refuse symlinks, non-regular files, files not owned
  by the current user, unreadable files, and files above a configurable 5 MiB
  default limit.
- Readers validate the five-field telemetry schema and complete integer
  tokens, cap a single duration at one year, and admit only LF-complete
  records without evaluating their contents. Size and line-count checks are
  separate reads, retaining the concurrent replacement/append check-use
  limitation. Display failures become unavailable rather than a fabricated
  zero; the accepted persisted duration domain is unchanged.
- The opt-in core writer validates the same five fields and canonical label,
  checks the canonical directory's ancestors before creating state or
  narrowing an already safe directory's mode, and refuses unsafe ancestors
  without repairing their permissions. Existing logs, including dangling
  symbolic links, must pass regular-file, ownership, private-mode, single-link,
  identity, and size checks. Private same-directory staging receives its mode
  before publication; the published destination is never chmodded. The writer
  revalidates identities before atomic replacement and removes only unchanged
  invocation-owned staging and lock objects. Retention bounds both records
  and bytes. A partial final input line is discarded before the next complete
  record is published, so records are never concatenated across a crash
  boundary.
- The core writer keeps the mkdir lock protocol shared with the System
  clearer. Failed persistence produces one generic warning per shell and
  preserves the timed command's status. Later writes can still succeed; a
  retained lock is never removed on an age or PID guess. After confirming
  that no writer or clearer is active, the user can remove an empty retained
  `.telemetry.lock` directory and retry. A killed shell can still leave that
  lock behind.
- Telemetry clearing supports dry-run, fails closed non-interactively,
  revalidates device and inode under the writer lock, and atomically installs
  an owner-only empty file.
- Developer backups and reports resolve and validate their directory on every
  use, refuse `..` segments, protected roots, symlink components, and paths
  outside the project or the user's home. Directories must remain owned mode
  `700`; files must remain owned, singly linked regular files with no group or
  other permission bits, and writers create them mode `600`. Permission
  failures are fatal. Publication uses validated private temporaries with
  parent identity checks before and after publication. Backups and reports use
  atomic no-clobber names. Backups have bounded retention, same-second names
  remain unique, and pruning always preserves the current invocation backup
  despite clock skew or manipulated mtimes, plus the newest configured count
  minus one of the prior backups.
- Developer reports are rendered from a line array and written with
  `print -rl`, never through `echo -e` escape processing. The buffer is reset
  on every save outcome.
- `dev-update-actions` backs up each workflow file it will change through the
  same private, atomically published backup, named from its project-relative
  path (`github%workflows%ci.yml.<timestamp>.bak`). Retention and pruning
  match only that file's exact timestamped names. Its automatic rollback
  republishes the private original snapshot by compare-and-swap and verifies
  the restored digest; a file changed by another process after publication is
  never overwritten, and the invocation backup is named for recovery.
- Developer automatic restore requires the exact invocation-owned backup,
  validates the backup directory, project directory, source, destination, and
  modes and immutable backup fingerprint, fingerprints destination metadata and
  content, compares the staged bytes with the backup immediately before
  publication, and publishes a same-directory replacement atomically. It
  refuses an in-place destination edit or replacement while staging, never
  guesses the newest backup, and never falls back to Git.
- The Developer PyPI cache validates bounded numeric configuration and a
  writable temporary root resolved through trusted aliases only. It accepts a
  safe current-EUID root or a root-owned sticky shared root and refuses other
  foreign owners or unsafe non-sticky shared modes.
  It freezes temporary-root, private cache-directory, and private cache-file
  identities, publishes entries atomically without clobber, and quarantines the
  exact cache inode before recursive cleanup. Cache-hit read failures propagate.
  `pyproject.toml` is limited to 2 MiB, the combined dependency inventory to
  1,000 entries, each response to 20 MiB, and cache cleanup runs on every
  public-command exit path.
- Developer `pyproject.toml` specifier rewrites are prepared in a private,
  identity-checked workspace and publish through a same-directory atomic
  replacement only after a reviewed fingerprint and exact backup. Literal
  source spans are bound to parsed dependency elements, candidate semantics
  are checked before writing, and version text remains data. Matching spans
  are capped at 64 per package before repeated TOML parsing.
- File and Py picker captures and private staging roots accept only a
  protected current-EUID directory or a sticky shared root owned by the
  namespace-visible owner of `/` (normally UID 0). Their ancestor chains must
  be owned by that system-root identity or the current EUID and protected
  against unguarded replacement. Capture files are owner-only, bounded, opened
  without following links, identity-checked, and cleaned only while the exact
  expected object remains.
- File output publication uses private same-directory staging, content and
  metadata snapshots, no-clobber publication for absent targets, and exact
  identity replacement for authorized overwrites. Archive extraction uses one
  private source snapshot for both preflight and extraction.
- The File trash persists moved items and their records in
  `${XDG_DATA_HOME:-~/.local/share}/zdx/trash`. `XDG_DATA_HOME` must be
  absolute and normalized; the nearest existing directory resolves through
  trusted aliases only and needs trusted ancestors, and missing directories
  are created mode `700` below a directory the user owns and others cannot
  write. The trash, `files`, and `info` must stay real, owned, mode-`700`
  directories, or every action refuses them without repair. Records are
  freedesktop.org-style `.trashinfo` files published mode `600` from private
  staging with a no-clobber hard link that also reserves the item ID. Readers
  open them without following links, bound them to 16 KiB, and accept only
  exactly three known lines without NUL or control characters, strict `%XX`
  escapes, an absolute normalized path of at most 4,096 bytes outside the
  trash and protected roots, and a real local time; any other record can be
  purged but never restored. Full inventories refuse containers with more
  than 4,096 entries. Put checks this capacity when planning and again
  after consent. Concurrent reservations can exceed the observed capacity.
  An explicit restore or purge ID is validated independently of the full
  inventory. Read-only actions never create the trash.
- Py project state, environment markers, lockfiles, exact interpreters, and
  removal quarantines are ownership-, mode-, boundary-, and identity-checked.
  Activation sources the reviewed open descriptor. A stable path through the
  actual Zsh PID permits relocatable uv scripts to resolve their location;
  unsupported relocatable descriptor resolution fails before sourcing.
  Postconditions verify the selected environment and interpreter. Failure
  restores standard activation state, while explicitly authorized customized
  scripts can still have effects outside that restoration boundary.

- The VPN cache and report directories resolve and validate on every use, refuse
  `..` segments, the filesystem root, the home directory itself, symlinked
  directories checked on the unresolved path, and any path outside the user's
  home. They are created mode `700` with mode `600` files. Cache entry names are
  an internal allowlist rather than user input, and a pointer to a missing
  profile is displayed for clearing but never acted on.
- Existing VPN cache/report roots with unsafe permissions are refused
  unchanged rather than chmodded by a writer. Missing roots are created mode
  `700`; publication retains its owner, path, link and identity checks.
- VPN cache entries use private same-directory temporary files and no-clobber or
  atomic replacement; a publication failure preserves the prior pointer.
  Reports are staged privately and published under unique no-clobber names, so
  simultaneous same-second runs do not overwrite one another. A failed report
  clears its invocation-local target. Cleanup revalidates the creation
  directory and original stage device/inode, ownership, mode and link count
  before removing an owned stage, independently of content-size acceptance;
  detected replacements and links are retained. This is not an atomic
  unlink-by-identity guarantee. Cache entries are capped at 128 bytes,
  preview panes at 64 KiB, and completed reports at 1 MiB; external diagnostic
  sections are bounded before publication.
- `VPN_CONFIG_DIR` must be absolute, must not contain traversal, controls,
  protected roots, or symlink components other than a root-owned system alias
  inside a root-owned directory nobody else can write (macOS
  `/etc -> private/etc`), and an existing directory must be owned by root or
  the current user without group/world write access. On macOS an unset value
  selects `/private/etc/wireguard`, or a Homebrew `etc/wireguard` that already
  holds profiles when the system directory is absent. Profile
  and backup inventories accept only private, singly linked regular files owned
  by root or the current user and bounded to 1 MiB; unsafe entries are neither
  displayed nor acted on.
- VPN staging accepts only a writable temporary root, resolved through trusted
  aliases only, that the current EUID controls, or a root-owned sticky shared
  root. It prefers standard
  per-user runtime/cache locations when a host's `/tmp` has a foreign owner;
  an explicitly unsafe `TMPDIR` fails closed.
  Every canonical ancestor must also be owner/root controlled and nonwritable
  by other users, except a root-owned sticky shared directory. This remains
  pathname validation rather than protection from a later replacement.
- VPN preview panes live in an owner-only `mktemp` directory removed through an
  `always` block and local signal handlers, and never contain `PrivateKey` or
  `PresharedKey`. The fzf selection is captured privately and must match the
  current menu snapshot before dispatch. Reports contain the public exit IP,
  geolocation, endpoints, the hostname, and resolver addresses, but never
  profile file contents. After each successful publication, a validated
  `VPN_MENU_REPORT_RETENTION` bound (default keep-newest 20; `0` disables)
  prunes older reports while always protecting the report just published and
  never deleting an entry that fails owner-only validation; invalid retention
  configuration fails the command closed before any report work.
- The Workspace suite maintains no workspace index or configuration.
  Private fetch diagnostics can remain after unverified cleanup. `ws-clone`
  writes only
  below an existing `WS_BASE_DIR` that resolves through trusted aliases, is
  owned by the current user, cannot be written by group or other users, and
  has trusted ancestors; existing platform and identity directories must meet
  the same rules and must not be symbolic links, and new ones are created with
  the umask plus `022`. Picker results, the `ws-jump` path snapshot, and fetch
  state live in owner-only directories below a validated `TMPDIR`. Verified
  state is removed after identity checks; unknown fetch ownership or a failed
  initial directory-identity observation retains it and reports an escaped
  path without attempting deletion. Read-only discovery
  never follows symbolic links. Every Workspace Git command that uses a
  repository or Git configuration, including the delegated
  `git-menu git-identity-switcher --switch NAME local`, runs without the
  names `git rev-parse --local-env-vars` lists and `GIT_NAMESPACE`, so an
  inherited `GIT_DIR` cannot redirect the identity write to another
  repository, and a read-only one makes the step fail. `ws.bats`,
  `ws_status.bats`, `ws_jump.bats`, and `ws_clone.bats` cover these paths,
  and a drift test checks the list against the installed Git.

**Residual requirements.** Plugin trees written by `zdx-plugins` are staged
in owner-only directories inside the canonical root, published and rolled
back by identity-verified renames under an owner-only lock file, and
recovered after an interruption (T6); the same-user race below applies to
them too. Developer publication assumes a filesystem with meaningful POSIX
ownership and modes, hard links, and atomic same-directory rename; an incompatible filesystem fails
closed, a refused hard link at the first attempt, and a WSL DrvFs drive
without metadata at its mode checks with the remedy. Atomic replacement does
not promise to preserve arbitrary ACLs or extended attributes.
A hostile process with the same EUID still shares the authority to race final
path operations, even though open descriptors, identity checks, no-clobber
publication, expected-object updates, and atomic rename make that window narrow.
Telemetry's final pathname operations share this same-EUID limit; the mkdir
lock coordinates cooperating writers and clearers.
A `.venv` directory identity does not freeze every descendant file against a
hostile same-user process. In user namespaces, an overflow UID can represent
multiple unmapped host owners as the same namespace-visible owner of `/`; the
File and Py trust decision therefore also relies on the namespace and mount
configuration not exposing hostile bind mounts under that identity. Focused
tests do not replace live-network or real-host verification.
Trashed items keep their content, names, and original paths on disk, readable
only by the user, until they are purged; trashing is not secure deletion, and
a purge unlinks data without overwriting it. A same-EUID process can edit
records, which strict parsing and restore validation constrain but cannot
prevent. The trash is separate from the desktop trash, so desktop tools
neither show nor empty it.

### T8. Malicious contribution merged into the repository

**Risk.** A contribution introduces exfiltration, injection, unsafe deletion,
or a backdoor.

**Current repository controls.**

- The `Protect main` ruleset has no bypass actors. It requires a pull request,
  dismisses stale reviews when new commits arrive, requires every review
  conversation to be resolved, allows squash and rebase merges but no merge
  commits, requires signed commits with verified signatures, requires linear
  history, and blocks force pushes and deletion of `main`. GitHub does not
  sign the commits that a rebase merge rewrites, so the signature rule blocks
  rebase merges, and every change lands as a squash commit that GitHub signs.
- The same ruleset requires strict status checks: `lint` (the Quality Gates
  workflow), `DCO`, `CodeQL`, and `bats (macOS)` must pass on a branch that is
  up to date with `main`. Its code scanning rule also blocks a merge that
  introduces a CodeQL security alert of high or critical severity or an
  error-level alert.
- `CODEOWNERS` requests the maintainer's review.
- CI runs pre-commit and BATS on pull requests.
- ShellCheck checks BATS assertion semantics and parse errors, and a scanner
  with positive and negative controls rejects unchecked non-final assertions
  in literal Zsh programs (`sandbox_isolation.bats`). Python safety tests
  record backend calls through PATH mocks, cleanup tests prove resource
  creation before removal, and the status network guard detects forbidden
  probes at both interior and final argument positions. Dynamic programs and
  assertions inside functions or control-flow bodies still require review.
- The Ubuntu quality gate installs fzf so native input-row visibility and
  inherited-option isolation checks run instead of skipping for a missing tool.
- The macOS workflow runs the full BATS suite on an Apple Silicon runner with
  the BSD userland and without GNU coreutils, so a GNU-only assumption fails
  in CI instead of reaching a Mac. The path-filtered VPN smoke workflow brings
  a private test tunnel up and down through the suite on Ubuntu and macOS
  runners when VPN code changes.
- The installed pre-push hook and the CI Quality Gates workflow execute the
  same `just check` aggregate. It first runs `uv lock --check`, then executes
  syntax, primitive-copy, file-stage pre-commit, dependency-audit, and BATS
  gates through locked uv operations. A stale lock fails without being rewritten after the commit.
  Every file hook is explicitly restricted to `pre-commit`; pre-push executes
  only the single complete aggregate regardless of upstream manifest defaults.
- The contributor test runner starts BATS without a controlling terminal,
  using `setsid` or Perl's POSIX implementation, so terminal job-control stops
  cannot freeze parallel workers and their timeout watchdogs. It forwards
  INT, TERM, and HUP and waits for BATS. Real PTY probes cover both session
  paths on Linux, and a bounded controller checks signal forwarding on both
  supported host families. Without either session tool the runner warns and
  terminal runs retain the stop risk (`sandbox_isolation.bats`).
- Linux PTY test cleanup uses a private receipt of the actual nested worker's
  PID, process group, session and kernel start identity. Complete publication,
  private file/directory metadata and two targeted live identity checks precede
  a signal to that recorded group; global process-argument matching is not an
  ownership check. Missing, replaced or ambiguous evidence fails closed, and
  an exited worker does not authorize a recycled numeric group. Mocked unit
  boundaries send no signals; actual PTY cases cover worker publication. The
  final userspace identity check and kernel signal still have a race; this
  control does not promise atomic ownership or complete descendant exit.
- The shared test sandbox clears inherited package-manager control variables
  and every `GIT_*`, `UV_*`, and `PYTHON*` variable, so a contributor's Git
  configuration, hooks, and identity, and the uv and Python settings that a
  real uv or python3 in a test would read, never reach a test; System
  regressions inject hostile values explicitly and mock the fixed
  unattended-upgrade program validator instead of depending on host packages.
- The `DCO` workflow checks every pull-request commit for a `Signed-off-by`
  trailer. Web commit sign-off is required. For a squash merge, include the
  owner's sign-off as a parseable trailer in the final commit message.
  Verify the trailer and GitHub's signature on the resulting squash commit.
- Gitleaks, Zizmor, Actionlint, Markdownlint, syntax checks, and repository
  hygiene hooks are pinned in repository configuration.
- Fork pull-request workflows use read-oriented permissions in tracked workflow
  files, and workflow runs on fork pull requests from external contributors
  wait for maintainer approval (T9).

These rulesets and repository settings live outside Git and must be verified
periodically in GitHub; this document must not treat an unverified remote
setting as permanently guaranteed.

**Residual requirement.** The ruleset requires zero approving reviews because
the project has a single maintainer: the maintainer's own pull requests merge
on passing checks without independent review, and `CODEOWNERS` only requests
review. CodeQL analyzes the repository's Python helpers, not the Zsh runtime.
Focused System interface, resource, maintenance, and state suites cover
stdout/stderr, surface behavior, typed records, post-confirmation
revalidation, update and cleanup plans, telemetry publication, and standalone
sourcing. Those deterministic mocks do not establish host-only macOS behavior,
such as launchd and `softwareupdate`, even when the macOS workflow runs them
on a Mac, nor remote governance. Large changes should be split so review can
reason about behavior changes.

### T9. Workflow token or GitHub Actions compromise

**Risk.** A workflow or third-party action exfiltrates a token, changes
protected content, or publishes an unauthorized release.

**Current controls.**

- The repository's default `GITHUB_TOKEN` is read-only, and GitHub Actions
  cannot approve pull requests.
- Tracked workflows declare read-only workflow-level permissions
  (`contents: read`, or `read-all` for CodeQL and Scorecard). Only the release
  job holds `contents: write` and `attestations: write`; the release and
  Scorecard jobs hold `id-token: write`, and CodeQL and Scorecard add
  `security-events: write` for their uploads.
- Scheduled dependency and link maintenance workflows are read-only: they
  publish bounded job summaries and cannot create pull requests or issues.
- Checkout steps use `persist-credentials: false`.
- The Actions policy allows only GitHub-owned actions plus an allowlist:
  `astral-sh/setup-uv`, `lycheeverse/lychee-action`, `ossf/scorecard-action`,
  `tim-actions/get-pr-commits`, and `tim-actions/dco`. It requires every
  action to be pinned to a full commit SHA, and tracked workflows carry a
  version comment beside each pin. `dev-update-actions` keeps those pins
  current within their major version and applies a release-age cooldown when
  `gh` is authenticated; see T5.
- Workflow runs on fork pull requests from external contributors wait for
  maintainer approval.
- Dependabot version updates, enabled for GitHub Actions only through
  `.github/dependabot.yml`, propose this repository's action updates weekly in
  one grouped `ci(deps)` pull request that keeps SHA pins and version comments
  and waits seven days after a release. GitHub signs Dependabot's commits, so
  they satisfy the signed-commit rule, and the pull request runs the required
  checks and needs the maintainer's merge. The DCO workflow accepts a pull
  request opened by `dependabot[bot]` without sign-off only when every commit
  is authored by `dependabot[bot]` with a GitHub-verified signature; any other
  commit fails the check.
- Zizmor and Actionlint run in local/CI checks.
- Workflow concurrency and timeouts limit duplicate or stuck execution where
  configured.
- The VPN smoke workflow changes runner networking with sudo only on
  disposable GitHub-hosted runners and holds a read-only token. Its script
  refuses to run unless `ZDX_VPN_SMOKE=1` and `CI=true` are set and
  passwordless sudo is available, refuses an existing profile, installs a
  private test profile that routes only `10.123.45.0/24` to a TEST-NET-1
  endpoint without a DNS line, and always brings the tunnel down and removes
  the profile.

**Residual requirement.** Action semantics require human review. The
default-token, Actions allowlist, SHA-pinning, and fork-approval settings live
outside Git and must be verified periodically. Every GitHub-owned action is
allowed without an allowlist entry. A SHA pin protects against tag movement,
not against a compromised pinned release. SHA-pinned GitHub Actions are outside the Python
dependency report. Dependabot proposes their new releases but does not review
them, so each grouped update needs a human reading of the release notes;
Dependabot alerts do not provide complete coverage for SHA references. The
seven-day cooldown narrows, but does not close, the window for a compromised
release. The CI jobs install current Homebrew and distribution packages, such as `bats-core`,
`wireguard-tools`, and Bash, without version pins; they hold no write token,
but a compromised package could falsify a test or smoke result.

### T10. Compromised contributor dependency

**Risk.** A Python dependency, pre-commit hook, or system CLI contains a known
vulnerability or malicious update.

**Current controls.**

- Python dependencies are locked with `uv.lock`; local and CI gates require a
  fresh lock and install or execute contributor tools with `--locked`.
- `pip-audit` is part of `just check`, so it runs whenever the local aggregate
  is invoked, through the installed pre-push hook, and in CI, including the
  scheduled workflow.
- The audit runs `pip-audit --disable-pip` over the hashed, fully pinned
  `uv export --locked` output. It never builds a throwaway virtualenv or
  downloads unpinned `pip`, `setuptools`, or `wheel` inside the gate, so the
  vulnerability service is its only network dependency.
- Developer installed-package vulnerability inventories require an importable
  module under `.venv/bin/python -I`; no global, overlay, or ephemeral backend
  can contaminate the observed environment.
- `dev-check-outdated` passes `.venv/bin/python` explicitly to `uv pip list`
  with `UV_SYSTEM_PYTHON=0`.
- The scheduled dependency-report workflow runs `uv lock --upgrade --dry-run`
  and publishes a bounded job summary without modifying the repository.
- Remote pre-commit hooks are pinned to immutable Git object IDs (full SHAs)
  and GitHub Actions to immutable commit SHAs, with version comments in tracked
  configuration. The Developer updater validates frozen hook candidates before
  publication and retains a newer existing pin when upstream default-branch
  tag topology proposes a downgrade.
- The dependency graph and Dependabot alerts are enabled for informational
  findings. Dependabot security updates are disabled, so Python remediation
  stays in the reviewed `uv.lock` workflow, and Dependabot version updates
  cover only GitHub Actions (T9).
- OpenSSF Scorecard reports supply-chain posture.

**Residual requirement.** Python dependency and pre-commit hook upgrades are
reviewed and applied manually. The Dependabot settings live outside Git and
require periodic verification. PEP 517 `build-system.requires` entries and
their transitive dependencies also require explicit review or build
constraints because an ordinary package build does not bind them to
`uv.lock`. Runtime system CLIs are supplied by the user's host and are outside
the lockfile. ZDX must not imply
that presence alone establishes integrity or compatibility. Advisory
databases can also be incomplete or stale even when the local environment
boundary is exact. A full Git object ID prevents tag movement after review,
but does not make the pinned release trustworthy; hook pins and the version
comments used for monotonicity require manual release and advisory review.

### T11. Tampered release artifact

**Risk.** A source archive is substituted or published from an unauthorized
workflow.

**Current controls.**

- `.github/workflows/release.yml` runs when a release tag such as `0.1.0` is
  pushed, or by manual
  dispatch for an existing tag. It checks out that tag, refuses a tag whose
  commit is not reachable from `main` (`git merge-base --is-ancestor` against
  a fresh fetch of `main`), and requires a matching `## [X.Y.Z]` section in
  `CHANGELOG.md` for the release notes. Tags themselves stay unprotected by
  the owner's choice; the ancestry check limits what a pushed tag can release,
  not who can push it.
- It builds `zdx-X.Y.Z.tar.gz` with `git archive` under a `zdx-X.Y.Z/`
  prefix, writes `zdx-X.Y.Z.tar.gz.sha256`, and verifies that file before
  publication. The checksum file records the downloadable asset basename
  rather than a runner-local staging path, so consumers can validate both
  downloaded assets in one directory.
- `actions/attest-build-provenance` creates a Sigstore-backed build provenance
  attestation for the tarball, and the workflow publishes the tarball and its
  checksum to the GitHub release.
- Only the release job holds `contents: write` and `attestations: write`,
  and it holds `id-token: write` for the attestation; the workflow default is
  `contents: read`.
- Consumers can compare the checksum and verify the attestation with
  `gh attestation verify`, as described in `SECURITY.md`.

**Residual requirement.** The attestation step runs only while the repository
is public. The workflow releases only a tag whose commit is reachable from
`main`, but no ruleset protects release tags, so anyone with write access can
push a release tag for any commit on `main` and trigger a release, or move or
delete an existing tag. Releases are not immutable either: someone with write access can replace
a release's assets, for example through the workflow's re-upload path, or
delete the release. Both choices are deliberate, so a version number is never
reserved forever. Consumers should verify the checksum and the attestation,
which names the commit the tarball was built from. Release procedure changes must preserve artifact, checksum, and
attestation linkage and be smoke-tested without weakening token permissions.

### T12. Opaque binary committed to the repository

**Risk.** A binary cannot be meaningfully reviewed or reproduced.

**Current controls.**

- The README GIF and PNG are generated from `.demo/demo.tape` through the
  reviewable `.demo/record.zsh` and `.demo/session.zsh` scripts. The documented
  `just demo` task uses installed rendering tools (VHS, ttyd, FFmpeg, and
  Chromium or Chrome) and builds a synthetic workspace inside a fresh mode-`700`
  temporary root: a dependency-free uv project locked and synchronized offline,
  and a Git repository with one commit, unfinished work, and a private bare
  origin in the same root. Git there uses the `.invalid` demo identity, fixed
  dates, no system configuration, and a ceiling at the temporary root; uv
  reads no user configuration and downloads no Python.
- The recorded shell uses `zsh -f`, private startup/state directories, and the
  closed environment described in T1. It sources the reviewed checkout, not
  the operator's installed copy or personal Zsh configuration. The tape
  navigates real Git, System, and Developer menu rows and previews. Dispatch
  guards allow exactly three argument-free actions, `git-stash`, `sys-info`,
  and `dev-check-health`, only from the synthetic project directory, deny
  every other action, and restrict master-menu routing to those three suites
  without command arguments. A completion marker requires three successful
  returns, no denied action, and the expected stash before publication.
- The GIF passes one fixed FFmpeg conversion in the same closed environment,
  with stdin disabled and overwrite refused, into a new private output. Both
  final staged media files must be owned, regular, singly linked, and
  nonempty. The demo GIF has a specific 2 MiB limit; the PNG retains the
  1 MiB limit. `ffprobe` must identify the expected GIF or PNG codec. Both
  outputs are validated before either committed file is replaced, and a failed
  renderer, conversion, or pre-publication validation preserves existing
  media. Destinations are checked before staging and before each replacement;
  directories, symlinks, unowned files, and hard links are refused.
- Cleanup compares the temporary root's device, inode, owner, mode, and marker.
  A replaced root is retained and reported instead of adopted for deletion.
  `test/demo_recording.bats` covers hostile environment isolation through the
  real session initializer, the tour's route and backend guards, refusal of
  incomplete or denied tours and ambiguous Git ceiling paths, preservation
  after renderer or conversion failure or oversized output, and a real
  rename/replacement of the invocation's temporary root.
- The large-file hook retains the 1 MiB limit for other files and gives only
  `.demo/demo.gif` a 2 MiB exception.

**Residual limits.** The clean environment is not an operating-system or
network sandbox: the reviewed checkout, installed tools, system startup code,
and rendering dependencies retain the caller's privileges. Mocked renderer
tests do not establish browser safety or visual correctness. Review generated
frames as well as source; rendering versions and fonts can change the binary
without changing the tape. GIF and PNG publication uses separate renames, so
an interruption or failure during final publication can leave a mixed pair
that needs regeneration. Apart from its three private actions, the synthetic
workflow does not demonstrate real backend operations or native macOS
terminal behavior. See [`demo.md`](demo.md) for regeneration and review
steps.

Any new generated binary requires a reproducible source, documented generation
command, license review, and a reason it cannot remain outside Git.

### T13. Stale maintenance and security controls

**Risk.** Dependencies, links, platform assumptions, or remote governance
settings become stale while the repository remains unchanged.

**Current controls.**

- Scheduled CI audits Python dependencies daily.
- A read-only scheduled workflow reports available direct and transitive
  lockfile updates for manual review.
- Dependabot proposes GitHub Actions updates weekly, Dependabot alerts report
  vulnerable dependencies, and CodeQL and OpenSSF Scorecard run weekly as well
  as on changes to `main`.
- The scheduled link checker publishes failures to its job summary without
  opening issues.
- The MIT license permits continuity through forks.

**Residual requirement.** Read-only reports do not apply updates. Maintainers
must inspect scheduled summaries and alerts and manually review Python
dependencies, pre-commit hooks, and GitHub Actions. The security assessment,
rulesets and other remote repository settings, supported-platform claims, and
installer integrity metadata also require periodic human review.
GitHub may disable scheduled workflows after prolonged inactivity in a public
repository, so maintainers must also verify that each maintenance schedule
remains enabled.
The core derives eager entrypoints from the lazy registry and sources each
distinct file once. Eager mode also loads the shipped widget backend explicitly
named by the wrapper's first-use loader. Selected source files must be regular,
readable and non-symlink; a refused required file stops initialization.
Unregistered top-level files and retired `zclean` remain excluded.
Both modes enable `zdir` and its `wsj` alias only for a readable,
regular, non-symlink user-local `functions/zdir.zsh`. That optional ignored
file is unreviewed executable local code, does not ship in the release
artifact, and remains outside repository review and assurance. Loading tests
cover membership, unique source, link refusal and optional-command parity;
release documentation must not present user-local code as shipped functionality.

### T14. Unbounded local diagnostic execution

**Risk.** A slow, wedged, or unexpectedly interactive local CLI blocks the
user's long-lived shell, while an oversized persisted log consumes excessive
memory or CPU during inspection.

**Current controls.**

- System diagnostic version, package, and startup probes use bounded execution.
- Complete successful observations supply numeric facts; failed reads never
  imply zero swap, zero cores or an empty package population. Optional unknown
  fields preserve independent memory/model data and remain null/unavailable
  at presentation. WSL2-specific networking and findings require positive
  generation evidence. Dpkg counts current installed state independently of
  selection/error metadata. C-locale disk extraction recognizes complete
  GNU/BSD layouts and accepts only a unique numeric boundary, preserving
  internal spaces while refusing control-bearing or ambiguous fields. Finite
  producer/argv and platform fixtures cover these controls; native host
  acceptance and the existing watchdog lifetime residual remain separate.
- System native diagnostic probes execute the vetted absolute program rather
  than a same-named shell function. Bootstrap resolution avoids capability
  refresh recursion. Gcloud, uv, fnm and fzf ownership observations use short
  deadlines, closed stdin and complete captured data; unknown reads do not
  establish absence or authorize an updater fallback. Indeterminate gcloud or
  uv ownership stops aggregate planning before authorization. Existing bounded
  AWS CLI and Starship owner deadlines also stop their fallback paths.
  A present manager rejected for a relative executable path or control
  characters remains indeterminate; a classification lookup does not execute
  another candidate or retry a failed observation as successful.
  Existing watchdog lifetime limits below remain.
- Core and standalone System watchdog claims open the recorded private,
  singly linked regular marker through nofollow append/read descriptors and
  compare both descriptor identities with the recorded device, inode, mode,
  owner, and link count. One bounded token append retains first-token
  arbitration; changed paths are preserved at cleanup. Link, hard-link,
  replacement, and descriptor-limit regressions cover this boundary. Without
  the secure marker builtins from `zsh/system`, both watchdog fallbacks refuse
  execution before creating a marker or starting the command.
- GNU `timeout` and `gtimeout` use a TERM deadline and KILL grace period, with
  process-group termination for descendants under GNU semantics. BusyBox-style
  timeout is supported, with a Zsh-native watchdog when no timeout binary
  exists: at the deadline it sends TERM to the command and every descendant
  visible in one process listing, and KILL one second later while the command
  still runs. The caller and the watchdog settle the deadline through one
  claim in the private marker; a signal pass that has begun reaches its whole
  listing even when the command exits on its first signal; the listing has an
  absolute two-second realtime deadline, and an abandoned listing's `ps` is never
  signaled, the pass then signaling the command alone; a watchdog that does
  not fire signals nothing and is stopped with KILL, so a `TRAPTERM` function
  in the user's shell cannot hold it; every wait of the watchdog is bounded;
  the caller signals only processes it has not reaped; and the standalone
  System copy, like the core, keeps its marker below a validated temporary
  root (`platform_tools.bats`, `primitive_drift.bats`). The core
  `_zdx_run_with_timeout` owns this order; its watchdog
  keeps its expiry marker below a validated temporary root and refuses an
  unsafe `TMPDIR` before running the command. The native core and standalone
  System watchdogs serialize integer `zselect` tick counts independently of
  caller `FORCE_FLOAT`, while the command keeps its inherited option state
  under the documented process policy.
- System process, port, and service collectors use bounded local probes.
- Git remote and GitHub observations before planning use a fixed 30-second
  timeout through the suite timeout service, with closed stdin and disabled
  credential prompts. Failed producers are checked before their output is
  consumed; timeout and interruption statuses remain distinct. Argument errors
  are rejected before repository probes, and completion refuses the macOS Git
  placeholder when Command Line Tools cannot be established. Isolated tests in
  `git_probe_cli.bats` cover these controls. Deadlines apply per observation,
  not to a whole workflow or an already-started mutation; transport and native
  terminal behavior remain separate acceptance boundaries.
- `git-recover --deep` bounds its `git fsck` search to 60 seconds; when the
  Git suite is sourced without the core, the bound needs `timeout` or
  `gtimeout` and the search fails closed without either.
- `sys-wsl` reads each configuration file only as a regular file of at most
  64 KiB through a three-second bounded read and refuses NUL bytes. Each
  Windows interop query (`wslvar`, `cmd.exe`) runs only when interop is
  available, has a five-second deadline, and `wslpath` has three seconds; a
  failure or timeout leaves the Windows section unavailable.
- Telemetry inspection refuses files above its configured byte limit before
  loading records into shell arrays.
- Developer scan depth, cleanup depth, cleanup unique-target count, backup
  retention, PyPI timeout, retry count, worker count, GitHub Actions cooldown
  (`0`–`90` days), and GitHub query timeout (`1`–`300` seconds) are bounded
  decimal configuration values. `dev-update-actions` reads at most 256
  workflow files of 1 MiB each, runs at most eight tag queries at once, and
  bounds `actionlint` and `zizmor` to 300 seconds each. Cleanup discovery
  streams stop at `limit + 1`, category inventories are capped after streams
  combine, and the unique final plan is independently capped before user
  interaction or mutation. Validation rejects empty, signed, expression-like,
  or out-of-range text before arithmetic evaluation; the ephemeral-runner
  switch accepts only `0` or `1`.
- Developer project parsing refuses `pyproject.toml` above 2 MiB or more than
  1,000 combined direct dependencies. Bandit and ShellCheck share a
  NUL-delimited collector that prunes generated and nested-repository trees,
  propagates discovery failure, caps inventories at 512 files, and batches
  backends in groups of at most 64 paths.
- VPN profile and active-interface inventories, profile bytes, preview panes,
  cache entries, and report output have fixed suite limits. Owned info and
  Darwin collectors, WireGuard access, local routing/resolver observations,
  report metadata and default nonprompting sudo reads use three-second
  per-program bounds. Info, Darwin and provider captures reject data when
  their complete read fails or exceeds its raw-byte cap; private timeout and
  returned interruption outcomes stay distinct. WireGuard's existing
  ordinary-failure warm-cache fallback keeps its raw stream composition:
  successful fallback does not independently validate each attempt's output.
  Intentional stdout callbacks keep their protocol, while their owned
  external leaves are bounded. Binary retained-copy transport keeps its
  explicit five-second budgets without scalar/newline conversion. WSL mode
  failure stays unknown and only a successful route read proves absence;
  returned stops cut off later gate/snapshot/connection work. Platform/advice
  bootstrap and bounded-buffer formatting/identity policies remain separate;
  these controls do not claim one deadline for a whole diagnostic or native
  child lifetime. Interactive authentication and tunnel mutations keep their
  existing execution policy.
  VPN tool selection uses builtin Linux/WSL evidence and excludes logical or
  resolved drive-mounted executable paths on confirmed WSL. Actual owned
  execution and its timeout backend use frozen eligible paths; a safe
  `gtimeout` does not authorize an unsafe `timeout`. Core watchdog reuse is an
  internal external-only dependency, without engine or child-PATH changes.
  Cold macOS completion bounds its deferred prefix query by three seconds and
  1024 raw bytes; failed queries retain independently selected fallbacks.
  Tool eligibility does not imply an executable ABI check or a blanket ban on
  mounted state directories. MTU JSON formatting captures successful output
  before publishing and keeps its intentional input without a new backend
  prerequisite.
  Exit-IP providers must be bounded HTTPS URLs; curl restricts protocol,
  response bytes, redirect protocol, connect time, and total time, and returned
  public addresses are validated semantically before display or persistence.
- `vpn-mtu-probe` runs every `ping`, `ip`, `route`, `ifconfig`, and `wg` call
  through the core timeout service with a three-second deadline, reads at most
  4 KiB of each, starts no probe that could end after 15 seconds, and sends at
  most 16 probes. Tests cover a hanging `ping`, the time budget, and the probe
  cap.
- The VPN interactive picker runs synchronously in the terminal's foreground
  process group. A pseudo-terminal regression compares its process group with
  the terminal foreground group, preventing `fzf` terminal setup from stopping
  as a background job. Local signal handlers and an `always` block remove its
  private preview and result files.
- APT has no package-lock polling or sleep. It is the first aggregate entry
  immediately after authorization and pre-authentication. Within that entry,
  planning does not call the generic package-manager busy detector; only an
  exact eligible unattended fingerprint can be discovered, and the native
  zero-timeout APT call is the sole lock arbiter. The shared trusted-program
  resolver first validates absolute, root-owned,
  non-group/world-writable `env` and `dpkg` paths. A bounded fixed-`env -i`
  `dpkg --audit` and the dpkg journal must both be clean before any signal. A
  dirty state fails immediately without signaling the current owner. Only then,
  adjacent to the single mutation sequence, may the aggregate send one
  cooperative `SIGTERM` through fixed `/usr/bin/kill` to the fully
  fingerprinted automatic updater. Its two `MinimalSteps` configuration reads
  are bounded and revalidated through trusted absolute `env`/`apt-config`
  programs under fixed `env -i`, so inherited `APT_CONFIG` or `PATH` cannot
  authorize the signal. A bounded, closed-stdin package-record probe and Debian
  version comparisons likewise use trusted absolute `env`, `dpkg-query`, and
  `dpkg` under fixed `env -i`/`PATH`. A numeric Debian epoch is removed before
  comparison. Versions below normalized 0.94 and any missing or ambiguous state
  cannot authorize TERM. The 0.94 line follows OR/default-false semantics and
  needs at least one `MinimalSteps` spelling explicitly true; 0.95+ follows
  AND/default-true semantics and requires both effective values true, with
  absent keys defaulting to true. These version gates correspond to
  upstream commits `5f013f8` and `16fb837` and are rechecked before signaling.
  The process fingerprint and every revalidation also require SIGTERM's bit in
  the kernel `SigCgt` mask and reject the command-line
  `--no-minimal-upgrade-steps` opt-out, including accepted abbreviations. A
  validated suite opt-out disables that request without enabling a wait. Every
  `apt-get` invocation within `update-apt` sets
  `DPkg::Lock::Timeout=0`, `Acquire::Retries=0`, `Dpkg::Use-Pty=0`,
  `Dpkg::Options::=--force-confdef`, and
  `Dpkg::Options::=--force-confold`. Simulation and mutation run through the
  shared trusted-program resolver's absolute `env -i`, fixed only to
  nonexistent HOME/XDG roots, `LC_ALL=C`, the system `PATH`, `TERM=dumb`,
  `DEBIAN_FRONTEND=noninteractive`, and `APT_LISTCHANGES_FRONTEND=none`, and
  receive `/dev/null` as stdin. No inherited `APT_CONFIG`, proxy, or other
  caller/post-sudo state reaches APT; proxy policy must be in root-owned APT
  configuration. A generic process-owner observation cannot gate the attempt;
  an actual native lock refusal fails immediately,
  and no post-signal process-name scan gates execution. Normal APT phased
  rollout remains the default. Explicit `--include-phased-updates` consent adds
  `APT::Get::Always-Include-Phased-Updates=true` to the simulation, index
  update, full upgrade, and autoremove, and the aggregate forwards that flag
  only to APT. After the mutation sequence, including after a failed phase, the
  trusted dpkg journal/audit validation runs again; failure is non-zero and
  suppresses completion and reboot-marker inspection. A clean post-audit gates
  the advisory marker check, which may still report after a mutation failure
  and never initiates a reboot. The default aggregate proceeds with
  subsequent authorized entries; `--fail-fast` stops at the APT failure. DNF4
  preview and mutation commands both set
  `--setopt=exit_on_lock=True` and `--setopt=retries=1`, refusing a held lock
  with the minimum finite network setting: one retry and up to two attempts.
  Zero is not used because DNF4 defines it as unlimited. DNF5 candidate preview
  is omitted. Bounded version and main-config probes run through a validated
  trusted `env -i`, discard inherited plugin/loader/Python and user-config
  inputs. DNF5 5.0/5.1 deliberately skip the main-config probe, including when
  a 5.1 build provides it, and freeze no persist directory. DNF5 5.2/5.3
  require one unambiguous `installroot=/` and
  normalized absolute `persistdir`, with no lock capability. DNF5 5.4+ also
  requires exactly one valid boolean `skip_system_repo_lock` capability. Both
  mutation paths first run trusted `env -i` with the fixed environment and then
  the fixed Zsh wrapper; no inherited environment reaches Zsh beyond the
  root-owned `/etc/zshenv` trust boundary. Wrapper argv has only mode, lock
  path, optional persist directory, and absolute DNF/`env` programs. The
  wrapper revalidates both programs and a second trusted `env -i` starts DNF;
  caller, post-sudo, proxy, and exported-function state is absent from both
  wrapper and DNF. UI output contains no environment values. DNF5
  5.0/5.1 use wrapper
  mode `0` to run `dnf --installroot=/ --assumeyes --refresh upgrade`, without
  a persistdir option or system-repository wait lock. DNF5 5.2/5.3 use mode `0`
  to run
  `dnf --installroot=/ --setopt=persistdir=<frozen-absolute-path> --assumeyes --refresh upgrade`;
  their transaction lock remains non-blocking. Wrapper mode `1` for DNF5 5.4+
  revalidates the absolute DNF5 program and
  attempts the same whole-file `fcntl` write lock through
  `zsystem flock -t 0`. A busy lock fails immediately before DNF5 starts. The guard
  holds the lock while the trusted fixed `env -i` runs
  `dnf --installroot=/ --setopt=persistdir=<frozen-absolute-path> --setopt=skip_system_repo_lock=True --assumeyes --refresh upgrade`; that option bypasses only the
  system-repository lock already held by the guard, and the separate
  transaction lock remains enabled. Active mutation is not timed out or
  killed.
- APK mutation uses `--wait 0` for both its repository update and package
  upgrade, so the suite requests no APK database-lock wait. Pacman exposes no
  supported zero switch for mirror traversal or package-download retries; its
  mutation retains those upstream behaviors and has no watchdog.
- Zypper receives `--non-interactive`, so its preview and mutation cannot ask
  questions. Upstream nevertheless hardcodes up to three soft-media retries
  with 30-second sleeps and exposes no supported override. System warns about
  that residual at runtime; an already-started `refresh` or `update` mutation
  is not placed inside a watchdog.
- The aggregate sudo timestamp refresher waits for either its stop request,
  noticed within a quarter of a second, or a fixed 30-second interval between
  non-interactive `sudo -n -v` checks while the consecutive privileged entry
  prefix remains active. The invocation owns its handle to the worker's
  private status pipe, and its `always` block requires the worker's bounded
  acknowledgement and exit before closing that pipe on every aggregate exit
  path. As a process substitution in the caller's session it never enters the
  caller's job table and cannot emit asynchronous job-completion UI.
- During planning, `update-system` validates the only lock path,
  `${HOME:A}/.zdx-update-system.lock`. It never selects shared `/tmp`, runtime,
  or cache alternatives and never unlinks the file, so directory availability
  cannot split concurrent invocations across lock domains. After authorization,
  it holds the persistent mode-`0600` file through an owner-bound descriptor.
  Its `zsystem flock -t 0` request rejects overlapping mutating execution
  before any entry runs, with no
  polling or retry; closing the descriptor releases the lock and leaves the
  file reusable.
- The aggregate accounts for the frozen authorized plan in separate core
  package (APT, native, Snap, and Homebrew) and optional-tool summaries.
  Failures and entries not run after `--fail-fast` are explicit, rather than
  being hidden by an aggregate success count.
- System Git-owned update transport disables terminal credential prompts and
  exports an empty `GIT_ASKPASS`, which also suppresses a configured
  `core.askPass` and `SSH_ASKPASS`. It pulls with an explicit `origin`, so a
  branch whose upstream is another remote or a bare URL cannot fetch code from
  a source the plan never displayed. It applies batch-mode SSH with connect and
  keepalive deadlines unless
  the caller supplies `GIT_SSH_COMMAND`, and instructs Git to abort a transfer
  below 1 KiB/s for 60 seconds, so a credential request or remote stall fails
  that step visibly instead of blocking the aggregate. The Homebrew metadata
  refresh has a 120-second deadline, and every `update-brew` phase sets
  `HOMEBREW_CURL_RETRIES=0`. That setting controls only curl-level retries.
  Homebrew 6 retains internal `DownloadQueue` retry behavior and download-lock
  waiting with no public disable option; mutating Homebrew phases therefore
  retain those external transaction semantics while running to their reported
  result; ZDX does not kill an active Homebrew mutation. All phases invoke the
  once-resolved absolute `brew` executable under local exported policy; no
  `env ... brew` fallback is exposed to caller-function interception. On macOS
  the adjacent Homebrew entry stays within the bounded sudo refresher scope for
  casks, and every phase receives the validated
  `SUDO_ASKPASS=/usr/bin/false` guard for Homebrew's internal `sudo -A`.
  Linuxbrew does not receive that Darwin-only guard. The upgrade phase requires
  `--no-ask` so non-TTY ask mode cannot omit the authorized mutation and report
  success.
  `HOMEBREW_NO_AUTO_UPDATE=1` prevents mutating phases from starting a second
  metadata refresh but does not remove the internal queue behavior. A Snap
  preview error or deadline is a visible failure. Aggregate steps report a
  result line with elapsed time and receive `/dev/null` as stdin. Direct APT, Homebrew,
  native-package, and both outer-wrapper and inner-child DNF calls also receive
  closed stdin. Commands with privately captured output announce the readable
  command as `$ <command>` and receive closed stdin; probe capture plus watchdog marker files
  are created under `umask 077`.
- Suite-owned clients with a public zero-means-disabled retry control receive
  `UV_HTTP_RETRIES=0`, `PIP_RETRIES=0`, `CARGO_NET_RETRY=0`, or
  `RUSTUP_MAX_RETRIES=0` as applicable. pipx/pip also receives
  `PIP_NO_INPUT=1`. These controls remove the supported client-level retries
  and pip input prompt; they do not terminate an active mutation or claim
  equivalent semantics for DNF, Pacman, Zypper, or Homebrew internals.
  Cargo can still wait for its package-cache lock because it exposes no
  supported zero-wait control for that separate resource.
- File inventories enforce byte and entry ceilings before selection or broad
  mutation. Archive input trees are bounded and re-inventoried, and GNU TAR
  extraction caps members at 4,096 and declared expansion at
  `FILE_EXTRACT_MAX_GIB` GiB (an integer from 1 to 64, default 1; any other
  value refuses extraction before the archive is read) before publication. Mutating archive and filesystem backends are not killed after
  they begin; failures are propagated and recovery state is reported.
  Large-file and junk-file deletion stop later targets when a removal returns
  an interruption status, and an incomplete deletion retains its exact
  quarantine. An interrupted archive creation preserves an existing output and
  cleans its private staging, while a creation whose inputs changed after the
  tool ran keeps the unpublished archive there and reports it as a recovery
  path; an interrupted extraction publishes no
  destination. Temporary staging results must match the expected parent, name
  template, private ownership, type, and regular-file link count before use;
  unexpected paths are neither chmodded nor removed.
- Py environment, managed-runtime, and tool inventories run under deadlines
  through the core timeout service, whose Zsh watchdog covers hosts without
  `timeout`/`gtimeout`, and have explicit byte and record ceilings;
  `.virtualenvs` accepts at most 128 direct children, PyPI responses use a
  private bounded file with network deadlines, created in a subshell so the
  caller's `umask` is never changed and removed on every exit path, and
  recursive removal parses a bounded `/proc/self/mountinfo` snapshot on Linux
  and WSL or walks device numbers on macOS. Inventory stderr
  is discarded, and captured backend output is replayed only on failure with
  the core credential redaction. Environment package plans freeze project
  metadata presence/content and project-root identity, while uv project
  mutations reject external workspaces and bind both project and working
  directory to the reviewed root. Pin writes freeze the root identity, disable
  workspace discovery, and remove uv target-redirection variables. External
  package mutations are intentionally allowed to run to their reported
  transaction result.
- Environment caps the exported-variable inventory at 4,096 names, limits
  `PATH` to 1 MiB and 512 entries, and refuses picker results above 1 MiB
  before shell arrays or UI rendering. Dotenv quote/chunk scans, precomputed
  continuation/NUL indexes and once-joined duplicate lists avoid quadratic
  text rescans within the existing bounds. `env-dotenv` refuses a dotenv or
  example file above 1 MiB, by its inspected size and again while reading, or
  above 10,000 lines before reporting, and bounds each Git probe at 10
  seconds with closed stdin; a timed-out probe leaves its facts unknown.
- `zdx status` runs its external probes through the private bounded probe
  adapters, with closed stdin and hidden stderr: `git rev-parse`, `git config`, and
  `df` for 3 seconds and `git status` for 5, plus `sysctl` on macOS and `ip`
  only on a Linux host without sysfs. Other facts are Zsh file tests and
  `/proc` or sysfs reads. `git status` runs with `--no-optional-locks` and
  `-c core.fsmonitor=false`, preventing an optional index write or configured
  filesystem-monitor hook. A timed-out probe leaves its facts `null`
  with a warning; nothing is fetched or elevated, no repository or
  configuration is changed, and no suite module is loaded. The watchdog may
  use private temporary markers. When `kubectl` is installed, one
  `kubectl config view --minify` call (3 seconds) selects only the current
  context and its namespace through a fixed JSONPath; it contacts no cluster,
  runs no exec credential plugin, and the kubeconfig contents, which can hold
  tokens, never reach the output. The kubeconfig is otherwise only
  `zstat`-ed for its owner and mode. The ZDX checkout commit comes from three
  bounded Git calls run with optional locks off, `GIT_DIR`, `GIT_WORK_TREE`,
  and `GIT_INDEX_FILE` removed, and only when the ZDX directory is exactly a
  work-tree top level.
- Status resolves and validates its serializer before collection, bounds
  serialization to five seconds, and emits no partial JSON on failure.
  Malformed load-average data is unknown in text as well as JSON. Returned
  `130`/`143` stops collection or optional checkout probes without publishing
  a partial document. Workspace identity requires all three layout segments;
  project detection separately requires regular marker files. These facts do
  not choose an identity for a suite.
- The insert widgets bound `git for-each-ref` (5 s), `ss` (5 s), `lsof`
  (10 s), `gh pr list` (15 s, at most 200 records), and the `jq` decode (5 s),
  and offer at most 2,000 candidates; virtual-environment discovery walks at
  most 64 ancestors and 500 `WORKON_HOME` entries. These bounds keep the line
  editor responsive, and an insert widget never waits on a mutation. The
  `Ctrl-G` widget runs no Git command itself: at the main prompt it pushes the
  edited line and accepts `git-menu`, with a leading space, as a typed command
  line, so the menu runs outside the line editor, with the terminal as standard
  input, under the same confirmations as when it is typed; anywhere else, such
  as in `vared`, the chord does nothing.
- Plugin listing and removal bound optional origin/commit reads independently
  at three seconds using native Git and `env` paths. Ordinary failures leave
  local `Unknown` metadata without adding a Git prerequisite. Listing retains
  its standalone fallback; removal keeps its existing core runtime requirement.
  Returned `130`/`143` stops before a removal decision or
  quarantine. Install and update keep their required Git and trust boundary.
- Owned core probes validate positive textual budgets before choosing either
  timeout route. They qualify the selected native backend, reusing the existing
  complete core watchdog when that selection is shadowed or non-native. The
  generic plugin API timeout service retains its callback and zero-budget
  semantics. A standalone doctor reuses an older loaded core timeout service
  or a native backend; if neither is available it reports unknown facts without
  an unbounded retry, core autosource, or implicit installation. Version reads
  use five seconds and Command Line Tools classification three, per probe;
  this is not a single deadline for a complete diagnostic. The legacy negative
  classifier result does not prove physical absence or that a child ran.
  Explicit backend absence and an unavailable classifier can return `125`;
  that status alone cannot distinguish infrastructure failure from a child
  returning the same status.
- A drawing spinner checks its owned job while it remains unreaped, waits
  once during cleanup, and never queries or signals its PID after that wait.
  Missing job-state infrastructure uses the transparent foreground callback.
  These checks do not eliminate every asynchronous PID or signal race.
- Workspace discovery runs under a 30-second deadline with an 8 MiB output
  ceiling and fails closed above 2,000 repositories. A private file bounds
  discovery diagnostics to 64 KiB. Successful scans report a generic warning
  when diagnostics are present and omit paths with invalid UTF-8 bytes.
  Each `ws-status` probe and
  each SSH alias or Git configuration probe is bounded through the core timeout
  service, and `ws-status --fetch` runs at most `WS_FETCH_JOBS` fetches at a
  time with a 60-second work deadline, Git/GCM prompt suppression and closed
  stdin. Fetchable batches require qualified native GNU timeout and FIFO/job
  support; plain status has no new dependency. A separate owner binds each
  fresh process group before Git starts. Cleanup completes the TERM grace and
  KILL pass even after Git success, and certifies correlated native termination
  plus channel closure before releasing ownership. The caller never signals a
  stale numeric PID/group. First-observed `130`/`143` prevents later scheduling
  and survives cleanup. Missing proof retains private state, reports its escaped
  path, and fails instead of claiming completion or publishing partial JSON.
  The final JSON report is also withheld when its renderer fails.
  The boundary covers same-group descendants; trusted transports may detach,
  inherited caller descriptors and startup/configuration remain trusted, and
  an externally stopped owner can prevent bounded completion. No real SSH,
  PTY, core-loaded or macOS lifetime acceptance follows from the finite models
  and separate controlled Linux/WSL cases. The
  `ws-clone` transfer itself is deliberately unbounded, because a large
  repository can legitimately take long and Git may ask for credentials in
  the foreground; `Ctrl-C` stops it and its staging directory is removed.
- Package, cache, service, signal, Git, and other mutating transactions are
  not wrapped in `_sys_run_with_timeout`; once started, they run to a reported
  result rather than allowing the caller to return while a descendant may still
  mutate state.

**Residual requirement.** `zdx-plugins` clones into private staging have no
wall-clock deadline: they disable prompts and askpass helpers, use SSH batch
mode with connect and keepalive timeouts unless the user configures SSH, and
abort an HTTP transfer that stays below 1 KiB/s for 60 seconds, like the
System Git updates; their signature probe is bounded. New external operations
must adopt deadlines where they have a meaningful bound. Timeout fallbacks
cannot offer identical descendant control on every host. Probes need the narrowest supported cleanup
semantics, and timeouts must never hide partial mutations. Homebrew 6 can retry through its internal
`DownloadQueue` and wait on download locks; it exposes no public option to
disable those behaviors. `HOMEBREW_CURL_RETRIES=0` controls only curl-level
retries, and the 120-second outer deadline applies only to the metadata refresh,
not mutating Homebrew phases. DNF4's minimum finite `retries=1` still permits
one retry and up to two attempts. DNF5's `retries` setting is deprecated and
has no effect, and it exposes no effective supported replacement that disables
its upstream network retries. Those retries remain external. DNF5 5.0/5.1
deliberately omit the config probe and persistdir override; 5.2/5.3 freeze the
persistdir, and all four use sanitized mode `0` with a non-blocking transaction
lock. DNF5 5.4+ uses the non-blocking root guard before mutation. Pacman can
traverse mirrors and retry package downloads, and Cargo can wait for its
package-cache lock; neither exposes a supported zero switch for that behavior.
Zypper hardcodes up to three soft-media retries with 30-second sleeps and
offers no supported override; `--non-interactive` removes prompts, not that
policy. These external behaviors are not covered by a
universal no-wait/no-retry guarantee, and an active package mutation is not
killed by a general watchdog.

The Zsh watchdog signals only the processes in one `ps -Ao pid=,ppid=`
listing: processes that left the command's tree before it are not signaled,
and when no complete listing arrives within two seconds of wall-clock time
(`ps` missing, failing, or stalled, for example) only the command
is; an abandoned `ps` keeps running until it ends or writes again. As with GNU
`timeout -k`, KILL follows only while the command runs, so a TERM-ignoring
descendant of a command that exits on TERM survives. The watchdog is not the
command's parent, so a command that exits on its own while a fired watchdog
lists its tree can receive that pass's signal up to two seconds after the
caller reaped it. When the marker cannot be trusted or written, no reliable
claim exists and the bound is not enforced; after the command finishes the
caller preserves an interruption status of `130` or `143`, otherwise reports
an operational failure rather than claiming a verified timeout.
The listing budget uses `EPOCHREALTIME`, so a backward realtime adjustment can
extend actual elapsed waiting. Clock steps can also distort realtime duration
observations; the fallback does not provide a monotonic listing deadline.
A same-user command can still tamper with its marker. Canonical ancestor
checks remove the other-user replacement precondition for the core's root.
Without zsh/parameter the caller signals without its reaped-process check.
If the optional caller-monitoring `sysparams` capability is unavailable even
though secure marker builtins are present, the watchdog cannot see that its
caller died and may linger until its deadline. After an interrupt past the
deadline, the caller's own TERM pass and wait have no KILL escalation.

## Residual-risk priorities

The highest-priority remaining gap is:

1. verify Developer live-network and external-tool paths, and host-only macOS
   and WSL behavior that the tests mock, on real hosts, including the
   `zdx-doctor` installer with a real package manager and interactive `sudo`.

These items need recorded real-host verification; code and tests alone cannot
close them.

## Assurance summary

ZDX has meaningful repository and supply-chain controls. The protected `main`
branch accepts changes only through squash-merged pull requests with signed
commits, linear history, resolved conversations, and strict `lint`, `DCO`,
`CodeQL`, and `bats (macOS)` checks, with no bypass actors. Release tags and
releases are deliberately unprotected, so provenance attestation and checksums
carry release integrity. Automation is SHA-pinned and limited to
GitHub-owned and allowlisted actions under a read-only default token. Secret
scanning with push protection, gitleaks, locked contributor dependencies, BATS
isolation, checksummed releases, and provenance attestation complete the
repository controls. Because the governance settings live outside Git, they
are verified periodically rather than assumed.

The System suite demonstrates explicit dispatch, an idempotent
non-`eval` loader, foreground private picker capture, typed resource records,
authentication-aware
post-confirmation revalidation, refusal of unverified installers, advisory
package snapshots with dynamically resolved transactions, exact typed cleanup
scope, atomic publication, owner-only bounded telemetry, bounded and redacted
failure capture, `NO_COLOR` handling, and stream isolation.

The Git suite applies those standards to local and remote repository state:
an exact 21-command surface, parser-before-probe routing, exact-root loading,
credential-redacted context, typed records, fixed previews, direct and nested
completion, immutable mutation plans, OID leases, isolated fetch refs,
create-only branch recovery, post-confirmation revalidation, jq-built JSON
documents without key material, and deny-by-default GitHub verification.

The Developer suite applies the same standards to an unprivileged,
project-scoped suite: a frozen 25-command surface, parser-before-probe
dispatch, effect-aware batch execution, frozen aggregate maintenance scope,
immediate exact cleanup authorization, private fingerprinted update plans,
exact invocation rollback, stable cleanup-root and target identities,
generated and nested-repository exclusions, private atomic state and report
publication, bounded configuration, explicit TFLint initialization, hardened
ephemeral PyPI caches, no `curl | shell` installer path, and SHA-pinned
GitHub Actions updates with a release-age cooldown and validated rollback. Its
update recovery additionally isolates independent backends, validates partial
hook candidates, bounds dependency-span matching, and delegates the `.venv`
rebuild to the Python suite. Live PyPI, github.com, and most external tools
are mocked in tests.

The ZDX suite root can serve as a project cleanup scan base. Only planned
artifact descendants are removal candidates. Protected-data checks and
root and target revalidation guard against deleting repositories or database
files introduced after planning. The isolated cases in
[`dev_cleanup_safety.bats`](../test/dev_cleanup_safety.bats) cover those
refusals and a changed root.

Host-only macOS and WSL behavior is verified through mocks, external tool
transactions cannot be rolled back generically, and portable userspace
identity checks cannot fully exclude a hostile same-EUID race.
`uv python install --upgrade X.Y` is an external global effect outside the
recoverable `.venv` rebuild that it delegates to `py-menu venv-rebuild`.

The VPN suite keeps attacker-influenced content away from root: profiles are
edited through `sudoedit`, never by an editor running as root; generated
root-executed hooks accept only validated resolver addresses; and previews
never compile selected data into a shell program. It provides a direct CLI,
an explicit Linux, WSL, and macOS platform contract, and owner-only validated
state. macOS support maps wg-quick profiles to utun
devices from the runtime directory, runs Homebrew's validated wg-quick through
an explicit Bash 4 with pinned system primitives, and documents that root then
runs user-owned Homebrew code. Its BATS coverage is mock-based, and the VPN
smoke workflow brings a real test tunnel up and down on Ubuntu and macOS
runners.

The File suite freezes a five-command surface, uses exact routing and
private foreground picker capture, confines mutations to trusted owned trees,
and provides identity/content-bound publication, quarantined large-file and
junk-file deletion, a private rename-only trash with strictly parsed records,
no-clobber restore, and quarantined purge, bounded tree inventories, and
one-snapshot GNU TAR extraction with exact realized-member checks. It runs on the BSD userland
with GNU tar as `gtar` for extraction; real macOS and DrvFs hosts and the final
same-EUID pathname race remain explicit limits.

The Environment suite extends those controls to session variables, `PATH`,
and project dotenv files. It freezes a three-command surface, withholds all
values from UI records, copies one exact value only to a clipboard backend,
validates picker selections against a frozen snapshot, and changes the
session only through an explicitly reviewed `PATH` deduplication. Its dotenv
check parses bounded files through a no-follow descriptor as data, reports
key names, line numbers, and set-or-empty facts only, and prints hygiene
remedies without running them. It reads no profile files, persists no state,
and registers no automatic directory hook. Clipboard backends, cross-platform
terminal behavior, and Git and DrvFs behavior on real macOS and WSL hosts
remain manual acceptance boundaries.

The Py suite freezes sixteen canonical commands, limits ownership to
project-local environments, sources activation through a fingerprinted
no-follow descriptor, refuses ambiguous Poetry state and ambient pip, binds
package mutations to exact project metadata and interpreters, freezes exact
isolated-tool inventories, removes environments through mount-aware
quarantine, and rebuilds the project `.venv` of a uv project through a staged,
identity-checked swap with exact rollback; relocation tests use real uv
offline with a local wheel. Other external package-manager mutations are
non-transactional, and real index behavior is a manual acceptance boundary.

The `zdx-plugins` manager treats installs and updates as remote code under one
exclusive lock: it fetches into private staging inside the plugin root,
applies the loader's own entrypoint rule plus link and syntax checks, renews
the trust decision with the redacted origin, the exact commit transition, and
the signature verdict, revalidates after the decision, publishes by verified
renames that keep the previous version until the new one is active, and
rolls back a failed or interrupted activation without announcing a reload.
Removal uses an exact plan, revalidation, and quarantine, and its pickers use
private foreground capture with snapshot validation. The trust decision
remains a human judgment, and the same-user path race remains.

The Workspace suite freezes three commands around the workspace layout. It
validates clone URLs strictly, refuses embedded credentials and local
transports, stages each clone privately, publishes it without replacing
anything, and leaves identity configuration to the Git suite's public
command. Its discovery is bounded, its `ws-jump` preview receives only a row
index, its network access is limited to an explicit clone and an opt-in,
disclosed fetch with a work deadline and group cleanup; its JSON omits remote
URLs. Real remote hosts,
a Windows SSH configuration, and BSD `mv` on a Mac are manual acceptance
boundaries.

Repository controls do not prove those runtime properties by themselves; the
host-only behavior listed under the residual-risk priorities still needs
manual acceptance. Because ZDX runs in the user's shell and sometimes as root,
these controls remain required parts of the assurance case.

## Maintenance triggers

Review and update this document whenever:

- a suite adds a privileged, destructive, network, installer, browser, editor,
  process-control, or remote-write action;
- the APT signing-key registry gains, loses, or changes a repository or key
  URL;
- a new executable config, plugin path, backup, cache, or telemetry record is
  persisted;
- a workflow, dependency ecosystem, install path, language runtime, or release
  channel is added or changed;
- a control is removed, replaced, or found ineffective;
- a vulnerability, audit, incident, or community report identifies a new
  threat;
- a ruleset, the Actions policy, or another remote GitHub security setting
  changes or is reviewed;
- supported-platform claims are reviewed.

For each change, record the threat, implemented control, tests, and remaining
risk. Do not describe a planned control as already present.

Last reviewed: 2026-11-25.
