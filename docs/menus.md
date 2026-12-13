# Menu inventory

| Menu | Prompt | Selection | Contract |
| --- | --- | --- | --- |
| ZDX (`zdx`, `zdx-menu`) | `zdx >` | Opens one of two fixed suites: `Maintain Project (dev)` or `Maintain System (sys)` | [Suite inventory](suites.md) |
| System (`sys-menu`) | `sys >` | Diagnostics, resource browsers, updates and cleanup, in five sections | [System](sys-menu.md) |
| Developer (`dev-menu`) | `dev >` | Project inspection, quality gates, tests, security scans, dependency updates and cleanup, in six sections | [Developer](dev-menu.md) |

The three command menus use `label|command|description` records. System and Developer use `:` in the command field of section rows. Sections never dispatch, and the launcher has no sections. In `dev-menu --multi`, only eligible Developer tasks appear. They run in selection order until the batch finishes or an interruption stops it.

The System browsers for [services, ports and processes](sys-menu.md#resources) and [command history](sys-menu.md#telemetry-state) define their own fields and keys. Each picker shows the controls it supports.

Selection is validated against the invocation's exact row snapshot before dispatch. See the [menu specification](menu-spec.md) for the contract and the [menu design](menu-design.md) for its rationale.
