# Installation contract

The installer integrates an already-reviewed local ZDX checkout with Oh My
Zsh. It owns the `plugins/zdx-suite` entry and the initial optional user
configuration. It does not fetch source, run Git, install packages, invoke
`sudo`, edit `.zshrc`, or load ZDX into the caller's shell.

The implementation is [scripts/install.zsh](../scripts/install.zsh).
[scripts/install.sh](../scripts/install.sh) is a minimal Bash 3.2-compatible
launcher that forwards installation arguments to that adjacent Zsh file.
[scripts/install_fs.py](../scripts/install_fs.py) validates paths and publishes
files with isolated Python flags. Both entrypoints require a local checkout.
Do not pipe a script to Bash or pass it as a command string.

## Source review and prerequisites

For the signed 0.1.0 release, first establish the maintainer's signing
identity independently and configure Git to trust the verified key.
The commands below stop if cloning, verification or checkout fails.

```sh
git clone https://github.com/landerox/zdx-suite.git "$HOME/zdx-suite" &&
  cd "$HOME/zdx-suite" &&
  git verify-tag 0.1.0 &&
  git switch --detach 'refs/tags/0.1.0^{commit}'
```

Review the checkout before running the installer or enabling the plugin.
Record the commit ID you reviewed because `main` and release tags can move.
For a release archive, [verify the checksum and build provenance](../.github/SECURITY.md#verifying-release-artifacts)
against that commit. A local checksum alone cannot
authenticate a download, and even an authentic release contains code that
runs with your privileges. The installer does no Git or signature verification.

Planning and installation require Zsh, Python 3.8 or newer and an existing
Oh My Zsh installation. Only the compatibility launcher needs Bash. Git is
useful for managing a checkout and fzf is needed for the interactive menus.
Each suite reports additional dependencies when needed.

The installer checks executable `python3` files in absolute `PATH` directories
in order. It uses the first working Python 3.8 or newer for both planning
and publication, with `-I -S -B` to isolate imports and disable bytecode writes.
Each version or `xcode-select -p` probe has closed stdin, a three-second
deadline and a 4 KiB output limit. An interruption stops the search.

On macOS the installer checks whether `/usr/bin/python3` has a developer
directory before running it, including when a link selects that interpreter.
It skips the Command Line Tools placeholder to avoid opening an installation
dialog. You can install the tools with `xcode-select --install` or use Python
from python.org or Homebrew. On WSL it skips executables that resolve to a
Windows drive under `/mnt/<drive>/` or to a name ending in `.exe`.

## Paths

Export custom paths in the shell before invoking the installer.

```zsh
export ZSH="${ZSH:-$HOME/.oh-my-zsh}"
export ZSH_CUSTOM="${ZSH_CUSTOM:-$ZSH/custom}"
export ZDOTDIR="${ZDOTDIR-$HOME}"
```

Only exported variables reach the external Zsh or Bash process. The
installer ignores `CDPATH` when it locates the checkout.

| Purpose | Location |
| --- | --- |
| Reviewed source | Checkout containing the actual `scripts/install.zsh` file |
| Oh My Zsh | `${ZSH:-$HOME/.oh-my-zsh}` |
| Plugin entry | `${ZSH_CUSTOM:-${ZSH:-$HOME/.oh-my-zsh}/custom}/plugins/zdx-suite` |
| Initial user configuration | `$HOME/.config/zdx/config.zsh` |
| Manual activation instructions | `${ZDOTDIR-$HOME}/.zshrc` |

With `ZDOTDIR` unset, Zsh reads `$HOME/.zshrc`. An explicitly empty
`ZDOTDIR` selects `/.zshrc`. The installer uses this path only in the manual
instructions. The optional configuration always lives under
`$HOME/.config/zdx`, independently of `XDG_CONFIG_HOME`.

Use absolute paths without control characters or `..` components. The installer
resolves HOME and the checkout to physical directories. Every link in an
alias chain is checked in filesystem order, up to 40 hops. The installer
accepts a trusted alias to HOME, including a user-owned link at that boundary.
Below HOME the Oh My Zsh and custom paths must use real directories.
Outside HOME the installer accepts root-owned system aliases such as macOS
`/var` and `/tmp`. It also accepts a user-owned link above the final component
in a directory only the user or root can change.
Plugin directories cannot occupy the path of a configuration or runtime
file, even if that file has yet to be created.

The canonical ancestors must belong to the user or root. Group or other
write access fails validation except for a sticky, world-writable root-owned
ancestor such as `/tmp`. On WSL, keep the checkout and private files in the
Linux filesystem if a Windows drive lacks Unix metadata.

The installer tests run on Linux in the Quality Gates workflow and on an Apple
Silicon runner with the BSD userland in the macOS workflow. On both, they
execute the real local publication workflow against disposable HOME, Oh My
Zsh, and configuration trees, including trusted-alias resolution and the
`python3` checks. The root-owned system alias case needs a root-owned
`/var/lock` link, as on Ubuntu, and skips on macOS. The tests do not
install into a real Oh My Zsh or edit a real shell startup file, and the
Command Line Tools placeholder is simulated with an `xcode-select` mock. A
first installation on a Mac without the Command Line Tools, an Intel Mac, and
activation in a real interactive shell remain manual acceptance.

## Preview, authorization, and repeat runs

```zsh
zsh -f scripts/install.zsh --help
zsh -f scripts/install.zsh --dry-run
zsh -f scripts/install.zsh
```

Alternatively, use `bash scripts/install.sh` with the same flags. Flags are
exclusive. `--help` performs no dependency or installation-path preflight.
The Bash launcher's help also works without Zsh or Python. `--dry-run`
validates the proposed installation and prints its plan without creating
files, links, or directories. It requires the planning dependencies, including
Python 3.8 or newer. Unknown options and unexpected operands return `2` before
probes. Help, plans, prompts and diagnostics go to stderr.

The plan validates the installer files, the template, the Oh My Zsh
entrypoint, the plugin wrapper, the core and every shipped runtime module,
including the platform adapters. The three completion files and their
directory must belong to the current user. Each file needs a valid
`#compdef` declaration. The installer checks any adjacent `.zwc` file that
Zsh can load in place of sourced code, even an older one. The plugin binds
the completion declarations directly from their checked text.

Each checked file must be a readable regular file with one hard link, no
group or other write access and a size of at most 1 MiB. The installer
checks effective write and search access on the nearest existing parent
for each required creation. Reusing an existing object requires no write
access to its parent.

Execution displays the exact source, plugin entry, and configuration action
before confirmation. A declined prompt returns `0` without writes. Without a
terminal on both stdin and stderr, mutation requires an explicit `--yes`.

```zsh
zsh -f scripts/install.zsh --yes
```

`--yes` authorizes the displayed local plan and bypasses only the prompt. It
does not bypass safety checks or permit replacing another installation.

The installer handles the plugin entry according to its current state.

- An absent plugin entry receives a symbolic link to the reviewed source.
- An owned absolute or relative link is preserved only if it resolves to
  the reviewed checkout and the filesystem confirms the directory identity.
- A checkout already located at the plugin destination is preserved in place.
- Any unrelated existing destination is preserved and refused. Move or repair
  it explicitly after reviewing its contents.

When configuration is absent, the installer creates new private directories
with mode `700` and publishes the template with mode `600` without clobbering
an existing name. Existing configuration and its optional compiled companion
must belong to the current user. A `config.zsh.zwc` without `config.zsh`
blocks creation. If other users can read the configuration, the installer
preserves it and suggests `chmod -- 600 <path>`. If other users can modify
the configuration, it refuses installation.
The installer preserves existing files and safe directory permissions.

After confirmation the helper rebuilds the plan. It pins the publication
directories and checks file identities and SHA-256 digests again before
publishing the configuration and the plugin link. Each publication is
atomic. A later failure can leave an earlier valid object installed.
The command reports failure and retained progress. Resolve the problem
and rerun to reuse those objects. Validation, dependency and ordinary
application failures return `1`. Interruptions preserve `130` or `143`.

## Activate manually

Edit the `.zshrc` path printed in the installation instructions. Keep the
existing plugins and add `zdx-suite` **before** Oh My Zsh is sourced.

```zsh
plugins=(git zdx-suite)
source "$ZSH/oh-my-zsh.sh"
```

This illustrates ordering. Do not replace your other plugins or add a second
Oh My Zsh source line. The installer never parses or rewrites this shell code,
and installation success does not claim that activation has happened.

Open a fresh terminal or run `exec zsh`. Re-sourcing `.zshrc` after an update
can retain old definitions because the loaders use idempotency guards. Then
run `zdx --help` to inspect the launcher. Use `zdx sys --help` and
`zdx dev --help` for the System and Developer commands.

### Use ZDX without Oh My Zsh

For commands alone, source the reviewed checkout's `functions.zsh` in your
Zsh startup file. To include completions, initialize completion and then
source `zdx-suite.plugin.zsh`. Use one loading method and adjust the path
to your checkout. Skip `compinit` if your startup files already run it.

```zsh
autoload -Uz compinit
compinit
source "$HOME/zdx-suite/zdx-suite.plugin.zsh"
```

## Updates and removal

Re-running the installer repairs only its local integration. It never pulls
new commits. System's `update-zsh-plugins` recognizes an exact development link
to the active source when its owner and source checks pass, including a real
`.git` directory in an owned checkout below HOME. It skips Git operations
through that link. Review and update the source checkout explicitly with Git.
Other source layouts do not gain automatic System update support merely by
passing installation checks. For a normal clone placed
directly in the Oh My Zsh plugin directory, System owns the supported plugin
update workflow and its authorization. See [System](sys-menu.md) for its
checkout and origin checks. Start a fresh shell after either update path.

There is no installer removal command. Disable `zdx-suite` in the appropriate
plugins array first. Review the plugin entry before removing a link or
checkout manually, and keep user configuration unless you explicitly intend
to delete it.

## Trust and validation limits

The installer runs reviewed local code with the user's privileges. It is not
a sandbox, an updater, or a source-authentication mechanism. Python and Zsh
executables, system startup behavior, and filesystem semantics remain trusted
platform dependencies. Installation is stricter than manual loading. For
example, the runtime can accept trusted links to user configuration or a
read-only Nix store file, while installation requires a user-owned regular
configuration file. The installer does not load the checkout to check syntax
or behavior. Structural checks cannot establish that code is harmless or
rule out every concurrent same-user filesystem race.

Installer tests use disposable HOME and Oh My Zsh trees, local fixtures, and
mocked external boundaries, on Linux and on the macOS CI runner. They must
cover side-effect-free help/dry-run, non-interactive authorization, identical
versus unrelated destinations, private no-clobber configuration publication,
partial recovery, and launchers. See [testing.md](testing.md) for executed
coverage and remaining platform limits.
