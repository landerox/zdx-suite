# Suite engineering contract

This document defines how ZDX code is owned, loaded, invoked and made safe. The [menu specification](menu-spec.md), [output specification](output-spec.md), [header conventions](headers.md) and [testing standard](testing.md) govern their named domains. Where existing code departs from a contract, the contract governs.

## Architectural boundaries

```text
zdx-suite.plugin.zsh
  -> functions.zsh                  core runtime services
    -> functions/<suite>-menu.zsh   public loader and command router
      -> functions/<suite>-common.zsh
        -> functions/<suite>/*.zsh  cohesive feature modules
```

Dependencies point down this diagram. The Oh My Zsh wrapper loads `functions.zsh` and binds the owned completion files. The core supplies configuration, lazy registration, timing, telemetry, output and bounded observations. It never sources a suite common file to obtain generic behavior. Each public menu loads its adjacent common file and its own modules. A suite may call another suite's public dispatcher, as Developer does for the host uv update. Keep implementation details private to their owner.

## Ownership before implementation

Every feature has one owning suite, chosen by the resource whose lifecycle it manages and not by the executable that implements it. System owns host resources. Developer owns project checks, dependency files, reports and project cleanup. The launcher owns selection and fixed routing. Consult the [suite map](suites.md) and the owning contract, search the existing commands, and define inputs, dependencies, platform behavior, effects, streams and statuses before extending any public workflow.

## File responsibilities

| File | Owns |
| --- | --- |
| `functions.zsh` | Cross-cutting services only: configuration loading, lazy registration, the fzf theme, output services, trusted-directory resolution, bounded execution, timing, opt-in telemetry and final user overrides |
| `functions/<suite>-menu.zsh` | Deterministic loading, `<suite>-menu` argument routing and the top-level menu model. It stays small. |
| `functions/<suite>-common.zsh` | Private primitives used by two or more modules of the suite: logging, prompts, capability checks, row builders, the fzf wrapper and the dispatcher |
| `functions/<suite>/<suite>-<feature>.zsh` | One cohesive capability with its own dependencies, safety model, state or fixture |
| `completions/_<suite>-menu` | Completion for the menu and its direct commands. It changes together with names, flags and dispatch. |

Use an explicit dependency order and publish loader sentinels only after successful loading. Follow the [header conventions](headers.md).

## Function contracts

Public commands use kebab-case, as in `sys-health`. Private functions use the owning prefix: `_zdx_`, `_sys_` or `_dev_`. Configuration variables use an uppercase prefix, as in `SYS_COMMAND_CAPTURE_MAX_BYTES`. Do not use Zsh special parameter names such as `path`, `status` or `commands` for local variables.

Every public command defines its arguments and flags, whether it runs without a terminal, its stdout data, its side effects, its dependencies and platform constraints, and its statuses:

| Status | Meaning |
| --- | --- |
| `0` | Success, deliberate cancellation or a documented no-op |
| `1` | Operational failure, unmet precondition or a refused unsafe request |
| `2` | Invalid arguments, unknown flag or unknown route |
| `124` | Timeout, where the caller needs the distinction |
| `130`, `143` | Interruption, preserved from the signal |

A suite contract may pass a backend's own failing status through unchanged where it documents that, as Developer does for its [gate wrappers](dev-menu.md#exit-statuses). A caller then cannot tell a backend's `2` from invalid arguments by the status alone.

Pressing Esc or declining a confirmation returns `0` without mutation. A command that needs a confirmation and has no terminal returns `1` with an actionable message unless its documented `--yes` was given. `--yes` skips only the prompt and never validation or planning.

Preserve literal arguments, the caller's shell state and interruptions. Validate the complete argument vector before probes, prompts or mutation. A public override runs with the caller's options. Localize options for an owned module or private operation.

In an interactive shell, Ctrl-C ends the running command and every function above it. Only `always` blocks and an `INT` trap still run. The prompt can then show the last status that a function recorded, such as `1`, instead of `130`. An aggregate calls each step through `_zdx_catch_interrupt` or its suite copy, which turns the signal into status `130`, so it can report the step and its summary. A transaction that must restore a file sets an `INT` trap. A mock that returns `130` proves neither: press Ctrl-C on a private terminal, as `test/terminal_interruptions.bats` does.

### Zsh options and match state

Start owned parsing and validation with `emulate -L zsh`. Localize `MATCH`, `MBEGIN`, `MEND` and their lowercase arrays before matching a regular expression, because `emulate -L` does not isolate them. Completion functions retain the environment of the Zsh completion system.

Run caller-supplied commands and user overrides in their documented execution context. Complete emulated preparation before invoking a current-shell override so its intended option and session changes persist. The timing, capture, watchdog and lazy-loading coordinators (`_timed`, `_zdx_delegate`, `_zdx_run_captured`, `_zdx_run_with_timeout` and `_zdx_lazy_dispatch`) preserve this boundary and take no wholesale emulated scope. Private service callbacks run under the options documented by their owning service. To save a caller's options, keep the listing of `set +o` and compare it with `[[ -o NAME ]]`: a wrapper that collects its arguments in a local array named `options` hides the parameter of that name.

### Argument routing

Parse help and options before dispatching. Distinguish zero operands from an explicit empty first operand. Reject empty and colon-containing route words with status `2` before any timing, telemetry, picker or probe work, and forward later operands without flattening them:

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
    _example_usage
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

Never build a function name from user input. Dispatch through a `case` with fixed arms. The interactive adapter calls that same dispatcher, so there is no second executable allowlist.

### Quoting and command construction

- Build commands as arrays and expand them with `"${cmd[@]}"`.
- Keep data and program text separate. Do not use `eval`, and never interpolate a selection into `sh -c`, `zsh -c`, `fzf --preview` or `fzf --bind` text.
- End option parsing with `--` before a user-controlled path when the program supports it.
- A display row is not a data store. Keep opaque identifiers in their own field and validate them again immediately before a mutation.
- Use `print -r --` or `printf` with a fixed format. Logging helpers accept arbitrary text as data.

## Stream contract

Write documented data to stdout and everything meant for a person to stderr: headings, progress, timers, warnings, errors, prompts, plans and help. A function that produces data documents its record format and prints nothing else on stdout. Callers check its status before using the data. Child-process output is UI unless the command documents it as data. Use the suite wrappers for the [output contract](output-spec.md).

Only read-only reports accept `--json`; `sys-info` and `sys-wsl` do today. The mode prints one compact, single-line document built by jq from data arguments, with `"schema": "zdx.<command>.v<N>"` as its first key. It keeps the text mode's status and runs without prompts or fzf. Parse the flag before any probe and list it in help and completion. Never interpolate untrusted values into a jq or shell program. See the [JSON rules](output-spec.md#json-output).

## Dependencies and capabilities

Check dependencies at the narrowest useful boundary. A menu checks only what the picker needs. A public command parses its arguments first and then checks its own tools and runtime state, so `--help` and usage errors behave the same with or without a dependency installed. Developer centralizes this in `_dev_require_command`, which a command reaches after parsing.

Resolve an external program with `whence -p -- NAME` and require an absolute executable file. A function or alias returned by `command -v` is not a program path. Use the same frozen path for the platform check, the report and the execution. A missing optional tool annotates or disables only its own menu entry, and the direct command repeats the check because it bypasses the menu. A missing-dependency message names the tool and a safe next step. It never launches an installer.

## Platform behavior

Support Linux, WSL and macOS with its BSD userland. Support is per command and capability-based; each suite contract records its platform matrix and what only mocks verify.

- Detect the platform at call time, never while a file is sourced. Read the kernel from `$OSTYPE` or `uname -s` so a test can pin it.
- Select WSL adapters from host facts: a Linux kernel with WSL evidence, which is the `WSL_DISTRO_NAME` or `WSL_INTEROP` variable, the `WSLInterop` registration below `/proc/sys/fs/binfmt_misc` or a Microsoft kernel release. A WSL variable on another kernel selects nothing.
- On WSL, an executable below `/mnt/<drive>/` or ending in `.exe` is a Windows program. Do not count it as an installed Linux tool.
- On WSL, a Windows drive reports every file as mode `777` unless it is mounted with metadata. Keep the ownership and mode checks that refuse it for private state, and explain the `/etc/wsl.conf` remedy.
- On macOS, `/usr/bin/git` and `/usr/bin/python3` are Command Line Tools placeholders while `xcode-select -p` reports no developer directory. Detect them with `_zdx_probe_clt_placeholder`, report them as missing and never run them.
- Do not depend on GNU-only commands or options such as `stat -c`, `find -printf`, `sed -i` without a suffix or `timeout`. Read metadata with `zstat` and bound commands with the core timeout service.
- Use `chmod -- MODE path`. BSD `chmod` stops option parsing at the mode and treats a later `--` as a file.
- Names, keywords and protocol text are ASCII. Match them and fold their case under `local LC_ALL=C`: in other locales a range such as `[a-z]` follows collation, and Turkish folds `I` to a dotless i. Check control characters and measure display widths in the caller's locale.
- Open an existing file with `sysopen` and the options that its owner keeps in `_ZDX_OPEN_OPTIONS`, `_SYS_OPEN_OPTIONS` or `_DEV_OPEN_OPTIONS`. They follow no link and leave no descriptor to a child. They include `nonblock` only from Zsh 5.9 on, because Zsh 5.8.1 rejects it, so check that the path is a regular file before you open it.
- Start a pipeline that ends in a shell function with `_zdx_pipe_producer` or its suite copy, and read status `194` as an interruption and `195` as `SIGQUIT`. A program that ends with one of these two numbers on its own reads the same way. Zsh 5.8.1 takes a first command that exits with `130` or `131` for one that a signal stopped, and abandons the caller before it reads `pipestatus`.
- Load only `zstat` from `zsh/stat` (`zmodload -F zsh/stat b:zstat`). A full load adds a `stat` builtin that replaces the user's `stat` command for the rest of the session.
- An unsupported capability returns a clear no-op or failure. It does not hang, ask for `sudo` or print a cascade of command-not-found messages.

A new platform claim needs a test or a documented manual procedure for that platform. Use the portable BATS filesystem helpers described in the [testing standard](testing.md#portable-test-code).

## Mutation and safety model

Classify each public command before implementing it. The class is the `risk` column of the suite fixture.

| Class | Examples | Minimum control |
| --- | --- | --- |
| `read-only` | `sys-info`, `dev-run-ruff` | Validate inputs and keep secrets out of the output |
| `mutating` | `update-brew`, `dev-run-ruff-format` | Show the target and the resulting action |
| `destructive` | `dev-clean-all`, `sys-ports` | Exact plan and explicit confirmation |
| `privileged` | `update-apt`, `sys-services` | Destructive controls and least-privilege `sudo` |
| `remote-code` | `update-omz`, `dev-update-precommit` | Explicit trust decision and integrity verification |

### Destructive commands

1. Calculate the exact target set without mutating it.
2. Reject empty, malformed, ambiguous or out-of-bound targets. Prove that each one is a descendant of the expected base and guard `/` and `$HOME` explicitly.
3. Show a plan that identifies the scope. Broad or multi-target cleanup requires `--dry-run`.
4. Ask through the suite confirmation wrapper immediately before execution.
5. Refuse a headless mutation unless its documented explicit authorization was given.
6. Revalidate targets after a prompt, a privilege change or an external operation, and refuse ambiguous ownership, links or replaced identities.
7. Preserve cancellation, interruption, partial progress and the real command status. Return non-zero when a required target failed.

### Privilege elevation

Acquire privilege late and only for the reviewed action. Keep selection, parsing, previews, downloads and user hooks unprivileged. Print the intended privileged operation before asking for credentials. Recheck target scope after authentication. Limit retained credentials and clean up resources in Zsh `always` blocks. The [System contract](sys-menu.md) defines command-specific requirements.

### Downloads and installers

TLS alone does not establish integrity. Resolve the intended version, origin and digest or signature before installing a downloaded artifact. Never pipe a download into a shell or pass a fresh script to `sudo`. When upstream offers no verifiable artifact, print the official manual instructions and stop.

An installed vendor updater may own a dynamic "latest" transaction when the command is classified `remote-code`: ZDX validates the updater's ownership and freezes its path and identity, the plan names the upstream scope and the fixed arguments, `--dry-run` is passive, execution needs an explicit trust decision, and the executable is revalidated immediately before it runs. An absent tool is never installed, and `update-system --safe-only` excludes these steps. Developer documents project-controlled hook execution and its opt-in ephemeral runners in the [Developer contract](dev-menu.md#remote-code-policy).

## Temporary resources and background processes

Use a trusted canonical directory with the suite resolver (`_sys_resolve_trusted_dir`, `_dev_resolve_trusted_dir` or the core `_zdx_resolve_trusted_dir`). Resolve the configured `TMPDIR` before comparing paths. On macOS, `/var/folders` and `/tmp` can resolve through trusted system aliases. On a volume that ignores letter case, the resolver also accepts another spelling of the same directory, after it has checked every symbolic link, and returns the canonical path. Create private stages with `mktemp`, register cleanup before the first fallible step, bind it to recorded object identities and publish without overwriting unrelated files.

Use `_zdx_run_with_timeout <seconds> <command...>` for an operation with a deadline. An external command uses a suitable `timeout` or `gtimeout` when available. Shell callbacks and builtins always use the Zsh watchdog so they retain the caller's definitions. The watchdog also works on a stock Mac without either executable. A private marker file records whether the command or the deadline came first. If the marker becomes unusable, an expired command still returns `124` and a finished one keeps its status. Invalid arguments return `2` and a deadline of zero runs the command directly. A watchdog that cannot start returns `1`. Set `_zdx_timeout_start_failure` to `125` around a command that uses `1` as a result. Expiry normally returns `124`. An external backend that escalates to `KILL` after a two-second grace can return `137`.

Owned observations use `_zdx_probe_resolve` and `_zdx_probe_tool` to select a native absolute executable, close stdin and hide stderr. A separate reader caps stdout at 1 MiB and stops at the command deadline plus two seconds, even if a descendant holds the pipe open. It rejects oversized or unreadable output with status `125`. Consume data only after success. A capability probe can have a lower limit.

Bound externally controlled output, sockets, waits and retained state according to the owning workflow. Keep background workers under a known parent, stop and `wait` for them on every exit path, and preserve signal statuses.

## Shared primitives

A suite must work when its files are sourced without the core, so a few primitives exist in more than one place.

| Primitive | Copies | Guard |
| --- | --- | --- |
| Picker capture, `_zdx_picker_capture` | Canonical in `functions.zsh`; generated `_sys_picker_capture`, `_dev_picker_capture` and `_zdx_menu_picker_capture` | `just primitives-check`, `test/primitive_sync.bats` |
| Confirmation prompt, `_zdx_confirm_prompt` | Canonical in `functions.zsh`; generated `_sys_confirm_prompt` and `_dev_confirm_prompt` | Same |
| Interruptions, `_zdx_catch_interrupt` and `_zdx_pipe_producer` | Canonical in `functions.zsh`; generated `_sys_` and `_dev_` copies | `just primitives-check`, `test/terminal_interruptions.bats` |
| Write access, `_zdx_owner_only_write` | Canonical in `functions.zsh`; generated `_sys_owner_only_write`, `_dev_owner_only_write`, `_zdx_agent_owner_only_write` and a guarded copy in `functions/zdx-common.zsh`; the same rule in Python in `scripts/install_fs.py` | `just primitives-check`, `test/user_code_trust.bats`, `test/installer.bats` |
| Program lookup, `_zdx_probe_resolve` | Canonical in `functions.zsh`; a guarded copy in `functions/zdx-common.zsh` | `just primitives-check`, `test/launcher_loading.bats` |
| Trusted-directory resolver | Core `_zdx_resolve_trusted_dir`, its standalone launcher fallback and copies in System, Developer and the contributor hooks | `test/primitive_drift.bats`, `test/platform_paths.bats`, `test/agent_checks.bats` |
| `_zdx_ancestors_trusted` | Guarded standalone copy in `functions/zdx-common.zsh` | `test/platform_paths.bats` |
| Counted nouns and duration labels | Identical `_sys_` and `_dev_` copies with core output parity | `test/primitive_drift.bats` |
| Bounded execution | `_sys_run_with_timeout` delegates to the core and keeps its own watchdog; `_dev_run_with_timeout` delegates and, without the core, needs `timeout` or `gtimeout` | `test/primitive_drift.bats`, `test/platform_tools.bats` |

Edit a canonical primitive in `functions.zsh` and run `just sync-primitives` to rewrite the generated blocks between the `# >>> zdx-primitive NAME` and `# <<< zdx-primitive NAME` markers. Never edit a generated block by hand. Update every identical copy in the same change.

Each primitive and target must have exactly one complete block with no overlap. A missing marker or definition stops the plan before a write. `just primitives-check` reports drift without writing. `just sync-primitives` combines changes to each target and parses every planned Zsh file. Both generators use the publication checks under [Adding a public command](#adding-a-public-command).

## Configuration, secrets, and persisted state

`config.zsh` and `overrides.zsh` under `~/.config/zdx/` are executable Zsh. The core sources them only through `_zdx_trusted_source_file`, which requires a regular file with one hard link that only the user or root can write, in directories that only the user or root can write. A new user-code entry point must use the same check.

Keep secrets out of logs, telemetry, previews, fixtures and repository history. Persist only documented records in private directories. Revalidate state, bound its size and use identity-aware replacement and cleanup.

Telemetry is opt-in. A record holds only the suite, the canonical command, the duration, the exit status and a UTC timestamp. Labels come from `_ZDX_LAZY_FILES`; an unregistered one becomes `unknown`. `sys-telemetry` is never recorded, so viewing, previewing or clearing the log adds nothing to it. The writer uses owner-only files, bounded retention and a lock directory shared with `sys-telemetry --clear`. A failed write warns once per shell and never changes the timed command's status.

### Write access

Before ZDX sources user code, publishes a file or runs a tool for the user, it checks that no other account can change that file or its directories. `_zdx_owner_only_write UID GID MODE` decides it from the owner, the group and the mode. Write access for everyone always fails. Write access for a group passes only on an object of the current user, in two cases:

- **Linux:** the current user is the group's only member in `/etc/passwd` and `/etc/group`. Debian, Ubuntu and Fedora give each user such a group and the umask 002, which makes every new file group-writable, a Git clone included. Debian's OpenSSH applies the same rule to `~/.ssh`.
- **macOS:** the group is `admin`, which Homebrew's installer gives to its directories and whose members can already use `sudo`.

A group that the two files do not name, such as one from a network directory, is not private. Neither is one that they describe with a malformed record. The check does not read access control lists. A refusal of a configuration file, a completion directory, a checkout or a project directory names the path and the `chmod` command that restricts it. Any other refusal names the check that failed.

Call this function, or its copy in the suite, for every object that the user may own. A program that runs as root and a file that root must own keep the strict rule: root as the owner and no write bit for group or others.

## Loading and shell-session safety

Runtime files load into a long-lived interactive shell. Preserve that session on success and failure.

- Sourcing defines state and functions only. It opens no picker, prompts for nothing, uses no network, mutates no file and runs no public workflow.
- Every file is safe to source more than once and never calls `exit` on a runtime path.
- Option changes stay inside functions. Temporary aliases, functions, variables and traps are cleaned up.
- A loader failure names the affected module and returns non-zero without leaving a false sentinel. A module has loaded only when each of its registered commands has a definition other than a stub. Load guards describe the current shell and must stay unexported, including under `ALL_EXPORT`.
- Follow the plugin link to the checkout. Require each sourced runtime file and any adjacent `.zwc` to be canonical readable regular files with no symlinks below that root. Apply the configuration trust check to compiled companions of user code as well.
- Register completion functions from the reviewed files directly after validating their directory, file metadata and `#compdef` declaration. An earlier `fpath` entry must not replace a checked function.

`_ZDX_LAZY_FILES` is the single inventory for both loading modes. A lazy shell registers a stub for every public command; `ZDX_DIRECT_COMMANDS=0` limits the stubs to the menus and `zdx`. `ZDX_EAGER_LOAD=1` sources each entry point once at startup. Both modes expose the same commands and behavior, and sourcing one suite in a clean Zsh process does not depend on another suite.

`overrides.zsh` loads after the stubs. The core keeps a copy of every function it defines or replaces and puts those copies back after a suite loads, so an override wins in a lazy shell as in an eager one. An override can call the command it replaces through its own copy of the original function, and `functions -c` can put one command on another: when the suite loads, a copy of a stub receives the suite's definition. A failing trusted `overrides.zsh` warns and startup continues. A failing trusted `config.zsh` aborts initialization with its status. A failed load drops the load guards it added in both modes. A lazy one also restores the previous public definitions of its entire suite and reapplies overrides. Retrying after repair must work in the same shell, including with direct stubs disabled.

An interactive menu validates the selected row against the invocation's exact snapshot and never executes a displayed row as source. Follow the [menu specification](menu-spec.md) for the fzf contracts.

## Performance and observability

Shell startup is a product requirement. Top-level loading performs only constant-time registration. Defer external commands, filesystem scans, network calls and previews until invocation, and do not repeat an expensive discovery between a menu label, its preview and the dispatcher.

`_timed` preserves the wrapped status. Only the outermost timer prints the human footer, and not inside an aggregate step or a private delegation. An aggregate with both failed and successful steps may call `_zdx_timed_mark_partial`, which changes only the footer phrase. Performance work must not weaken validation, confirmation or integrity checks.

## Adding a public command

A public command is complete when its function, dispatcher arm, menu record, `--help` entry, completion entry and binding, lazy stub, fixture row, tests, suite contract and user guide agree. Two recipes implemented by `scripts/command-surface.zsh` support this.

`just surfaces [--strict] [SUITE...]` is a read-only parity check. For each fixture command it prints one row and names each missing surface on stderr with a file hint:

| Column | Surface |
| --- | --- |
| `FN` | Public function in the fixture's module |
| `DISP` | Dispatcher arm in `_<suite>_dispatch` |
| `MENU` | Menu record in `_<suite>_menu_rows_build` or `_<suite>_menu_rows` |
| `HELP` | Entry in `_<suite>_usage` |
| `COMP`, `BIND` | Completion entry and the `#compdef` binding in `completions/_<suite>-menu` |
| `LAZY` | Stub in `_ZDX_LAZY_FILES` |
| `DOC`, `GUIDE` | Mention in `docs/<suite>-menu.md` and in `docs/user-guide.md` |

The fixtures have four tab-separated columns with a header. The first three are `command`, `module` and `risk`. The fourth is `current-capability` for System and `owner` for Developer. The check requires each command's own binding and lazy registration even if none remain in that suite. The second table checks each suite's entry point, menu binding, lazy stub, `zdx` router arm, launcher entry, `zdx` completion and frozen count in `test/<suite>_contract.bats`. The status is `0` when nothing required is missing, `1` otherwise and `2` for invalid arguments. A user-guide gap is a warning unless `--strict` is given. An entry that is commented out counts as missing. The BATS contract tests remain authoritative.

`just new-command` performs the mechanical edits:

```sh
just new-command --dry-run sys sys-example sys-diag.zsh read-only \
  --capability host-diagnostics \
  --label "Show Example Details" \
  --description "Inspect one example host fact."
```

Supply the suite, command, existing feature module, risk class, `--label` and `--description`. Give System a `--capability`. Developer defaults to `--owner dev`. The generator adds a fixture row, function stub, timed dispatcher arm, menu record, help entry, completion entry and binding, and lazy registration. Use `--after` to select the insertion point. By default the generator follows the module's last eligible menu command. It preserves sorted inventories and inserts the stub before the final load guard and its matching export reset. The stub writes help to stderr and returns `0` for `-h` or `--help` alone, `1` without arguments and `2` for invalid arguments.

`--dry-run` prints the validated plan without writing. Complete the implementation, argument completion, suite contract, user guide, frozen counts, behavior tests and changelog before release.

`just new-command` and `just sync-primitives` share an advisory lock on `scripts/command-surface.zsh`. Both record file identity, mode and exact content, parse planned Zsh files and stage replacements beside their destinations. They recheck the inputs before publication and each target before its rename. A conflict stops the run. Each rename is atomic. A failure can leave a partial set of edits, so inspect every path reported as replaced before retrying. Editors do not share the lock and a save during the final check and rename can still be lost.

## Change workflow

1. Read the affected contracts and inventory the current public surface, callers and side effects.
2. Assign ownership and classify the risk.
3. Write or update contract tests for the intended behavior, starting from an isolated reproduction.
4. Define the direct command before the menu entry. Implement discovery and validation, then mutation behind the safety boundary.
5. Update the dispatcher, menu, help, completion, lazy map, fixture, user guide and, where a trust boundary changes, the [security assessment](security-assessment.md).
6. Run focused tests and `just surfaces --strict`, then `just check`. In an agent session, run `just agent-check` for that last step. It executes the same gate and records its evidence.
7. Inspect the final diff for generated changes and unrelated churn.

Keep a refactor behavior-preserving unless the change is named, tested and documented. Native platform acceptance requires evidence from the actual platform.
