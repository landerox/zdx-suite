# Repository configuration

This directory contains repository-owned configuration that its consumers can
load through an explicit path.

| Path | Consumer |
| --- | --- |
| `markdownlint.yaml` | The pre-commit Markdownlint hook and `dev-run-markdownlint` |
| `zdx/config.zsh.example` | The installer and the documented user-configuration workflow |

Some files must remain in their canonical discovery locations:

| Path | Why it stays outside `.config` |
| --- | --- |
| `.pre-commit-config.yaml` | Pre-commit autodiscovery and the Developer suite transaction contract |
| `pyproject.toml`, `uv.lock`, `.python-version` | Python and uv project discovery |
| `Justfile` | Default `just` discovery |
| `.gitignore` | Git path semantics |
| `.github/` | GitHub Actions, templates, and repository metadata discovery |
| `AGENTS.md` | Assistant instruction discovery |

The reproducible tapes `.demo/demo.tape` and `.demo/demo-health.tape` and
their recording scripts remain next to the generated `.demo/demo.gif` they
own. Gitleaks, Actionlint, Zizmor and
ShellCheck use their defaults or the inline settings in
`.pre-commit-config.yaml`, so the repository carries no standalone
configuration files for them.
