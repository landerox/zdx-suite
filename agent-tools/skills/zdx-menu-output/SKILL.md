---
name: zdx-menu-output
description: Implement or review zdx-suite fzf menus, previews, human output, or JSON interfaces against the shared presentation and stream contracts.
---

# ZDX menu and output contracts

Use this skill for the ZDX checkout containing it. Resolve the skill directory's
symlinks before following relative links. Apply the affected suite contract
alongside [menu specification](../../../docs/menu-spec.md) and
[output specification](../../../docs/output-spec.md). Their current gap lists
describe incomplete adoption, not permission to propagate an old pattern.

## Follow the data into dispatch

Read the relevant menu-spec sections for the picker being changed. Command
menus and resource browsers have different needs.
Preserve their documented record format, suite wrapper, and explicit dispatch.

Use foreground private capture and check the complete selected record against
the invocation's snapshot before dispatch. A canonical command token alone
does not validate a forged row. Treat previews as fixed programs over data,
never an interpolation of a displayed path or label into shell source.

Use the shared preset and invocation-local fzf defaults through the existing
wrappers. Preserve the distribution fzf baseline; do not assume that flags
supported by the developer's newer fzf work everywhere. Pipe-delimited records
use the contract's literal delimiter expression and version-gated templates.

Keep the optional scope line separate from the state facts and use the
canonical unavailable-action form. Advertise only enabled bindings and
selection behavior. Preserve cancellation, picker failure, interruption, and
private-capture cleanup according to the specific caller's contract.

## Render through the owning services

Use the core output services through suite wrappers with the required
standalone fallback. Preserve stdout for documented data and stderr for UI,
including help, plans, captured child output, progress, and timing.

Follow **Outcome vocabulary**, **Exact-target plans**, **Step results and the
result slot**, and **Adoption checklist** in the output specification where
applicable. An `updated` result needs observed before/after evidence. Reuse
duration and counted-noun helpers, and avoid duplicate success lines or timing
footers for work already summarized by an aggregate.

For JSON, read **JSON output** in full before changing the schema. Keep the
mode read-only and noninteractive, build one compact document with jq using
data arguments or raw input, retain the documented schema and value types,
and preserve the text mode's exit status. A nonzero result can contain valid
findings; do not replace it with an invented successful status.

## Verify presentation and behavior separately

Use existing menu-presentation, output, and affected suite tests. Assert
separate streams, literal snapshot membership, no dispatch for sections,
cancellation, failed capture, standalone loading, and documented statuses.
Exercise relevant inherited fzf defaults, `NO_COLOR`, plain mode, and locales.

Use a real supported fzf or PTY check for filtering and rendering behavior
that a recording mock cannot prove.

Report the changed contract, tests actually run, and native terminal checks
still pending. See [menu design](../../../docs/menu-design.md) and
[testing](../../../docs/testing.md) for the limit of Linux PTY evidence;
Terminal.app and iTerm2 acceptance requires those actual applications.
