---
name: zdx-host-acceptance
description: Prepare, perform, or record zdx-suite acceptance checks on real Linux, WSL, or macOS hosts while distinguishing native evidence from mocks and CI coverage.
---

# ZDX host acceptance

Use this skill for the ZDX checkout containing it. Resolve the skill directory's
symlinks before following relative links. Preparing a protocol is useful even
when the required host is unavailable; label that state rather than inventing
execution or changing the supported-platform claim.

## Select a bounded acceptance case

Read **Real-host acceptance** in [roadmap](../../../docs/roadmap.md),
**Residual-risk priorities** in
[security assessment](../../../docs/security-assessment.md), and the affected
suite contract's platform and validation limits. Read the corresponding
[testing](../../../docs/testing.md) coverage to avoid repeating existing proof.

Pick the actual boundary in question, such as DrvFs metadata, Windows SSH or
clipboard interop, a macOS Command Line Tools placeholder, native terminal
rendering, a package-manager transaction, or real sudo renewal. Do not turn
one acceptance request into a full host maintenance run.

Record prerequisites, target identities, expected observations, permitted
effects, cleanup, and abort conditions before running it. Review existing
session authorization; ask only for information or effects that remain
unauthorized. A skill invocation does not authorize arbitrary host mutation.

Use disposable projects, profiles, repositories, or fixture trees where the
case permits. Keep real user settings and secrets outside recorded evidence.
Do not assume redirecting HOME isolates SSH, sudo, system services, or every
tool's configuration; follow the relevant contract's trust boundary.

## Exercise the real dependency

Identify the loaded checkout and revision so an installed older copy cannot
masquerade as the candidate. Capture OS/kernel, host architecture, Zsh, and
the versions of the tools relevant to the case.

For menu acceptance, consult [menu design](../../../docs/menu-design.md) and
[testing](../../../docs/testing.md). Use an isolated PTY
fixtures when appropriate. Check useful narrow and wide terminals, selection,
details, cancellation, streams, and cleanup for the changed behavior.
Native Terminal.app or iTerm2 evidence requires that actual application;
Linux PTY output with a Darwin-like TERM is not equivalent.

For privileged, networked, or mutating cases, run only the reviewed scope and
observe the documented refusal, success, and recovery behavior. Stop on scope
drift, unexpected targets, integrity failure, or loss of the planned safety
boundary. Retrying must not widen authorization or overwrite useful evidence.

## Record what was observed

When an artifact is requested, save it in the agreed destination; use an
ignored `.tmp/` report for a local draft. Include:

- the case, owning contract, candidate revision, date, and host/tool versions;
- whether evidence is native host, CI, mock, or protocol-only;
- prerequisites, exact commands and safe fixture identities;
- expected versus observed behavior, exit statuses, and sanitized artifacts;
- cleanup outcome, result (`passed`, `failed`, or `not run`), and limitations.

If no suitable host exists, provide the reproducible procedure and state
`not run`. A passed mock or CI job may accompany the report but cannot close
an unrelated host-only item. Update the security assessment or supported-host
claims only when the recorded evidence actually supports that change.
