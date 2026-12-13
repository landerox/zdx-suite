---
name: zdx-safety-review
description: Review zdx-suite changes to destructive operations, privileges, persisted state, remote code, or sensitive output against their suite-specific safety contracts.
---

# ZDX safety review

Use this skill for the ZDX checkout containing it. Resolve the skill directory's
symlinks before following relative links. Apply it to the requested review or
to a change with a relevant safety boundary, not every unrelated edit.

## Read the governing contracts

Read **Mutation and safety model**, **Temporary resources and background
processes**, and **Configuration, secrets, and persisted state** in
[development](../../../docs/development.md), plus the affected suite contract.
Use [security assessment](../../../docs/security-assessment.md) for its existing
controls, residual risks, and maintenance triggers.

For bootstrap or activation, read
[installation](../../../docs/installation.md). A syntax check or permission
check is not an attestation that executable code is harmless.

## Trace the operation

Start from the real diff and its callers. Identify the resource owner, input
origins, side effects, and exact safety model before suggesting changes.

Trace discovery, validation, reviewed plan, authorization, revalidation,
execution, and result reporting. Check that the executed targets and operation
still match what was reviewed, including after authentication or a picker.
Use the suite's object identities: paths alone do not identify a process,
Git ref, archive entry, environment, or file that may have been replaced.

Review the relevant boundaries:

- Untrusted values stay data through arrays, explicit dispatch, fixed preview
  programs, and typed records; display rows do not become shell programs.
- Deletions remain inside the documented owner and protect reserved roots.
  `--yes` skips only the prompt, and a dry run remains passive.
- Privilege begins late, covers the minimum operation, and follows the
  suite's post-authentication revalidation and cleanup rules.
- Temporary resources use the trusted resolver, private modes, bounded work,
  and cleanup that cannot remove an unrelated replacement.
- Publication, no-clobber behavior, rollback, interruption, and partial
  failure follow the specific suite contract rather than a new transaction
  abstraction shared across unrelated resources.
- Downloads establish the required pinned identity and integrity. Installed
  vendor self-updaters are a documented delegation with residual trust, not
  permission to execute a newly downloaded unverified script.
- UI, logs, telemetry, previews, backups, and errors respect the owner's
  secret policy. Read-only wrappers can still execute trusted project code.

## Verify and report

Prefer isolated BATS reproductions using the existing test helpers. Exercise
refusal, changed identity after authorization, cancellation, failure, and
interruption where they are material to the change. Do not invoke a live
destructive, privileged, or remote-write workflow just to review it.

For each finding, give the concrete trigger, code location, governing rule,
impact, and missing or failing evidence. Separate demonstrated defects from
unverified hypotheses. Report no findings if the review supports that result.

If a maintenance trigger applies, update the assurance case with the threat,
implemented control, tests, and remaining risk. Never label a proposed control
as implemented or a mocked platform check as real-host acceptance.
