# README demo

The [README](../README.md) shows a real session in a private workspace.
The launcher opens the System menu for `sys-health`. The Developer menu then
runs `dev-check-health` in a small Python project. Both commands are
read-only. The first frame shows the open launcher so readers who disable
GIF autoplay can still see both suites and the keyboard shortcuts.

The default health tour avoids showing the host's inventory. The optional
summary tour runs `sys-info`, which prints host details including the CPU and
kernel. Both tours replace `.demo/demo.gif`. Review the visible output before
sharing either one.

## Recording choice

The README uses [VHS](https://github.com/charmbracelet/vhs). Its versioned
tape supports explicit screen waits and keyboard input in a real terminal
session. A GIF works directly in a Markdown image; the image's alternative text
and the written sequence below describe the tour without motion.

| Tool | Useful properties | Decision for this demo |
| --- | --- | --- |
| [VHS](https://github.com/charmbracelet/vhs) | Scripted terminal interaction, screen waits, GIF output | Selected: one tape renders the README image from a real session |
| [asciinema](https://docs.asciinema.org/getting-started/) with [agg](https://github.com/asciinema/agg) | Small text recordings; its web player supports seeking and copying text; agg renders a GIF | A good option for a documentation site with a player; adds a recorder and converter without improving the README image itself |
| [svg-term-cli](https://github.com/marionebl/svg-term-cli) | Scalable animated SVG from an asciicast | Useful for vector output; rendering varies by host and it adds another conversion pipeline |

GitHub lets readers control GIF autoplay through its
[accessibility settings](https://docs.github.com/en/account-and-profile/how-tos/account-settings/managing-accessibility-settings).

## Visible sequence

1. In `~/workspace/zdx-demo`, run `zdx`. The launcher names the directory and
   lists both suites: **Maintain Project (dev)** and **Maintain System
   (sys)**. Filter for `sys` and open the remaining row.
2. The System header shows the platform, environment, package manager and
   service manager. Filter for `health` and open **Run Health Check**. The
   report covers disk and inode use, memory, swap, zombie processes, failed
   services and kernel OOM events. It ends with a verdict. In the optional
   summary tour, filter for `system info` and open **Show System Info** to see
   the operating system, resources, shell and installed tools.
3. Run `zdx dev`. The Developer menu's header names the project, its Python
   stack, and its environment, and marks the actions whose tools the project
   lacks. Filter for `health` and open **Inspect Python Project Health**, which
   checks `pyproject.toml`, the `.venv`, `uv.lock`, and the toolchain and ends
   with `✔ Project health: all checks passed.`

Both tapes pause on each menu and result. The final scene shows the project
health check.

## Reproduce

From the repository root:

```sh
just demo          # README health tour with sys-health
just demo health   # same tour, selected explicitly
just demo summary  # optional host inventory with sys-info
```

Any other argument, or more than one, is a usage error with status `2` that
records nothing.

The recorder requires installed `zsh`, `fzf`, `git`, `uv`, `vhs`, `ttyd`,
`ffmpeg`, `ffprobe`, Python 3.11 or newer, and a working Chrome or Chromium
executable. It does not install tools or request a browser download. On Linux
it finds an installed browser on `PATH` or an existing Rod or Playwright
browser executable; an explicit existing executable can be selected with
`ZDX_DEMO_BROWSER=/absolute/path/to/chrome`. This selects the binary only, not
a personal browser profile. VHS uses its own browser discovery on macOS, so the
override is not a macOS portability promise.

The tape is maintained against VHS 0.12.1 and uses its `Wait+Screen` and
`Wait+Line` commands. After output longer than the screen, `Wait+Screen`
matches only the first rows of the terminal buffer, not the scrolled view. The
tape therefore waits for the prompt with `Wait+Line`, and each hidden check
clears the screen before it prints its marker. The current recording uses fzf
0.75.0, ttyd 1.7.4, FFmpeg 6.1.1, and DejaVu Sans Mono at 18 px on a
1180 × 700 canvas, about 100 columns, framed by a window bar and a rounded
border. The Moonlight II palette gives dim status details more contrast against
the dark background. ZDX uses its normal terminal colors. An already installed `jq` is exposed only to passive
menu availability checks.

`just demo-install` installs the recording tools with Homebrew on macOS, or
with the charm.sh APT repository on Debian and Ubuntu, which needs sudo. Read
it before use; `just demo` does not run it. Other systems can follow the
[official VHS installation instructions](https://github.com/charmbracelet/vhs#installation).
A compatible existing browser and font remain prerequisites.

## Environment and publication

[record.zsh](../.demo/record.zsh) resolves the renderer tools before starting
VHS, creates a unique directory with mode 700 under `${TMPDIR:-/tmp}`, and
starts the renderer with `env -i`. The recorded process gets private `HOME`,
`ZDOTDIR`, `TMPDIR`, and XDG directories, the path
`<recording root>/bin:/usr/bin:/bin:/usr/sbin:/sbin`, a UTF-8 locale, and empty
fzf defaults. macOS keeps `sysctl`, `softwareupdate`, `pkgutil`, and `lsof` in
`/usr/sbin`.
Inherited shell startup variables, Git and uv environment overrides,
credentials, and theme overrides do not enter that process.

The recorder builds the workspace before VHS starts. The project
`~/workspace/zdx-demo` is a uv project without dependencies, so uv creates its
`uv.lock` and `.venv` offline. The health check prints the path of the
interpreter it reads project metadata with. On Linux the recorder therefore
uses `/usr/bin/python3` when it is Python 3.11 or newer, and the recording
shows that path. Otherwise, and always on macOS, it links the first suitable
interpreter into the private path as `python3`, and the recording shows a path
under the recording root. The session loads this checkout's `functions.zsh` and
the three menu entrypoints directly, without depending on an installed plugin
or reading the operator's ZDX configuration.

[session.zsh](../.demo/session.zsh) requires the expected private paths and
the tour's System action in `ZDX_DEMO_SYSTEM_ACTION`. Any value other than
`sys-info` or `sys-health`
stops the session before it loads ZDX. Its guards let `zdx` route only to
`sys` and `dev`, and let exactly two actions run, each without arguments and
only in the project folder: the tour's System action and `dev-check-health`.
All three commands are `read-only` in the command inventories. Any other
route, action, argument, or folder records a denial and stops the session from
completing. The completion marker requires successful dispatches in that order,
one successful return from each menu and no denial. Cancelling a menu also
returns zero, so the recorder checks the actions separately.

The recorder requires that completion marker and a successful rendering. It
validates the raw GIF as an owned regular file with one hard link and the
expected codec, then always converts it with the installed FFmpeg to 10 frames
per second, a 64-color palette, and no dithering. `-fps_mode vfr` avoids adding
duplicate frames at the input rate. The tape captures at the same 10 fps. Font
size, canvas, and reading pauses remain unchanged by conversion. Conversion
runs in the same closed environment with `-nostdin -n`, writing a new private
file.

The converted GIF must be an owned regular file with one hard link, the
expected codec, and a size from 1 byte to 1 MiB, the limit that the
repository's large-file hook applies to every added file. A size rejection
reports the observed bytes and the permitted range. The recorder refuses a
destination that is a symlink, a directory, a file owned by another user or a
file with multiple hard links. It stages the new `demo.gif` in a private
directory under `.demo` and rechecks the original destination's identity, mode
and checksum. It renames the staged file over an unchanged original. If the
name was initially absent, it uses a hard link that refuses a collision and
then removes its staging link. A failed rendering, conversion or validation
leaves any existing GIF intact.

Cleanup checks the temporary root's device, inode, owner, mode, and owner
marker before removing it. A replaced root is retained with a diagnostic. These
checks reduce accidental deletion; they are not a defense against every
concurrent filesystem change by the same user. The outer invocation of `just`
remains part of the operator's environment. The renderer's isolation is not an
OS sandbox or a network firewall, and trusted installed tools can have their
own behavior. The workflow uploads nothing. The health check's PyPI
reachability probe is its only network request, and neither action changes
anything outside the recording root. The recorder does not disable Chromium's
sandbox.

## Review before publishing

In the summary tour the System scene shows the recording host's real
operating system, kernel, CPU, memory, disk usage, uptime, and tool versions,
and the path of the Zsh executable. It prints no host name and no network
address. Record it only on a host whose summary may be published.

In the health tour the System scene shows usage percentages for the root disk
(and a separate home filesystem), inodes, memory, and swap, the number of
zombie processes with their PIDs and command names, the names of failed
services, the number of kernel OOM events, the journal size, and a pending
reboot with the packages that requested it. It shows no operating-system
version, kernel, CPU, tool version, host name, or network address. A warning
in the System report describes the recording host. Inspect the process and
service names. The README image's alternative text describes the health
tour. Update it when switching tours.

Run `vhs validate` on both tapes, then the chosen tour. Inspect sample GIF
frames at the start, in both menus and after each health check. Verify that labels are readable, that menu
rows show no trailing `|`, and that no path under a home directory appears.
Check the artifact's size and duration with `ffprobe`. Confirm that both
actions completed in the intended order. The checked-in health tour runs for 27 seconds at 1180 × 700 pixels
and stays under the 1 MiB ceiling.

The isolated tests in [demo_recording.bats](../test/demo_recording.bats) run
the recorder with mocked rendering tools and a real `uv`. They cover hostile
inherited configuration, the workspace the recorder prepares, the routing and
action guards, completion only after the two actions, failed, incomplete, and
oversized recordings that preserve the previous GIF, a linked or concurrently
changed destination, first publication and refusal to clean a replaced
temporary directory. They also check that each
tour renders its own tape and allows only its own System action, that an
unknown tour records nothing, that each tape waits for the two commands its
session allows, that both are `read-only` in the inventories, and that the two
tapes differ only in the System scene. They do not run VHS, so they do not
prove what the GIF shows.

A recording is evidence for the host that produced it and for a synthetic
workspace. It is not evidence of rendering on another platform, a particular
user's keyboard mapping, or the behavior of backends the tour does not run. The
image's alternative text and this written sequence remain useful when animation
is disabled.
