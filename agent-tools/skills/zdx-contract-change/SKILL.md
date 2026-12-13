---
name: zdx-contract-change
description: Implement or review a zdx-suite command, loader, shared primitive, or ownership change while keeping its public surfaces and contracts synchronized.
---

# ZDX contract change

Use this skill for the ZDX checkout containing it. Resolve the skill directory's
symlinks before following relative links; do not apply ZDX rules to unrelated
repositories. The documents below remain the source of truth.

## Establish the boundary

Read [development](../../../docs/development.md), sections **Ownership before
implementation**, **Architectural boundaries**, and **Change workflow**, plus
[suites](../../../docs/suites.md) and the affected `docs/<suite>-menu.md`.
Use [headers](../../../docs/headers.md) when adding or moving a Zsh file.

Identify the requested behavior, owning suite, risk class, dependencies,
platforms, streams, return codes, and files already modified by others. Preserve
the public inventory unless the task explicitly authorizes changing it.
Delegation to another suite uses its public API, not its private helpers.

## Keep the surfaces together

Inspect the suite fixture under `test/fixtures/`, its contract tests, and the
current result of `just surfaces SUITE` before changing the interface.

For an authorized new command, use `just new-command --dry-run` with the real
suite, module, risk, and menu metadata before applying the scaffold. Complete
the generator's manual checklist; the stub is not an implementation.

For a changed command, trace function, dispatcher, menu record, help,
completion and runtime binding, lazy registration, fixture, behavior tests,
suite contract, and user-guide workflow. Flag or grammar changes need argument
completion and direct CLI coverage as well as matching command names.

Run `just surfaces SUITE` after the edits. Its guide warnings need judgment:
the user guide describes workflows, not every command. Use `--strict` only
when complete guide coverage is part of the task; do not invent documentation
solely to silence a warning.

## Treat shared code according to its form

Consult **Shared primitives** in [development](../../../docs/development.md).

- Generated picker-capture and confirm-prompt blocks: edit their canonical
  functions in `functions.zsh`, run `just sync-primitives`, then
  `just primitives-check`. Never edit a generated suite block by hand.
- Identical manual copies, including trusted-directory and timeout helpers:
  update each copy named in that table and verify `test/primitive_drift.bats`.
  The generator does not rewrite these families.
- Suite-owned helpers: preserve their ownership and standalone behavior.

## Finish with evidence

Run the affected contract and behavior tests first, then `just agent-check`,
which runs the required `just check` and records current hook evidence.
When delegated, report focused results to the parent responsible
for that final gate. Recheck the diff if a formatter changes files.

Report the behavior changed, surfaces synchronized, checks actually run, and
remaining platform limits. Review the security document's maintenance triggers
when the change affects trust, privileges, networking, or persisted state.
