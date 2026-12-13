# Menu design

This document records why the menus look the way they do. The [menu specification](menu-spec.md) is the normative contract for records, flags, delimiters, bindings and snapshot validation.

## Selected presentation

The launcher lists two destinations, `Maintain Project (dev)` and `Maintain System (sys)`, and no section rows. Each visible label carries its route token, so label-only filtering finds `dev` and `sys`. The three menus share the following layout.

- 80% height, reverse layout, a rounded border and the `▶` pointer.
- A `label|command|description` record with only the label shown in the list.
- A four-line preview below the list (`down:4:wrap`) with the literal command, a blank line and its description. A section row shows its description without a command.
- `Ctrl-/` toggles the preview, so a short terminal can give more rows to the list.
- A `zdx >`, `sys >` or `dev >` prompt.
- The launcher shows the current directory above the key legend. Developer shows the project and runtime state. System shows the detected host capabilities.
- The legend `Type to filter | Enter run | Esc cancel | Ctrl-/ details`. The launcher says `Enter open` because it opens a suite.
- `dev-menu --multi` adds marking with Tab, `Ctrl-A` for all and `Ctrl-D` for none, and advertises them on a separate legend line.
- With start-row support, the cursor starts on the first action below the opening section in System and Developer. In single-select mode, Enter on a section reopens the menu on that section's first action. For example, filtering for `test` and choosing **Tests** leads to **Run Tests**. Multi-select ignores marked sections. The launcher starts on an action.

Cancellation, a section row and an empty selection never invoke an action. Rows carry data. Preview commands and dispatch use fixed programs.

## Alternatives considered

| Alternative | Cost | Decision |
| --- | --- | --- |
| Each suite chooses its own layout | The same information looks unrelated from suite to suite | Rejected |
| Label and description in every list row | At 80 columns ordinary labels truncate most descriptions, and the preview repeats the text | Rejected |
| Compact label list with the selected description below | Filtering matches visible labels, not hidden descriptions | Selected |
| A shared UI framework with nested navigation | Couples the loaders and changes navigation without a demonstrated need | Rejected |
| A section row above each launcher entry | With two destinations it doubles the rows, opens the cursor on a row that is not an action, and makes a filter such as `sys` select the section | Rejected |

With `--with-nth=1`, fzf filters the visible label only. The hidden command and description fields are not searchable, and the interface does not promise that they are. This is why the launcher puts the route token in the label.

## Copy and ordering

Labels name an action and its target in title case. Use `Show` for a report, `List` for an inventory, `Browse` for a picker, `Inspect` for analysis, `Run` for execution and `Update` or `Clean` for maintenance. Aim for a short description of the result, scope, prerequisite or consequence. A 72-column description fits the preview on an 80-column terminal. When a warning needs another line, let it wrap between words. Mention a limitation that affects the choice and leave implementation vocabulary to the suite contracts.

| Label | Description |
| --- | --- |
| Show System Info | Inspect OS, kernel, memory, tools, packages, and WSL state. |
| Resolve Locked Ports | Inspect listeners and confirm process termination when needed. |
| Lint Markdown | Check Markdown style and rewrite files only with --fix. |
| Clean Project Artifacts | Review and clean Python, dbt, Terraform, Cargo and OS artifacts. |

Inspection comes first, then common actions, updates and finally destructive maintenance. Sections name domain tasks. An action that cannot run stays in the list as `○ <label> (missing: …)`, and System also uses `(unavailable: …)` for a host that lacks the facility. The label comes first, so the row remains identifiable when truncated.

## Terminal compatibility

| Setting | Presentation |
| --- | --- |
| Default | 16-color scheme with the terminal's own foreground and background |
| `ZDX_FZF_THEME` | Replaces the default `--color` value |
| `NO_COLOR` (any non-empty value) | Color-free rendering, also with a custom theme |
| `ZDX_FZF_PLAIN` (any non-empty value) | No color and ASCII border, pointer and marker for constrained terminals |
| `C` or `POSIX` locale | ASCII controls automatically |
| `ZDX_FZF_TEMPLATES` | `auto` probes fzf for field templates. `0` disables them and `1` forces them. |
| `ZDX_FZF_START_ROW` | `auto` checks for start-row bindings. `0` disables them and `1` forces them. Without them, the cursor starts on the first row and selecting a section closes a single-select menu. |

A fixed light foreground can disappear into a light terminal background, so the default keeps `fg:-1,bg:-1` and uses ANSI accents. Querying the terminal for its colors would add terminal I/O and emulator-specific behavior. Row text can still contain Unicode in plain mode, and menus always need cursor control.

Every picker clears `FZF_DEFAULT_OPTS`, `FZF_DEFAULT_OPTS_FILE` and `FZF_DEFAULT_COMMAND` for its own invocation and runs previews with `SHELL=/bin/sh`. Inherited options could otherwise hide records or change selection, and an unreadable options file could stop fzf before any UI appears. The caller's shell and environment are unchanged.

Responsive previews require fzf 0.31 or newer. Four additional version differences shape the preset.

- The `load` event and the `pos` action exist since fzf 0.36.0. System and Developer add `--bind=load:pos(N),change:first`, where `N` is the first action row, after a successful automatic probe or an explicit override. `change:first` is needed because fzf keeps the cursor's row number when the query changes, which would leave the cursor on a lower match after typing a filter. On an older release the cursor starts on the first row, a section, and selecting a section closes the menu with status `0`.
- fzf before 0.58.0 treats a bare `--delimiter='|'` as regular-expression alternation, and label filtering can then return nothing. Pipe-delimited command menus use `--delimiter='[|]'` for a literal pipe on old and new releases. Resource browsers use their own field delimiters.
- fzf shows a single displayed field with its trailing delimiter. The template form `--with-nth={1}` removes it and needs fzf 0.60.0, so wrappers add it after a successful probe or an explicit override.
- fzf before 0.66.0 draws the border, separator and scrollbar of the `16` scheme in ANSI black and the match counter in white. The preset pins `border:-1:dim,info:yellow`, which gives older releases the appearance of newer ones.

Linux CI installs the distribution fzf, so the filtering regressions run against an older release as well.

## Evidence and limits

The presentation tests ([`menu_presentation.bats`](../test/menu_presentation.bats), [`menu_rendering.bats`](../test/menu_rendering.bats), [`menu_master_presentation.bats`](../test/menu_master_presentation.bats), [`menu_domain_presentation.bats`](../test/menu_domain_presentation.bats), [`menu_templates.bats`](../test/menu_templates.bats) and [`menu_start_row.bats`](../test/menu_start_row.bats)) use a recording picker and real fzf filtering. Linux PTY checks cover observable terminal behavior on that host. Native macOS rendering needs Terminal.app or iTerm2 and remains manual acceptance, as do pathological palettes and fonts without the glyphs.
