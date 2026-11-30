# Suite development standard

This document is the canonical engineering contract for every built-in ZDX
suite and utility. It defines how code is owned, loaded, invoked, tested, and
made safe. The menu-specific UI contract lives in
[`menu-spec.md`](menu-spec.md), and the file-opening conventions live in
[`headers.md`](headers.md).

## Normative language and precedence

The words **MUST**, **MUST NOT**, **SHOULD**, and **MAY** are normative.

When repository documents overlap, use this order:

1. `AGENTS.md` for repository-wide operational mandates.
2. This document for suite architecture and command behavior.
3. `menu-spec.md` for interactive menu behavior.
4. `output-spec.md` for non-menu command output.
5. `headers.md`, `testing.md`, and `plugins.md` for their named domains.
6. `menus.md` for descriptive context only; it is not normative.

Where existing code departs from this contract, the contract governs. Such
code is evidence to study, not permission to copy a non-conforming pattern.

## Architectural boundaries

ZDX has five code layers:

```text
zdx-suite.plugin.zsh
  -> functions.zsh                  core runtime services
    -> functions/<suite>-menu.zsh   public loader and command router
      -> functions/<suite>-common.zsh
        -> functions/<suite>/*.zsh  cohesive feature modules
```

Dependencies MUST point down this diagram:

- The plugin wrapper MAY source the core runtime.
- The core runtime MAY register suite entrypoints, but MUST NOT source a
  suite common file to obtain generic behavior.
- A suite MAY use documented core runtime services and its own common file.
- A feature module MAY use its suite common file and documented core services.
- A suite MUST NOT source another suite's private helpers.

## Ownership before implementation

Every feature has exactly one owning suite. Choose ownership by the resource
whose lifecycle is being managed, not by the executable used to implement it.
For example, GitHub pull requests belong to `git`, operating-system services
belong to `sys`, and custom ZDX plugins belong to the core plugin manager.

Before adding a command:

1. Search public commands, dispatchers, completions, tests, and documentation.
2. Confirm that another suite does not already own the workflow.
3. Define the command's inputs, output, side effects, dependencies, platforms,
   cancellation behavior, and return codes.
4. Decide whether it is a public command, a private helper, or a core service.

Compatibility aliases MAY delegate to an owner, but two suites MUST NOT keep
independent implementations of the same lifecycle.

## File responsibilities

### Core runtime

`functions.zsh` owns only cross-cutting runtime services:

- configuration loading;
- lazy entrypoint registration;
- the shared visual theme;
- shared command-output services: headings, key-value lines, step banners
  and results, the outcome vocabulary, summary tables, duration and
  counted-noun formatting,
  step result slots, and captured child-tool output, specified by
  [`output-spec.md`](output-spec.md);
- trusted temporary-root resolution and bounded command execution (see
  [temporary resources](#temporary-resources-and-background-processes));
- timing and opt-in telemetry;
- plugin discovery;
- final user overrides.

Core-private functions use the `_zdx_*` prefix, including the fzf theme,
template, picker, and spinner helpers (`_zdx_fzf_color_opts`,
`_zdx_fzf_nth_template_option`, `_zdx_core_fzf`, and `_zdx_spinner`). Their
earlier `_tk_*` names remain only as thin wrappers for user plugins written
against them; ZDX code never calls them and no new `_tk_*` function is added.

### Suite entrypoint

`functions/<suite>-menu.zsh` owns:

- deterministic loading of the suite common and feature modules;
- `<suite>-menu` argument routing;
- the top-level menu model;
- the suite dispatcher call.

It MUST stay small. Business logic, network calls, filesystem mutations, and
long preview scripts do not belong in the entrypoint.

### Suite common

`functions/<suite>-common.zsh` owns stable private primitives used by two or
more modules in the same suite:

- logging and prompt helpers;
- dependency and capability checks;
- menu row builders and the suite `fzf` wrapper;
- the explicit dispatcher;
- small, pure data helpers.

It MUST NOT become a miscellaneous dumping ground. A helper used by one module
stays in that module.

### Feature module

`functions/<suite>/<suite>-<feature>.zsh` owns one cohesive capability. Split a
feature when it has a distinct dependency set, safety model, persisted state,
or test fixture. Line count is a warning signal, not the primary boundary.

Feature modules MUST NOT contain unrelated section remnants or duplicate
public commands left behind when code moves between modules.

### Completions and tests

`completions/_<suite>-menu` and the relevant BATS files are part of the public
interface. They MUST change in the same patch as command names, flags, or
dispatch behavior. Contract coverage must verify not only the declaration text
but also registration after the normal Oh My Zsh ordering where `compinit`
precedes plugin loading. The wrapper must register new declarations explicitly;
it must not rerun global `compinit`.

## Naming and visibility

- Public commands use `kebab-case`: `git-tag-create`, `sys-health`.
- Private helpers use the owning prefix: `_git_*`, `_sys_*`, `_zdx_*`.
- Global configuration uses an uppercase suite prefix:
  `SYS_COMMAND_CAPTURE_MAX_BYTES`.
- Idempotency sentinels use `_SUITE_COMPONENT_SOURCED`.
- Function-local variables use `local`; shared arrays and maps use explicit
  `typeset -g`, `typeset -ga`, or `typeset -gA` only when global state is
  necessary.
- Do not use Zsh special parameter names such as `path`, `status`, `fpath`,
  `commands`, or `functions` for local variables.

A public function MUST have a stable, documented purpose. Internal orchestration
helpers remain private even if a menu invokes them indirectly.

## Function contracts

Every public command MUST define:

- accepted arguments and flags;
- whether it can run non-interactively;
- stdout data, if any, including a `--json` schema (see
  [stream contract](#stream-contract));
- user-visible side effects;
- required and optional dependencies;
- supported capability or platform constraints;
- exit status behavior.

Use these exit statuses unless an invoked tool's status must be preserved:

| Status | Meaning |
| --- | --- |
| `0` | Success, deliberate cancellation, or an explicitly documented no-op |
| `1` | Operational failure or unmet runtime precondition |
| `2` | Invalid arguments, unknown flag, or unknown dispatch token |
| `124` | Timeout when the timeout distinction is useful to the caller |

Cancellation is not an error. A user pressing Esc or declining a confirmation
returns `0` without performing the mutation.

When confirmation requires a terminal, a command invoked without one MUST
return `1` with an actionable diagnostic unless its documented `--yes` option
was supplied. A user declining the same confirmation returns `0`. `--yes`
skips only the prompt and never validation or planning. These are the public
command's statuses; internal confirmation helpers retain their documented
protocol, which the caller maps to the public result.

An inventory builder MUST return success explicitly after a successful scan,
including when no candidates match. Its status MUST NOT depend on candidate
order or the final filter comparison. Collection and read failures still
propagate before callers consume partial results.

### Zsh options and match state

Public commands, dispatchers, and validators MUST begin their owned logic
with `emulate -L zsh`, unless the execution boundary below requires a
non-emulated coordinator. Pure core and suite helpers SHOULD apply the same
isolation. Completion functions retain the options required by Zsh's
completion system.

Wrappers of arbitrary caller commands MUST NOT reset the command's inherited
options wholesale with `emulate`. Any deliberate service-specific option
change MUST be narrow and documented. Existing capture and watchdog process
policies, such as `NO_PIPE_FAIL` and `NO_MONITOR`, remain scoped to their
services; they do not authorize a wholesale option reset.

When a service promises current-shell execution, its invocation MUST also
remain outside any option-restoring scope introduced by ZDX that would
discard the invoked code's intended session changes. In particular, plugin
activation and invocation through `zdx`, `zdx-menu`, or `zdx-plugins` MUST run
after emulated preparation has returned. Use small emulated helpers for
parsing, validation, and built-in module loading, then invoke the caller's
command or activate the plugin through a non-emulated coordinator in the
current shell. Subshells and command substitutions cannot provide activation
whose definitions and session changes must persist. Services that explicitly
execute a child process do not promise persistence of that child's shell
changes. A scope deliberately introduced by the caller is not a ZDX scope.

The execution exception applies to wrappers of arbitrary caller commands
and to user/plugin source boundaries. Plugin entrypoints remain subject to the
[source-time contract](plugins.md#source-time-contract). Service-owned
implementation hooks,
such as the picker, temporary-root, error, availability, and confirmation
capture callbacks of the picker and confirmation primitives, execute under
that service's isolated options. Those hooks do not promise to preserve
arbitrary caller option changes.

Core execution coordinators that must not acquire a wholesale emulated
scope include `_timed`, `_zdx_delegate`, `_zdx_run_with_timeout`,
`_zdx_run_captured`, `_zdx_run_captured_here`, `_zdx_timeout_watchdog`,
`_zdx_lazy_dispatch`, and plugin activation. `_log_telemetry` also remains a
non-emulated coordinator; its private validation and persistence helpers isolate
their own options.
The current-shell rule also applies to `_zdx_step_exec` and to ancestors of
user/plugin execution, even when those ancestors do not source code directly.

Regex-result parameters are separate from option isolation. Every core or
suite function that uses `=~` for its own internal work MUST localize `MATCH`,
`MBEGIN`, `MEND`, `match`, `mbegin`, and `mend` before matching, or delegate the
match to an isolated helper. This does not require a generic execution
wrapper to hide changes deliberately made by the caller's command.
`emulate -L` alone does not isolate these parameters. Tests MUST cover both
existing seeded values and initially unset state.

### Argument routing

Parse help and options before dispatching. Unknown options MUST fail closed.
Distinguish zero operands from an explicit empty first operand. Reject empty
and colon-containing public route words with a diagnostic and status `2`,
without timing, telemetry, picker or probe work. Forward later operands
without flattening them:

```zsh
if (( $# == 0 )); then
  _example_interactive
  return $?
fi

case "$1" in
  ""|*:*)
    _example_error "Invalid command argument."
    return 2
    ;;
  -h|--help)
    (( $# == 1 )) || {
      _example_error "Help does not accept additional arguments."
      return 2
    }
    _example_usage >&2
    ;;
  -*)
    _example_error "Unknown option: $1"
    return 2
    ;;
  *)
    _example_dispatch "$@"
    ;;
esac
```

Do not build a function name from user input. Dispatch through a `case` whose
fixed canonical action arms own their sole literal timing call; unknown and
private section arms stay untimed. Direct and foreground interactive adapters
call that same dispatcher without an outer timer or second executable
allowlist; see [`menu-spec.md`](menu-spec.md#explicit-dispatcher). Known action
operands belong to the owner's parser and remain literal. Execution
coordinators and their ancestors retain the option-scope rules above; isolate
pure preparation, then return before invoking user/plugin code. Existing owner
suites adopt both timing paths together rather than acquiring another layer.

### Quoting and command construction

- Use Zsh arrays for commands and flags: `local -a cmd=(git commit ...)`.
- Expand argument arrays with `"${cmd[@]}"`.
- Keep data and shell program text separate.
- Do not use `eval` for dispatch, rendering, configuration parsing, or pager
  composition.
- Do not interpolate untrusted selections into `sh -c`, `zsh -c`, `fzf
  --preview`, or `fzf --bind` snippets.
- Terminate option parsing with `--` before user-controlled paths when the
  called program supports it.
- Capture a command's status separately from its output when both matter.

Human-readable display rows are not a reliable data store. Preserve opaque
identifiers in a separate field and validate them again immediately before a
mutation.

## Stream contract

`stdout` is reserved for documented data. Menu row builders, scanners, and
other composable functions MAY emit machine-readable records there.

Everything intended only for a person goes to `stderr`:

- headings, labels, progress, timers, warnings, success messages, and errors;
- prompts and confirmation text;
- help and usage text;
- blank lines used only for UI layout.

Never let UI output contaminate command substitution. A function that produces
data MUST document its record format and MUST produce no extra stdout text.
Callers MUST check its exit status before consuming the data.

Human-oriented command output (plans, step progress, results, summaries, and
timing) follows [`output-spec.md`](output-spec.md). Child-process output is UI:
it is captured or streamed to stderr and MUST NOT reach stdout unless the
command documents it as data.

Only read-only reports MAY accept `--json`. The documented exception is an
explicit `ws-status --fetch --json`, which updates remote-tracking refs before
reporting. Print one compact, single-line document built by `jq` from data
arguments or raw input. Keep data out of the jq program text. The first key is
`"schema": "zdx.<command>.v<N>"`. The mode preserves the text mode's status
and runs without prompts or fzf. Parse the flag before any probe and include
it in the command's documented arguments, help, and completion. See the
[complete JSON rules](output-spec.md#json-output).

Use `print -r --` or `printf` instead of portable-shell-oriented `echo -e`.
Logging helpers MUST accept arbitrary text as data, not as format strings.

## Dependencies and capabilities

Dependencies are checked at the narrowest useful boundary:

- the entrypoint checks only what the interactive menu itself requires;
- the public command parses its arguments first, then checks its
  command-specific external binaries and runtime state, such as
  authentication, daemon availability, repository context, or permissions.

Parsing before probing keeps the `--help` and invalid-argument statuses the
same whether or not a dependency is installed, so the dispatcher itself stays
probe-free. A suite MAY centralize the check in a dispatch-scoped gate that
the command reaches after parsing, as Developer's `_dev_require_command`
does.

For an external probe, resolve the program with `whence -p -- NAME` and require
an absolute executable regular file. A function or alias returned by
`command -v` is not an external-program path. Use the same frozen candidate
for platform checks, the reported path, and execution; qualify secondary
programs inside its argument array too. When relevant, also check the service,
socket, authentication state, API access, or minimum version.

Optional dependencies SHOULD disable or annotate only the affected menu entry.
They MUST NOT prevent unrelated commands from loading. The direct command path
MUST repeat the dependency check because direct CLI invocation bypasses the
menu.

Missing-dependency errors include the dependency name and a safe next step.
They MUST NOT launch an installer without a separate, explicit user choice.

## Platform behavior

The built-in suites support Linux, WSL, and macOS, where they run with the BSD
userland and Homebrew tools on Apple Silicon or Intel. Do not infer platform
support from the repository's overall support statement: support is
command-specific and capability-based, and each suite contract records its
platform matrix and what only mocks verify.

- Detect operating systems and facilities explicitly, at call time and never
  while a file is sourced, except the builtin native-observer eligibility
  check at the narrow custom-plugin inventory boundary documented below.
  Read the kernel from `$OSTYPE` or `uname -s`, so a
  test can pin it with an assignment or a mock.
- Detect WSL only on a Linux kernel, from WSL evidence: the session variables
  `WSL_DISTRO_NAME` or `WSL_INTEROP`, the `WSLInterop` or `WSLInterop-late`
  interop registration below `/proc/sys/fs/binfmt_misc`, or a Microsoft kernel
  release. A WSL variable on another kernel MUST NOT select a WSL branch.
  WSL1 is told apart by its synthetic `-Microsoft` kernel release.
- Prefer a capability check over a distribution-name check.
- Keep Linux, WSL, macOS, BSD, and Termux branches isolated and testable.
- Never run a Linux-only command merely because a similarly named binary exists.
- Product code MUST NOT depend on GNU-only commands or options, such as
  `stat -c`, `find -printf`, `mv -T`, `sed -i` without a suffix, `findmnt`,
  or `timeout`, which macOS lacks or implements differently. A GNU form is
  acceptable only behind a capability check with a portable alternative, as
  File's GNU `find` probe with its Zsh walker shows.
  Read metadata with `zstat`, bound commands with the core timeout service,
  and resolve a GNU tool under its Homebrew name, such as `gtar`, only where
  the contract requires GNU behavior.
- Pass `--` before the mode with `chmod` (`chmod -- 600 "$file"`): BSD `chmod`
  stops option parsing at the mode and treats a later `--` as a file.
- Resolve temporary roots through the trusted-directory resolver and bound
  external commands with `_zdx_run_with_timeout`, as described under
  [temporary resources](#temporary-resources-and-background-processes).
- On WSL, an executable that resolves below `/mnt/<drive>/`, such as a Windows
  program on the appended Windows `PATH`, is not a Linux tool: do not count it
  as installed and do not run it as one. Call a Windows program only where a
  suite contract names it, such as `clip.exe` or `cmd.exe`, falling back to
  its fixed `System32` path when the contract allows it, or where the user
  configured one, such as an `ssh.exe` in `core.sshCommand`.
- On WSL, a Windows drive (DrvFs) reports every file as mode `777` unless it is
  mounted with metadata. Keep the ownership and mode checks that refuse it for
  private state and mutations, and explain the remedy: work in the Linux
  filesystem, or enable DrvFs metadata in `/etc/wsl.conf`.
- On macOS, `/usr/bin/git` and `/usr/bin/python3` are Command Line Tools
  placeholders that open an installation dialog while `xcode-select -p`
  reports no developer directory. Report them as missing with installation
  advice and never run them.
  The secondary check is itself a resolved, bounded external probe. Only an
  explicit cleared result permits the primary candidate; timeout,
  unavailable infrastructure, interruption, or an invalid check result does
  not. Keep uncertain checks out of the inferred installable-package set.
- An unsupported capability returns a clear no-op or failure according to the
  public contract; it does not hang, request unnecessary `sudo`, or emit a
  cascade of command-not-found messages.

Adding a platform claim requires a test or a documented manual verification
procedure for that platform. Tests select platform branches through mocks and
fixtures and follow [portable test code](testing.md#portable-test-code); the
macOS CI workflow runs the same suite on an Apple Silicon runner.

## Mutation and safety model

Classify each public command before implementing it:

| Class | Examples | Minimum control |
| --- | --- | --- |
| Read-only | status, list, preview | Validate inputs and avoid secret exposure |
| Reversible mutation | stage, start service | Show target and resulting action |
| Destructive mutation | delete, reset, prune, kill | Preview plus explicit confirmation |
| Privileged mutation | package update, system service | Destructive controls plus least-privilege `sudo` |
| Remote-code or installer action | plugin install, downloaded installer | Explicit trust decision plus integrity verification |

### Destructive commands

Destructive and multi-target commands MUST:

1. calculate the exact target set without mutating it;
2. reject empty, malformed, ambiguous, or out-of-bound targets;
3. show a preview or count that identifies the scope;
4. offer `--dry-run` when more than one target or a broad cleanup is involved;
5. require an explicit confirmation immediately before execution;
6. fail closed in a non-interactive shell unless an explicit `--yes` flag is
   documented;
7. report partial failures and return non-zero if any required target failed.

`--yes` bypasses only the prompt. It MUST NOT bypass validation, path
boundaries, dependency checks, integrity checks, or dry-run planning.

Canonicalize deletion targets and prove they are descendants of the expected
base. Protect `/`, `$HOME`, the suite root, the repository root, and an empty
path explicitly. Avoid broad shared-directory globs such as `/tmp/*`.

Developer `dev-clean-*` commands MAY use the ZDX suite root as the project
scan base. The bounded plan covers only eligible artifact descendants.
They refuse `/`, `$HOME` and its ancestors, and a cleanup root whose final
path component is a symlink. See the
[Developer cleanup safety model](dev-menu.md#safety-model-for-cleanup) for
the discovery exclusions and identity checks before each removal.

### Privilege elevation

- Request `sudo` as late as possible and only around the command that needs it.
- Never run selection, parsing, preview, downloads, or user-provided hooks as
  root.
- A keepalive process MUST be scoped with Zsh `always` cleanup.
- Revalidate the selected resource immediately before the privileged action.
- Print the intended privileged operation before requesting credentials.

### Downloads and installers

TLS alone does not establish artifact integrity. Code that downloads an
executable, archive, plugin, or installer MUST use a pinned version and verify
an upstream checksum or signature before execution or installation.

Do not use `curl | sh`, execute an unpinned `latest` installer, or pass a
freshly downloaded script to `sudo`. If upstream provides no verifiable
artifact, print official manual instructions and stop.

An already-installed package manager or vendor CLI self-updater may own a
dynamic "latest available" transaction when the public command classifies it
as remote code and all of these controls apply:

- ZDX resolves one external executable, validates its owner and writable mode,
  and freezes its path, target identity, and content checksum before review;
- the plan names the dynamic upstream scope and prints the exact fixed
  self-updater arguments;
- `--dry-run` is passive, execution requires an explicit trust decision, and
  the executable is revalidated immediately before delegation;
- an absent tool is never installed, and a failed identity or version probe
  fails closed; and
- aggregate safe-only modes exclude the dynamic updater.

In this delegated case, artifact selection, transport, and release-signature
verification remain the installed updater's responsibility and MUST be
documented as a residual upstream trust boundary. This exception does not
permit ZDX to download or execute an unverified installer script itself.

Downloads use a private `mktemp -d` directory, clean it with `always`, reject
unsafe archive paths before extraction, and validate the expected files before
moving them into their destination.

## Temporary resources and background processes

- Use `mktemp` rather than predictable names containing only `$$`.
- Resolve a temporary root (`TMPDIR`, default `/tmp`) before checking it, with
  the core `_zdx_resolve_trusted_dir` or the suite's private
  `_<prefix>_resolve_trusted_dir` copy, which keeps the suite sourceable on
  its own. The literal path must be absolute and already normalized. A
  symbolic link on it is accepted only as a root-owned system alias, such as
  macOS `/var` and `/tmp` or Fedora Atomic `/home`, or above the final
  component when the current user owns it inside a directory owned by root or
  the current user that group and other users cannot write. Apply the
  directory, ownership, sticky-bit, and ancestor checks to the canonical
  result and create files only below it. Never require a literal `TMPDIR` to
  equal its canonical form: on macOS the two always differ.
- Bound an external command with `_zdx_run_with_timeout <seconds> <command...>`.
  It prefers `timeout`, then `gtimeout`, and otherwise uses a Zsh `zselect`
  watchdog, so a stock macOS host needs neither: at the deadline the watchdog
  sends TERM to the command and every descendant visible in one process
  listing, and KILL one second later while the command still runs; a pass
  that has begun reaches its whole listing even when the command exits on the
  first signal, a listing that is not complete within two seconds is abandoned
  and only the command is signaled, and the caller never signals a process it
  has already reaped. It returns `124` on timeout and `2` for invalid arguments; `0`
  seconds runs the command unbounded. A suite that must work without the core
  keeps a private fallback that delegates when the core is loaded, as
  `_sys_run_with_timeout` does. The narrow fallbacks of the Git, Developer,
  File, Environment, VPN, Python, and Workspace suites resolve the program to an absolute path and,
  without the core, require `timeout` or `gtimeout` and fail closed without
  either.
- An owned suite adapter that excludes an ineligible native timeout backend
  MAY call the existing `_zdx_timeout_watchdog <seconds> <command...>` when
  the core is loaded. It MUST require a positive interval and freeze an
  eligible absolute external executable first. The adapter owns its streams.
  This is an internal core dependency, not plugin API v1; it does not change
  the generic selector, watchdog, child environment or cleanup semantics.
  A standalone adapter without an eligible native backend fails closed.
- Owned core external probes use `_zdx_probe_resolve`, `_zdx_probe_tool`, and
  `_zdx_probe_clt_placeholder`. These are private helpers, not plugin API v1
  services. Their runner requires a positive interval, a frozen native
  absolute executable, closed stdin, and hidden child stderr. Consume captured
  stdout only after success. The PR widget's `jq` parser retains its intentional
  JSON input through the existing timeout service with a frozen `jq` path.
  The owned probe path qualifies native timeout infrastructure and reuses the
  existing watchdog when the generic selector would choose an unsafe backend;
  it does not alter arbitrary-command timeout semantics or the child `PATH`.
  Budgets apply to individual probes, not the entire diagnostic.
- The doctor remains usable without the core: its own adapters prefer the
  available core service and otherwise require a resolved native `timeout` or
  `gtimeout`. With no safe bounded backend, report the affected observations
  as unknown, continue independent safe facts, and never retry those probes
  unbounded or infer missing packages from them. Do not auto-source the core
  or install a backend. Package transactions keep their separate reviewed,
  explicitly authorized execution policy.
- Register cleanup before the first fallible operation.
- Use a Zsh `always` block when cleanup must happen after return or interrupt.
- Store background PIDs or ownership-preserving runtime handles in local or
  suite-namespaced state.
- Stop and `wait` for background processes on every exit path. A runtime module
  may own the process instead only when cleanup addresses an exact private
  handle, obtains a bounded stop acknowledgement, confirms exit, and deletes
  that handle before returning.
- Apply timeouts only where a bounded operation is meaningful, and distinguish
  timeout from ordinary failure when the caller needs that information.

## Shared primitives

A suite must work when its files are sourced without the core, so a few
primitives exist in more than one place. Each one has exactly one of these
forms, and the tests named here keep the copies honest.

| Primitive | Form | Copies | Guard |
| --- | --- | --- | --- |
| `_zdx_picker_capture` | Canonical in `functions.zsh`; each suite's `_<prefix>_fzf_capture` calls it and falls back to a generated `_<prefix>_picker_capture` | Git, System, Developer, Python, Workspace, Environment, File, VPN, and the master menu; the plugin manager calls the core only | `just primitives-check` (part of `just check`), `test/primitive_sync.bats` |
| `_zdx_confirm_prompt` | Canonical in `functions.zsh`; `_<prefix>_confirm_ask` delegates or uses a generated copy when standalone | Git, System, Developer, Python, Workspace, Environment, File, VPN, and the doctor; the plugin manager delegates to the core only | Same |
| `_<prefix>_resolve_trusted_dir` | Identical copy of the core resolver | Every suite | `test/primitive_drift.bats` |
| `_zdx_ancestors_trusted` | Canonical core helper with an identical guarded standalone copy | Master common file | `test/platform_paths.bats` |
| `_<prefix>_count_noun` | Identical copies; Git keeps its own body | System, Developer, Python, Workspace, Environment, File, and VPN | Text equality, and output parity with `_zdx_count_noun` for every suite |
| `_<prefix>_duration_label` | Identical copies | System, Developer, and VPN | Text equality |
| `_<prefix>_run_with_timeout` | Delegates to the core; without it, a narrow variant that fails closed without `timeout` or `gtimeout`, and System's own Zsh watchdog | Identical in Developer, Git, and File, and in Environment and VPN; Python and Workspace report through their own helpers | Text equality per group, and a bounded run without the core for every suite |
| `_<prefix>_timeout_ps_listing`, `_<prefix>_timeout_claim`, `_<prefix>_timeout_job_running`, `_<prefix>_timeout_linger` | Identical copies of the core watchdog helpers | System | Text equality with the core |

Edit a canonical primitive in `functions.zsh` and run `just sync-primitives`
to rewrite the generated blocks between the `# >>> zdx-primitive NAME` and
`# <<< zdx-primitive NAME` markers; never edit a generated block by hand.
An identical copy changes in every suite at once, in the same change.

Canonical line/key confirmation retains returned `130`/`143`; EOF and other
input failures remain private `2`. Picker cancellation retains its separate
decline protocol. Public callers map the helper protocol to their documented
statuses; an injected read status is not native terminal-signal evidence.
The doctor's narrow standalone probe adapters have their own behavioral
parity checks; they are not another generated watchdog.

Other suite helpers stay suite-owned on purpose: captured child-tool output
(`_<prefix>_run_captured`), the temporary-root validators
(`_<prefix>_temp_parent_safe` and `_<prefix>_validate_temp_parent`), and the
`zdx doctor` privileged installation sequence, which follows System's exact
plan, revalidation, `sudo -v`, and `sudo -n` model in its own code.

## Configuration, secrets, and persisted state

`config.zsh`, `overrides.zsh`, and plugin entrypoints are executable Zsh, not
passive data. They are explicit local trust boundaries. The core sources
`config.zsh` and `overrides.zsh` only through `_zdx_trusted_source_file` and
plugin entrypoints only through `_zdx_plugin_entrypoint_safe`; new user-code
entry points must use the same checks.

- Never source a file obtained from an untrusted selection or network response.
- Do not parse generated assignments with `eval`; return records and assign
  fields explicitly.
- Restrict persisted credentials and sensitive state to the user's home with
  owner-only permissions.
- Mask secrets in status, previews, error logs, telemetry, tests, and demos.
- Backups that can include credentials MUST document their contents and use
  restrictive permissions.

Telemetry remains opt-in. Telemetry records MUST contain only the suite,
canonical command identifier, duration, exit status, and timestamp. They MUST
NOT contain arguments, paths, environment values, command output, repository
URLs, or credentials. Command identifiers MUST match `_ZDX_LAZY_FILES` and the
suite that owns their registered loader, rather than a command-name prefix.
An unregistered or mismatched identifier becomes `<suite>:unknown` for a
recognized suite, or `unknown:unknown` otherwise. The compatibility label
`zdx:status` is accepted through the registered `zdx-status` command. Plugin
names absent from this registry receive the same unknown treatment. Human
timing footers MUST use the normalized label even when telemetry is disabled;
direct `_log_telemetry` calls MUST normalize it too.

Writers MUST use owner-only files and bounded retention, reject unsafe
ancestors and linked or non-private existing logs, and set staged file modes
before atomic replacement. The writer and System clearer share the
`.telemetry.lock` directory protocol. Failed persistence MUST produce one
generic warning per shell without exposing the rejected label or changing
the timed command's status. It MUST NOT disable subsequent writes or remove
a lock on an age or PID assumption.

## Loading and shell-session safety

All tracked Zsh files are sourced into a long-lived interactive shell.
Therefore:

- sourcing a file MUST define state and functions only;
- sourcing MUST NOT open `fzf`, prompt, perform network access, mutate files,
  request `sudo`, or execute a public workflow;
- every file MUST be safe to source more than once;
- from `zsh/stat`, code MUST load only the `zstat` builtin
  (`zmodload -F zsh/stat b:zstat`): a full `zmodload zsh/stat` adds a `stat`
  builtin that replaces the user's `stat` command for the rest of the session,
  and `test/platform_tools.bats` rejects it in product code;
- no sourced file may call `exit` on a runtime path;
- suite-local option changes stay inside functions and follow the
  [option and match-state contract](#zsh-options-and-match-state), including
  its exceptions for caller-command execution and persistent user/plugin
  activation; do not change global shell options at file scope;
- temporary aliases, functions, variables, and traps are cleaned up;
- loader failures name the exact missing module and return non-zero without
  leaving a false "loaded" sentinel.

Core custom-plugin discovery is a narrow exception to registration-only
source work: it may perform read-only immediate-directory inventory with
timeouts on its external producers
and use the existing trusted private capture/watchdog resources required to
finish it. Cleanup on success, failure, and interruption MUST follow the
existing identity-checked capture/watchdog rules; replacements are preserved.
Only a complete successful observation may establish owners;
enumeration or metadata failure MUST NOT become an empty inventory. GNU/BSD
`find` with physical traversal and NUL output is a capability of custom
discovery and activation, installation, and update, not a prerequisite for
builtins, help, or removal. This exception does not authorize plugin code to
scan, write files, prompt, access the network, or invoke public workflows while
being sourced. See [`plugins.md`](plugins.md#loader-behavior).

Lazy and eager loading MUST expose the same public commands and behavior.
A lazy shell registers a stub for every public command, so each one works
from a new shell; `ZDX_DIRECT_COMMANDS=0` limits the stubs to the suite menus
and the `zdx` commands. Directly sourcing a suite in a clean Zsh process MUST
not depend on another suite having been invoked first.

Eager loading MUST derive public entrypoints from the lazy registry and source
each distinct entrypoint once. It also loads the shipped `zdx-widgets.zsh`
backend named by the wrapper's first-use widget loader. Every selected source
file MUST be readable, regular and non-symlink. Arbitrary top-level
`functions/*.zsh` files and the retired `zclean` implementation are not members.
A readable, regular, non-symlink user-local `functions/zdir.zsh` enables `zdir`
and its `wsj` alias in either mode. Owned builtins use the isolated owned-source
helper; user-local code keeps the transparent source boundary described above.

Only completed core initialization sets `_ZDX_FUNCTIONS_SOURCED`. A repaired
failed initialization MUST be retryable without replacing already loaded real
commands with stubs, losing discovered or loaded plugin state, or sourcing an
already loaded plugin again. Compatible established plugin API constants MUST
survive reentry; incompatible API state MUST fail initialization. Completed
initialization remains a silent no-op when sourced again.

`overrides.zsh` loads after the stubs, so an override of a public command
replaces its stub. The core records every function that `overrides.zsh`
defines or replaces, and the lazy dispatcher applies those definitions again
right after it loads a suite, so an override wins in a lazy shell as it does
under eager loading. An ordinary failure while sourcing trusted overrides
MUST still record those definitions, warn on stderr, and allow startup to
complete. Its earlier shell effects remain; this is not rollback. An ordinary
failure in trusted `config.zsh` instead aborts initialization with its source
status and without a completed-core sentinel. A suite file sourced outside
the dispatcher is not covered by override reapplication.

## Performance and observability

Shell startup is a product requirement. Top-level loading should perform only
constant-time registration work. Defer external commands, filesystem scans,
network calls, and dynamic previews until invocation.

For an existing root, each namespace inventory uses one shallow root listing
and at most one batched listing of eligible directories. Startup discovery,
every eager activation, first lazy use, and managed prefetch/publication/reload
boundaries renew the inventory. Do not cache it across plugin source or a user
trust decision to save work. Listing success does not
provide an atomic snapshot or remove the documented same-user race.

Each external producer has a ten-second timeout. Complete successful output
is retained on disk and in memory; subsequent reads, metadata processing,
sorting, and the O(N²) startup owner comparison are outside that deadline.
There is no fixed byte or whole-inventory time budget. Large finite
inventories therefore retain disk, memory, and startup costs; completeness
must never be obtained by silently omitting owners to fit a budget.

Interactive commands SHOULD:

- avoid repeating expensive discovery between the menu label, preview, and
  dispatcher;
- cache only within a single invocation unless invalidation is defined;
- bound network calls and daemon probes;
- preserve the invoked command's status through timing wrappers;
- emit telemetry only through the opt-in core service.

`_timed` preserves the wrapped status. A continued aggregate that genuinely
contains both failed and non-failed terminal results may call
`_zdx_timed_mark_partial`; this changes only the human timing phrase to
`completed with partial failures`. It does not convert the non-zero status or
telemetry record to success, and the marker fails closed outside the dynamic
scope of `_timed`. The marker applies to the innermost active timer.

Only the outermost actual `_timed` prints its human footer, and only when no
aggregate step or private delegation context is active. Aggregate steps report
their own durations in result lines. Nested timers and timers inside delegation
still write their opt-in telemetry records with the unchanged schema; verbose
output does not restore their suppressed footers. Displayed durations use
`_zdx_format_duration`.

The private [`_zdx_delegate`](output-spec.md#private-delegation) helper invokes
literal argv in the current shell with inherited descriptors and status. Only
its local depth unwinds; callback options and session results remain visible.
Delegation creates no timer, aggregate/result slot or telemetry event. A real
outer timer can print after the delegated call returns; an untimed parent gains
no footer. Owners adopt the heading/footer context per workflow, preserving the
actual action's timing authority. This core capability does not establish
Workspace or Developer adoption or add a service to the closed plugin API v1.

Performance work must not weaken validation, confirmations, or integrity
checks.

## Public-interface synchronization

A public command change is incomplete until these surfaces agree:

1. public function and direct CLI routing;
2. dispatcher arm;
3. interactive menu entry;
4. `--help` output;
5. Zsh completion;
6. BATS contract tests;
7. `docs/user-guide.md` when user behavior changes;
8. `docs/suites.md` when ownership or structure changes.

Do not maintain a second executable allowlist. Tests SHOULD derive and compare
the documented surfaces so drift is detected automatically.

## Adding a public command

Two contributor recipes support the synchronization above. Both are
implemented by `scripts/command-surface.zsh` and operate on the repository
that contains the script.

`just surfaces [--strict] [SUITE...]` is a read-only parity check. For each
command in `test/fixtures/<suite>-public-commands.tsv` it prints one row on
stdout with these columns, and on stderr it names each missing surface with a
file and line hint:

| Column | Surface | Where it is found |
| --- | --- | --- |
| `FN` | Public function | `<command>() {` in the fixture's module, or anywhere in the suite when the fixture has no module column |
| `DISP` | Direct subcommand and dispatcher arm | `_<suite>_dispatch` in the suite entrypoint or common file |
| `MENU` | Menu action record | The quoted command in `_<suite>_menu_rows_build` or `_<suite>_menu_rows` |
| `HELP` | `--help` output | `_<suite>_usage` or `_<suite>_menu_usage` |
| `COMP` | Completion entry | The command array in `completions/_<suite>-menu` |
| `BIND` | Runtime completion registration | The `#compdef` line, for a suite that binds its direct commands |
| `LAZY` | Lazy stub | `_ZDX_LAZY_FILES` in `functions.zsh`, which registers every suite's direct commands |
| `ALLOW` | Interactive allowlist | `_<suite>_command_is_canonical`, when the suite defines one |
| `DOC` | Suite contract | A mention in `docs/<suite>-menu.md` |
| `GUIDE` | End-user guide | A mention in `docs/user-guide.md` |

A second table checks each suite's registrations: the `<suite>-menu`
entrypoint and its lazy stub, the `zdx <suite>` router arm, the master-menu
entry, the `zdx` completion, and the frozen count in
`test/<suite>_contract.bats`. A dispatcher arm, completion entry or binding,
lazy stub, or public function without a fixture row is a problem too. `ok`
marks a present surface, `MISS` a missing required one, `warn` a missing user
guide mention, and `-` a surface the suite does not use. The status is `0`
when nothing required is missing, `1` otherwise, and `2` for invalid
arguments. A user-guide gap is a warning, because the guide describes
workflows rather than every command; `--strict` makes warnings fail as well.
The BATS contract tests remain authoritative: the checker locates drift
quickly, and the tests prove exact parity and behavior.

`just new-command` performs the mechanical edits:

```sh
just new-command --dry-run sys sys-example sys-diag.zsh read-only \
  --capability host-diagnostics \
  --label "Show Example Details" \
  --description "Inspect one example host fact."
```

The positional arguments are the suite, the kebab-case command, an existing
feature module under `functions/<suite>/` that the entrypoint loads, and the
risk class. `--label` and `--description` supply the menu record, the
`--help` summary, and the completion text. The remaining fixture column comes
from `--capability` or `--privilege`, or from the single value the fixture
already uses everywhere, such as Developer's owner. Each new entry follows
the entry of the `--after` command, by default the last command of the same
module in menu order; a sorted fixture or lazy table keeps its sort order
instead.

The generator adds the fixture row, a public function stub with its contract
docblock and `--help` before the module's sentinel, and, where the suite uses
them, the dispatcher arm, menu record, `--help` entry, completion entry and
`#compdef` binding, interactive allowlist entry, and lazy stub. Each edit
copies the shape of the anchor's own entry. The stub accepts only `--help`
and returns `1` until it is implemented. `--dry-run` prints the planned
edits and writes nothing.

Dispatcher scaffolding preserves the supported plain and dispatch-prepare
anchor shapes. It also recognizes this exact three-line canonical timed arm:

```zsh
    example-status)
      _<suite>_timed "<suite>:example-status" example-status "$@"
      ;;
```

The wrapper must match the suite; the literal label and fixed target must
match the anchor. Literal single spaces separate the body operands, and the
standalone `;;` has the body's indentation. The generator clones that arm
with the new canonical label and target. Dynamic identities, extra operands,
appended logic and other unrecognized timed shapes are refused before any
publication. The `DISP` inventory still derives from case tokens. This narrow
extension does not rewrite existing owner adapters or add a generator option.

The generator refuses, without writing anything, an unknown suite or
module, a name that is not kebab-case, lacks a prefix the suite's fixture
uses, or adds digits the suite does not use, a command or helper that
already exists, metadata that the suite's contract test would reject, label
or description text outside a safe character set, and an anchor whose entry
it cannot locate unambiguously or whose shape it does not recognize. It never
evaluates input: values are validated before they are placed in generated
source. All edits are planned in memory, every changed Zsh file is parsed
with `zsh -n`, and files are replaced only after the whole plan validates.
The plan and checklist go to stdout and refusals to stderr; the status is `0`
on success, `1` when the repository state prevents the edit, and `2` for
invalid arguments.

After writing, the generator prints a checklist with file and line hints for
the surfaces that need judgment: the implementation, its argument completion,
the suite contract, the user guide, the frozen counts in tests and documents,
behavior tests, the changelog, and other per-command tables that list the
anchor. Finish them, then confirm with `just surfaces <suite>` and the
suite's contract tests.

## Change workflow

Use this sequence for a suite refactor or feature:

1. Inventory the current public surface and side effects.
2. Assign ownership and classify safety risk.
3. Write or update contract tests for current intentional behavior.
4. Define the desired direct CLI before designing the menu.
5. Implement pure discovery and validation helpers.
6. Implement mutations behind the safety boundary.
7. Connect explicit dispatch and the menu model; for a new public command,
   `just new-command` scaffolds these surfaces.
8. Update completions and documentation, then run `just surfaces <suite>`.
9. Run focused tests, then `just check`.
10. Inspect the final diff for generated changes and unrelated churn.

Refactors SHOULD be behavior-preserving unless the behavior change is named,
tested, and documented. Do not combine a large structural rewrite with
unrelated feature expansion.

## Definition of done

A suite change is complete only when:

- [ ] ownership and dependencies follow the architecture above;
- [ ] public and private names follow their namespaces;
- [ ] sourcing is idempotent and side-effect free;
- [ ] direct CLI, dispatcher, menu, help, and completion agree;
- [ ] stdout contains only documented data;
- [ ] cancellation and failures return the documented statuses;
- [ ] destructive, privileged, and remote-code paths meet their controls;
- [ ] platform and dependency branches are explicit;
- [ ] new behavior has isolated BATS coverage;
- [ ] user and security documentation is updated when applicable;
- [ ] `just check` passes after the final edit.
