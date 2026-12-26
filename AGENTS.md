# Working on ZDX

ZDX 0.1.1 has three fzf menus. The `zdx` launcher (`zdx-menu`) routes to System (`sys-menu`, 25 commands) and Developer (`dev-menu`, 26 commands). Work in Spanish with the owner. Write code, comments, documentation, commits and PRs in English.

## Contracts

Start with the [documentation index](docs/README.md). Read the contracts that govern the change before editing.

| Change | Read |
| --- | --- |
| Entry points, ownership, command grammar or state | [Suite map](docs/suites.md), [engineering contract](docs/development.md), [file and loader conventions](docs/headers.md) |
| Commands and platform behavior | [System](docs/sys-menu.md), [Developer](docs/dev-menu.md), [user guide](docs/user-guide.md) |
| Interactive menus, prompts and output | [Menu inventory](docs/menus.md), [menu specification](docs/menu-spec.md), [design rationale](docs/menu-design.md), [output specification](docs/output-spec.md) |
| Installation, trust, privileges or cleanup | [Installation](docs/installation.md), [security assessment](docs/security-assessment.md) |
| Tests, tools and host acceptance | [Testing standard](docs/testing.md), [contributor tooling](docs/agent-tools.md), [roadmap](docs/roadmap.md) |
| Public documentation and releases | [README](README.md), [demo guide](docs/demo.md), [contributor guide](.github/CONTRIBUTING.md), [release procedure](docs/release.md) |

## Implementation

- Write Zsh-first. Use kebab-case for public commands and the owning private prefix (`_zdx_`, `_sys_` or `_dev_`). Keep the Bash 3.2 installer launcher minimal. The Zsh installer owns the workflow and the Python 3.8+ helper owns atomic filesystem publication.
- Route UI and prompts to stderr. Reserve stdout for documented data. Use the shared output services through suite wrappers. An updated result requires before-and-after evidence.
- Preview exact destructive targets and revalidate before execution. Broad and multi-target cleanup needs a dry run. Ask through the suite confirmation wrapper immediately before mutation. Headless mutation needs a documented explicit authorization.
- Support Zsh 5.8.1 or newer on Linux, WSL and macOS with BSD userland, in any locale. Resolve private directories with the trusted resolver, use `chmod -- MODE path`, load only `zstat` from `zsh/stat` and bound external observations. Keep credentials outside the tree. Update the [security assessment](docs/security-assessment.md) when a trust boundary, threat or control changes.
- Validate runtime sources and their compiled companions. Keep load guards local to the shell and leave failed loads retryable. Preserve the caller's options when invoking an override.
- Update the dispatcher, menu, help, completion, lazy loader, fixture, tests and docs together. Record each user-visible change under `[Unreleased]` in the [changelog](CHANGELOG.md). Edit canonical generated primitives in `functions.zsh` and run `just sync-primitives`.
- Review the README demo after menu changes. Check the selected actions, the readable frames and the 1 MiB limit. Keep host identifiers, private paths and credentials out of published media.

## Validation

1. Use the repository's scoped skills and isolated BATS helpers. Reproduce the failure and run focused tests. Parse-check each new Zsh file with `zsh -fn`.
2. Run `just surfaces --strict` separately. Keep the README, documentation index, suite inventories, user guide and relevant contracts aligned with the implementation.
3. Run `just agent-check` to execute the complete `just check` and record the result against the current content. Inspect any formatter changes and rerun the gate on unchanged content. Report skipped checks and any untested host behavior.

The hooks grant no authority for Git writes or host mutations.

## Git and publication

Use lowercase English Conventional Commits. The allowed scopes are `sys`, `dev`, `init`, `docs`, `repo` and `deps`. Sign commits and include the owner's DCO trailer with `git commit -s -S`. Sign annotated release tags with the version as their message. Use only the owner's identity. Keep private session links and agent attribution out of all published material.

Run `git add`, `git commit` or `git push` only when the owner explicitly requests that action. Otherwise propose the commands. Use short-lived `feat/`, `fix/`, `docs/`, `refactor/` or `chore/` branches. When asked to create a PR, complete the English template and save it as a `.txt` under `.tmp/`.

Follow the [initial publication procedure](docs/release.md#initial-publication) for a new repository. After initial publication, changes to `main` require a pull request, current required checks, verified signatures, resolved conversations and linear history. The repository allows squash and rebase. GitHub rewrites commits during rebase, so the verified-signature rule ordinarily requires squash for a web merge. Keep `main` as the sole long-lived branch.
