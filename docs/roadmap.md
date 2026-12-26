# Roadmap

## Versions 0.1.0 and 0.1.1

The initial release contains 51 suite commands. System provides 25 and Developer provides 26. The `zdx` launcher routes to both. Version 0.1.1 is a maintenance release with the same commands. The [suite inventory](suites.md) and the suite fixtures define the supported surface, and the [changelog](../CHANGELOG.md) describes each release.

## Platform acceptance

CI runs the isolated BATS suite on Ubuntu and on an Apple Silicon Mac with BSD tools. The [testing standard](testing.md#continuous-integration) lists the jobs and the boundaries they simulate. The following checks still require separate authorization and a real host.

- Destructive actions, package-manager transactions and privileged service operations, including sudo timestamp renewal during a long update.
- The `sys-wsl` review on WSL 2 and WSL 1, including disabled interop, DrvFs permissions and a real `.wslconfig`.
- Native Mac checks for launchd, `softwareupdate` and Homebrew casks, including coverage on Intel hardware. Verify the first installation without the Command Line Tools and activation in a fresh interactive shell.
- Native Terminal.app and iTerm2 rendering of the menus on light and dark profiles.
- Live PyPI, GitHub and linter boundaries, including an end-to-end Developer update.

Use the `zdx-host-acceptance` skill described in [contributor tooling](agent-tools.md) to record what was verified. See the [testing standard](testing.md) and [security assessment](security-assessment.md).

## New features

This roadmap lists no planned features. A new command needs an owner in the [suite map](suites.md) and follows [adding a public command](development.md#adding-a-public-command).
