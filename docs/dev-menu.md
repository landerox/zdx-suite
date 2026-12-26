# Developer suite contract

This document is the public contract for the `dev` suite. It defines the frozen
command surface, the ownership boundaries, the safety model for cleanup and
update workflows, the remote-code policy, and the persisted state layout.

The general engineering contract is in [`development.md`](development.md), the
interactive UI contract is in [`menu-spec.md`](menu-spec.md), and the file and
loader conventions are in [`headers.md`](headers.md). Where this document and
those disagree, they win.

## Ownership

Developer works from the current directory. It owns project checks, tests,
security scans, dependency specifiers, lockfiles, pre-commit revisions,
GitHub Actions references, reports and project cleanup. Dependency, lockfile
and pre-commit updates can synchronize the project environment through uv.

System owns host packages, services and system cleanup. `dev-update-all`
delegates host uv maintenance to `sys-menu update-uv-system`. The Terraform
and TFLint commands identify the installation owner and report an update
procedure. They do not upgrade either tool. The separate `dev-update-python`
command upgrades a user-wide uv-managed CPython installation selected by
the project's existing environment. Other projects can share that runtime.

## Architecture

```text
functions/dev-menu.zsh          public loader, router, menu model
  -> functions/dev-common.zsh   logging, prompts, capabilities, dispatch, fzf
    -> functions/dev/dev-state.zsh      validated state dirs, backups, restore
    -> functions/dev/dev-report.zsh     Markdown report buffer
    -> functions/dev/dev-pypi.zsh       PEP 503, pyproject parsing, PyPI queries
    -> functions/dev/dev-update-transaction.zsh  workspaces, fingerprints, rollback
    -> functions/dev/dev-update-specifiers.zsh   TOML specifier plans, PyPI readiness
    -> functions/dev/dev-update-deps.zsh         specifier updates, lockfile refresh
    -> functions/dev/dev-update-precommit.zsh    guarded frozen hook revisions
    -> functions/dev/dev-update-actions.zsh      SHA-pinned GitHub Actions references
    -> functions/dev/dev-update-python.zsh       runtime patch upgrade
    -> functions/dev/dev-update.zsh     ownership reports, full maintenance
    -> functions/dev/dev-checks.zsh     linters, type checkers, tests, health
    -> functions/dev/dev-security.zsh   pip-audit, Bandit
    -> functions/dev/dev-clean.zsh      planned, confirmable removal
```

Load order is explicit in the entrypoint. The update transaction and specifier
helper modules load before the update workflows that consume them, and
`dev-update.zsh` loads after the deps, pre-commit, and actions modules whose
commands and outcome state its `dev-update-all` aggregate orchestrates.
The loader checks each module and any adjacent `.zwc` companion before it
sources the module. Both must be readable regular files on their literal
paths in the suite tree. A link, including a dangling compiled companion,
stops the load. A module sets its completion guard only after defining its
functions, removes the export attribute even under `ALL_EXPORT` and checks
that its definitions exist before reusing a guard. A failed load leaves the
entrypoint available for a retry after the module is repaired.

## Invocation order and effect metadata

Zero arguments open the picker. An explicit empty route, a colon-containing
route or an unknown route returns status `2` before the picker or timer starts.
A known route receives one timing label from its dispatcher arm, including
when its parser prints help or returns status `2`. A direct command has no
dispatcher timer. Menu preparation ends before calling a public function,
so an override sees the caller's shell options on every route, including
interactive and batch selections. `dev-update-all` and `dev-run-all-checks`
run each step with the caller's options too, but an option that an override
changes there lasts only until its step ends.
A dispatcher calls the selected function without first checking its tools.
The function parses its arguments, then checks the files, project state and
tools it needs at the point of use. Menu annotations are advisory. A missing
`uv` does not block independent Terraform inspection or cleanup.

- `dev-menu <command> --help` works even when the backend is absent.
- Every command reserves `-h` and `--help` for standalone help on stderr.
  Either flag in a longer argument list returns `2` before any operational
  probe. An explicit empty argument is an operand.
- An argument-free command runs with zero arguments, prints help for the
  standalone flag and returns `2` for every other argument list.
- A malformed invocation or unknown suite-owned option returns `2` without
  probing the project, network, package manager or optional tools. Backends
  such as pytest and TFLint validate the options ZDX forwards to them.

The short forms are `-y` wherever `--yes` is accepted, `-v` for
`dev-update-all --verbose` and `-m` for `dev-menu --multi`. The long
`--verbose` flag also works with `dev-run-all-checks` and `dev-update-deps`.
It sets `ZDX_VERBOSE=1` for that invocation only. Live tool output can include
sensitive data.

`dev-menu --multi` offers nine independent tasks that run without arguments.

| Area | Eligible commands |
| --- | --- |
| Inspection | `dev-check-health`, `dev-check-outdated` |
| Quality gates | `dev-run-ruff`, `dev-run-shellcheck`, `dev-run-markdownlint`, `dev-run-tflint` |
| Tests | `dev-run-tests` |
| Security | `dev-run-audit`, `dev-run-bandit` |

Each selected row must also pass the eligibility check before dispatch.
Nested orchestrators, including `dev-check-types` and `dev-run-all-checks`,
formatters, updates, cleanup and environment management are excluded.
Eligible tasks make no explicit request to rewrite source files. Tests and
plugins can still run project code and create files. A failed task leaves
later tasks eligible. An interruption stops the batch.

## Interactive selection

The [shared menu](menu-spec.md) uses 80% of the terminal height, a four-line
bottom description and `Ctrl-/` to toggle details. The first row is a section.
With fzf 0.36.0 or newer, the cursor starts on the first action, including in
`--multi`. Enter on a section reopens the single-select menu on the first
action below it. On older releases the cursor starts on the first row and
selecting a section closes the single-select menu with status `0`. A batch
ignores marked section rows.

The top-level menu, `--multi` and interactive confirmation run fzf in the
terminal foreground. An fzf that any user can write counts as missing, and so
does a Windows fzf on WSL: the menu says so and a confirmation asks for a line.
`_dev_fzf_capture` calls the core
`_zdx_picker_capture` or its generated standalone copy, `_dev_picker_capture`.
Both use `--write-limit` and capture at most 64 KiB of selection output in a
private file below a validated temporary root. A file-size limit applies while
fzf writes. The reader checks identity and size again, preserves fzf's status
and discards selection data on failure. Cleanup checks the exact identity before
removing the result file.

Menu helpers reject pipe, LF, CR and NUL characters in the three record
fields. The single-select menu refuses a selection outside the invocation's
row snapshot. A batch warns and skips a row outside that snapshot.

The menu checks each executable or path at most once per rendering. The
cache expires with the snapshot. Apart from the fzf picker, a tool counts as
installed only when its program is on `PATH`: a shell function or alias of the
same name does not count, in the menu, in backend selection or in ownership
steps. Rendering never parses TOML, starts Python
or runs a project tool. A command with no warning can still fail its own
checks after selection.

- `dev-update-deps`, `dev-update-precommit`, `dev-update-actions` and
  `dev-check-outdated` show `missing: Python 3.11+` only when no
  [metadata interpreter](#metadata-interpreter) candidate exists.
- `dev-update-actions` shows `missing: git` without Git and
  `dev-update-python` shows `missing: .venv` without a project environment.
  A tool required in that specific environment gets a qualified message
  such as `missing: pytest in .venv`.
- Windows launchers on WSL and Command Line Tools placeholders on macOS
  count as missing. See [Platform support](#platform-support).

## Public command surface

The [inventory](../test/fixtures/dev-public-commands.tsv) assigns 26 public
commands to `dev`. The [contract tests](../test/dev_contract.bats) require
the same names in the menu action rows, dispatcher arms, `dev-menu --help`,
`completions/_dev-menu` and inventory.

By default the core registers lazy stubs for `dev-menu` and all 26 commands.
The first call loads the suite. With `ZDX_DIRECT_COMMANDS=0` only `dev-menu`
is registered for Developer at startup. Direct names appear when the suite
loads. `dev-menu <command> [arguments...]` works in either configuration.

### Inspection (read-only unless `--report`)

| Command | Behavior |
| --- | --- |
| `dev-check-health` | Diagnose Python/uv environment, lockfile, hook, and toolchain state, then report data and infrastructure project markers. An issue returns `1`. A project with no Python or uv markers gets only the informational section and returns `0`. |
| `dev-check-outdated` | Compare declared direct dependencies against `.venv`, explicitly passing its interpreter and `UV_SYSTEM_PYTHON=0`. Only matching `uv pip list --outdated` rows go to stdout. Headers and separators are omitted even when a distribution is named `package`. |

Both are read-only by default. `--report` additionally writes a private,
atomically published Markdown report. Project metadata parsing refuses
`pyproject.toml` above 2 MiB or a combined direct-dependency inventory above
1,000 entries. An interrupted metadata, environment, lock, hook or network
probe returns `130` or `143` before a partial report can be published, and a
report stopped while it is saved keeps that status. Neither command reads the
caller's standard input. Health puts a deadline on every
environment, lock, hook, tool version and network probe. A lock check still
running after 60 seconds counts as an issue, as does a hook query still running
after 5 seconds: the hooks are then reported as not checked.

Any `pyproject.toml`, `.venv`, `uv.lock`, `.python-version` or discovered
Python source activates all Python health checks. With none of these markers,
ZDX skips PyPI and the Python diagnostics. Failure to find a qualifying
[metadata interpreter](#metadata-interpreter) counts as one issue when
Python checks apply. ZDX gives installation advice and marks `pyproject.toml`
as unparsed.

Health and `dev-update-python` share uv-compatible handling of comments and
CRLF in `.python-version`. The pin reader opens one regular file without
following links or blocking on a FIFO. It reads up to 257 bytes to enforce
a 256-byte limit and verifies the descriptor against the named file.
A NUL byte, replacement or multiple requests invalidate the pin.

Every completed health check includes an informational `Project markers`
section in its diagnostics and any requested report. ZDX inspects the root
only for `dbt_project.yml`, `dags/`, `.sqlfluff`, `Chart.yaml`,
`kustomization.yaml` and `Dockerfile`. It counts Terraform (`*.tf` and
`*.tf.json`) and OpenTofu (`*.tofu` and `*.tofu.json`) files there. A dbt
project also gets a check for `sqlfluff-lint` and `dbt-parse` hook IDs and
suggestions for missing hooks. ZDX reads up to 1 MiB of a regular,
non-symlink `.pre-commit-config.yaml`. It matches `id:` lines, so hooks
declared in YAML flow style can appear missing. These observations never
change the Python verdict. A requested report that fails to save returns
`1` even on projects without Python.

### Quality gates

| Command | Mutates files? |
| --- | --- |
| `dev-run-all-checks` | May rewrite through configured hooks |
| `dev-run-hooks` | Yes — hooks can install environments and rewrite files. The installed project runner cannot sync implicitly. Caller arguments replace the default `--all-files` in `pre-commit run --all-files` |
| `dev-check-types` | No — runs `ty check` and/or `pyright` through private runners that take no arguments |
| `dev-run-ruff` | No — fixing, suppression and output flags are refused, project `fix` and `fix-only` settings are overridden and `RUFF_OUTPUT_FILE` is removed from its environment |
| `dev-run-ruff-format` | Yes, by design |
| `dev-run-shellcheck` | No |
| `dev-run-markdownlint` | Only with the explicit `--fix` flag |
| `dev-run-tflint` | Linting alone leaves files unchanged. `--init` may download plugins and requires explicit authorization |

`dev-run-markdownlint` passes `.config/markdownlint.yaml` explicitly when that
project-local file exists. Otherwise, Markdownlint retains its normal
configuration discovery behavior. It lints the suite's bounded Markdown
inventory in batches of at most 64 paths, never a `**/*.md` glob, so `--fix`
cannot rewrite files in `node_modules`, vendored or generated trees, nested
repositories, or the suite's own report and backup directories. Project discovery
prunes the two project-root defaults and validated custom state directories
strictly below the project. Discovery also excludes the resolved location
of a state directory reached through an alias. Writers still reject a
symlinked state path. Valid overrides outside the
project add no exclusion. Invalid unused overrides do not hide project inputs
or independently fail a gate. Discovery does not create state directories,
repair modes or write ignore files. Actual collection failures still fail the
gate. Exclusion does not establish permission to write state.

`dev-check-types` runs every type checker the project declares (`ty` or
`pyright` in its dependencies, or a regular non-symlink `pyrightconfig.json`)
and falls back to an
installed `ty` or `pyright` only when neither is declared. Each checker
resolves its backend through `_dev_python_tool_runner`.

`dev-run-all-checks` determines applicable gates before starting the first
one. Python source selects Ruff, configured type checkers, pip-audit when
`.venv` exists, and Bandit. Test discovery, pre-commit configuration,
Terraform, shell and Markdown inputs independently select pytest, hooks,
TFLint, ShellCheck and Markdownlint. A `package.json` or `Cargo.toml` alone
adds no gate.

This command starts without a separate plan or prompt. Its `mutating`
classification accounts for configured hooks that can install environments
and rewrite files. It does not run `dev-run-ruff-format`. Use it only in a
trusted checkout.

Each applicable gate gets a banner and one result line under the
[aggregate output rules](output-spec.md). ZDX captures output privately
and replays a bounded, redacted tail on failure. `--verbose` streams the
output live. The `Check Results` table lists every selected gate and the
verdict gives retry commands for the failures. With no applicable gates
ZDX reports that outcome and returns `0`.

A gate returning `130` or `143` stops later gates, marks them as not run and
passes the interruption status back to the caller. `dev-check-types` also
preserves that status. ShellCheck and Bandit stop their file batches
immediately on either status. An interrupted project file search ends its
gate the same way before a backend starts. `dev-run-all-checks` starts no gate
when its own search is interrupted.

An input-free Ruff, ShellCheck, Markdownlint, TFLint, test, or Bandit gate
returns zero with a skipped outcome. Aggregates and menu batches count those
outcomes separately from passed checks or completed tasks. An all-skipped
verdict states the skipped count. A mixed verdict states both counts. An
ordinary failure alongside a passed check marks the aggregate timer
as partial. A skipped check alone does not count as completed work.

Captured checks carry only their completed skip outcome through a private
result file in the existing Dev transaction workspace. Its ownership, private
modes, single-link regular type, frozen identity, bounded complete record and
cleanup are validated. Invalid or missing results fail an otherwise successful
check. A primary command failure, timeout or interruption keeps its status.
Capture retains its closed stdin, child isolation and redacted replay policy.

`dev-run-tflint` runs `tflint --recursive` without initializing plugins.
It applies, on its own and in `dev-run-all-checks`, when the project holds a
`.tf` or `.tf.json` file.
Plugin initialization is a separate remote-code action selected with `--init`.
ZDX discloses that effect and requires confirmation, or `--yes` in a
non-interactive shell. `--yes` (alias `-y`) without `--init` returns status
`2`. Initialization failure is returned and linting is not
reported as successful. TFLint loads only `.tf` and `.tf.json` files, so when
the project contains OpenTofu `.tofu` or `.tofu.json` files the command warns
that they are not linted. A project with only OpenTofu inputs gets that warning and the
no-Terraform no-op. The menu header lists such a project's stack as
`opentofu`, next to `terraform` when `.tf` or `.tf.json` files exist as well.

Before prompting, `--init` searches for the TFLint configuration in priority
order. The last forwarded `--config` or `-c` wins, followed by an exported
`TFLINT_CONFIG_FILE`, then `.tflint.hcl` or `.tflint.json` at the project
root, then those names under HOME, then TFLint's defaults. The chosen file
must be readable, regular and at most 1 MiB. The plan displays it as
`Configuration` and identifies the option or variable that selected it.

ZDX rechecks the selection, file identity and bytes immediately before
initialization, including with `--yes`. Any change returns `1` before a
download. It passes the reviewed path to `tflint --init --config <absolute path>`
or runs `tflint --init` when no file exists. The recursive lint retains the
caller's original arguments. With `--init`, a `--config` or `-c` lacking a
value or followed by another option returns `2` before any probe. An empty
`HOME` with no earlier selection returns `1`.

Read-only gate parsers reject backend flags known to enable source or state
rewrites, such as Ruff `--fix` and TFLint `--fix`, including the forbidden
letter inside a clustered short option such as Ruff `-eo`. Ruff reads every
word after `--` as a file name, so the screen ends there. Both Ruff commands
pass the caller's inputs on as given, including a stub, a notebook, a pruned
path or `-` for standard input. Without inputs they use the current directory
and skip a project that has no `.py` files. An option's value, as in
`--output-format concise`, and a `--` with nothing after it are not inputs;
`--stdin-filename` is, because Ruff then reads standard input. `dev-check-types`
accepts no arguments, so no caller option can reach its type checkers.

Quality gates, tests, and configured hooks are explicit local trust
boundaries. They can load project-controlled configuration or code even
when the Dev wrapper itself is classified read-only. `dev-run-hooks` can also
initialize hook environments, and `dev-run-all-checks` inherits those effects.

Bandit, ShellCheck, and Markdownlint share one NUL-safe project-file
collector. It prunes generated trees, installed-package trees
(`site-packages`, `dist-packages`, `.tox`, `.nox`), and nested repositories
before traversal, propagates discovery failure, caps each inventory at 512
files, and invokes each backend in batches of at most 64 paths. Gate
applicability probes and these inventories look up to 32 directory levels, so
an ordinary `src/` layout or a deep test tree is covered. `DEV_SCAN_DEPTH`
bounds only the stack summary in the menu header. A directory that `find` can
only report as "Permission denied" is skipped with a warning naming it, since
nothing below it can be listed, discovered, or removed. Any other discovery
error still fails closed.

### Tests

`dev-run-tests` and `dev-run-coverage` run pytest in the exact project
`.venv`. The interpreter must report that environment as `sys.prefix`.
When the caller passes pytest arguments, ZDX skips discovery and preserves
pytest status `5` if it collects no tests. With no pytest arguments, an
empty discovery or a pytest run collecting no tests is a successful no-op.
An aggregate or batch records that outcome as skipped for `dev-run-tests`.

Discovery follows pytest's precedence. Each file inspected must be readable,
regular, at most 2 MiB and free of symlinks. An unsafe file stops discovery
with status `1` even when conventional test files exist.

1. The first of `pytest.toml`, `.pytest.toml`, `pytest.ini` and `.pytest.ini`
   wins by presence. ZDX does not parse dedicated configuration files.
2. Otherwise ZDX inspects `pyproject.toml`, `tox.ini` and `setup.cfg` in order.
   With a Python 3.11+ metadata interpreter it parses each shared file through
   the first one containing a pytest section. A parsing failure stops
   discovery. The reader refuses symlinks and verifies file identity and
   completeness before and after its bounded read.
3. With no selected configuration ZDX looks for `test_*.py`, `*_test.py` and
   `conftest.py`. If shared files exist but no metadata interpreter qualifies,
   ZDX checks every shared file for safety before using this fallback. With
   no matching filenames in that case, it reports the missing interpreter
   and returns `1`.

`dev-run-coverage` accepts `--html` and `--fail-under N` or `--fail-under=N`.
The threshold must be an integer from `0` through `100` and overrides the
project's configured `fail_under`, including with `0`. After checking for
standalone help, it forwards other arguments to pytest unchanged. With
the standalone `coverage` backend, an interrupted `coverage run` (status
`130` or `143`) returns immediately without starting `coverage report` or
`coverage html`. An existing `htmlcov/` stays intact. Interrupting a report
also stops further reports and preserves the status, even after failing tests.

Tests use the exact project interpreter or an executable verified inside
`.venv`. Coverage also requires `pytest-cov` or `coverage` there. A plain
pytest run cannot count as coverage. Tests, coverage and hook execution
never consult global pytest, coverage or pre-commit executables.

### Security

`dev-run-audit` inspects installed packages. It requires `pip_audit` in the
project's `.venv` and refuses global binaries, unsynchronized dependencies,
overlays and ephemeral runners. `dev-run-bandit` checks source code and
accepts `--high-only` to select high severity and high confidence. A declared
Bandit must be available in the project environment. An undeclared Bandit
may use a global binary or opt-in `uvx`. Both commands write the tool's own
report to stdout and every ZDX message to stderr, except under
`dev-run-all-checks`, which captures the report like other tool output.

Only status `1` can mean findings. For Bandit it always does. pip-audit also
returns `1` when it cannot finish, for example without network access, so ZDX
reports both possibilities and suggests `--fix` only if the report lists
vulnerable packages. Any other failing status is reported as a failed run.

`dev-run-audit --fix` records the identity of the project directory, `.venv`,
`.venv/bin`, the `.venv/bin/python` entry and the interpreter file that entry
resolves to before it validates them. It then shows the remediation effect and
confirms before upgrading `.venv`. After the answer, and after `--yes` as
well, it compares those identities without executing anything, validates the
environment and the `pip_audit` module again, and only then runs the
remediation. A recreated, relinked or replaced project or environment, or one
that no longer qualifies, stops the command with status `1` and the error
`The project or .venv changed after authorization; refusing to continue.` An
environment whose recorded identity changed is refused before anything in it
runs. Non-interactive use requires `--fix --yes`. `--yes` (alias `-y`) without
`--fix` returns status `2`.

### Dependencies and tools

| Command | Class | What the command changes |
| --- | --- | --- |
| `dev-update-deps` | mutating | Reviews a private `pyproject.toml` candidate, asks for confirmation, backs up the original, publishes atomically and requests lock upgrades only for the changed packages before sync. |
| `dev-update-lock` | mutating | Runs `uv lock --upgrade` and `uv sync --all-groups` immediately, without a prompt or dry run. It leaves `pyproject.toml` unchanged and preserves interruption status `130` or `143`. |
| `dev-update-precommit` | remote-code | After authorization, syncs packages, validates frozen revisions, installs hook environments, publishes the configuration, reinstalls Git hooks and runs applicable file-stage hooks. |
| `dev-update-actions` | mutating | Reviews eligible workflow and composite action references, requests authorization, backs up each changed file, publishes commit pins and validates the result. See [GitHub Actions updates](#github-actions-updates). |
| `dev-update-python` | mutating | Upgrades the user-wide uv-managed CPython installation for the minor selected by the project. It leaves the project environment in place. |
| `dev-update-terraform` | read-only | Identifies tfenv or a host package manager and reports the update procedure. It never runs `tfenv install latest`. An interrupted ownership query returns `130` or `143`. |
| `dev-update-tflint` | read-only | Verifies Homebrew ownership or prints the manual verification procedure. An interrupted ownership query returns `130` or `143`. |

`dev-update-deps` accepts `--dry-run`, `--yes`, `--verbose` and at most one
distinct filter from `--major-only`, `--minor-only` and `--patch-only`.
The plan precedes the prompt. A dry run may query PyPI and write private
temporary files. It stops before changing the project. System owns host
uv maintenance through `sys-menu update-uv-system`, which is also the host
toolchain step in `dev-update-all`.

Specifier planning binds each change to an actual dependency string in
`project.dependencies`, `project.optional-dependencies`, or
`dependency-groups`. It matches normalized package names and handles several
requirements on one line, literal quotes, extras, parentheses around one
bound, and repeated declarations. Comments, descriptions, unrelated tool
settings, whitespace, and newline style are preserved. Compound constraints and
environment markers remain unchanged.
An unorderable version is skipped and an existing newer minimum is never
downgraded. The parsed candidate must match only the intended dependency
changes before publication.
At most 64 matching strings per package may be examined to bind source spans.
A package whose requirements cannot be planned, because of that excess or
because its operator or version cannot be rewritten in place (for example
through a TOML escape), stops the plan before any live project-file change:
`dev-update-deps` applies no package and `dev-update-precommit` runs no further
step. Only a failed PyPI query leaves the other packages eligible. Each changed
declaration counts as one specifier.

Terraform and TFLint inspections check the resolved active executable. APT
or Homebrew cannot claim a different binary earlier in `PATH`. A tfenv claim
requires sibling `tfenv` and `terraform` launchers, regardless of `TFENV_ROOT`.
The active Homebrew owns a binary below its prefix. A second installation,
such as Intel `/usr/local` alongside Apple Silicon `/opt/homebrew`, must own
the binary in its `Cellar` and have its own `bin/brew`. ZDX reports the second
installation's `<prefix>/bin/brew upgrade <formula>` without running it.
`sys-menu update-brew` drives only the brew on `PATH`.

### GitHub Actions updates

`dev-update-actions [--dry-run] [--yes] [--major]` updates the GitHub Actions
that the project's CI uses. It requires Git and the
[metadata interpreter](#metadata-interpreter), which fingerprints, parses, and
rewrites the files. The `gh` client is optional. ZDX never executes code from an action
repository, and its `--help` and invalid-argument paths make no network call.

**Scope.** The direct command accepts a composite-only project.
`dev-update-all` includes this step only if `.github/workflows` exists.
ZDX reads every `*.yml` and
`*.yaml` directly below `.github/workflows`, whatever its name, and every
`action.yml` or `action.yaml` below `.github/actions`, at any depth. Globs
include dot files but never follow a symbolic link. A symlinked or
non-directory `.github`, `.github/workflows`, or `.github/actions` is refused.
At most 256 files of up to 1 MiB each are read, as bytes, through a no-follow
descriptor. Without either directory the command reports `skipped` and returns
`0` before any probe.

**Parsing.** A line-based parser tracks workflow jobs and steps and composite
`runs.steps` containers. It recognizes their `uses:` keys, including `- uses:`,
single or double quoted keys and values, and trailing comments. Simple block-container
anchor declarations retain their context without expanding aliases. Nested
input/environment values remain data, and block scalars such as `run: |` are
skipped. Scalar list items and unsupported mapping values keep their indented
content out of the reference inventory. A leading UTF-8 byte-order mark is
preserved. The parser handles block syntax within these limits and leaves
schema validation and alias, tag or flow resolution outside its scope. The value
determines how ZDX handles each reference.

| Value | Treatment |
| --- | --- |
| `owner/repo[/path]@ref`, including reusable workflows such as `owner/repo/.github/workflows/x.yml@ref` | Queried and planned |
| `./…` (a local action or reusable workflow) | Skipped as `local action` |
| `docker://…` | Skipped as `Docker image` |
| Anything else, such as a value that fails the patterns below | Skipped as `invalid reference; not queried` |

Every parsed value is data. The owner must match
`^[A-Za-z0-9][A-Za-z0-9-]{0,38}$`, the repository `^[A-Za-z0-9._-]{1,100}$`
(not `.` or `..`), each path segment `^[A-Za-z0-9._-]{1,100}$` (not `.` or
`..`) in a path of at most 255 characters, and the ref
`^[A-Za-z0-9][A-Za-z0-9._/-]{0,254}$`
without `..`, `//`, `@{`, `/.`, or a trailing `/`, `.`, or `.lock`. The
parser checks these patterns and the shell checks them again before a value
reaches a URL, a `git` argument, or a `gh api` path. An invalid reference is
listed in the plan, never queried or rewritten, and does not change the exit
status.

**Current version.** A pinned reference has 40 hexadecimal digits, in either
letter case. ZDX reads its version from a trailing comment such as `# v4.2.2`,
`# 4.2.2`, or `# tag=v4.2.2`, and that tag's commit (or its tag object, for an
annotated tag) must equal the pinned SHA. Without such an exact version, the
SHA is identified by the highest stable tag that points to it. A comment such
as `# v4` or `# v4.2` names a tag that usually moves on after the pin, so the
SHA need not equal its current target. It is a mismatch only when the version
it identifies contradicts the comment, such as `v4.0.0` beside `# v5`. A
mismatched SHA, a comment that names no tag, an unidentifiable SHA, an
abbreviated SHA, and a prerelease ref such as `@v5.1.0-rc.1` are skipped with
that reason rather than guessed or downgraded. For an unpinned reference, a
version-shaped ref (`v4`, `v4.2`, `v4.2.2`, `4.2.2`) is the current version
and its major, and anything else, such as `main`, is a branch with no current
version.

**Latest version.** For each distinct `owner/repo` (compared without case),
the command runs `git ls-remote --tags -- https://github.com/<owner>/<repo>`.
It needs no token for a public repository. Queries run eight at a time and are
bounded by the core timeout service (`_dev_run_with_timeout`, a fallback that
delegates to `_zdx_run_with_timeout`) with `DEV_ACTIONS_TIMEOUT`, Git's HTTP
low-speed limit, and a 16 MiB listing limit. They run with
`GIT_TERMINAL_PROMPT=0`, an empty `GIT_ASKPASS`, `-c credential.helper=`,
`-c core.askPass=`, `-c http.extraHeader=`, and
`-c protocol.allow=never -c protocol.https.allow=always`, so no credential
helper or prompt runs and no transport other than HTTPS is allowed. The
configuration isolation in [Remote-code policy](#remote-code-policy) keeps a
caller's `url.<base>.insteadOf` rule from being read at all.
Only stable `vX.Y.Z` or `X.Y.Z` tags count. ZDX ignores prereleases such as
`v5.1.0-rc.1` and non-version tags. It resolves annotated tags to the commit
in `refs/tags/<tag>^{}`.

**Selection.** ZDX chooses the newest eligible stable release at least as new
as the version in use. For versioned references it stays in the current
major and notes any newer major, for example `v5.1.0 needs --major`.
`--major` permits those updates and marks them `major`. A branch has no
current major and can move to the newest eligible stable release. ZDX skips
an unpinned `@v6` with no matching release as `no stable release matches v6`.

**Cooldown.** When `gh` is installed and `gh auth status --hostname
github.com` succeeds, a candidate newer than the version in use is held back
while it is younger than `DEV_ACTIONS_COOLDOWN_DAYS` (default `7`, an integer
from `0` through `90`, with `0` disabling the check). Its age is the GitHub release's
`published_at`, or, without a release, its tag commit's committer date, read by
a bounded `gh api --hostname github.com` call whose result must be a plain
integer. The next older eligible release is then considered and the plan
names the held-back one. A version already in use, such as the release a
moving `@v4` tag points to, needs no check. Without `gh`, or when it is not
authenticated, the command says once that release ages were not checked and
proceeds. If authenticated `gh` cannot read a required age, ZDX leaves that reference
unchanged and returns `1`. Only a 404 answer means that a tag has no release.
After a timeout, another error, or a malformed date the age stays unread,
because a commit can be much older than its release.

**Pinning.** Every updated reference becomes
`owner/repo[/path]@<40-hex commit SHA> # <tag>`, where the tag is the release
name (`vX.Y.Z` or `X.Y.Z`). ZDX updates the value and its version comment while preserving
indentation, the `-` marker, quotes, spacing, the rest of the comment, line
endings (LF or CRLF) and every other byte of the file. A
comment that starts with a version has that version replaced. Another comment
is kept after the new version, as in `# v4.3.0 # reviewed`. An unpinned
reference that has an equal or newer release is pinned to that release's
commit with kind `pin` (or `major` across a major). A pinned reference changes
as `patch`, `minor`, or `major`. A reference already at the newest allowed
release is current.

**Plan and authorization.** The rewritten files are built in a private update
workspace before anything is shown, and each edited line is parsed again to
prove its new value. The plan is a numbered
`# · Action · Current · New · Kind · Files` table with one row per distinct
change, followed by notes for held-back or newer-major releases, an
`Action · Current · Result · Detail` table for references that are skipped,
failed, or current with a note, and a count of current references.

- A dry run stops after reporting `Dry run: N action references planned; nothing was changed.`
- With eligible changes, ZDX asks `Update N action references?`. Declining
  prints `Cancelled: nothing was changed.` and returns `0`. Proceeding
  without a terminal requires `--yes`.
- When everything is current, ZDX reports `current`.

**Transaction.** After authorization the command revalidates the project
directory, the workspace, the private originals and candidates, and the live
files against their planning fingerprints. It backs up each file it will
change into `DEV_BACKUP_DIR` (see [Persisted state](#persisted-state)),
publishes each candidate through the same compare-and-swap atomic
publication as `pyproject.toml`, keeping the live file's mode, and prints one
result line per file. If a publication fails or the run is interrupted, every
file already published is restored from its private original through the same
publication. That includes a file that was renamed into place but could not be
read back or did not match its candidate. ZDX reports this as
`Could not verify <file> after its publication.`, and the rollback restores it
or reports that it could not. A file changed by another process meanwhile is
never overwritten, and its backup is named instead.

**Validation.** When installed, `actionlint` runs on the changed workflow
files (it does not lint composite action metadata) and `zizmor --offline` on
every changed file, each bounded to 300 seconds. Each runs once on the
original files before publication and once on the published files, captured
and replayed only on failure. A validator that passed before and fails after
rolls every file back and returns `1`. A validator that already failed on the
original files cannot distinguish new findings from old ones. In that case
ZDX keeps the update, shows the findings and returns `1`, as for a finding after
`dev-update-precommit`. A missing validator is reported as skipped.

**Failures.** A failed tag query or unreadable release age fails only the
references of that action. ZDX marks them `failed` and leaves them unchanged
while applying changes for other actions. The command returns `1` with
`completed with partial failures: F of T action references failed.` and the
retry command. After a batch in which a query timed out, later repositories
are not queried and are reported as `not queried after a github.com timeout`,
so an unreachable network costs one deadline rather than one per action. An
interrupted tag query, age lookup, or validator stops the command, restores
published files, and preserves `130` or `143` even if the shell received no
signal.

### Destructive maintenance

| Command | Cleanup scope | `--keep-build` |
| --- | --- | --- |
| `dev-clean-py` | Python caches, build products and dbt output | Yes |
| `dev-clean-terraform` | Terraform caches, plans, crash logs and state backups | No |
| `dev-clean-junk` | Windows and macOS metadata, including nested worktrees | No |
| `dev-clean-all` | One plan combining Python, dbt, Terraform, root Cargo output and OS junk | Yes |
| `dev-update-all` | Runs `dev-clean-all` as its cleanup step | No |

All support `--dry-run`, `-y` or `--yes`, and standalone `-h` or `--help`.
Each invocation computes a fresh plan. A dry run grants no authorization for
a subsequent cleanup. In particular, the junk scan can select tracked files
inside nested worktrees. Removing `.terraform/` or a dbt project's root
`dbt_packages/` can remove Git clones inside those caches. Check the clones
for local changes before confirming. The
[cleanup safety model](#safety-model-for-cleanup) describes the shared
protections and scope exceptions.

### Aggregate output

`dev-update-all [--dry-run] [-y|--yes] [-v|--verbose] [-h|--help]` follows
[`output-spec.md`](output-spec.md). Its plan is a numbered `# · Step · Action`
table of the steps that will start. An inapplicable step is listed without a
number as `⊘ not applicable (<reason>)` and a blocked one as
`✘ blocked (<reason>)`. Each step prints a banner and one result line. A
child's own heading and the policy notes that the plan already states appear
only with `--verbose`, which also streams captured tool output. The summary displays
the evidence each child collected.

| Step | Result |
| --- | --- |
| Host toolchain | The System owner's uv result, such as `current: 0.12.22`, or `skipped` for a uv from another installer |
| Dependency specifiers | `updated` lists the changed specifiers. A preview reports `planned` with the count. `current` means all versions were compared or explicitly states how many packages were skipped. A query failure yields `failed`. |
| Lockfile refresh | A `Package · Previous · Locked` table shows changed versions. `current` requires a comparison. If either reading failed, `done: locked versions not compared` confirms only that uv completed both commands. |
| Pre-commit hooks | The `Hook repository · Revision · Result · Detail` table distinguishes `current` and `updated` revisions from skipped revisions kept after rejecting a proposal. |
| GitHub Actions | `updated` includes the count and first changes. Other results include `current`, `failed` with the affected references and `skipped` for an absent `.github/workflows`. |
| Terraform and TFLint ownership | `delegated` identifies the owner and the suggested command, including a second Homebrew prefix where applicable. Manual Terraform is skipped and unverified TFLint is blocked. |
| Project cleanup | `current: nothing to clean`, `planned` in a dry run, `done` with the removed count, or `skipped` when cancelled |

ZDX captures output from `uv lock`, `uv sync` and pre-commit autoupdate,
validation and installation privately and replays it only on failure. The
hook run stays visible so the user can see project findings. `dev-menu --multi`
shows a banner and result for each task, a `Task Summary` table and a verdict.
An interruption stops the batch. Other failures allow later tasks to run.

## Update transactions and aggregate authorization

`dev-update-all` freezes its applicable scope once, shows that aggregate
maintenance plan, and requests authorization before any mutating child
starts. Its pre-commit row discloses dynamic upstream package builds, hook
installation/execution and possible file rewrites. The configuration path and
SHA-256 appear before consent. A fingerprint of the file identity and content
binds that authorization. The child rejects a changed configuration before its
first mutation even with `--yes`, requiring a new invocation. An unsafe or
unavailable configuration fingerprint blocks that step while independent
steps remain eligible. The table shows how ZDX selects and runs each step.

| Step | Runs when | Child command |
| --- | --- | --- |
| Host toolchain | always | `sys-menu update-uv-system` |
| Dependency specifiers | `pyproject.toml` exists | `dev-update-deps --yes` |
| Lockfile refresh | `uv.lock` exists | `dev-update-lock` |
| Pre-commit hooks | `pyproject.toml` and `.pre-commit-config.yaml` exist | `dev-update-precommit --yes` |
| GitHub Actions | `.github/workflows` exists | `dev-update-actions --yes` |
| Terraform ownership | `terraform` is installed | `dev-update-terraform` |
| TFLint ownership | `tflint` is installed | `dev-update-tflint` |
| Project cleanup | always | `dev-clean-all [--yes]` |

A step that returns `130` or `143` stops the aggregate. Every later step is
listed as not run and the command preserves that status. The same rule applies
to an interrupted metadata or PyPI probe before authorization. An HTTP 200
response from a failed transfer cannot authorize work. An interrupted PyPI
download or parser stops the query without a retry or a new cache entry.
An interrupted `dev-update-deps` leaves `pyproject.toml` untouched before
publication. During publication or lock, the updater attempts the same
rollback as for a failed lock. An interrupted sync leaves the published
metadata and lockfile in place. Both `dev-update-deps` and `dev-update-lock`
preserve `130` or `143` from `uv lock` or `uv sync` even if the shell received
no signal. `dev-update-lock` also prints `Lock interrupted.` or
`Sync interrupted.`.

A step whose project files are absent is listed as not applicable in the plan
and as skipped in the final summary. It never counts as a failure. In a real
run with `pyproject.toml`, one PyPI reachability probe runs before the prompt
and its result is reused only within that aggregate invocation. A failure
blocks the direct dependency-specifier queries and counts that step as failed.
Lockfile and pre-commit work can continue because uv may use another index
or cached packages and Git remotes are independent of public PyPI. Pre-commit skips its package-specifier query when PyPI is
unreachable, retains that failure in its final result, and continues the
remaining stages. The plan displays this distinction before authorization.
A decline returns `0` without starting a toolchain, project-file, hook,
ownership inspection, or cleanup step. Interactive cleanup computes and shows
its exact target set later, then requests its own confirmation immediately
before removal. No second prompt is needed when that set is empty. `--yes`
explicitly authorizes both the aggregate and child prompts without bypassing
planning, identity checks, or validation. Like the dependency step, the
GitHub Actions step runs with `--yes` under the aggregate authorization. It
still shows its exact plan, backs up, validates, and rolls back. Its workflow
files are independent of the Python metadata, so no dependency outcome blocks
it. `--dry-run` invokes only the `dev-update-deps --dry-run`,
`dev-update-precommit --dry-run`, `dev-update-actions --dry-run`, and
`dev-clean-all --dry-run` previews, skipping the dependency preview without
`pyproject.toml`, the hook preview without both project files, and the actions
preview without `.github/workflows`. Those previews can contact upstream
services and create private plans. They do not share the real run's initial
PyPI reachability check. Hook execution receives `--yes` only after aggregate
authorization and still revalidates its exact configuration.

The aggregate continues after independent failures. The `Maintenance Summary`
lists result, elapsed time and details for every step, including blocked,
skipped and unstarted work. Failed steps include a cause and a direct retry
command. The host toolchain uses `sys-menu update-uv-system` and other steps
use `dev-menu`. A retry preserves preview mode or asks for authorization
again. A failure or blocked step returns `1`. If another planned step did not
fail, the timer reports a partial failure. Inapplicable steps do not count.

The dependency updater reports `_DEV_UPDATE_DEPS_OUTCOME` as `unchanged`,
`restored`, `inconsistent`, `locked` or `applied`. A failed lock or
unverified publication followed by a failed rollback leaves inconsistent
metadata. That outcome blocks the pre-commit update unless a later lockfile
refresh succeeds. Unchanged or restored files allow independent work to
continue. External tools own their package, runtime and hook effects.

The following rules govern the project files ZDX publishes.

1. Dependency updates are constructed in an invocation-owned private workspace.
   The completed plan and live `pyproject.toml` identities are fingerprinted
   before authorization. A unified diff compares the exact bounded private
   original and candidate snapshots before confirmation and in dry-run mode,
   including outside Git. It never consults the index, an external diff driver
   or a pager. Potential credential-bearing lines are visibly withheld using
   conservative credential markers and URL userinfo/query/fragment checks.
   The package summary and unchanged snapshot fingerprints remain authoritative.
   Legitimate matching text can be withheld too.
2. After authorization, the command creates and validates the exact
   invocation-owned backup before publishing the planned file atomically.
   The publication checks the staging file's identity immediately before
   the rename. It then compares the destination with the full staged
   fingerprint, including device and inode. A replacement by an editor
   fails this check even if its bytes and mode are identical. If the file
   cannot be verified, the updater attempts the rollback in item 3 against
   the staged identity. It reports
   `publication unverified; pyproject.toml restored` or
   `publication unverified; pyproject.toml rollback failed`.
   If `mv` exits with `130` or `143`, the updater checks whether the rename
   took effect. It restores a published file, skips the lock and sync, and
   preserves the interruption status in either case.
3. After a lock failure, ZDX tries to restore the exact backup and original mode.
   The restore receives the fingerprints that the invocation recorded for the
   file it published and for its backup. It compares both files with them
   when it starts and again immediately before the replacement, so a save
   made by another program after the publication is refused and never
   overwritten. When a concurrent update of the same project has pruned the
   invocation backup, which a small `DEV_BACKUP_RETENTION` allows,
   the updater restores from its private original snapshot through the
   same compare-and-swap publication and says so. A backup that still exists
   but changed is refused. If that rollback fails and the backup is gone or
   changed, the updater keeps its private workspace and prints the path
   of the retained original. A failed or unverifiable rollback remains
   visible and never produces a success message. A later sync failure leaves
   the published metadata and lockfile in place and reports that the
   environment may be partial. Rolling back only one of those three objects
   would create a different inconsistency.
4. `dev-update-precommit [--yes] [--dry-run]` accepts `-y` as the `--yes`
   alias. It shows configuration/project SHA256 facts, dynamic upstream scope,
   fixed backend arguments and the build/install/run effects before asking
   for an explicit trust decision. A decline returns `0`. Nonterminal use
   without `--yes` refuses before a backup, publication, lock, sync, new hook
   installation or hook run. `--yes` skips only the prompt. The live project,
   configuration, private plans and workspace are revalidated after consent.
   Specifier changes follow the same plan, private original-to-plan
   diff, backup, publication verification and rollback sequence. An
   unverified publication triggers recovery before any lock or sync. If the
   shell receives INT or TERM or the lock returns `130` or `143`, ZDX restores
   the original file and mode, retains the interruption status and stops
   later stages. It reports any recovery failure. Other interruptions stop later work
   while preserving their documented external-tool effects. Existing live
   configuration checks still retain the original snapshot when a concurrent
   edit is observed, including interrupted validation or installation.
   Hook revisions are autoupdated with
   `--freeze` in a separate private candidate. An ordinary non-zero autoupdate
   result may still leave usable proposals, such as when one repository has
   incompatible hooks. These changes proceed through the complete guard and
   environment installation. A Git transport failure can abort upstream
   before it writes a candidate, so partial recovery is not guaranteed for
   every repository failure.
   Interrupted autoupdate statuses `130` and `143` abort publication.
   The guard permits changes only
   to revision lines, requires changed targets to be immutable Git object IDs,
   and retains an existing immutable revision when the proposed tag is older,
   incomparable, or moved to another object. Autoupdate proposes the ID of an
   annotated tag itself. When only that ID differs, ZDX reads the proposed tag
   from the hook repository, within `DEV_PYPI_TIMEOUT` and 4 KiB of output, and
   reports a revision pinned to its commit as `current`.
   An initial mutable non-version
   reference can be frozen only when its exact original label appears in the
   frozen provenance comment. A version comment beside a branch or tag is no
   evidence of its version. Before atomic publication, the command validates
   the candidate and installs every planned hook environment (including hooks
   assigned only to `commit-msg` or `pre-push`). After publication and Git
   hook installation, it runs every applicable file-stage hook against all
   files with the published configuration and reports the result. Hook
   findings return status `1` without discarding the published revisions. An incomplete autoupdate or package query also
   returns `1` and prints a retry command without discarding validated updates.
   A lint finding or a fixer rewrite is not
   evidence that the frozen revision is unsafe, and refusing publication would
   leave the repository on stale hooks indefinitely. If the live configuration
   changes during the external update, ZDX refuses to overwrite it and retains
   the original snapshot for manual comparison. It cannot safely distinguish a
   tool write from a concurrent user or editor write.

Both `dev-update-deps` and `dev-update-precommit` attempt exact recovery of
a ZDX-published `pyproject.toml` when verification fails or the lock step
fails or is interrupted. Hook configuration publication is compare-and-swap
atomic. A live file changed by another actor is never automatically replaced
or rolled back.
`uv.lock`, the active environment, installed tools, and hook-managed files
remain external-tool effects. Their owners may have changed them before
returning a failure.

Picker captures, update workspaces and PyPI caches validate the canonical
ancestor chain, including on revalidation. Ancestors must belong to the
current user or root. An ancestor that [other users can
write](development.md#write-access) must be root-owned and sticky.
Parallel workers use their actual process IDs to distinguish cleanup paths,
check for an absent quarantine destination and verify the inode after moving
it. A competing process under the same user ID can still race the final
pathname operation.

Temporary update workspaces freeze the configured temporary root and workspace
identities. Cleanup first moves the proven workspace inode to an unpredictable
quarantine name, revalidates it, and only then removes it. A changed root or
workspace is retained for manual recovery instead of recursively removed.
`dev-update-deps` checks `TMPDIR` before its own Python and PyPI probes.
This lets it report an unsafe directory even when the Zsh watchdog needs
temporary storage for the interpreter probe. Each workspace creation checks
`TMPDIR` afresh and resolves only trusted aliases, such as macOS `/var/folders`
and `/tmp` (see the [temporary-root rule](development.md#temporary-resources-and-background-processes)).
All later identity checks for that workspace use the canonical root.
A user-owned root must be writable by its owner alone. A shared root
must be owned by root, world-writable and protected by the sticky bit.
A sticky bit alone cannot make a user-owned shared directory safe.
[PyPI query caches](#pypi-query-cache) use the same rule.

### Python runtime upgrades

`dev-update-python` reads `.venv/pyvenv.cfg` through one descriptor per
observation. It requires a regular, owner-controlled file with one hard link,
of at most 64 KiB, that no other user can write. The environment must
explicitly record `implementation = CPython`. A file created by
`python -m venv` can lack this field. The command explains the missing
metadata and suggests an environment created with uv or virtualenv.

The `version_info` and `version` fields must agree on the `X.Y.Z` release.
A release level is compared only where both fields record one. The pair
`3.14.9.final.0` and `3.14.9` from virtualenv and a single uv field
`3.14.9` identify the same version. `3.15.0rc2` and `3.15.0.candidate.2`
also agree. Conflicting releases or release levels stop planning.

The project must contain `pyproject.toml` and `uv.lock`. If either disappears
before its fingerprint is captured, even a dry run returns `1`. A single
minor-version pin in `.python-version` or `.python-versions` must agree
with the environment. Without a pin the environment's own minor is selected.
An exact pin, multiple pins or a conflict stops the command before mutation.

The plan shows one user-wide `uv python install --upgrade X.Y` operation.
`--dry-run` reports `planned` and stops before invoking uv. A decline returns
`0`. A non-interactive upgrade requires `--yes`. The command revalidates the
project and environment identities, exact metadata bytes, both project
files and version selection after confirmation. It preserves uv's status,
including `130` and `143`, and never runs the project interpreter, stages a
virtual environment or swaps it into place.

After uv succeeds, the command verifies the same project and environment and
reads the recorded CPython release again. An unchanged release yields
`current`. A change within the reviewed minor yields `updated` with both
versions. These outcomes describe the project metadata. A user-wide install
can leave that metadata unchanged. Missing, conflicting or unsafe metadata or
a different minor fails verification. The result is available to an enclosing
step. `dev-update-all` delegates host uv maintenance to System and does not
include the separate Python runtime upgrade.

### Network observations

The PyPI reachability probe uses a bounded HTTPS `HEAD` request. It
distinguishes non-200 HTTP responses, DNS failures, refused or unreachable
connections, connection timeouts and stalls after TCP connected. A stalled
TLS or HTTP exchange can indicate large packets dropped by a VPN or tunnel.
The diagnostic suggests checking the `eth0` MTU on WSL2 or the Windows
VPN adapter on WSL1. Other systems get a don't-fragment ping example,
`ping -c1 -M do -s 1364` on Linux or `ping -D -s 1364 -c1` on macOS.
DNS failures point to `/etc/resolv.conf` on Linux and WSL or `scutil --dns`
on macOS.

`dev-update-precommit` uses this probe only
to decide whether its public-PyPI specifier query can run. Its Git children
receive invocation-local `GIT_HTTP_LOW_SPEED_LIMIT=1` and
`GIT_HTTP_LOW_SPEED_TIME=DEV_PYPI_TIMEOUT`, allowing Git to abort stalled HTTP
transfers through its [native low-speed controls](https://git-scm.com/docs/git-config#Documentation/git-config.txt-httplowSpeedLimit).
This is an HTTP stall limit, not a total operation deadline. SSH transports,
package-manager transactions, and hooks retain their own timeout policies.
ZDX does not kill an in-progress mutating transaction to enforce this limit.

Dependency and pre-commit update parsers require Python 3.11+ with `tomllib`.
See [Metadata interpreter](#metadata-interpreter).
After synchronization, pre-commit autoupdate, candidate validation, hook
execution, and installation run only through the exact project environment.
Test, coverage, and normal hook runs use the same provenance boundary and
never invoke `uv run`, so a missing project backend cannot fall through to
`PATH`. The `dev-update-all` host toolchain step calls
`sys-menu update-uv-system` through `_dev_delegate_sys`. That wrapper uses
the [core delegation helper](output-spec.md#private-delegation) when loaded
and calls the System route directly in standalone mode. The step never
probes or changes an ambient Python or `pip`, including an externally managed
PEP 668 installation. The System owner reports its uv result into the step and
records its own telemetry, so the step adds no Developer timing record.

## Safety model for cleanup

Every `dev-clean-*` command implements the destructive sequence from
the [engineering contract](development.md) through the following steps.

1. **Freeze and validate the root.** `_dev_scan_root` refuses `/`, the
   user's home directory and its ancestors before any target is calculated. The
   final component of the root path must not be a symlink. Its resolved
   path, device, inode and type are captured and
   matched against the open working-directory anchor.
2. **Compute the exact target set without mutating.** Discovery uses bounded,
   NUL-delimited `find` records, so filenames containing spaces or newlines stay
   data. It does not follow links and prunes `.git`, `*.git`, `.venv`,
   `node_modules`, `vendor`, `vendored`, installed-package trees
   (`site-packages`, `dist-packages`, `.tox`, `.nox`) of any virtual
   environment. Artifact categories also prune nested repository roots
   discovered from `.git` file or directory markers, and the plan leaves out
   what lies inside a bare repository with any other name, which has no marker.
   When the root itself belongs to a repository's own data, as `.git` and a bare
   repository do, ZDX warns and plans only OS junk, because a branch or tag
   there can have the name of an artifact, such as `build`.
   The OS junk scan visits both at any depth, including in `dev-clean-all` and the cleanup
   step of `dev-update-all`. A directory target that contains such a nested
   repository is skipped with a warning, except `.terraform/` and the dbt
   category's root `dbt_packages/`, whose module and package caches
   legitimately hold the Git clones that `terraform init` and `dbt deps`
   recreate. An unreadable directory is skipped
   with a warning rather than aborting discovery. Each discovery stream and nested
   repository-marker inventory stops at one beyond the configured target limit
   instead of materializing unbounded output. Associative first-seen
   deduplication preserves deterministic plan order. Each cleanup category is
   also capped after combining its bounded streams. Each `find` has a
   15-second deadline. An interruption during discovery, including a dbt
   DuckDB check, returns `130` or `143` before confirmation or removal.
   Every directory candidate additionally receives a complete protected-data
   scan without those discovery prunes or the target-discovery depth bound.
   It recognizes `.git` markers and bare repositories through `HEAD`,
   `objects/` and `refs/`, including inside generated/vendor trees. A fixed
   15-second deadline, marker limit and complete NUL records bound this scan.
   Incomplete, unreadable or timed-out observations retain the whole candidate.
   Every candidate is then checked against the suite's own state and the
   protected file names. A candidate that is the configured `DEV_BACKUP_DIR`
   or `DEV_REPORT_DIR`, lies inside one, or contains one is skipped with a
   warning that names the variable. A state directory is recognized by its
   configured path below the frozen root, whether or not it exists yet, and,
   once it exists, by its device and inode and those of its parent
   directories up to the root, so another spelling of the same directory,
   such as a symlinked path, is covered too. A file candidate named
   `*.duckdb*` or `duckdb_temp*` is skipped with a warning. A state directory
   that cannot be inspected stops the command with status `1` before a plan is
   shown. So does one that cannot be looked up because a directory on its path,
   or on the path of a link to it, denies access.
3. **Freeze each target.** Every candidate becomes a literal path relative to
   the original working-directory anchor plus its device, inode, and type.
   The device and inode of every directory between that anchor and a nested
   target are frozen with it. Each must be a real directory, so a target
   below a symlinked or replaced directory fails the plan with status `1`. The
   workflow never recanonicalizes that relative target through a movable root.
   If the combined plan exceeds `DEV_CLEAN_MAX_TARGETS` unique targets, cleanup
   fails closed before displaying, confirming, or mutating.
4. **Show the plan.** An empty plan prints a single no-op line and returns
   `0` without prompting. Every target in a nonempty frozen plan appears in a
   numbered Type/Target table, with one Project fact. HOME abbreviation and
   quoting affect display only. Mutation uses the original relative records.
5. **Stop for `--dry-run`.** No confirmation is requested. The verdict is
   `Dry run: N targets planned; nothing was removed.`, with counted nouns.
6. **Confirm immediately before execution.** Confirmation runs in the current
   shell. A decline prints `Cancelled: nothing was removed.`, returns `0` and
   removes nothing. When no terminal is attached and `--yes` was not passed,
   the command **fails closed** with status `1`.
7. **Revalidate the root after authorization.** A renamed, replaced, or
   symlinked root stops execution before the first removal.
8. **Revalidate and report per target.** Before each relative `rm`, ZDX
   rechecks the target, each intervening directory and the frozen root.
   It checks the root again after removal. Moving, replacing or symlinking
   a parent, or making it unsearchable, blocks targets below it. A missing
   target counts as already absent only below unchanged parents or after this
   plan removed one of them. A failed root check after a removal
   still reports the observed effect.
   The directory scan and target identity check repeat before removal.
   Newly discovered DuckDB data blocks deletion. A new repository also
   blocks it except in the two generated clone caches described above. A
   repository that appears in a directory above a target blocks that target,
   except OS junk. dbt and Cargo output is blocked once its project marker is
   gone. ZDX rechecks protected filenames and current state paths. A blocked
   target includes the reason. AppleDouble files must retain their signature
   on the reviewed device and inode.
   An interrupted contents scan or `rm` returning `130` or `143` stops
   cleanup. ZDX marks the target `interrupted` with detail `status N`, lists
   later targets as `not run`, prints `Cleanup interrupted (status N): M targets removed.`
   and returns that status.
   Each planned target gets one result in the original order, including
   completed, already absent, failed, blocked, interrupted and unstarted
   work. Partial failures return `1`. The summary distinguishes success,
   failure and partial failure. Only completed targets count toward a
   partial-success timer.

`--yes` bypasses only the prompt. It never bypasses root validation, scope
proof, or the plan. User-derived confirmation text is visibly escaped before
fzf or the terminal fallback renders it, so control characters in a path cannot
reshape the authorization UI.

### Deliberate scope decisions

- `build/`, `dist/`, and Cargo `target/` are removed **only at the project
  root**. Nested directories with those names usually belong to vendored
  sources. Cargo `target/` participates only in `dev-clean-all`, and only when
  a root `Cargo.toml` or Cargo's `target/CACHEDIR.TAG` proves it is Cargo
  output.
- Python cleanup selects `__pycache__/`, `.pytest_cache/`, `.mypy_cache/`,
  `.ruff_cache/`, `*.egg-info/`, and `.ipynb_checkpoints/` directories and
  `*.pyc` and `*.pyo` files within `DEV_CLEAN_DEPTH`, plus root `.coverage`,
  `.coverage.*`, and `htmlcov/`. ZDX keeps `.hypothesis/` because its example
  database reproduces test failures.
- Terraform cleanup selects `.terraform/` directories and `*.tfplan`,
  `crash.log`, `crash.*.log`, and `*.tfstate.backup` files within the same
  depth. `dev-clean-terraform` has no build output and rejects `--keep-build`
  with status `2`.
- The dbt category applies only when a regular, non-symlinked
  `dbt_project.yml` exists at the project root. It plans root `target/`,
  root `dbt_packages/`, and `logs/dbt.log` with its rotated
  `logs/dbt.log.*` copies. The rest of `logs/` belongs to other tools and is
  kept, as is a `logs/` that is itself a repository. A dbt directory that
  contains DuckDB data, any entry named `*.duckdb*` (database, WAL, or
  `<database>.tmp` directory) or `duckdb_temp*`, is skipped with a warning,
  and every pattern protects the database and its WAL.
  This protection applies to every directory category, including Cargo and
  generated clone caches. Repository exceptions never exempt DuckDB data.
  For any file pattern, a file named `*.duckdb*` or
  `duckdb_temp*`, such as a root `.coverage.analytics.duckdb` that matches
  `.coverage.*`, is skipped with a warning at discovery and refused again
  immediately before removal.
- The configured `DEV_BACKUP_DIR` and `DEV_REPORT_DIR` are never cleanup
  output, whatever they are named and wherever below the project they are
  configured. A target that is one of them, lies inside one, or contains one
  is skipped with a warning. Setting `DEV_BACKUP_DIR=build/recovery`
  protects root `build/` even before the
  first backup creates the directory. Only the currently configured locations
  are protected, and a state directory outside the project needs no
  protection.
- `--keep-build` preserves root `build/`, `dist/`, and `target/`, including
  their contents, by pruning them during discovery. Root
  `target/` is Cargo output in `dev-clean-all` and dbt output in both
  `dev-clean-py` and `dev-clean-all`. The dbt `manifest.json` there supports
  state comparison (`--defer`).
- ZDX keeps `.terraform.lock.hcl` because it pins provider versions and
  belongs in version control.
- `dev-clean-junk [--dry-run] [-y|--yes] [-h|--help]` selects regular
  files only. It matches `.DS_Store` and `*:Zone.Identifier` literally by
  case, including WSL sidecars such as `report.pdf:Zone.Identifier`. The
  colon is required. It matches `Thumbs.db`, `ehthumbs.db`,
  `ehthumbs_vista.db` and `desktop.ini` in any letter case. A `._*` file
  qualifies only when its first four bytes are the AppleDouble signature
  `00 05 16 07`. An unreadable, short or unrelated `._*` file is silently
  kept. Directories and symlinks with these names never qualify.
  Before reading a signature, the scanner rechecks the name, excluded
  directories and path against the original scope. An incomplete or
  out-of-scope discovery record aborts the entire plan.
  The scan ignores `DEV_CLEAN_DEPTH` and can include Git-tracked files in
  nested projects. The dependency and Git metadata exclusions, target
  limit, deadline, state and DuckDB protections still apply. Review
  `dev-clean-junk --dry-run` first. The standalone command rejects
  `--keep-build` with status `2`. In `dev-clean-all`, a directory already
  scheduled for removal covers the junk inside it without a second entry
  or a second charge against the target limit. `--keep-build` also keeps
  junk in the preserved root build directories.
- Stale Terraform artifacts remain discoverable even when no `.tf` source file
  survives in the project.
- Discovery uses `find` exclusively. Target discovery retains its exclusions.
  The separate complete protected-data check narrows the displayed plan and
  is repeated before deletion.

## Remote-code policy

Downloading and executing code is treated as a distinct risk class.

**Pre-commit maintenance requires trust before new code executes.** Its
`--dry-run` passively validates the installed metadata interpreter and project
runner before any capability, environment, module or script qualification.
It freezes the invocation link, resolved executable, trusted ancestor identities,
owners, writable modes and bytes, and rechecks them before each later use.
A legitimate `.venv/bin/python` link retains its invocation path so
`sys.prefix` still identifies the project. Fingerprinting needs a validated
`sha256sum` or `shasum`. An absent or unverifiable input stops the preview.

The installed runner executes `autoupdate --freeze` against a private
candidate with a private mode-`700` `PRE_COMMIT_HOME`. This can query upstream
Git repositories. The preview skips `uv run`, lock, sync, new builds, hook
installation, publication, persistent backups and hook execution. It never
installs a missing runner. Interpreter discovery can use an installed uv
with `python find --system --no-project --no-python-downloads --offline '>=3.11'`.
When Apple's Command Line Tools placeholder is unavailable, ZDX skips the
uv finder and can still validate the project interpreter.

ZDX revalidates the runner just before delegation and omits URL credentials
from repository labels. Fingerprinting the launcher does not attest every
installed dependency. A frozen revision identifies upstream code without
establishing its safety. The separate `dev-update-lock` command lets uv
build and run packages without a trust prompt.

**Installers are never piped to a shell.** No Dev command runs a downloaded
installer through `sh` or `bash`. Host `uv` maintenance delegates to the
targeted public `sys` owner, while `dev-update-tflint` reports a proven
Homebrew owner or refuses and prints the documented, verifiable procedure.
No flag enables an installer pipe.

**TFLint plugin initialization is separate from linting.**
`dev-run-tflint` does not run `tflint --init` implicitly. The caller must pass
`--init`, review the remote-code warning and the configuration whose plugins
TFLint would download, and confirm or add `--yes`. ZDX checks whether
initialization succeeded before starting the recursive lint.
Initialization starts only while that selection, the file's identity and its
bytes still match what was shown, and it receives that file by its absolute
path. TFLint still opens that path after the last check. The recursive lint receives the caller's arguments rather than the
reviewed file, so the configuration it reads is not bound to the project
root's file that initialization used.

**Action updates change what CI executes.** `dev-update-actions` executes
no action code. The project's CI can later run every reference that ZDX
rewrites. Each updated reference pins an immutable commit SHA with a release
comment. ZDX rejects downgrades and keeps versioned references in their
current major unless `--major` allows a newer one. A branch such as `@main`
has no current major and can be pinned to the newest eligible stable release.
When authenticated `gh` can verify release dates, ZDX applies the configured
cooldown.

The tag listing uses a validated github.com HTTPS URL from a private empty
workspace. Git gets private HOME and XDG directories, no system, global,
inline or repository configuration, cleared inherited `GIT_*` variables,
no credential helper or askpass, and an empty HTTP extra-header list.
An inherited read-only variable that cannot be cleared stops the query.
These controls exclude the caller's Git URL rewrites, headers and traces.
The installed Git and ambient proxy and TLS settings remain trusted. Pinning
protects against later tag movement. The pinned release itself can be unsafe.

**Ephemeral runners require explicit permission.** `uvx` and `npx` can fetch
and execute code from a package index. ZDX uses these fallbacks only when
`DEV_ALLOW_EPHEMERAL=1` and the corresponding executable is available.

| Helper | Resolution order |
| --- | --- |
| `_dev_python_tool_runner` | For a declared dependency, try `.venv/bin/python -I -m` and then a verified `.venv/bin` executable. For an undeclared tool, try the installed binary and then `uvx`. |
| `_dev_node_tool_runner` | For Markdownlint, try `./node_modules/.bin/<tool>`, the installed binary and then `npx`. |
| `_dev_project_python_tool_runner` | Require a module importable through `.venv/bin/python -I -m`. |

The runners skip shell aliases and functions, and run the absolute path they
checked. On WSL they skip a Windows launcher in `node_modules/.bin` as well as
on `PATH`. `dev-update-deps`, `dev-update-lock`, `dev-update-precommit` and
`dev-update-python` resolve `uv` the same way once, before they ask for
approval, and `dev-run-tflint` does so for `tflint`. The same lookup serves
`uv` and `git` in `dev-check-health`, `shellcheck` in `dev-run-shellcheck`, and
`gh`, `actionlint` and `zizmor` in `dev-update-actions`. The protected-data
check of a cleanup (`find`) and the state and project checksums (`cksum`) also
run the absolute path that `PATH` gives. A function without an installed program
counts as a missing tool.

Declared Python gates never use `uv run` because even `--frozen --no-sync`
can discover a global executable when a project dependency is missing.
The interpreter must report the exact non-symlink `.venv` as `sys.prefix`
and a different `sys.base_prefix`. The module and its `__main__.py` must
resolve in that environment. A script in `.venv/bin` must name the exact
project interpreter in its shebang. On WSL, one that is a Windows program is
not used. A missing declared tool gets the `uv sync --all-groups` remedy.

Installed-package inventories such as pip-audit require the project module.
They ignore the ephemeral runner setting. Both qualification and execution
use isolated Python mode (`-I`), excluding the current directory, `PYTHONPATH`
and the user site. A project-local Node executable takes priority over `npx`.
Its target can still run project code or make its own downloads.

## Metadata interpreter

Reading `pyproject.toml`, `uv.lock`, shared pytest configuration or PyPI
JSON and computing update fingerprints or checking pre-commit revisions
requires Python 3.11+ with `tomllib`. An older default `python3` can stay.
The resolver tries the following candidates in order.

1. `python3` on `PATH`.
2. `python3.15`, `python3.14`, `python3.13`, `python3.12` and `python3.11` on `PATH`.
3. The result of `uv python find --system --no-project '>=3.11'`. The
   `--system` flag excludes unvalidated virtual environments in the project.
   With an Apple Command Line Tools placeholder for `python3`, uv also gets
   `--python-preference only-managed` to avoid querying it.
4. The project `.venv` interpreter after the same validation as project tools.

For each executable name the resolver tries all matching executables in
absolute `PATH` directories in order, skipping duplicate paths and unsafe
spellings. It preserves the invocation path of a valid interpreter symlink.
The macOS placeholder check compares file identity, so an alias of
`/usr/bin/python3` cannot open the installer. Each `tomllib` import, uv
lookup, project prefix check and `xcode-select` query has a five-second
deadline. The same bound applies to project module and wrapper qualification
and health version probes. A timed-out candidate cannot supply output to
the next attempt. An interrupted probe stops tool selection with `130` or
`143`, including the placeholder check and the preview checksums.
Menu availability uses the same name order without starting Python.

Pre-commit dry runs apply the stricter passive trust, offline-finder and CLT
rules in [Remote-code policy](#remote-code-policy) before this qualification,
including reuse of a remembered candidate. Ordinary execution keeps the
resolution policy above.

A candidate must pass `-I -S -c 'import tomllib'`. Readers also use `-I -S`
to exclude the working directory, `PYTHONPATH`, the user site and `.pth`
files. The dispatcher and multi-pass commands cache the result, including
failure, for one invocation. The next command checks afresh, so a changed
`PATH` takes effect without restarting the shell.

When no candidate qualifies, ZDX lists the candidates and suggests
installation routes. On macOS it suggests Homebrew (`brew install python@3.15`)
or uv (`uv python install 3.15`). Ubuntu and derivative systems get uv or the
deadsnakes PPA. Elsewhere it suggests uv or the distribution's Python 3.11+
package. Installing a uv-managed interpreter requires no project pin change.

## Persisted state

State defaults stay inside the project so a backup sits next to the file it
restores. An override may instead name a dedicated directory below the project
or the user's home. Every path is validated on **every** use, because a
relative default resolves against the caller's current directory.

| Variable | Default | Contents |
| --- | --- | --- |
| `DEV_BACKUP_DIR` | `.dev-suite-backups` | Timestamped copies of `pyproject.toml` and each workflow or composite action file that `dev-update-actions` changes |
| `DEV_REPORT_DIR` | `dev-suite-reports` | Markdown reports from `--report` |
| `DEV_BACKUP_RETENTION` | `5` | Keep the current backup plus the newest `N-1` prior copies of each file. Set an integer from `1` through `100`. |

The [state helpers](../functions/dev/dev-state.zsh) enforce these rules.

- Choose a dedicated directory strictly below the project or HOME. The
  filesystem root, project root and HOME itself are ineligible. ZDX rejects
  control characters, `..` components and symlinks, including the final
  directory.
- The directory must belong to the current user, use mode `700` and retain
  the same device and inode. Read-only access requires this mode. Before
  writing, ZDX can repair an owner-controlled directory to mode `700` and
  refuses to continue if it cannot enforce the permissions.
- Each state file must be an owned, singly linked regular file immediately
  below the directory with no group or other permissions. New files use
  mode `600`.

**Backups may contain secrets.** Each backup preserves original bytes,
including any credentials already present in a manifest, workflow or
composite action. Redaction of a displayed diff leaves the backup intact.

After verifying the state directory's identity and mode, ZDX tries to create
a mode-`600` `.gitignore` containing `*` in newly created directories and
in the two default project locations. Exclusive creation never follows links
or replaces existing entries. A pre-existing custom directory keeps its own
ignore rules. The project's root `.gitignore` and `.git/info/exclude` remain
unchanged. A failed ignore-file write produces a warning and allows the
backup or report to proceed. Check the effective ignore rules before
sharing the project or using a command that removes untracked files.
Pruning matches only backup filenames, leaving `.gitignore` in place.

The cleanup commands never select a state directory, its contents, or a
directory that contains it. See the
[Safety model for cleanup](#safety-model-for-cleanup).

ZDX checks each private temporary file for owner, type, link count, mode
and parent identity. To publish a backup or report it creates a hard link
at an exact unused name. An existing entry of any type, including a
directory, causes a retry with a unique suffix. ZDX checks that the final
name identifies the original temporary file. Other link failures stop the
first attempt and name the state setting to move. Filesystems without
hard links cannot store this state. See [Platform support](#platform-support)
for WSL drive permissions.

Backup pruning preserves the current copy despite clock skew or manipulated
timestamps, plus the newest `DEV_BACKUP_RETENTION - 1` prior copies of the
same source. Concurrent updates can prune each other's backups. Both
`dev-update-deps` and `dev-update-precommit` can recover from their private
originals in that case. See [Update transactions](#update-transactions-and-aggregate-authorization).

Pruning is best effort. It can remove only owned, singly linked regular
files directly below the state directory. Permission bits do not affect
removal of an owned stale copy. Reading and restoring still require private
modes. An unverifiable stale copy remains in place with a warning.

There is no public backup command. After authorization, `dev-update-deps`
and `dev-update-precommit` take their own invocation backup through the
private `_dev_backup_pyproject` helper before publication, and
`dev-update-actions` backs up each workflow or composite action file through
`_dev_backup_project_file`. A copy is named
`.v2-<escaped-path>.<YYYYMMDD_HHMMSS>[.<n>].bak`. The path encoder
escapes `%` as `%25`, `/` as `%2F`, and leading dots as `%2E`, for example
`.v2-%2Egithub%2Fworkflows%2Fci.yml.20261004_101500.bak` or
`.v2-pyproject.toml.20261004_101500.bak`. The leading `.v2-` cannot be a
legacy stem, since the old scheme stripped leading dots. Ambiguous legacy
copies stay untouched for manual review. There is no automatic migration and
legacy copies do not count toward the new namespace's retention bound.
Retention and pruning apply per stem, matching only that exact
timestamp shape, so one file's pruning never selects another file's copies.
The backup records the exact published copy and the original file mode.
Automatic `pyproject.toml` rollback accepts only that invocation-owned path,
fingerprints the destination's metadata and content, revalidates source,
destination, and both directory identities, and compares the staged bytes
with the backup immediately before publishing through a same-directory atomic
replacement. The state and project checksums use a single regular file
descriptor opened without following links or blocking on a FIFO. The reader
gives `cksum` 15 seconds, verifies the byte count and compares the descriptor
with the pathname before and after the read. An update transaction also
passes the fingerprints it recorded for the file it published and for the
backup. Both files are compared with
those values when the restore starts and again immediately before the
replacement. An in-place destination edit or replacement after the
publication or during staging is refused. It never falls back to selecting the
newest shared backup or to restoring from Git. The only other source is the
private original snapshot of the same `dev-update-deps` or `dev-update-precommit`
invocation, used when its backup no longer exists. `dev-update-actions`
rolls back from its private original snapshots and keeps backups for
manual recovery. See [GitHub Actions updates](#github-actions-updates).

Report buffers are cleared on every save exit path, including failure, so
content from one report cannot leak into the next.

### PyPI query cache

The per-invocation cache is created mode `700` below a validated `TMPDIR`.
The temporary root is resolved once to its canonical directory through trusted
aliases only. It follows the same ownership and permission rules as update
workspaces. Root, cache-directory and mode-`600` cache-file identities are
checked throughout use. Cache entries
use atomic no-clobber publication, cache-hit read failures retain their
non-zero status, and cleanup quarantines the exact proven directory,
revalidates its inode, and only then recursively removes it.

The dependency inventory is capped at 1,000 entries and extracts only the
distribution name before extras, specifiers, markers, or a direct-URL `@`.
Every parser refuses `pyproject.toml` above 2 MiB. `dev-update-deps` and
`dev-update-precommit` apply the same limit to the first read of the file,
before hashing it in full or copying it into the private workspace, and report
`Refusing to parse a pyproject.toml larger than 2 MiB.` The update fingerprint
opens its file without blocking, so a FIFO or device at that path is refused
instead of waited for. Package names then use PEP
503 normalization. Requests follow redirects, fail on HTTP errors, enforce the
configured timeout and retry count, and cap a response at 20 MiB. The cap
applies during the write because each transfer runs in a subshell whose
file-size limit is 20 MiB, or the caller's own lower limit, so the kernel
refuses a larger write whatever length the response declares and whichever
curl the host ships (curl before 8.4.0 applies `--max-filesize` only to a
declared length). `--max-filesize` still refuses a larger declared length
before the download, and the reader still rejects a larger file. The calling
shell's limits do not change, and a host that cannot apply the limit fails
the query. A package whose prefetch failed
is not queried again in the same run. PyPI still
supplies network metadata rather than a cryptographic attestation of the
package release. The cache controls do not change that trust boundary.

## Configuration

| Variable | Default | Effect |
| --- | --- | --- |
| `DEV_ALLOW_EPHEMERAL` | `0` | Set `1` to permit remote package runners |
| `DEV_SCAN_DEPTH` | `3` | Menu stack detection depth from 1 to 32. Gate probes and file discovery use 32 levels. |
| `DEV_CLEAN_DEPTH` | `12` | Artifact discovery depth from 1 to 64. OS junk discovery has no depth limit. |
| `DEV_CLEAN_MAX_TARGETS` | `10000` | Combined cleanup target limit from 1 to 50000 |
| `DEV_PYPI_TIMEOUT` | `15` | Seconds per PyPI request from 1 to 300. Also sets the Git HTTP stall window for hook updates. |
| `DEV_PYPI_RETRIES` | `2` | Retries per query from 0 to 10 |
| `DEV_PYPI_JOBS` | `8` | Concurrent PyPI queries from 1 to 32 |
| `DEV_ACTIONS_COOLDOWN_DAYS` | `7` | Minimum release age in days with authenticated `gh`, from 0 to 90. Zero disables the check. |
| `DEV_ACTIONS_TIMEOUT` | `30` | Seconds per GitHub tag query or `gh api` call from 1 to 300, also used for Git's HTTP low-speed window |
| `DEV_SUITE_DEBUG` | `0` | Additional diagnostics on stderr when set to `1` |

The state settings `DEV_BACKUP_DIR`, `DEV_REPORT_DIR`, and
`DEV_BACKUP_RETENTION` are listed under [Persisted state](#persisted-state).
ZDX rejects explicitly empty state directory overrides and out-of-range
numeric settings. It checks decimal syntax before arithmetic, so configuration
text cannot become an expression. `DEV_ALLOW_EPHEMERAL` accepts only `0`
or `1`. Debug logging is active only when `DEV_SUITE_DEBUG` is exactly `1`.

## Platform support

The suite runs on Linux, WSL and macOS. Platform selection uses `OSTYPE` and
WSL evidence from session variables, interop registration or a Microsoft
kernel release. A synthetic `-Microsoft` kernel release identifies WSL1.
Menu annotations, command checks, runners and health use these rules.

With `functions.zsh` loaded, `_dev_run_with_timeout` delegates to the core.
Its Zsh watchdog can bound commands on stock macOS without GNU utilities.
When `functions/dev-menu.zsh` is sourced without the core, bounded Developer
commands require an installed `timeout` or `gtimeout` and fail if neither
is available.

| Area | Linux | WSL | macOS |
| --- | --- | --- | --- |
| Tool detection | A tool on `PATH` is available | A program that resolves to `/mnt/<drive>/` or ends in `.exe`, such as npm's extension-less `markdownlint` or `npx` launcher on the appended Windows `PATH`, is a Windows launcher and counts as missing, with a hint to install a Linux build | `/usr/bin/git` and `/usr/bin/python3` count as missing, and are never run, while `xcode-select -p` reports no developer directory. Running these Command Line Tools placeholders can open an installation dialog |
| Metadata interpreter | The [resolution order](#metadata-interpreter) | Same as Linux | Skip the placeholder `python3` and limit uv to its own installations when it is present |
| Private state and workspaces | Owner, mode, link-count, and identity checks | Refused on a Windows drive without DrvFs metadata. Work in a clone under the Linux home, or add `options = "metadata,umask=22,fmask=11"` under `[automount]` in `/etc/wsl.conf` and run `wsl.exe --shutdown` | Same ownership and mode checks as Linux. `TMPDIR` below `/var/folders` resolves through the root-owned `/var` alias |
| PyPI probe advice | `ping -c1 -M do -s 1364`, `/etc/resolv.conf` | Check the `eth0` MTU on WSL2 or the Windows VPN adapter on WSL1 | `ping -D -s 1364 -c1`, `scutil --dns` |
| Homebrew ownership | The Linuxbrew prefix that holds the keg | Same as Linux | `/opt/homebrew` and an Intel `/usr/local` each own their own kegs |

[Platform tests](../test/dev_platform.bats) exercise these branches with
assigned `OSTYPE` values, a WSL detector or fixture `/proc`, Zsh `hash`
entries for Windows launchers, an `xcode-select` mock, a no-op `chmod` for
DrvFs and fixture Homebrew prefixes. The [macOS workflow](../.github/workflows/macos.yml)
runs BATS on Apple Silicon with BSD tools. The Command Line Tools prompt,
uv's handling of an Apple placeholder, BSD `ping -D`, WSL1 networking and
permissions on actual DrvFs drives still require manual checks.

## Exit statuses

| Status | Meaning |
| --- | --- |
| `0` | Success, deliberate cancellation, or a documented no-op |
| `1` | Operational failure, unmet precondition, or a refused unsafe request |
| `2` | Invalid arguments, unknown flag, or unknown dispatch token |
| `3` | Confirmation picker error. No authorization was given |
| `130`, `143` | Interruption, preserved from the signal or the interrupted step |

A declined confirmation and "this project has no Python files" are both `0`.
"No terminal available to confirm a mutation" is `1`. `dev-check-types` and
`dev-run-shellcheck` report findings as `1`. The other gate and tool wrappers
(`dev-run-ruff`, `dev-run-ruff-format`, `dev-run-markdownlint`,
`dev-run-hooks`, `dev-run-tflint`, `dev-run-tests`, `dev-run-coverage`,
`dev-run-audit`, `dev-run-bandit`, and the `dev-update-python` installation)
return their backend's own failing status unchanged, which can be a value
other than `1`.

## Test coverage

The network-response cases in `dev_io_safety.bats` and
`dev_update_actions.bats` exercise malformed PyPI JSON/version types and
characters, missing or partial bodies, failed transfers, malformed and
oversized tag listings, failed or timed-out queries and non-integer GitHub age data.
They check public update refusal and unchanged project bytes alongside valid
publication controls. All clients and mutation backends are confined
recorders. The listed cases do not establish complete rejection of every
normalized metadata representation or live upstream acceptance.

| File | Covered boundary |
| --- | --- |
| `dev.bats` | Shell and Markdown gates including the opt-in `npx` runner, the multi-gate result table, and the no-applicable-gate no-op |
| `dev_alignment.bats` | Parser-before-probe ordering, project-bound runners, batch metadata, fzf errors, empty and bounded configuration, project-probe exclusions, loader safety, completion grammar, health project markers and declared dbt gates, and OpenTofu detection with the TFLint `.tofu` and `.tofu.json` warning |
| `dev_checks_selection.bats` | TFLint initialization bound to the configuration TFLint reads (option spellings, the variable, default files in order, the review shown before the prompt, the file passed to initialization, refusal of an unreadable or oversized file and of any change before initialization), Terraform JSON inputs for the direct and aggregate gate, pytest configuration resolved in pytest's order before conventional filenames, discovery without a metadata interpreter, coverage reports withheld after an interruption, and an explicit coverage threshold of zero |
| `dev_cleanup_junk.bats` | Windows and macOS inventories, four-byte AppleDouble checks, nested worktrees, protected directories, malformed or out-of-scope discovery records, unusual names, reviewed and empty plans, target limits, interruption during discovery, combined cleanup, completion and maintenance retries |
| `dev_cleanup_safety.bats` | Root and target replacement, per-removal revalidation, generated and nested-repository exclusions, bounded depth, stale Terraform cleanup, dbt evidence, surviving DuckDB data, and dbt package clones |
| `dev_cleanup_output.bats` | Numbered plans beyond 25 targets, literal paths, display quoting, dry runs, declined confirmation, partial results, absent targets and stopped roots |
| `dev_cleanup_revalidation.bats` | Parent identity changes, targets below a moved or unreadable parent, repositories and project markers that change during confirmation, protected state aliases, state directories that cannot be looked up, DuckDB data and interruption of removal with later targets left unstarted |
| `dev_contract.bats` | The frozen 26-command fixture, five-way surface parity, dispatcher coverage, absence of retired names and aliases, cancellation, timing label, exact no-argument grammar, and invalid-argument statuses |
| `dev_entry_routing.bats` | Invalid routes and canonical timers, shell option scope, non-exported load guards, unsafe compiled companions, incomplete loads, CR rejection and JSON stack detection |
| `dev_gate_metadata.bats` | Configuration-only Pyright in direct and aggregate plans, pytest configuration inspection that refuses links and substituted bounded reads, and outdated rows that drop uv's headers while keeping a distribution named `package` |
| `dev_gate_wording.bats` | Standalone help and malformed vectors across the frozen command set, operand errors, bounded coverage thresholds, exclusive filters, invocation-local verbosity, and JSON infrastructure markers |
| `dev_gate_results.bats` | ShellCheck and Bandit stops on `130` and `143`, skipped outcomes for input-free gates, a no-collection pytest run against an explicit status `5`, the partial timer only for a passed and failed mix, capture isolation with redacted replay, the standalone fallback, and private result-file validation, identity changes, and cleanup faults |
| `dev_interface.bats` | Double sourcing, standalone sourcing without the core runtime, loader failure without a false sentinel, stream separation, `NO_COLOR`, NUL-safe record validation, cached advisory probes, keyboard-legend accuracy, foreground private picker capture and cleanup, snapshot-validated selection and multi-select dispatch, argument forwarding, and lazy/eager parity |
| `dev_io_safety.bats` | Checksum byte counts, private field splitting and symlink replacement during open, private state/report publication, exact restore, stream and failure propagation, exact project-runner provenance, source-read-only flags, TFLint initialization, normalized direct dependencies, and PyPI cache identity |
| `dev_maintenance.bats` | Cleanup plans, dry runs, confirmations, awkward filenames, partial failures, remote-installer refusal, an unavailable System owner, exact state modes and boundaries, the state `.gitignore` with a clean `git status`, dbt and notebook-checkpoint cleanup, best-effort pruning of world-readable and unprunable backups, PyPI helpers and probe diagnosis, and aggregate gate selection |
| `dev_output.bats` | Captured gate replay and retry commands, locked-version evidence, the hook revision table, the System owner's host toolchain result, and verbose-only policy notes |
| `dev_precommit_preview_trust.bats` | Refusal of unsafe preview interpreters and uv, valid interpreter links, offline uv discovery, changed inputs, Apple placeholders and aggregate preview checks |
| `dev_precommit_trust.bats` | Direct and aggregate authorization, refusal without a terminal, dry runs, declines, input fingerprints, hidden URL credentials, execution scope, completion, menu and batch exclusions |
| `dev_security_safety.bats` | Local-only audit inventory, audit remediation authorization, the project, environment and interpreter identities recorded before validation and compared after confirmation (a recreated or linked environment, a replaced interpreter, and a replaced project directory refused without running the replacement), requalification before the single remediation run, failed runs told apart from findings, and bounded/pruned Bandit discovery |
| `dev_state_prompt_results.bats` | Own reports excluded from Markdown gates, literal custom-directory pruning without state preparation or repair during discovery, report section spacing, current-shell confirmation for every consumer with its accept, decline, unavailable, and `--yes` policies, hook trust bound to unchanged inputs, a private diff without Git or a pager, and picker errors and interrupts propagated from confirmations before mutation |
| `dev_update_safety.bats` | Aggregate scope, independent failures, hook authorization and execution, ownership delegation, unsafe temporary roots refused before Python or PyPI probes, revalidation before allocation, runtime upgrades and stderr-only diagnostics |
| `dev_update_dispatch.bats` | Missing uv isolated from Terraform inspection and cleanup, child-specific dependency enforcement, and parser-before-probe maintenance routing |
| `dev_update_interruptions.bats` | Interrupted metadata and PyPI probes, project file searches, health reports, coverage selection, prefetch and parser failures, failed HTTP 200 transfers and cancellation before host maintenance or publication |
| `dev_update_recovery.bats` | Validated partial hook updates, refused unsafe or interrupted candidates, failed environment installation, independent package and Git backends, scoped native HTTP stall limits, inapplicable dry-run steps, and direct retry guidance |
| `dev_update_rollback.bats` | Refusal of concurrent edits, verification before rollback, recovery after pruning, preserved interruptions, exact backup destinations, bounded input reads, FIFO refusal, reported version evidence and caller match state |
| `dev_update_actions.bats` | Workflow and composite discovery, tag resolution, pinning, cooldown, plans, authorization, backups, format preservation, validation, rollback, isolated HTTPS queries, timeout and interruption handling, menu and aggregate routing |
| `dev_action_context.bats` | Real `uses:` keys versus input data with LF and CRLF, unchanged files after dry runs, declines and query errors, and no query for data-only files |
| `dev_update_specifiers.bats` | Parsed dependency-span rewriting, normalized names and repeated declarations, preserved unrelated TOML and formatting, no downgrades, bounded span matching, dry-run behavior, and failed query output |
| `dev_update_transaction_boundaries.bats` | Input bounds, publication failures, interrupted renames, locks and pre-commit stages, backup recovery, protected diff output, isolated tag queries, temporary root revalidation, parallel cleanup and concurrent hook edits |
| `dev_platform.bats` | Metadata lookup, Python 3.15 and `tomllib`, isolated parsing, WSL launchers, DrvFs, Apple placeholders, PyPI advice, Homebrew prefixes, hard-link failure and platform-specific menu hints |
| `dev_probe_bounds.bats` | Bounded pin reads, health probes with a deadline that leave the caller's input unread, PATH fallback, Python 3.15 menu availability, discarded timeout output, Apple shim aliases, read-only state aliases and spinner frames |
| `dev_python_update_plan.bats` | uv and virtualenv metadata, conflicting versions, release levels, post-confirmation identity checks, missing project files, standalone help and before-and-after CPython evidence |
| `dev_remote_limits.bats` | The PyPI response limit held while the body is written for a response of undeclared length, the exact 20 MiB boundary, a caller's lower soft and hard file-size limit kept, and unchanged limits and traps in the calling shell |

## Residual gaps

1. **Network paths are mocked.** No test exercises a live PyPI response, a
   live `git ls-remote` against github.com, or a live `gh api` call. Rate
   limiting, redirects, partial bodies, proxy behavior, and index metadata
   remain integration boundaries despite bounded response size, timeout, and
   retries. A real `dev-update-actions --dry-run` against this repository's
   own workflows is a manual smoke test.
2. **External tools are not one transaction.** The `uv`, `pre-commit`, owning
   host package-manager, TFLint, and linter tests use deterministic mocks. ZDX can
   atomically restore the project files it owns and propagate tool failures,
   but it cannot roll back every side effect performed inside an external
   package manager, hook, plugin, or runtime installer. Native Git low-speed
   settings bound stalled HTTP transfers, but do not bound SSH, an entire
   transfer that continues making progress, or arbitrary hook execution.
3. **Some platform conditions require manual checks.** CI runs BATS on
   Ubuntu and Apple Silicon macOS with BSD tools. Fixtures simulate specific
   host conditions. [Platform support](#platform-support) lists the remaining
   checks on macOS, WSL1 and DrvFs.
4. **Portable path operations retain same-EUID race windows.** Root, target,
   workspace, state, and environment identities are checked at narrow
   userspace boundaries, and write parents reject unsafe cross-UID
   permissions. A hostile process with the same EUID still shares ownership
   authority and can compete between a final check and `rm` or `rename`, or
   between the last identity check of `dev-run-audit --fix` and the start of
   the interpreter it checked. Eliminating these windows would require
   platform-specific handle-relative APIs.
5. **Private atomic publication assumes normal POSIX filesystem semantics.**
   Filesystems without reliable ownership, modes, atomic rename, or hard links
   fail closed and are not a supported state backend.
6. **External Python installation changes user-wide state.** The authorized uv runtime update may affect other projects that select that minor. ZDX cannot roll back the external installer.
7. **Action updates trust github.com and a line-based parser.** Tags are
   read from github.com over HTTPS. A compromised release, or a tag that
   pointed to malicious code when it was pinned, is pinned faithfully. The
   cooldown applies only with an authenticated `gh`, and a release's age is
   GitHub metadata. The parser understands block scalars but not multi-line
   flow or quoted scalars, so a `uses:` line inside one could be planned. The
   plan shows every change before authorization. A validator that already
   failed before the update cannot distinguish new findings, so such an
   update is kept and reported rather than rolled back.
8. **Project commands can rewrite files without a prompt.** `dev-run-hooks`
   can modify the working tree when called directly or through
   `dev-run-all-checks`. The independent `dev-run-ruff-format` command and
   `dev-run-markdownlint --fix` also rewrite files. `dev-update-precommit`
   requires a trust decision, which aggregate maintenance binds to the
   reviewed hook configuration. `dev-update-lock` delegates package builds
   and synchronization without a separate trust prompt.

## Maintenance triggers

Update this contract when a public name, command owner, batch selection rule
or external dependency changes. Keep the inventory in sync with the public
commands. Also review the contract when changing cleanup patterns, depth
limits, protected directories, update authorization, backups, publication,
rollback, state permissions, retention, temporary directory handling, PyPI
caches or delegation between suites.
