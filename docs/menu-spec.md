# Interactive menu specification

This is the canonical contract for interactive ZDX menus. General command,
safety, stream, and architecture rules are defined in
[`development.md`](development.md). What a command prints after a menu
dispatches it is defined in [`output-spec.md`](output-spec.md).

System and Developer use the shared command-menu format. The launcher routes fixed suite entries.

The comparison, rejected alternatives, and suite-wide presentation decision
are recorded in [`menu-design.md`](menu-design.md).

## Scope

This specification applies to:

- the `zdx` launcher;
- every built-in `<suite>-menu`;
- nested action dashboards inside a suite.

Content browsers such as service lists, process tables, listening ports,
and telemetry history may use a data format suited to their records. The canonical
`label|command|description` format below is specifically for command menus.

## Design principles

1. **Direct CLI first.** Every selectable action maps to a working direct
   command. The menu is a discoverability layer, not the only interface.
2. **One action identifier.** Menu rows, dispatcher arms, help, completion,
   tests, and telemetry use the same canonical public command token.
3. **Explicit dispatch.** A `case` calls fixed functions. User-controlled text
   is never evaluated as shell code.
4. **State is visible.** Context, dependencies, and consequences are shown
   before selection or mutation.
5. **Cancellation is safe.** Esc, Ctrl-C at `fzf`, or a declined confirmation
   performs no mutation and returns `0`.
6. **Appearance is shared; behavior is local.** The core runtime owns theme
   colors. Each suite owns its prompt, fields, preview, bindings, height, and
   capability behavior.
7. **Accessibility is semantic.** Meaning cannot depend only on color, glyphs,
   alignment, or terminal width.

## Shared presentation

Every top-level command menu renders the same frame, so suites look alike and
differ only where their task differs:

- **Shared:** the `fzf` preset (height, layout, border, pointer, delimiter,
  visible field, preview program and window, and theme), the prompt pattern
  `<suite> >`, the keyboard legend, section rows, entry indentation,
  unavailable-action marks, the context-block grammar, and the selection,
  snapshot, and cancellation flow.
- **Suite-owned:** the prompt name, sections and rows, the facts in the context
  block, and capability behavior that the suite contract documents, such as
  Developer's multi-select.

A suite whose actions target a location therefore shows one more header line
than a host-wide suite: Developer names its project and the launcher its
directory, while System has no scope line. That difference is intended.
Content browsers, such as the service and process pickers, keep the layout
their content needs under
[Preview layout](#preview-layout). `test/menu_presentation.bats` enforces the
shared frame across suites.

## Command menu record format

Each row sent to `fzf` is one newline-terminated record:

```text
label|command|description
```

The fields are:

- `label`: concise visible action text;
- `command`: the canonical public command token dispatched on Enter;
- `description`: one sentence that adds prerequisites, scope, or outcome.

Only the label is shown in the list (`--with-nth=1`). The other fields remain
available to the preview and dispatcher, but are not searchable through that
display transformation. Do not promise filtering by hidden fields. The launcher
includes the route token in each label, for example
`Maintain Project (dev)`.

Pipe-delimited pickers MUST pass `--delimiter='[|]'`. The bracket expression
matches a literal pipe on both older and newer fzf releases. A bare `|` is
regular-expression alternation on older releases, including Ubuntu 24.04's
fzf 0.44.1, and can split labels into characters instead of fields. Shell
quoting alone does not make a regular-expression metacharacter literal.

The numeric `--with-nth=1` transformation retains the field's trailing `|` in
fzf's display. Short labels make this separator more apparent than long
capability annotations. It is not part of the action identifier. The
`--with-nth='{1}'` template removes it but requires fzf 0.60.0, so presets
keep the numeric field for the 0.31 baseline and add the template at
invocation time only when the installed fzf supports it (see
[`fzf` ownership and theme](#fzf-ownership-and-theme)). Do not hide
separators by injecting terminal escape sequences into records.

Fields MUST NOT contain LF, CR, NUL or `|`. A suite that needs arbitrary
content uses a different, explicitly documented record format rather than
trying to escape this one.

Do not pad labels with trailing spaces. Alignment belongs to a content browser,
not to the command record.

### Section rows

A visual section uses `:` as a non-action sentinel:

```text
── Inspection ──|:|Inspect the host, the shell, and local command history.
```

A section never dispatches and is never timed. In a single-select menu,
selecting a section from a validated interactive snapshot reopens the menu
with the same row snapshot and an empty query, with the cursor on the first
action below that section. When the start-row helper adds no option, for
example with an `fzf` older than 0.36.0 or with `ZDX_FZF_START_ROW=0`, the
menu returns `0` instead. A multi-select menu ignores marked sections and does
not reopen. Every private dispatcher MUST include the `:)` arm for that
internal record. The public direct route MUST reject `:` and any
colon-containing first argument with status `2` and a diagnostic. Sections are
navigation aids: keep their number low and put related actions together.

A menu whose first record is a section starts its cursor on the first action
when `fzf` supports it; see [`fzf` ownership and theme](#fzf-ownership-and-theme).
The launcher has two action rows and no sections.

### Labels and descriptions

Labels begin with a verb and name the target: `Update APT Packages`,
`Clean Systemd Journal`, `Run Tests With Coverage`. Use title case consistently, while retaining canonical
product and command spelling. Prefer `Show` for reports, `List` for inventories,
`Browse` for pickers, `Inspect` for analysis, and `Run` for execution.

Descriptions complement the label. Prefer:

```text
Preview and remove disabled Snap revisions.
```

Avoid:

```text
Clean snaps.
```

Use consistent vocabulary across the suite. `Remove`, `delete`, `discard`,
`reset`, `terminate`, and `clear` are not interchangeable when their recovery
properties differ.

Aim for 72 columns so the description fits a single preview line in an
80-column terminal. If accuracy requires a second line, leave a word
boundary at the wrap point. State relevant limitations and effects,
such as a flag the action requires or rewriting project files. Internal details such
as identity fingerprints and atomic publication belong in implementation
contracts and concrete operation plans unless they affect the user's choice.
Delegated entries name the owning suite when that helps explain their scope.

## Canonical row helpers

System and Developer define their row builders in
[sys-common.zsh](../functions/sys-common.zsh) and
[dev-common.zsh](../functions/dev-common.zsh). Use the suite's existing
helpers. They write records to stdout and diagnostics to stderr.

| Helper | Required fields | Optional field |
| --- | --- | --- |
| `_sys_menu_section` or `_dev_menu_section` | Title | Description |
| `_sys_menu_entry` or `_dev_menu_entry` | Label, command and description in that order | None |

Both suites reject empty required fields, pipes, LF, CR and NUL. An invalid
call returns `2`. Entry helpers use shallow capability checks to add an
[unavailable mark](#unavailable-actions). The
[launcher](../functions/zdx-common.zsh) checks its own field lengths and
route names and emits only action rows.

### Unavailable actions

An action whose requirement or context is absent stays listed and keeps its
command field. A suite that checks availability MUST decorate the label in
exactly this form:

```text
  ○ Update Snap Packages (missing: snapd)
  ○ Run Tests With Coverage (missing: pytest in .venv, pytest-cov or coverage in .venv)
  ○ Review WSL Configuration (unavailable: WSL)
```

- A `○` follows the two-space entry indent. It keeps a marked row identifiable
  when a narrow terminal truncates the end of a long label.
- The parenthesized suffix carries the meaning in text. `missing:` names absent
  requirements; `unavailable:` names absent context. Several facts share one
  pair of parentheses, separated by `;` and a space.
- A requirement is a command or package name. A short qualifier without
  parentheses is allowed when the bare name would mislead, such as
  `pytest in .venv` or `loaded nvm`. Alternatives use `or`, and several
  requirements are separated by `,` and a space.
- Do not nest parentheses or put remediation in a label. The dispatcher's
  focused error and the suite contract explain how to satisfy a requirement;
  an opt-in that changes availability belongs in the header's state line.
- A glyph or color alone is never sufficient, and decoration MUST NOT change
  the command field.

## Explicit dispatcher

The dispatcher is the executable allowlist. Each fixed action arm calls its
suite's timing wrapper once. Membership is resolved before any timer or
telemetry event. The Zsh fragments below use `example` as the suite name and
private prefix to illustrate the pattern.

```zsh
_example_dispatch() {
  (( $# > 0 )) || {
    _example_error "A command is required."
    return 2
  }
  local command_name="$1"
  shift

  case "$command_name" in
    example-status)
      _example_timed "example:example-status" example-status "$@"
      ;;
    example-clean)
      _example_timed "example:example-clean" example-clean "$@"
      ;;
    :) return 0 ;;
    *)
      _example_error "Unknown command. Use 'example-menu --help'."
      return 2
      ;;
  esac
}
```

`_<prefix>_timed` delegates to the core `_timed` or its documented standalone
fallback. Each label and target above is a fixed canonical identifier of the
owning suite. Documented aliases MUST resolve explicitly to their canonical
action and label before timing; this template introduces no aliases.
Entrypoints and interactive adapters call this dispatcher directly, with no
outer timer or second executable action list. Unknown and section arms stay
untimed, even when a plausible unknown function exists in the shell.

The dispatcher stays probe-free. Each public command parses its arguments
first and then checks its command-specific dependencies and runtime
capabilities, so menu and direct invocation reach the same checks with the
same parser statuses. A suite may centralize that check in a dispatch-scoped
gate the command reaches after parsing, as Developer's `_dev_require_command`
does. The public command still validates its concrete target immediately
before use. A known action with invalid concrete operands reaches that owner's
parser and may record its canonical timed status `2`; later operands remain
literal data rather than another launcher routing decision.

The following are forbidden:

- allowlist arrays followed by `"$command_name"` invocation;
- computed function names;
- `eval`, `source`, `sh -c`, or `zsh -c` for dispatch;
- separate interactive and direct implementations of the same action.

## Entrypoint routing

Every `<suite>-menu` provides both interactive and direct modes. Zero operands
select interactive mode; an explicit empty first operand is a usage error,
including when later operands follow it. Invalid route tokens return `2` with
a diagnostic before timing, telemetry, pickers, probes or action execution.
Help accepts only its documented spellings and arity:

```zsh
example-menu() {
  # Execution coordinator: preserve development.md's option-scope boundaries.
  if (( $# == 0 )); then
    _example_interactive
    return $?
  fi

  case "$1" in
    ""|*:*)
      _example_error "Invalid command argument. Use 'example-menu --help'."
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
      _example_error "Unknown option. Use 'example-menu --help'."
      return 2
      ;;
    *)
      _example_dispatch "$@"
      ;;
  esac
}
```

The action arm MUST preserve the command's exit status. System bypasses
timing and telemetry when a command's only argument is `-h` or `--help`.
Developer times command help routed through its dispatcher. A bare command
adds no suite timer. A nested `_timed` inside delegation or an aggregate step
can record telemetry without a footer. See the
[timing contract](output-spec.md#timing-footer). When the core is absent, the
suite wrapper invokes the fixed action directly or uses its documented
fallback. A suite MUST NOT define a competing global `_timed`.

The `zdx` launcher has no timer of its own. It routes `sys` and `dev` to
their suites, accepts `-h`, `--help` or `help` for usage, and accepts `-v`,
`--version` or `version` for version output. `zdx-menu` opens the picker with
no arguments and accepts only `-h` or `--help` alone.

The [execution boundary](development.md#zsh-options-and-match-state) applies
to all routes. Invoke user overrides after emulated preparation returns,
outside functions that restore Zsh options.

Help is concise and includes syntax, flags, direct-command behavior, destructive
flags, and important prerequisites. Under the repository stream policy, usage
text is written to stderr.

## Building the menu model

Build rows in a builder function and split its output into a local array. Do
not concatenate shell code or parse formatted terminal output:

```zsh
_example_menu_rows() {
  _example_menu_section \
    "Inspection" "Read-only state and diagnostics." || return $?
  _example_menu_entry \
    "Show Status" "example-status" \
    "Inspect the active context without changing it." || return $?
  _example_menu_section \
    "Maintenance" "State-changing workflows with confirmation." || return $?
  _example_menu_entry \
    "Clean Cache" "example-clean" \
    "Preview and remove selected cache entries." || return $?
}

local rows_output
rows_output=$(_example_menu_rows) || return $?
local -a menu_rows=("${(@f)rows_output}")
```

If a row helper fails, menu construction MUST stop instead of inserting a
partial or malformed record. A command substitution inside an array literal
cannot stop it, so every helper call ends in `|| return $?` and the caller
checks the builder's status before it splits the output.

Static menu order follows the user's workflow:

1. context and read-only inspection;
2. common reversible actions;
3. advanced or remote actions;
4. destructive maintenance last.

Within a section, use task order when a workflow exists; otherwise sort by the
user's likely frequency, then alphabetically for ties.

## `fzf` ownership and theme

The core runtime provides the visual theme through the compatibility helper
`_zdx_fzf_color_opts` in `functions.zsh`. A suite may consume it only when it
is already defined; a suite MUST NOT source the core or another suite's
common file to obtain it.

The default is `--color=16,fg:-1,bg:-1,fg+:-1,bg+:-1,border:-1:dim,info:yellow`:
ANSI palette accents with foreground and background inherited together from
the terminal, including the current row. Do not combine a fixed light RGB
foreground with an inherited background. This keeps ordinary text consistent
with both light and dark terminal profiles without requiring truecolor or a
terminal query.

The `border` and `info` entries MUST remain explicit. fzf releases before
0.66.0, including Ubuntu 24.04's 0.44.1, resolve the `16` base scheme's
border, separator, scrollbar, and preview border to ANSI black and the match
counter to ANSI white; they disappear on dark and light profiles whose palette
matches the background. The pinned values are what fzf 0.66.0 and newer use by
default, so newer releases render identically. Older releases still omit the
`▌` gutter introduced in fzf 0.66.0; no option reproduces it there.

The core honors an explicit `ZDX_FZF_THEME` override. Non-empty `NO_COLOR` or
`ZDX_FZF_PLAIN`, and `TERM=dumb`, take precedence and return `--no-color`.
Standalone wrappers use the same native-color fallback without loading core.
A custom theme that names a base scheme such as `16`, `dark`, or `light`
replaces the earlier default keys, so it should repeat the pinned entries when
older fzf releases matter.

Functional options are constructed at invocation time in a suite wrapper:

```zsh
_example_fzf() {
  local -a fzf_options=(
    --height=80%
    --layout=reverse
    --border=rounded
    --delimiter='[|]'
    --with-nth=1
    --pointer='▶'
    --color=16,fg:-1,bg:-1,fg+:-1,bg+:-1,border:-1:dim,info:yellow
  )

  if typeset -f _zdx_fzf_color_opts &>/dev/null; then
    local theme_option
    theme_option=$(_zdx_fzf_color_opts)
    [[ -n "$theme_option" ]] && fzf_options+=("$theme_option")
  fi

  local -a terminal_options=()
  local terminal_locale="${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}"
  if [[ -n "${ZDX_FZF_PLAIN:-}" || "$terminal_locale" == C \
    || "$terminal_locale" == POSIX || "${TERM:-}" == dumb ]]; then
    terminal_options+=(--no-unicode '--pointer=>' '--marker=+')
  fi
  if [[ -n "${NO_COLOR:-}" || -n "${ZDX_FZF_PLAIN:-}" \
    || "${TERM:-}" == dumb ]]; then
    terminal_options+=(--no-color)
  fi

  local REPLY=""
  if typeset -f _zdx_fzf_nth_template_option &>/dev/null \
    && _zdx_fzf_nth_template_option "${fzf_options[@]}" "$@"; then
    terminal_options+=("$REPLY")
  fi

  FZF_DEFAULT_OPTS='' FZF_DEFAULT_OPTS_FILE='' FZF_DEFAULT_COMMAND='' \
    SHELL=/bin/sh fzf "${fzf_options[@]}" "$@" "${terminal_options[@]}"
}
```

Do not store command-substitution results in a global `fzf` option array at
source time. That breaks standalone sourcing and freezes configuration before
invocation.

The wrapper empties `FZF_DEFAULT_OPTS`, `FZF_DEFAULT_OPTS_FILE`, and
`FZF_DEFAULT_COMMAND` only for its `fzf` invocation. Inherited options can hide
rows, change the output protocol, supply executable bindings, or fail before
the picker opens. Suite options remain explicit; the caller's environment and
standalone `fzf` configuration remain intact. Pass the theme as one quoted
array element, never by shell word splitting.

The System and Developer wrappers call `fzf` by name, so an `fzf` function in
the user's shell runs their pickers. The program must be installed even then,
because the availability checks look only for it. The launcher runs the program
itself.

Compatibility overrides come last so callers cannot accidentally re-enable
color or Unicode controls under an explicit opt-out. Non-empty
`ZDX_FZF_PLAIN` selects colorless ASCII picker controls; effective `C` and
`POSIX` locales select ASCII controls automatically, including when no locale
variable is set. This changes borders,
pointer, and marker, not row content or selected record bytes. It does not
transliterate filenames or section labels. `NO_COLOR` disables picker colors
without changing Unicode controls.

A preset that shows one field with `--with-nth=N` also gets `--with-nth={N}`
from the core helper `_zdx_fzf_nth_template_option` when the installed fzf
supports templates, which drops the delimiter fzf otherwise prints after the
field. The helper probes fzf with fixed input, which is
the `auto` default; `ZDX_FZF_TEMPLATES` set to `0` or `1` replaces the probe,
and any other value adds no template. Wrappers call it only
when the core is loaded, and multi-field displays keep their plain form.
Both template and start-row checks run with fixed samples and a two-second
deadline. The parent shell keeps each result for the file behind the resolved
fzf path, so a shell asks once per program and asks again after an upgrade.
The deadline applies only to the probes.
The user can leave an interactive menu open as long as needed.

A menu that begins with section rows starts its cursor on the first action.
`_zdx_fzf_start_row_option [--after N] RECORD...` receives the records in
display order and sets `REPLY` to `--bind=load:pos(P),change:first`. `P` is
the first row that is not a section, or with `--after N` the first such row
below row `N`, which is how a menu reopens under a selected section.
`change:first` belongs to the same option because `fzf` keeps the cursor's row
number when the query changes: without it, typing a filter would leave the
cursor on a lower match instead of the best one. The helper returns `1` when
the first row is already an action, when no action row follows, or when the
installed `fzf` lacks the `load` event and the `pos` action, which `fzf`
0.36.0 added; the cursor then stays on the first row. With the `auto` default
the helper probes `fzf` with fixed
input. `ZDX_FZF_START_ROW` set to `0` or `1` replaces the probe, and any other
value adds no option. System, Developer and `dev-menu --multi` call the helper
only when the core is loaded. The launcher adds no option because its first
row is an action.

These settings do not make a cursorless terminal interactive. Full menus need
a working terminal, suitable terminfo, and `fzf`; direct commands remain the
fallback for `TERM=dumb`. Current responsive previews require `fzf` 0.31 or
newer. The portable preset avoids newer shell-selection flags and does not
require a patched font. Native macOS rendering must be checked in Terminal and
iTerm2; rendering portability does not expand an action's platform support.

Suites own their behavior options, including:

- prompt and header;
- delimiter and visible fields;
- preview program and placement;
- multi-select and expected keys;
- reload, execute, and toggle bindings;
- responsive layout.

Top-level command menus and the launcher use the 80% preset above.
The System and Developer wrappers also carry the default
[preview](#previews) and its `down:4:wrap` window; content browsers and
confirmation dialogs override both per call.
Compact decision dialogs may use a smaller height, and content browsers retain
the layout needed by their records. Do not place command-menu bindings in a
wrapper also used by content browsers unless every invocation supports them.

## Header, prompt, and keyboard legend

The top-level prompt identifies the suite: `sys >`, `dev >`. A content browser
may identify its current activity: `sys ports >`, `sys processes >`.
The header separates useful context from keyboard help, in this order:

1. an optional context block of at most two lines:
   - a **scope line** naming the location the actions affect, such as
     `Project: zdx-suite` or `Directory: ~/src/api`. Menus whose actions
     target a project or directory show it. A host-wide suite such as System
     omits it, because the host is implicit;
   - a **state line** of facts that change what the actions can do, such as
     identity, backends, environments, and opt-ins;
2. an accurate keyboard legend for bindings active in that exact `fzf` call;
3. additional multi-selection keys, only when enabled.

Examples:

```text
OS: linux | Environment: wsl | Packages: apt | Services: systemd
Type to filter | Enter run | Esc cancel | Ctrl-/ details
```

```text
Project: zdx-suite
Stack: python | .venv: present | Ephemeral runners: disabled
Type to filter | Enter run | Esc cancel | Ctrl-/ details
```

Context lines are `Key: value` facts joined by ` | `. Values are short tokens
or names, such as `present`, `absent`, `disabled`, or `apt`, never sentences
or titles. A project scope shows its name; a directory scope
shows its path with `HOME` abbreviated to `~`. Put the most decision-relevant
fact first: `fzf` truncates a line wider than its window instead of wrapping
it, so keep typical lines within 73 display columns, which fit an 80-column
terminal inside the border. A suite without decision-relevant context omits
the block. Detailed state belongs in a report action, not in the header.

Rules:

- No raw ANSI escapes in headers, prompts, labels, or descriptive previews.
- Use plain text and restrained repo-standard Unicode.
- Do not claim `Tab` performs search; typing filters. Mention `Tab` only when
  multi-select or a real binding is enabled.
- Do not advertise inactive keys.
- Command menus bind `--bind='ctrl-/:toggle-preview'` and advertise it as
  above. The launcher uses `Enter open`. A browser with no preview advertises no
  details toggle.
- Multi-selection menus keep their documented action scope. Show `Tab mark`
  and any bound `Ctrl-A all | Ctrl-D none` keys on a separate line.
- Avoid emoji as the sole carrier of meaning.

ANSI is allowed in source content such as `git diff --color=always` only when
the corresponding `fzf` call uses `--ansi`. UI chrome remains plain.

## Previews

The default command-menu preview shows the canonical command and description:

```zsh
--preview='case {2} in :) printf "%s\n" {3} ;; *) printf "Command: %s\n\n%s\n" {2} {3} ;; esac'
```

The sentinel branch displays a section's description without presenting `:` as
an executable command. ZDX's action branch displays `Command: zdx <route>`.
The program remains constant: placeholders are shell-quoted by `fzf`, never
assembled from selected text by ZDX.

Wrappers scope `SHELL=/bin/sh` to `fzf`, so fixed POSIX preview programs do not
depend on the user's login shell. ZDX implementation remains Zsh. A validated
path embedded in a preview must use quoting compatible with `/bin/sh`; Zsh's
`${(qq)value}` preserves literal single quotes and newlines. Do not assume
`${(q)value}` always produces POSIX shell syntax. This does not authorize
embedding selected record text in a program.

A custom preview earns its space by showing current state, prerequisites,
scope, consequences, or a read-only sample. It must not paraphrase the
description.

Preview programs MUST be read-only. They MUST NOT:

- prompt, mutate state, request `sudo`, or access a write API;
- expose tokens, environment secrets, private keys, or unmasked config;
- execute a command name taken from a row;
- interpolate an unvalidated path, revision, PID, URL, or identifier into
  shell program text;
- rely on `eval`.

For arbitrary filenames or records, prefer NUL-delimited input with
`--read0/--print0` and carry an opaque validated identifier. Revalidate the
identifier after selection because state may change while `fzf` is open.

## Preview layout

Use the smallest preview that answers the decision:

- `down:4:wrap` for all command menus with one-sentence descriptions;
- `right:50%:wrap,<120(down:7:wrap)` for logs, JSON, or other multi-line
  content, as in the telemetry history browser;
- a hidden preview only when a documented binding toggles it.

The `<120(...)` fallback is preferred for narrow terminals. Do not allocate a
large right pane to duplicated copy.

Toggling details must not change selection, snapshot validation, or dispatch
behavior.

## Selection and cancellation

An interactive `fzf` process MUST run synchronously in the terminal foreground.
Do not place it inside command substitution or launch its pipeline as a
background job. Every suite capture helper (`_<prefix>_fzf_capture`) calls
the core `_zdx_picker_capture`, or its generated copy without the core (see
"Shared primitives" in `development.md`), which:

- calls the suite `fzf` wrapper as a plain foreground command;
- redirects only selection stdout into a private, bounded, invocation-owned
  result file inside a private mode-`700` directory below the validated
  temporary root;
- returns the exact `fzf` status and places the selection in `REPLY`, refuses
  data that a failed or cancelled picker returned (except the empty `--expect`
  key line of a no-match exit), and returns `125` for any capture failure; and
- cleans up the exact validated result and directory on every normal control
  path, while refusing to remove a target whose identity changed.

`--max-bytes` sets the bound, 64 KiB in the shipped menus. `--write-limit`,
which Developer passes, also caps the file while the picker writes.

The input producer may use process substitution because it does not access the
terminal. Capture the complete selected record, distinguish cancellation from
failure, verify that it belongs to the current row snapshot, and only then
extract the command field. A selected section reopens the same snapshot on the
first action below it:

```zsh
local selected="" snapshot_row="" command_name=""
local -i fzf_rc=0 snapshot_match=0 row_index=0 section_row=0
local -a start_options=()
while true; do
  start_options=()
  if typeset -f _zdx_fzf_start_row_option &>/dev/null \
    && _zdx_fzf_start_row_option --after "$section_row" "${menu_rows[@]}"; then
    start_options=("$REPLY")
  elif (( section_row )); then
    return 0
  fi

  fzf_rc=0
  _example_fzf_capture \
    --prompt='example > ' \
    --header='Type to filter | Enter run | Esc cancel | Ctrl-/ details' \
    --bind='ctrl-/:toggle-preview' \
    --preview='case {2} in :) printf "%s\n" {3} ;; *) printf "Command: %s\n\n%s\n" {2} {3} ;; esac' \
    --preview-window='down:4:wrap' \
    "${start_options[@]}" \
    < <(printf "%s\n" "${menu_rows[@]}") || fzf_rc=$?
  selected="$REPLY"

  if (( fzf_rc != 0 )); then
    (( fzf_rc == 1 || fzf_rc == 130 )) && return 0
    _example_error "Unable to open the interactive menu (status $fzf_rc)."
    return 1
  fi
  [[ -z "$selected" ]] && return 0
  snapshot_match=0
  row_index=0
  for snapshot_row in "${menu_rows[@]}"; do
    (( ++row_index ))
    if [[ "$snapshot_row" == "$selected" ]]; then
      snapshot_match=$row_index
      break
    fi
  done
  (( snapshot_match )) || {
    _example_error "The selected action was not in the menu snapshot."
    return 1
  }

  command_name="${${selected#*|}%%|*}"
  [[ "$command_name" == ":" ]] || break
  section_row=$snapshot_match
done

_example_dispatch "$command_name"
```

The adapter above is untimed; the selected fixed action arm owns timing.
When invocation can reach user overrides, complete isolated selection
preparation before invoking it, as required by the execution boundary in
[`development.md`](development.md#zsh-options-and-match-state).

Do not infer the action from the label. Do not use `cut` on a record when Zsh
parameter expansion is sufficient.

## Dependencies in the menu

Menu rendering MAY check lightweight dependency presence so unavailable actions
are explained before selection. This is advisory only.

The public command, after parsing its arguments, MUST perform the
authoritative dependency check for both menu and direct invocation. A missing
required backend, unsupported version or unavailable required daemon produces
a focused error and returns nonzero. Optional System updaters follow the
[platform command matrix](sys-menu.md#platform-command-matrix). For example,
`update-awscli` skips an absent AWS CLI and returns `0`.

Unrelated missing optional tools do not prevent the menu from opening.

## Multi-select

Multi-select is opt-in. Use it only when actions are independent, order is
defined, and a combined summary is useful.

A multi-select menu follows these rules.

- Expose `-m|--multi` in help and completion.
- Use `--multi` and an accurate Tab legend.
- Discard section rows.
- Preserve selection order or document the execution order.
- Run actions sequentially unless parallel safety is proven.
- Document when the batch stops. Developer continues after a failed task
  and stops on interruption.
- Report each selected task's outcome. After an interruption, mark later
  tasks `not run` and preserve status `130` or `143`.
- Return nonzero when a required task fails.

Nested aggregates, environment lifecycle changes, privileged operations, and
actions that change the context needed by later actions SHOULD remain
single-select.

## Stateful and nested menus

A loop is allowed only when the screen is a stateful manager whose visible
state must refresh after an action, such as the `sys-telemetry` action menu,
which rebuilds its rows after each action.

Every loop MUST:

- offer an obvious Esc path that returns `0`;
- refresh discovery after a mutation;
- avoid repeating confirmations or expensive authentication unnecessarily;
- clear per-iteration local state explicitly, and declare every in-loop
  `local` with an initializer: re-declaring an existing same-scope local
  without one makes Zsh print the variable's value on every later iteration;
- stop on an unrecoverable failure;
- avoid trapping the user in a top-level suite menu.

A normal suite menu executes one selected command and returns to the shell.

## Destructive actions and bindings

An `fzf --bind=execute(...)` action MUST NOT perform a destructive or privileged
mutation directly. The binding may return an action identifier to Zsh, where
the normal validation, preview, confirmation, and return-status path runs.

Never bind a single key directly to `rm`, `kill`, `git reset`, `git push
--force`, a write API, or `sudo`.

## Accessibility and terminal resilience

- Every menu has a descriptive prompt and header.
- Status is expressed in text, not color alone.
- Keys have textual labels.
- Rows remain understandable without glyph support.
- Narrow-terminal fallbacks keep the selection list usable.
- Long labels and descriptions wrap in the preview rather than being manually
  padded or truncated into ambiguity.
- Screen-reader users can invoke every action through the direct CLI.

## Contract synchronization

For a suite, these sets MUST be identical unless an intentional exception is
documented:

- public direct subcommands accepted by `<suite>-menu`;
- non-sentinel command fields in the top-level menu;
- dispatcher arms;
- Zsh completion entries;
- public commands named in help.

Tests SHOULD compare these surfaces automatically. A menu entry without a
dispatcher arm, such as a displayed action that always reaches `Unknown
command`, is a release-blocking defect.

## Validation checklist

Before declaring a menu conforming:

- [ ] Direct CLI behavior is implemented and tested before menu wiring.
- [ ] Row fields follow `label|command|description` and reject delimiters.
- [ ] No arguments selects interactive mode; explicit empty and colon-containing
      first operands return `2` with a diagnostic, with or without later words.
- [ ] Section rows are validated against the snapshot and never timed or dispatched.
- [ ] Unknown routes create no timer or telemetry event.
- [ ] Direct and interactive adapters reach the same fixed canonical action
      arm. It calls the timing wrapper once and forwards later operands literally.
- [ ] The dispatcher is an explicit `case` and forwards arguments safely.
- [ ] Help, menu, dispatcher, completion, and tests expose the same commands.
- [ ] `fzf` options are built at invocation time.
- [ ] The core theme is optional during standalone suite sourcing.
- [ ] Headers and prompts contain no raw ANSI and advertise only active keys.
- [ ] The context block has at most a scope line and a state line of
      `Key: value` facts.
- [ ] Unavailable rows use `○ <label> (missing: …)` or `(unavailable: …)`
      without nested parentheses or remediation text.
- [ ] Previews are read-only, masked, responsive, and non-duplicative.
- [ ] Esc and declined confirmations return `0` without mutation.
- [ ] Direct invocation repeats dependency and capability checks.
- [ ] Destructive actions leave `fzf` before confirmation and mutation.
- [ ] Focused BATS tests cover selection, cancellation, unknown dispatch, and
      missing dependencies.
- [ ] `just check` passes.

## Prohibited patterns

- Sourcing another suite's common file for UI helpers.
- New core-private helpers outside the `_zdx_*` namespace; `_timed` and
  `_log_telemetry` keep their established names.
- A global `fzf` array evaluated while the file is sourced.
- Raw ANSI inside `--header`, `--prompt`, labels, or descriptions.
- Help, progress, prompts, or blank UI lines on stdout.
- Allowlist arrays plus indirect execution.
- `eval` or computed function names.
- Mutation inside preview or `execute(...)` bindings.
- Unvalidated formatted rows reused as mutation targets.
- A menu-only action with no direct command.
- Silent unknown commands or missing dependencies.
- `set -e` in a sourced interactive workflow.
