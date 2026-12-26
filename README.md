<h1 align="center">
  <img src="docs/assets/images/banner.svg" alt="ZDX Suite — Zsh Developer Experience" width="700">
</h1>

<p align="center">
  <a href="https://github.com/landerox/zdx-suite/actions/workflows/lint.yml"><img src="https://img.shields.io/github/actions/workflow/status/landerox/zdx-suite/lint.yml?branch=main&amp;label=Linux%20CI" alt="Linux CI on main"></a>
  <a href="https://github.com/landerox/zdx-suite/actions/workflows/macos.yml"><img src="https://img.shields.io/github/actions/workflow/status/landerox/zdx-suite/macos.yml?branch=main&amp;label=macOS" alt="macOS CI on main"></a>
  <a href="https://github.com/landerox/zdx-suite/releases/latest"><img src="https://img.shields.io/github/v/release/landerox/zdx-suite" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/landerox/zdx-suite" alt="MIT license"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#use">Examples</a> ·
  <a href="docs/user-guide.md">Guide</a> ·
  <a href="docs/README.md">All docs</a>
</p>

**ZDX Suite** brings system maintenance and project checks into Zsh on Linux, WSL and macOS. Open `zdx` to browse three searchable menus, or run any of the 51 suite commands directly.

![ZDX opens the System menu to check host health, then the Developer menu to check a Python project](.demo/demo.gif)

Type to filter, press **Enter** to select, **Ctrl-/** to toggle details and **Esc** to cancel. The [recorded tour](docs/demo.md#visible-sequence) runs two read-only health checks in a private workspace.

| Menu | What you can do | Try it |
| --- | --- | --- |
| Launcher · `zdx` or `zdx-menu` | Choose System or Developer. | `zdx --version` |
| [System](docs/sys-menu.md) · `sys-menu` | Inspect the host, manage services and review updates or cleanup. | `zdx sys sys-info --json` |
| [Developer](docs/dev-menu.md) · `dev-menu` | Check a project, run tests and review dependency updates or cleanup. | `zdx dev dev-clean-all --dry-run` |

Version **0.1.1** includes [25 System commands and 26 Developer commands](docs/suites.md). By default, `sys-info`, `sys-menu sys-info` and `zdx sys sys-info` call the same function.

## Requirements

- **Zsh 5.8.1 or newer** runs ZDX. The installer integrates a local checkout with [Oh My Zsh](https://ohmyz.sh/), which must already be installed, and needs Python 3.8 or newer. For a [standalone setup](docs/installation.md#use-zdx-without-oh-my-zsh), source `functions.zsh` for commands alone or load the plugin after `compinit` to include completions.
- **[fzf](https://github.com/junegunn/fzf)** powers interactive menus. Direct commands work without it. Install `jq` for JSON reports.
- **Python 3.11 or newer** supplies `tomllib` for Developer commands that read project metadata. ZDX checks `python3`, versioned interpreters from `python3.15` through `python3.11`, uv-managed Python and the project's `.venv`. Each command reports any other tools it needs.

On WSL, keep the checkout and private files in the Linux filesystem if a Windows drive lacks Unix metadata. On macOS, the installer needs a working Python; see [source review and prerequisites](docs/installation.md#source-review-and-prerequisites). ZDX skips the Apple placeholder when the Command Line Tools are missing. See [platform coverage](docs/roadmap.md#platform-acceptance).

## Install

For the signed 0.1.1 release, clone the repository.

```sh
git clone https://github.com/landerox/zdx-suite.git "$HOME/zdx-suite" &&
  cd "$HOME/zdx-suite"
```

[Trust the maintainer's signing keys](docs/installation.md#source-review-and-prerequisites) in that checkout, then verify the tag and switch to it. Stop if verification fails. To install from an archive, [verify the release archive](.github/SECURITY.md#verifying-release-artifacts) instead.

```sh
git verify-tag 0.1.1 &&
  git switch --detach 'refs/tags/0.1.1^{commit}'
```

Review the checkout before you run any of its scripts. Then preview the plan. The dry run prints the proposed paths and writes no files, links or directories.

```sh
zsh -f scripts/install.zsh --dry-run
```

If the plan is correct, run the installer from the verified checkout.

```sh
zsh -f scripts/install.zsh
```

The installer creates the plugin link and offers an initial configuration. It downloads nothing and leaves `.zshrc` untouched. [Add `zdx-suite` to your existing plugin list](docs/installation.md#activate-manually) before Oh My Zsh loads, run `exec zsh` or open a new terminal that starts Zsh, then run `zdx --help`.

## Use

```zsh
zdx                               # open the launcher
zdx sys --help                    # list System commands
zdx sys update-system --dry-run   # list applicable steps and available previews
zdx dev dev-check-health          # inspect the current Python project
zdx dev dev-clean-junk --dry-run  # list Windows and macOS metadata files
```

Use `--help` to check a command's scope. Plans, prompts and diagnostics go to stderr. Documented data such as JSON goes to stdout.

**Review cleanup targets before confirming.** The junk scan can include tracked metadata files in nested repositories. ZDX rechecks planned targets before removal. See the [user guide](docs/user-guide.md) for exclusions and examples.

**Run project checks only in a trusted checkout.** `zdx dev dev-run-all-checks` starts applicable checks immediately and shows a results table. Project hooks can install tools and rewrite files.

## Configure

ZDX works without configuration. When `~/.config/zdx/config.zsh` is absent, the installer can create it from the [commented template](.config/zdx/config.zsh.example). Put function overrides in `~/.config/zdx/overrides.zsh`. ZDX loads them last and preserves them when it loads a suite on first use.

Set `NO_COLOR=1` to disable color. `ZDX_FZF_PLAIN=1` also selects ASCII borders and controls. Row text can still contain Unicode.

## Security

Configuration, overrides, installed updaters and project hooks run with your privileges. ZDX checks ownership and permissions before loading user configuration. Read the [security assessment](docs/security-assessment.md) before automating changes and [report vulnerabilities privately](.github/SECURITY.md#reporting-a-vulnerability).

## Development and releases

Follow the [contributor setup](.github/CONTRIBUTING.md#local-setup) before running the local checks.

```sh
just sync
just pre-commit-install
just surfaces --strict
just check
```

Use signed commits with a DCO sign-off and a scoped Conventional Commit title. Pull requests to `main` require Linux quality gates, macOS BATS, DCO and CodeQL. The [release procedure](docs/release.md) covers signed numeric tags, source archives, SHA-256 checksums and build provenance.

[Documentation](docs/README.md) · [Changelog](CHANGELOG.md) · [MIT license](LICENSE)
