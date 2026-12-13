# Suites and ownership map

ZDX 0.1.0 ships two suites and the `zdx-menu` launcher. The suites expose 51 public commands. Each row of a suite's inventory fixture names the command, its implementation module and its risk classification.

| Entry point | Commands | Ownership | Contract | Inventory |
| --- | ---: | --- | --- | --- |
| `sys-menu` | 25 | Host diagnostics, packages and tools, services, ports, processes, cleanup and telemetry | [System](sys-menu.md) | [`sys-public-commands.tsv`](../test/fixtures/sys-public-commands.tsv) |
| `dev-menu` | 26 | Project checks, dependency maintenance, reports, security scans and project-local cleanup | [Developer](dev-menu.md) | [`dev-public-commands.tsv`](../test/fixtures/dev-public-commands.tsv) |
| `zdx-menu`, `zdx` | | Opens the launcher. `zdx sys` and `zdx dev` forward literal arguments to their suite. `zdx --help` lists the routes and `zdx --version` reports the release. | [User guide](user-guide.md) | |

Every public command is also a shell command of its own: `sys-info` and `zdx sys sys-info` run the same function. Setting `ZDX_DIRECT_COMMANDS=0` registers only `zdx`, `zdx-menu`, `sys-menu` and `dev-menu` at startup; the direct names appear once their suite has loaded.

## Runtime architecture

```text
zdx-suite.plugin.zsh                 Oh My Zsh wrapper: loads the core, binds completions
  -> functions.zsh                   core: configuration, lazy loading, output, probes, timing, telemetry
    -> functions/<suite>-menu.zsh    public loader and router (zdx, sys, dev)
      -> functions/<suite>-common.zsh
        -> functions/<suite>/*.zsh   feature modules (sys, dev)
```

Oh My Zsh sources `zdx-suite.plugin.zsh`, which loads `functions.zsh` and registers the three completion files. Direct Zsh users can source `functions.zsh`. The core reads trusted configuration from `~/.config/zdx/config.zsh`, registers a lazy stub for every public command, provides timing, opt-in telemetry, bounded probes and output services, and loads trusted `~/.config/zdx/overrides.zsh` last. Each entry point loads its own common file and feature modules in dependency order on first use. `ZDX_EAGER_LOAD=1` loads every suite at startup instead.

System owns installed tools and package-manager updates. Developer delegates the host uv update to System through its public dispatcher. Run `dev-update-python` separately from `dev-update-all`. It selects a CPython minor from the project's `.venv` and updates the user's uv-managed installation, which other projects may share. That command leaves `.venv` in place. Other Developer commands, including `dev-update-lock`, can sync the project environment with uv. Package installation belongs to the host administrator.

## Public command inventory rules

The functions, dispatch arms, menu records, help, completions, lazy registration, test fixtures and suite documentation describe the same commands. Run `just surfaces --strict` to check both inventories and the launcher's registrations. See the [engineering contract](development.md#adding-a-public-command), [output specification](output-spec.md) and [menu specification](menu-spec.md).
