# Zsh file and loader conventions

This document defines how tracked `.zsh` files open, declare dependencies, and
behave when sourced. The general suite contract is in
[`development.md`](development.md).

## Base header

Use the following order for the header and definitions of each tracked Zsh module.

1. `#!/usr/bin/env zsh`;
2. the three-line banner;
3. the context: a sentence naming the exact loader or role, which may wrap
   onto a second line, and a sentence stating source safety, optionally
   followed by a short paragraph that states a module-wide invariant;
4. the idempotency guard;
5. code.

```zsh
#!/usr/bin/env zsh
# =============================================================================
# Dev Clean: planned, confirmable removal of project build and cache artifacts
# =============================================================================
#
# Loaded by dev-menu.zsh after dev-common.zsh.
# Safe to re-source; defines functions only.
#
```

The summary names the owner and the behavior actually present in the file. Do
not list features that live in another file, and name only dependencies that
exist.

An invariant paragraph explains a rule that governs the whole module, such as
the renewal state shared with `update-apt` in `sys-update-apt-keys.zsh` or the
rule in `sys-wsl-config.zsh` that configuration files are data and are never
executed. It describes the current design, not how the file came to
be.

The executable `scripts/sync-primitives.zsh` has a usage block and no source guard.

## Context by file type

### Suite entrypoint

Name the public command and its role:

```zsh
# Public loader and command router for project maintenance workflows.
# Usage: dev-menu [--help | --multi | <subcommand> [arguments...]]
```

Keep detailed flags in the command's `--help` output. A header is not a second
manual.

### Suite common

Name its only valid consumers:

```zsh
# Loaded by sys-menu.zsh before every module under functions/sys/.
# Private helpers only; not a standalone public command.
```

### Feature module

Name the exact loader and prerequisite files:

```zsh
# Loaded by sys-menu.zsh after sys-common.zsh and sys-diag.zsh.
# Safe to re-source; defines functions only.
```

Do not write vague dependencies such as `common helpers`. Name each exact
prerequisite file, such as `sys-common.zsh`, in load order.

### Core loader or wrapper

Describe the direction of control:

```zsh
# Loaded by Oh My Zsh.
# Sources the primary functions.zsh entrypoint and registers completions.
```

### Completion

Completion files use the standard `#compdef` declaration. They do not need the
three-line `.zsh` banner because they are completion definitions, not suite
source modules. Oh My Zsh runs `compinit` before loading plugin entrypoints, so
the ZDX wrapper validates the directory, file and declaration, assigns the
checked text to `functions[$completion_name]` and calls `compdef`. This avoids a
different body from an earlier `fpath` entry or a compiled completion. Do not
run global `compinit` a second time from the plugin.

## Idempotency sentinels

Use an owner-specific sentinel and check a definition from this module.
A function can exist after a partial load or an override. An inherited
sentinel cannot establish that a child shell has loaded the module.

```zsh
if [[ "${_EXAMPLE_FEATURE_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_example_feature_usage]} )); then
  return 0 2>/dev/null || exit 0
fi
```

Set the sentinel only after required top-level loading succeeds:

```zsh
# Function definitions and safe initialization appear here.

typeset -g _EXAMPLE_FEATURE_SOURCED=1
typeset -g +x _EXAMPLE_FEATURE_SOURCED
```

Keep the export reset as a separate statement. Under `ALL_EXPORT` the
assignment can export a value even with `+x` in the same statement. Clear
temporary state before returning from a loader failure. A retry in the same
shell must also tolerate constants already defined by an earlier attempt.

The sentinel means "this exact file completed loading". It is not a capability
check and must not be reused as one. Its name is `_<OWNER>_<MODULE>_SOURCED`,
derived from the file name: `sys-update-apt-keys.zsh` sets
`_SYS_UPDATE_APT_KEYS_SOURCED`.

## Entry loader pattern

Split suites load their common file first, then feature modules in explicit
dependency order:

```zsh
if [[ "${_EXAMPLE_MENU_SOURCED:-}" == 1 ]] \
  && (( ${+functions[_example_menu_usage]} )); then
  return 0 2>/dev/null || exit 0
fi

typeset _example_loader_dir="${${(%):-%x}:A:h}"

_example_source_module() {
  emulate -L zsh
  unsetopt aliases
  local module_name="$1"
  local module_file="${_example_loader_dir}/example/${module_name}"
  [[ "$module_name" == "example-common.zsh" ]] \
    && module_file="${_example_loader_dir}/example-common.zsh"

  local candidate="" sentinel="_${${module_name:r:u}//-/_}_SOURCED"
  for candidate in "$module_file" "$module_file.zwc"; do
    [[ "$candidate" == "$module_file" || -e "$candidate" || -L "$candidate" ]] || continue
    [[ -f "$candidate" && -r "$candidate" && ! -L "$candidate" \
      && "${candidate:A}" == "$candidate" ]] || return 1
  done
  builtin source "$module_file" || return $?
  [[ "${(P)sentinel}" == 1 && "${parameters[$sentinel]-}" != *export* ]]
}

typeset -i _example_load_rc=0
_example_source_module "example-common.zsh" || _example_load_rc=$?
if (( _example_load_rc != 0 )); then
  print -u2 -r -- "example-menu.zsh: failed to load example-common.zsh"
  {
    return $_example_load_rc 2>/dev/null || exit $_example_load_rc
  } always {
    unset -f _example_source_module
    unset _example_load_rc _example_loader_dir
  }
fi

typeset _example_module
for _example_module in \
  example-status.zsh \
  example-maintenance.zsh; do
  _example_load_rc=0
  _example_source_module "$_example_module" || _example_load_rc=$?
  if (( _example_load_rc != 0 )); then
    print -u2 -r -- "example-menu.zsh: failed to load ${_example_module}"
    {
      return $_example_load_rc 2>/dev/null || exit $_example_load_rc
    } always {
      unset -f _example_source_module
      unset _example_load_rc _example_loader_dir _example_module
    }
  fi
done

unset -f _example_source_module
unset _example_load_rc _example_module _example_loader_dir

# Public functions follow; the sentinel is set at the end of the file.
typeset -g _EXAMPLE_MENU_SOURCED=1
typeset -g +x _EXAMPLE_MENU_SOURCED
```

Rules:

- Resolve paths from `${(%):-%x}`, not from the caller's current directory.
- Load each module from a fixed location below the resolved loader directory.
  Require a readable, canonical regular file with no symbolic links. Check
  its `.zwc` companion as well, even if the companion is older.
- Verify that a sourced module set the expected shell-local load guard. Map
  adapter filenames to their adapter guards explicitly.
- Preserve the failing `source` status.
- Name the exact failed file on stderr.
- Load order is explicit and stable.
- Remove temporary loader functions and variables.
- Mark the entrypoint loaded only after every mandatory module succeeds.

Do not discover built-in modules with an unordered recursive scan. A new module
must be deliberately added to the loader.

## Source-only behavior

ZDX files run inside a long-lived interactive shell. At source time they may:

- declare functions;
- declare immutable or configuration-derived global state;
- register a lazy stub or completion path in the owning core loader.

At source time they MUST NOT:

- invoke a public workflow;
- open `fzf`, a pager, editor, or browser;
- prompt or read stdin;
- access the network;
- request `sudo`;
- scan large directories or call slow external tools;
- mutate user files, repositories, services, or environment state beyond the
  documented loader registration.

A test that sources the file twice must observe no duplicate output, mutation,
or error.

## Sourced-or-executed failure

When a tracked source file can be loaded by `source` or invoked directly during
diagnostics, use:

```zsh
return 1 2>/dev/null || exit 1
```

This returns from a source operation and exits only a directly executed
process. Runtime functions themselves use `return`; they call `exit` only
inside a subshell or child process and therefore cannot close the user's
shell.

An idempotent success guard may use:

```zsh
return 0 2>/dev/null || exit 0
```

## Top-level state

- Use `typeset`, not `local`, for deliberate file-scope variables.
- Namespace every persistent global.
- Keep temporary loader state private and unset it after loading.
- Do not modify global shell options at file scope.
- Do not install traps at file scope.
- Do not overwrite a user configuration variable merely because it is empty;
  document whether empty is a valid override.

Configuration defaults SHOULD use explicit parameter expansion. Use `:-` when
an empty value means the default, and `-` when an explicit empty value must
be kept so that validation can accept or reject it:

```zsh
typeset -g EXAMPLE_CACHE_DIR="${EXAMPLE_CACHE_DIR:-$HOME/.cache/zdx/example}"
typeset -g EXAMPLE_REPORT_DIR="${EXAMPLE_REPORT_DIR-example-reports}"
```

For arrays and associative arrays, declare the intended type explicitly.

## Public docblocks

Long docblocks are reserved for a primary public entrypoint when flags,
non-interactive behavior, or safety consequences materially help maintainers.
Keep them below half a screen and point to the canonical document for detail.

Feature modules and loaders use short context lines. Repeating a complete
command list in a file comment creates a drifting public surface and is not
allowed.

## Comment quality

Comments explain invariants, non-obvious Zsh behavior, safety boundaries, and
why a fallback exists. They do not narrate obvious syntax.

Good:

```zsh
# Revalidate the PID after selection because the process may have exited or
# the operating system may have reused the identifier while fzf was open.
```

Avoid:

```zsh
# Set pid variable.
```

## Language

All headers, comments, code examples, help text, prompts, and user-visible
strings in the repository are English. Use universal placeholder identities
such as `Jane Doe` and `Acme Team`; never use a contributor's real identity in
examples or fixtures.

## Avoid cosmetic churn

Update a header when ownership, dependency order, public behavior, or source
safety changes. Do not rewrite headers only to change tone or decoration.
Header accuracy is part of the loader contract; cosmetic churn is not.

## Review checklist

- [ ] The summary matches the functions actually present.
- [ ] Context names the exact loader and prerequisite.
- [ ] The sentinel is unique and set only after successful loading.
- [ ] Re-sourcing is silent and harmless.
- [ ] Source time performs no workflow side effects.
- [ ] Loader paths derive from `%x` and use trusted candidates.
- [ ] Failure reports the exact module on stderr.
- [ ] Temporary loader symbols are removed.
- [ ] Runtime paths use `return`, never `exit`.
- [ ] All prose and examples are English.
