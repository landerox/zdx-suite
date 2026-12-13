# ZDX documentation

ZDX 0.1.0 has one launcher and two suites. Run `zdx` to open the launcher, `zdx sys --help` to list the [25 System commands](user-guide.md#system-suite-sys-menu) or `zdx dev --help` to list the [26 Developer commands](user-guide.md#developer-suite-dev-menu).

## Using ZDX

| Task | Start here |
| --- | --- |
| Verify a release, preview the installer or activate a checkout | [Installation](installation.md) · [Release verification](../.github/SECURITY.md#verifying-release-artifacts) |
| Choose a command, check its flags or configure the shell | [User guide](user-guide.md) · [Configuration template](../.config/zdx/config.zsh.example) |
| See the launcher and the two health checks in action | [Menu inventory](menus.md) · [Demo transcript and recording guide](demo.md) |
| Check the scope of a host update or cleanup | [System contract](sys-menu.md) |
| Review a project update or find out which files cleanup can remove | [Developer contract](dev-menu.md) · [Cleanup safety](dev-menu.md#safety-model-for-cleanup) |
| Understand trust requirements or report a vulnerability | [Security assessment](security-assessment.md) · [Private reporting](../.github/SECURITY.md#reporting-a-vulnerability) |

## Working on ZDX

| Task | Reference |
| --- | --- |
| Set up a checkout and prepare a pull request | [Contributing](../.github/CONTRIBUTING.md) · [Agent instructions](../AGENTS.md) · [Contributor tooling](agent-tools.md) |
| Find the owner of a command or add one | [Suite map and inventories](suites.md) · [Engineering contract](development.md) |
| Structure a Zsh file or change a loader | [File and loader conventions](headers.md) |
| Design menu rows, key bindings and details panes | [Menu specification](menu-spec.md) · [Design rationale](menu-design.md) |
| Format a plan, result, error or JSON document | [Output specification](output-spec.md) |
| Run the local checks and understand CI coverage | [Testing standard](testing.md) · [Platform acceptance](roadmap.md#platform-acceptance) |
| Verify a release candidate and publish a signed tag | [Release procedure](release.md) · [Changelog](../CHANGELOG.md) |

The [project README](../README.md) has a quick start. The suite contracts define command behavior. The [roadmap](roadmap.md) separates tested behavior from checks that still need a real host.
