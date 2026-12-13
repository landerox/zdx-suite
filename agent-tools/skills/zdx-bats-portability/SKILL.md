---
name: zdx-bats-portability
description: Write, repair, or diagnose zdx-suite BATS tests and Linux, WSL, or macOS portability failures using the existing isolated harness.
---

# ZDX BATS and portability

Use this skill for the ZDX checkout containing it. Resolve the skill directory's
symlinks before following relative links. Keep the requested ownership: a
test-only task reports product defects instead of silently changing product code.

## Locate the failing boundary

Read the relevant suite contract and [testing](../../../docs/testing.md),
especially **Isolation requirements**, **Portable test code**, **Mocking
rules**, and the applicable **Required test layers**. Inspect
`test/test_helper.bash` before creating another fixture or helper.

Reproduce the smallest failing case with BATS' file and name filter. For CI,
inspect the failing job and step logs through the available GitHub connection
or `gh run view RUN --log-failed`. Distinguish product, harness, host dependency,
and timing failures from the actual evidence; a repeated name does not prove
that a failure is a harmless flake.

## Preserve isolation

Load the shared helper in `setup` and use `cleanup_sandbox` in `teardown`.
Fixtures, mock executables, external repositories, and output remain inside
the generated sandbox. Its redirected HOME, private TMPDIR, Git settings,
locale, and deny-by-default external tools must not be bypassed.

Run product code in real Zsh through `run_zsh`. Direct Zsh test programs use
`-f` and begin with `emulate -R zsh`; follow the documented exception for a
test that intentionally reads startup files. Do not source product Zsh into
the Bash test process. Nested programs held in variables or files still need
these controls even when the static harness scanner cannot inspect them.

For a mock executed with a fixed system PATH, use the harness's selected Bash
interpreter rather than selecting macOS Bash 3.2 through `/usr/bin/env bash`.

## Use portable observations

Use `file_mode`, `file_identity`, `file_links`, `file_size`, `sha256_file`, and
`make_sized_file` as appropriate. Use `has_util_linux_script` before a test
that requires util-linux PTY flags. Do not replace these helpers with GNU-only
`stat`, `truncate`, `sha256sum`, `find`, or `script` assumptions.

Assert exit status before interpreting data. A bare negated command in the
middle of a BATS test does not reliably fail it; use `run` and an explicit
status assertion or the documented condition forms.

When streams are part of the contract, assert stdout and stderr separately;
combined `$output` cannot prove isolation. Validate JSON shape with `jq -e`
and preserve documented findings-versus-operational-failure distinctions.

Drive races with observable synchronization points rather than arbitrary
sleeps. Recheck job cleanup and parallel isolation before increasing timeouts.
Select platform branches through capabilities and mocks. Skip on Darwin only
for a genuinely Linux-only test with the documented reason.

## Deliver evidence

Add regression coverage that fails for the demonstrated bug, not assertions
that mirror implementation text. Run the affected files and relevant shared
harness tests. Explicitly parse-check new untracked Zsh files as needed.

Report the reproduction, classification, changed fixtures or behavior, focused
results, and remaining host limits. The parent runs `just agent-check` for
the required final `just check` and current hook evidence
after integration; native host claims follow [roadmap](../../../docs/roadmap.md)
and are not established by more mocks or by changing `TERM` on Linux.
