# Command output specification

This specification covers plans, progress, child-tool output, results,
summaries and timing after dispatch. The same rules apply to commands started
from a menu and commands run directly. See the [engineering contract](development.md)
for stream ownership and the [menu specification](menu-spec.md) for picker
behavior.

The words **MUST**, **MUST NOT**, **SHOULD**, and **MAY** are normative.
The System `update-system` and `clean-system` aggregates and the Developer
`dev-update-all`, `dev-run-all-checks`, and multi-select batch aggregates are
the reference implementations. `sys-wsl` and `dev-check-health` are the
reference for [report sections](#report-sections), and `clean-snaps` and the
Developer cleanups for [exact-target plans](#exact-target-plans).

System and Developer use the core heading and key-value services and provide
standalone renderers. The launcher follows the same message format. It pairs
`➜` with a hint and `✘` with an error, coloring the whole line when enabled.

## Streams

- `stdout` carries only documented data. Every element described here is UI
  and MUST go to `stderr`.
- Child-tool output is UI. It is captured or streamed to `stderr` and MUST
  NOT reach `stdout` unless the command documents it as data.
- Treat caller and tool text as data in ZDX messages. Escape it with
  `${(V)…}` and print it with `printf '%s'` or `print -r`. Never use it as a
  format string.
- Read-only reports may offer [JSON output](#json-output). Preserve the other
  documented stdout formats. `zdx --version` prints one line. The System
  [resource commands](sys-menu.md#resources) emit tab-separated records under
  `--list`. `dev-check-outdated` emits matching `uv pip list --outdated` rows
  for direct dependencies without a header. An empty or failed listing
  produces no rows. `dev-run-audit` and `dev-run-bandit` pass through the
  report of `pip-audit` and Bandit in the tool's own format.

## Color and terminal behavior

- ZDX colors its messages only when `stderr` is a terminal, `NO_COLOR` is
  empty and `TERM` is not `dumb` (`_zdx_ui_color_enabled`). Uncolored ZDX
  messages contain no escape sequences. [Live child streams](#captured-child-tool-output)
  can still contain the tool's own formatting.
- Meaning MUST NOT depend on color alone. Every glyph is paired with a word.
- Commands MUST NOT use cursor control or spinners when `stderr` is not a
  terminal.
- Glyphs are UTF-8. In a C or POSIX locale, display width is counted in bytes,
  so tables stay readable but can drift out of alignment.

## Glyphs and message kinds

| Glyph | Meaning | Typical helper |
| --- | --- | --- |
| `➜` | progress or information | `_<prefix>_info` |
| `✔` | success | `_<prefix>_success` |
| `⚠` | non-fatal warning or required disclosure | `_<prefix>_warn` |
| `✘` | failure | `_<prefix>_error` |
| `⊘` | skipped or not applicable | outcome rendering |
| `–` | not run | outcome rendering |
| `→` | handed to another owner | outcome rendering |
| `$` | a command whose output is captured or streamed | captured execution |

Detail lines are indented two spaces and dimmed. A message is written once:
a step that reports its outcome to an aggregate MUST NOT also print its own
success line (see [step results](#step-results-and-the-result-slot)).

## Key-value lines

A labelled fact, such as a repository origin or a version, is one key-value
line rendered by `_zdx_ui_label <key> <value>` through the suite
`_<prefix>_label`:

```text
  Origin:            https://github.com/junegunn/fzf.git
  Current commit:    b1be3a8
```

- The line is indented two spaces. The key ends in exactly one colon, which the
  service adds when the caller omits it, and is padded to 18 display columns
  plus one space; a longer key is followed by a single space.
- The key is bold in the terminal's own foreground color. A forced color such
  as bright white disappears on a light theme.
- Every suite uses the same width so facts align across suites. A list of more
  than a few records with several fields is a table instead.

## Headings

- Outside an aggregate step or [private delegation](#private-delegation), a
  command's top-level heading is `════ Title ════`, surrounded by one blank
  line (`_zdx_ui_heading`, used through the suite `_<prefix>_header`).
- An actual aggregate step takes precedence over delegation depth. Its child
  heading is omitted by default. With `ZDX_VERBOSE=1`, it is a demoted
  `▸ Title` line, indented two spaces per step level; delegation depth is not
  added to that indentation.
- Outside an aggregate step, positive delegation depth renders a demoted
  `▸ Title` line in both default and verbose modes, indented two spaces per
  delegation level. The title is escaped with `${(V)…}` and the line ends with
  exactly one LF, without a leading or trailing blank-line frame. The existing
  color and stream rules still apply.
- A command prints one heading. Context that introduces a plan, such as a
  sweep root, is a key-value line under that heading, not a second heading.

## Report sections

A read-only report about several subjects, such as the distribution, the
configuration files and the network that `sys-wsl` reviews, groups them under
sub-headings rendered by `_zdx_ui_section [--first] <title>`. An excerpt:

```text
════ WSL Configuration Review ════

▸ Distribution
  Generation:        WSL2
  Kernel:            6.6.87.2-microsoft-standard-WSL2
  Distribution:      Ubuntu
  OS:                Ubuntu 24.04.2 LTS
  PID 1:             systemd

▸ Network
  Default route:     eth0
  Interface MTU:     1500
  Boot MTU pin:      none
```

- A section is one blank line and `▸ Title`, indented by the step depth. It is
  content, so a step never omits it.
- The section that directly follows a heading passes `--first`, because the
  heading already ends with a blank line.
- Inside a section, a state uses one glyph line, facts are key-value lines,
  repeated records are a table, and notes are dim detail lines. Raw excerpts,
  such as replayed tool output, are indented behind a `│` gutter.
- A diagnosis ends with one verdict line, such as
  `Project health: all checks passed.` or
  `Project health: 2 issues found — review the output above.`.
  An inventory prints a verdict only when it found a problem.
- Paths are shown with `HOME` as `~` (`_zdx_ui_command_display`). A persisted
  report MAY keep the complete path.

## Aggregate commands

An aggregate runs several steps and reports their outcomes together. For a
plan that needs approval, use the following sequence.

1. **Heading and plan.** List the applicable steps in a numbered table.
   For execution, the numbers, labels, banners and summary rows MUST match
   the approved plan. A separate preview may number only the steps with
   detailed previews. Omit inapplicable steps or show them without a number
   as `⊘ not applicable (<reason>)`. Mark steps that cannot start as
   `✘ blocked (<reason>)`.
2. **Disclosures.** Use up to three short warnings to identify privileged
   steps, mutable upstream code and the scope of authorization. Reserve
   details about lock paths, retries and phased rollouts for `--verbose`,
   `--dry-run` and `--help`.
3. **Authorization.** One aggregate question that names the scope, or the
   documented `--yes`. A decline prints `Cancelled.` with a short note, starts
   no step, and returns `0`. A non-interactive run without `--yes` fails
   closed and names the flag. Children that must confirm an exact target set
   keep the terminal for that confirmation.
4. **Steps.** Show a banner `── [n/N] Label ──…` (`_zdx_ui_step_banner`)
   and the step's own progress. End each step with exactly one result line
   `<glyph> [n/N] Label — <outcome>[: <detail>] (<duration>)`
   (`_zdx_ui_step_result`).
5. **Summary table.** `Step | Result | Time | Detail` in execution order,
   including skipped and not-run rows, rendered by `_zdx_ui_step_summary`
   from `label<TAB>outcome<TAB>seconds<TAB>detail` records. An aggregate that
   runs inside an enclosing step prints no table unless `ZDX_VERBOSE=1`. The
   enclosing summary already has its row.
6. **Verdict.** One line with counts, for example
   `System update completed with partial failures: 1 of 11 steps failed.`
   Only the outermost timer prints the total elapsed time.
7. **Retry hints.** When a run offers retries, give deduplicated public
   commands for the affected steps. Hints MUST NOT add `--yes`. Keep
   `--dry-run` when retrying a preview.

`dev-run-all-checks` and user-selected batches such as `dev-menu --multi`
start with the applicable steps and finish with a summary and verdict.
They have no aggregate confirmation. Checks can execute project code, and
hooks can install tools and rewrite files. Individual actions retain any
required confirmation.

A step returning `130` or `143` stops the aggregate. Mark later steps
`not run` and preserve the returned status. `update-system --fail-fast`
stops on the first failure and lists later steps as `not run` with the
detail `stopped by --fail-fast`. Both early exits from `update-system` omit
the usual retry commands and partial-failure marker.

A completed `update-system` execution with successes and failures returns
`1` and calls `_zdx_timed_mark_partial` so the timer says
`completed with partial failures`. If every step fails, it reports failure.
A dry run lists all applicable entries, then numbers only the available
[detailed previews](sys-menu.md#aggregate-plan-and-authorization).
`dev-menu --multi` reports its own failed task count and returns `1` for
ordinary failures.

## Exact-target plans

A command that changes an exact set of targets, such as a project cleanup or
the removal of disabled Snap revisions, follows the aggregate order with
targets instead of steps:

1. **Plan.** A numbered table of the reviewed targets, with paths shown
   through `~`, and an action column when actions differ. A column that would repeat one value
   for every row, such as the action of a plan that only deletes, is
   omitted.
2. **Facts and disclosures.** Key-value lines for shared context, such as the
   `Project:` root of a Developer cleanup, and at most three disclosure lines.
3. **Dry run or authorization.** A dry run stops with
   `Dry run: <count> planned; nothing was <verb>.` The question names the
   counted scope, such as `Remove 3 disabled revisions?`; a decline prints
   `Cancelled: nothing was <verb>.` and returns `0`.
4. **Results.** One line or table row per target in plan order, such as
   `✔ core22 revision 1122 removed.`
5. **Verdict.** `<Subject> completed: <count> <verb>.`,
   `<Subject> completed with partial failures: F of T <noun> failed.`, or
   `<Subject> failed: F of T <noun> failed.` A partial failure calls
   `_zdx_timed_mark_partial`.

An empty plan prints one line, such as
`No disabled snap revisions found.`, and returns `0`.

## Outcome vocabulary

| Token | Rendered | Class | Meaning |
| --- | --- | --- | --- |
| `updated` | `✔ updated` | success | before/after evidence shows a change |
| `current` | `✔ current` | success | evidence shows nothing needed to change |
| `done` | `✔ done` | success | the step succeeded without change evidence |
| `passed` | `✔ passed` | success | a check or gate passed |
| `delegated` | `→ delegated` | info | another owner is responsible; nothing ran here |
| `planned` | `➜ planned` | info | a dry run or preview computed the work |
| `skipped` | `⊘ skipped` | neutral | not applicable or declined |
| `not-run` | `– not run` | neutral | stopped by an interruption or `--fail-fast` |
| `failed` | `✘ failed` | failure | the step failed |
| `blocked` | `✘ blocked` | failure | a precondition prevented the step from starting |
| `interrupted` | `✘ interrupted` | failure | the step received INT or TERM |
| `timed-out` | `✘ timed out` | failure | a bounded step reached its deadline |

**Change evidence.** A step reports `updated` only when it can compare a
stable identity before and after: a normalized version, a commit, a content
checksum, or a parsed count. Equal evidence is `current`. Success without
evidence is `done`. A zero exit status alone MUST NOT be presented as an
update.

Machine-readable output keeps its own vocabulary. The `--list` records and the
JSON documents report states such as `active`, not these tokens.

## Step results and the result slot

`_zdx_step_exec <command...>` runs one step in the current shell with a
dynamically scoped result slot, measures it, and sets
`reply=(outcome detail seconds)`. It never redirects the step's input or
output; the caller decides whether a step gets closed stdin.

A command reports its result with the suite wrapper
`_<prefix>_report_result <outcome> <detail> <standalone message>`:

- inside a step in the same shell, the outcome and detail are recorded
  (`_zdx_step_report` returns `0`) and nothing is printed;
- outside a step, or from a subshell where the slot is unreachable, the
  standalone message is printed instead.

The last report wins. A delegating parent that only hands work to another
command SHOULD report `delegated` first, so a child's more specific report
replaces it, or check `_zdx_step_reported`. The exit status is authoritative:

| Exit status | Reported outcome | Final outcome and detail |
| --- | --- | --- |
| `130`, `143` | any | `interrupted`, `status N` unless a failure detail was reported |
| `124` | not a failure | `timed-out`, `status 124` |
| other non-zero | not a failure | `failed`, `status N` |
| non-zero | a failure outcome | kept |
| `0` | none | `done` |
| `0` | any valid outcome | kept |

## Captured child-tool output

`_zdx_run_captured <display> <max_bytes> <replay_lines> <command...>` is the
default for chatty tools:

- It prints `$ <display>  (output shown on failure)`. The display is the
  human-readable command, such as `git -C ~/.fzf pull --ff-only origin`,
  never an internal identifier.
- The command runs with closed stdin and the caller's `PIPE_FAIL` setting.
  Capture checks both pipeline statuses. The log in a private directory
  below a validated `TMPDIR` keeps the last `max_bytes` (default 256 KiB)
  plus one boundary byte.
- A successful capture prints nothing further. On failure, replay reads the
  verified log descriptor and discards the first record if the byte limit
  cut through a line. A changed size, lost single-link ownership or failed
  read suppresses replay.
- The last `replay_lines` complete records (default 80) appear as `│ <line>`.
  Strip color escapes and check each whole record for credentials before
  collapsing progress-bar carriage returns. Sensitive records become
  `[redacted potentially sensitive output]`. Other records show escaped
  controls and at most 1,000 characters of text, followed by `…` if shortened.
- `replay_lines 0` never shows the output, in any mode. Use it for vendor
  updaters whose output may contain secrets.
- Cleanup checks the log and directory identities on every exit path. A replacement is preserved and reported.

`_zdx_run_captured_here` has the same contract but runs the command without a
pipeline, so a shell function such as `nvm use` can change the current shell.
It bounds only what it reads back, so it is for small outputs.

Package-manager transactions (APT, Homebrew, Snap, native backends) stream
their output live and are not captured. Interactive children are never
captured.

Without the corresponding core capture service, the System and Developer
standalone wrappers stream both child streams to stderr, even on success and
without verbose mode. The fallback stream is unbounded, unescaped, and
unredacted. `SYS_COMMAND_CAPTURE_MAX_BYTES` (default `262144`, from `4096` to
`16777216`) applies to System's captured output. The fallback
closes stdin and preserves the child status. See the
[System logging contract](sys-menu.md#captured-output).

## Durations

`_zdx_format_duration <seconds>` is the only display format:

| Elapsed | Display |
| --- | --- |
| under 10 s | one decimal, `0.4s`, `9.9s` |
| 10 s to under 60 s | whole seconds, `24s` |
| 1 min to under 1 h | `1m 18s` |
| 1 h to under 1 day | `1h 02m` |
| 1 day or more | `1d 02h` |

Rounding may promote a value to the next display range; it never produces
`60s`, `60m`, or `24h 00m`. Hours and minutes retain the existing rounding
through whole seconds and then whole minutes. When those minutes reach one
day, the day form applies, including `1d 00h` from `86369.5` seconds.
In the day form, round the original elapsed seconds directly to the nearest
whole hour, with halfway values rounded up, then split those hours into days
and a zero-padded hour remainder. For example, `88199.5` seconds is `1d 00h`,
`88200` is `1d 01h`, and `171000` is `2d 00h`.
`LC_NUMERIC` cannot change the decimal point. Telemetry records keep their own
machine format.

The `sys-startup` benchmark is the sole exception: its average, minimum,
maximum and performance thresholds retain integer milliseconds for benchmark
precision. Its ordinary timing footer and every telemetry history display,
including previews, use the standard duration format above.

## Counted nouns

Use `_zdx_count_noun <count> <singular> [plural]`. Text such as `(s)` or
`(ies)` MUST NOT be printed.

## Timing footer

System and Developer route menu selections and suite subcommands through
their own timing wrappers. With the core loaded, System bypasses timing and
telemetry when a command receives only `-h` or `--help`. Developer times
command help reached through its dispatcher. The launcher adds no timer of
its own. Calling a command by its bare name adds no suite timer.

`_timed` prints its `<suite>:<command> completed in …` footer only when it is
the outermost actual timer, no aggregate step is active, and no private
delegation context is active. Nested timers and timers inside delegation or
an aggregate step still write their opt-in telemetry records. `ZDX_VERBOSE=1`
does not reveal their suppressed footers. A real outer timer can print after
its delegated call returns and that delegation context has unwound. An untimed
parent acquires no timer or footer from delegation alone. A failure prints
`<suite>:<command> failed after <duration> (status N)`, and a partial failure
`<suite>:<command> completed with partial failures in <duration> (status N)`.

The record schema is defined in `development.md` and does not change: each
actual timer can write one record, while bare delegation creates none. The
footer uses the same registered-command and owning-suite normalization as
telemetry, even when recording is disabled: an unregistered or mismatched label
becomes `<suite>:unknown` for a recognized suite, or `unknown:unknown` otherwise.

## Private delegation

`_zdx_delegate <command> [argument...]` is a private core helper available once
the core is loaded, including while suites remain lazy. It invokes exact quoted
argv in the current shell with inherited file descriptors and forwards the
command's streams and status unchanged. Missing or empty command words return
`2` silently before execution; other words retain normal shell lookup behavior.

Only a dynamically local delegation depth is added and restored on return.
The helper MUST NOT introduce an emulated or option-restoring scope over the
callback. The callback's intentional option, working-directory, global,
`REPLY`/`reply`, and regex-result changes remain visible in the current shell.
No timer, aggregate step or partial-result receiver is created. Reports and
partial markers still belong to an actual reachable step or timer.

Keep timing at the action owner. Call a timed route once or supply one
explicit timer for an untimed callback. Developer's host-toolchain step uses
`_zdx_delegate` to call `sys-menu update-uv-system`. System owns that timer
and its telemetry record. When the standalone suites run without core
services, Developer calls the same route directly. The enclosing aggregate
step suppresses the nested footer in both cases.

## Verbosity

- `ZDX_VERBOSE=1` streams eligible captured output live and shows demoted
  child headings. Other values leave verbose mode off.
- `update-system`, `update-apt`, `dev-run-all-checks`, `dev-update-deps` and
  `dev-update-all` accept `--verbose` for one run. They MAY also show policy
  details and complete invocations.
- A child's explanatory notes that the aggregate plan already states, and
  detail that its result line already conveys, are printed in a standalone run
  but omitted inside a step unless `ZDX_VERBOSE=1`.
- Verbosity never changes stdout data, exit statuses, prompts, telemetry, or
  `replay_lines 0` outputs. Verbose streaming is raw: it is not filtered by the
  credential redaction, which is an explicit operator choice.

## JSON output

A read-only report can offer a single JSON document for scripts and other
tools. Human output keeps the rules above.

- Only read-only reports accept `--json`.
- A produced report contains exactly one compact JSON object followed by
  a newline on `stdout`, without ANSI escapes. Warnings, errors and any
  timing footer stay on `stderr`.
- Use jq with `-c` and `-M`, for example `jq -cMn …`, to keep the report
  on one line without color even on a terminal.
- Build JSON only with jq, which `--json` requires, never by string
  concatenation or `printf` of data. Data reaches jq only as `--arg` or
  `--argjson` values of `jq -n`, or as raw data on standard input or through
  `--rawfile`, such as TAB-separated records read with `--raw-input` and
  `--slurp` when a list could exceed the argument size limit. Data is never
  interpolated into the jq program text, and jq performs all JSON encoding.
  If jq is missing, report the missing capability on `stderr` and return
  `1`.
- The first key is `"schema": "zdx.<command>.v<N>"`, for example
  `zdx.sys-info.v1`.
- Keys use snake_case. Use `null` for unknown or unavailable values and
  JSON booleans for flags. Counts, sizes in bytes and durations are numbers.
  Each schema specifies its duration units. For example, `sys-info` reports
  `uptime_seconds`. Timestamps use ISO-8601 UTC strings.
- When the command does not apply on this host, include `"applicable": false`
  and `"reason": "<text>"` and preserve the text-mode status.
- Include only documented facts and configuration fields. Apply the same
  credential masking as in text mode. For example, `sys-wsl` reports the
  distribution and selected settings and withholds credential-like values.
  Never dump an environment, a configuration file, credentials or key material.
- The exit status equals the text mode's.
- Tests validate the shape with `jq -e` and assert that `stdout` contains only
  the JSON document.

Clarifications that keep these rules mechanical:

- Parse `--json` with the other arguments, before any probe, and check for jq
  after parsing, as for any command-specific dependency. A usage error prints
  nothing on `stdout`.
- `-M` keeps the document monochrome even when `stdout` is a terminal, and
  `-c` keeps it on one line. Build the filter as one constant program and
  pass every value through `--arg` (strings), `--argjson` (numbers, booleans,
  and `null` validated before the call), or raw input that the filter splits
  and converts itself; a filter never interpolates data.
- Capture the document before printing it, so a failed jq call prints no
  partial output.
- `N` starts at `1`. Adding a key is compatible; renaming or removing a key,
  or changing a value's type or meaning, increments `N`.
- `"applicable"` and `"reason"` follow `"schema"` at the top level of a
  document whose command does not apply. An unknown fact inside an
  applicable document is `null`, not `"applicable": false`.
- The shipped schemas are `zdx.sys-info.v1` (`sys-info --json`) and
  `zdx.sys-wsl.v1` (`sys-wsl --json`), described in the
  [System contract](sys-menu.md#json-output). `test/json_contract.bats` pins
  the emitter inventory and the `-c`, `-M` and capture-before-print rules.

## Service reference

| Service | Contract |
| --- | --- |
| `_zdx_ui_color_enabled` | color policy predicate |
| `_zdx_ui_verbose` | true only for `ZDX_VERBOSE=1` |
| `_zdx_format_duration <seconds>` | `REPLY` duration; status `2` for invalid input |
| `_zdx_count_noun <n> <singular> [plural]` | `REPLY` counted noun; status `2` for invalid input |
| `_zdx_outcome_class <token>` | `REPLY` class; status `2` for an unknown token |
| `_zdx_ui_outcome <token>` | `REPLY` glyph and word |
| `_zdx_ui_command_display <argv...>` | `REPLY` display-only quoted command with `~` |
| `_zdx_ui_heading <title>` | step policy first; otherwise demoted inside delegation or framed at top level |
| `_zdx_delegate <command> [argument...]` | private current-shell delegation; exact argv, streams and status; no timer or result slot |
| `_zdx_ui_label <key> <value>` | key-value line; status `2` for an empty key |
| `_zdx_ui_section [--first] <title>` | report sub-heading; status `2` for an empty title |
| `_zdx_ui_step_banner [--first] <i> <n> <label>` | step banner; `--first` directly after a heading |
| `_zdx_ui_step_result <i> <n> <label> <outcome> <detail> <seconds>` | one result line |
| `_zdx_ui_table [--outcome-column N] <header-tsv> [row-tsv...]` | aligned table; status `2` prints nothing |
| `_zdx_ui_step_summary [--first-column NAME] <title> <record...>` | summary heading and table; omitted inside a step unless verbose; status `2` for a malformed record |
| `_zdx_step_exec <command...>` | runs a step; `reply=(outcome detail seconds)` |
| `_zdx_step_report <outcome> [detail]` | `0` recorded, `1` no reachable slot, `2` invalid |
| `_zdx_step_reported` / `_zdx_step_active` | slot predicates |
| `_zdx_run_captured` / `_zdx_run_captured_here` | captured execution |
| `_zdx_timed_mark_partial` | marks the active timer as a partial failure; status `1` without a timer |

The output renderers live in `functions.zsh`. Suites call them through thin
`_<prefix>_*` wrappers that check `${+functions[...]}` at call time and fall
back to plain output, so a suite sourced without the core still works.
The private delegation helper preserves the child status and suppresses a duplicate timing footer.

## Adoption checklist

1. Route the suite heading and label helpers through `_zdx_ui_heading` and
   `_zdx_ui_label`.
2. Replace bespoke capture with a `_<prefix>_run_captured` wrapper that passes
   a human-readable display string, as `_dev_run_captured` and System's
   `_sys_run_logged` do.
3. Replace `(s)` and `(ies)` with `_zdx_count_noun`.
4. Use `_zdx_format_duration` for every displayed duration.
5. Make each child report its terminal outcome through
   `_<prefix>_report_result` with change evidence, and never both print a
   success line and report.
6. Rebuild each aggregate loop as plan → authorization → banner,
   `_<prefix>_step_exec`, result line → summary table → verdict → retry hints.
   Render multi-subject reports with [sections](#report-sections) and
   file-changing commands as [exact-target plans](#exact-target-plans).
7. Have `--verbose` set `ZDX_VERBOSE=1` for the run.
8. Test empty stdout, `NO_COLOR`, the standalone fallback, compact versus
   verbose output, and slot versus standalone reporting.
9. For a new JSON report, follow the [JSON output](#json-output) rules.
   Use a `zdx.<command>.v<N>` schema and one compact line built by jq. Test
   its shape with `jq -e` and check that `stdout` contains only that line.
   Preserve the other documented [stdout formats](#streams).
10. Update the suite contract, `user-guide.md`, `testing.md`, and the
    changelog.

## Prohibited patterns

- Printing internal identifiers such as `fzf-pull` as user-facing labels.
- Announcing that output is captured and then printing it anyway.
- Reporting `updated` without before/after evidence.
- A second heading, success line, or footer for work already summarized by
  its aggregate step.
- Inline pseudo-headings such as `── Title ──` inside a report, or an info
  glyph on every line of a listing.
- Mixed duration formats or hand-rolled plural suffixes.
- Replaying vendor or credential-bearing output that the owner declared
  private.
