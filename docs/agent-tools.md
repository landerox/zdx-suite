# Agent development tools

The five repository skills and lifecycle hooks support engineering work on
ZDX. They are contributor tools, independent of the product runtime and its
installer. They do not change the frozen suite command surfaces.

## Skills

Canonical instructions live in `agent-tools/skills/`. Each skill references
the existing normative documents instead of maintaining another rulebook.

| Skill | Use |
| --- | --- |
| `zdx-contract-change` | Coordinate ownership, public surfaces, shared primitives, and documentation |
| `zdx-safety-review` | Review exact plans, authorization, revalidation, privileges, and trust boundaries |
| `zdx-bats-portability` | Develop and diagnose isolated BATS tests that exercise real Zsh |
| `zdx-host-acceptance` | Prepare reproducible acceptance and record what was actually verified on real hosts |
| `zdx-menu-output` | Implement or review fzf interaction, command output, and JSON contracts |

Skills apply only to this checkout. Their installation uses symlinks, so edits
to their canonical files are visible after the client reloads its skills.
Resolve a skill's symlink before following its relative documentation links.

## Explicit setup

Registration is optional. A fresh checkout with the [test prerequisites](testing.md#tooling-boundary) can run `just agent-check` directly. Both that command and the hooks need `jq`. If a skill name already points to another checkout, setup refuses to replace that link.

Review the source and preview the paths before registering the tools.

```sh
zsh -f agent-tools/install.zsh --dry-run
```

If the proposed paths are correct, apply the reviewed setup.

```sh
zsh -f agent-tools/install.zsh --yes
```

Setup links the five skills into `~/.codex/skills/` and the checkout's ignored
`.claude/skills/`. It merges four hook events into `~/.codex/hooks.json` and
`.claude/settings.local.json`, preserving existing hooks and permissions.
Setup refuses unrelated destinations, validates both configurations before
publishing either and checks for concurrent edits before replacement. An
existing configuration must hold exactly one JSON object. A new
directory at a planned filename cannot receive a nested link or configuration.
Publication is atomic per file. Rerun after resolving a conflict to complete
a partial setup. No package or MCP server is installed.

The Codex user-level registration avoids requiring a writable `.codex/` project
directory. The hook resolves its own checkout and returns without repository
scans or state writes when the event's directory is outside that checkout. Setup
does not change Codex's hook trust records: start a fresh session and use
`/hooks` to review and trust the exact definitions. Start a fresh Claude Code
session to load its local configuration. See the official
[Codex hooks](https://learn.chatgpt.com/docs/hooks) and
[Claude Code hooks](https://code.claude.com/docs/en/hooks) references.

Other clients can use the canonical skill instructions and invoke the same
checks directly. Their lifecycle event formats require a separate adapter;
this setup does not claim to register hooks for them.

## Lifecycle behavior

- `SessionStart` supplies a short repository reminder.
- `PreToolUse` routes affected paths to their contracts. For recognized Git,
  privileged, product, or MCP mutations, Claude receives a native `ask`
  decision. Codex does not support that decision yet, so its adapter adds an
  authorization reminder and keeps existing client permissions in control.
  Neither adapter grants permission or infers authorization from transcripts.
  Hooks that the client configuration already contains stay in place.
- `PostToolUse` checks syntax for changed and new Zsh files and completions,
  generated primitive parity and the affected suite surfaces after an edit.
  Typed reads skip change detection. Shell commands and opaque tools still use
  before and after snapshots, so concurrent changes can trigger extra checks.
- `Stop` checks final validation evidence for the session that observed a
  change. A missing or stale result requests one continuation.
  `stop_hook_active` prevents an endless loop when a prerequisite cannot be
  resolved. Report any blocker and the checks it prevented.

After editing, run:

```sh
just agent-check
```

This runs the required `just check` and records its result against a digest of
the current tracked and nonignored new files, plus local Claude agent and hook
configuration. A later content, path, mode, or symlink change invalidates that
evidence. `just check` remains the canonical gate. Its Markdown autofixes can
change the digest: inspect the diff and rerun `just agent-check` in that case.

## State and trust limits

State lives in the ignored, private `.tmp/agent-tools/` directory. Evidence
contains a schema, a content digest and the gate exit status. Correlation
keys cover the client, session and tool call. Events without a usable
`session_id` share a fallback marker. Only a successful gate on unchanged
content clears preexisting pending work. A new marker published during the
check remains in place. No prompts, commands, credentials, transcripts or
raw client identifiers are persisted. Hooks never source `functions.zsh`,
user configuration or overrides, and never execute tool input.
Transient correlation snapshots are capped at 256 entries. A new call evicts
the oldest one. A call that finishes without its snapshot counts as a change,
and so does one without a usable `tool_use_id`. Typed reads never count.
A process terminated with `SIGKILL` can leave `gate.lock`; verify no gate is
running before removing that empty lock directory and retrying.

The policy parser is a lexical backstop. Indirect scripts, aliases, and
external tool behavior still require client permissions and sandboxing. The
evidence digest detects stale validation; it is not an authenticity proof or
a defense against the same user forging local state. Installed scripts and
the repository's Justfile and tests remain executable trusted code.

Acceptance on physical hosts remains explicit work: installing these tools
does not verify macOS terminals, WSL facilities, interactive sudo, or live
package-manager behavior. No MCP integration is added to the ZDX runtime.
