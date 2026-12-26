#!/usr/bin/env python3
"""Private filesystem primitives for the local Zsh installer (Python 3.8+)."""

from collections import deque
import hashlib
import json
import os
import re
import secrets
import shlex
import signal
import stat
import sys


# Keep this list independent of the checkout being validated. Discovering files
# with a glob would approve an installation missing an entire suite.
_MODULES = (
    "zdx-menu", "zdx-common", "zdx-version",
    "dev-menu", "dev-common", "dev/dev-state", "dev/dev-report", "dev/dev-pypi",
    "dev/dev-update-transaction", "dev/dev-update-specifiers", "dev/dev-update-deps",
    "dev/dev-update-precommit", "dev/dev-update-actions", "dev/dev-update-python",
    "dev/dev-update", "dev/dev-checks", "dev/dev-security", "dev/dev-clean",
    "sys-menu", "sys-common", "sys/sys-capabilities", "sys/adapters/sys-linux",
    "sys/adapters/sys-wsl", "sys/adapters/sys-macos", "sys/sys-update-apt-keys",
    "sys/sys-update-apt", "sys/sys-update-packages", "sys/sys-update-git",
    "sys/sys-update-tools", "sys/sys-update", "sys/sys-clean", "sys/sys-diag",
    "sys/sys-wsl-config", "sys/sys-shell-diag", "sys/sys-telemetry", "sys/sys-services",
    "sys/sys-processes", "sys/sys-ports",
)


# Publication only looks up and creates names, so it must not need to list a
# directory: /home is often search-only on shared hosts. macOS has no O_PATH.
_SEARCH_ONLY = getattr(os, "O_PATH", 0)
_OPEN_DIRECTORY = (_SEARCH_ONLY or os.O_RDONLY) | os.O_DIRECTORY | os.O_NOFOLLOW


class InstallError(Exception):
    """A validated installation cannot proceed safely."""


def _zdx_install_identity(info):
    # Creating a child changes directory link counts, not the directory's identity.
    links = 0 if stat.S_ISDIR(info.st_mode) else info.st_nlink
    return [info.st_dev, info.st_ino, info.st_uid, info.st_mode, links]


def _zdx_install_accounts(path):
    # Account files are not required to be UTF-8, and only equality matters.
    with open(path, encoding="utf-8", errors="surrogateescape", newline="\n") as stream:
        return [line.rstrip("\n").split(":") for line in stream]


def _zdx_install_owner_only_write(info):
    """Same rule as _zdx_owner_only_write in functions.zsh, which explains it."""
    if not info.st_mode & 0o022:
        return True
    return not info.st_mode & 0o002 and _zdx_install_private_group(info)


def _zdx_install_private_group(info):
    """True when the group of the current user's file lets no other account in."""
    if info.st_uid != os.geteuid() or info.st_uid == 0:
        return False
    if sys.platform == "darwin":
        return info.st_gid == 80
    if not sys.platform.startswith("linux"):
        return False
    try:
        accounts = _zdx_install_accounts("/etc/passwd")
        groups = _zdx_install_accounts("/etc/group")
    except OSError:
        return False
    uid, gid = [str(info.st_uid)], [str(info.st_gid)]
    own = [entry for entry in accounts if entry[2:3] == uid]
    primary = [entry for entry in accounts if entry[3:4] == gid]
    groups = [entry for entry in groups if entry[2:3] == gid]
    if any(len(entry) != 7 or not entry[0] for entry in own + primary) \
            or any(len(entry) != 4 or not entry[0] for entry in groups):
        return False
    names = {entry[0] for entry in own}
    members = {entry[0] for entry in primary}
    members.update(name for entry in groups for name in entry[3].split(",") if name)
    return bool(names and groups and members) and members <= names


def _zdx_install_path(value):
    if not value or not os.path.isabs(value) or any(ord(c) < 32 or ord(c) == 127 for c in value):
        raise InstallError("installation paths must be absolute and contain no control characters")
    if ".." in value.split("/"):
        raise InstallError("installation paths cannot contain '..' components: " + value)
    return os.path.normpath("/" + value.lstrip("/"))


def _zdx_install_resolve_aliases(path, nodes=None, allow_leaf=False, home=None):
    """Walk each link target in filesystem order, including relative targets."""
    if nodes is None:
        nodes = {}
    current = "/"
    pending = deque(part for part in path.split("/") if part and part != ".")
    depth = 0
    while pending:
        part = pending.popleft()
        if part == "..":
            _zdx_install_inspect(current, nodes, directory=True)
            current = os.path.dirname(current)
            continue
        candidate = os.path.join(current, part)
        try:
            info = os.lstat(candidate)
        except FileNotFoundError:
            # A missing component cannot be traversed to reach a later '..'.
            return _zdx_install_path(os.path.join(candidate, *pending))
        if not stat.S_ISLNK(info.st_mode):
            if not stat.S_ISDIR(info.st_mode):
                raise InstallError("expected a real directory: " + candidate)
            current = candidate
            continue
        depth += 1
        if depth > 40:
            raise InstallError("too many symbolic links in installation path: " + path)
        below_home = home and os.path.commonpath((home, candidate)) == home
        user_alias = (info.st_uid == os.geteuid() and (pending or allow_leaf)
                      and _zdx_install_owner_only_write(os.lstat(current)))
        if below_home or (info.st_uid != 0 and not user_alias):
            raise InstallError("untrusted symbolic link in installation path: " + candidate)
        _zdx_install_inspect(current, nodes, directory=True)
        nodes[candidate] = _zdx_install_identity(info)
        target = os.readlink(candidate)
        if any(ord(c) < 32 or ord(c) == 127 for c in target):
            raise InstallError("control character in symbolic link target: " + candidate)
        if os.path.isabs(target):
            current = "/"
        pending.extendleft(part for part in reversed(target.split("/")) if part and part != ".")
    return current


def _zdx_install_safe(info, path, directory=False, private=False, own=False):
    mode = info.st_mode
    if info.st_uid not in ((os.geteuid(),) if own else (0, os.geteuid())):
        raise InstallError("untrusted owner: " + path)
    if directory:
        if not stat.S_ISDIR(mode):
            raise InstallError("expected a real directory: " + path)
        sticky_root = not own and info.st_uid == 0 and mode & stat.S_ISVTX and mode & 0o002
        if not sticky_root and not _zdx_install_owner_only_write(info):
            raise InstallError("other users can write in " + path
                               + "; restrict it with: chmod -- go-w " + shlex.quote(path))
    else:
        if not stat.S_ISREG(mode) or info.st_nlink != 1:
            raise InstallError("expected a regular file with one hard link: " + path)
        if not _zdx_install_owner_only_write(info):
            raise InstallError("other users can modify " + path + "; restrict it with: chmod -- "
                               + ("600 " if private else "go-w ") + shlex.quote(path))
        if not mode & 0o444:
            raise InstallError("file is not readable: " + path)


def _zdx_install_inspect(path, nodes, optional=False, directory=False, private=False, own=False):
    """Inspect every component without following symlinks; remember object identity."""
    current = "/"
    parts = path.strip("/").split("/") if path != "/" else []
    info = os.lstat("/")
    _zdx_install_safe(info, "/", directory=True, own=own and path == "/")
    nodes["/"] = _zdx_install_identity(info)
    for index, part in enumerate(parts):
        current = os.path.join(current, part)
        final = index == len(parts) - 1
        try:
            info = os.lstat(current)
        except FileNotFoundError:
            if optional:
                nodes[current] = None
                return None
            raise InstallError("required path does not exist: " + current)
        _zdx_install_safe(info, current, directory=directory if final else True,
                          private=private if final else False, own=own if final else False)
        nodes[current] = _zdx_install_identity(info)
    return info


def _zdx_install_read(path, nodes, private=False, own=False):
    info = _zdx_install_inspect(path, nodes, private=private, own=own)
    descriptor = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(descriptor, "rb") as stream:
        if _zdx_install_identity(os.fstat(stream.fileno())) != _zdx_install_identity(info):
            raise InstallError("file changed during validation: " + path)
        data = stream.read(1024 * 1024 + 1)
        if len(data) > 1024 * 1024:
            raise InstallError("installer input exceeds 1 MiB: " + path)
    return data


def _zdx_install_check_access(path, needed, purpose):
    effective = os.access in os.supports_effective_ids
    if not effective and (os.geteuid() != os.getuid() or os.getegid() != os.getgid()):
        raise InstallError("cannot check effective permissions: " + path)
    if not os.access(path, needed, effective_ids=effective):
        raise InstallError(purpose + " access to: " + path)


def _zdx_install_check_creation(path, nodes):
    """Only a planned creation needs write access to an existing directory."""
    parent = os.path.dirname(path)
    while parent != "/" and nodes.get(parent) is None:
        parent = os.path.dirname(parent)
    _zdx_install_check_access(parent, os.W_OK | os.X_OK, "creation needs write and search")


def _zdx_install_check_reading(path, nodes):
    """Without search-only descriptors, publication opens every directory for reading."""
    current = "/"
    for part in path.strip("/").split("/"):
        current = os.path.join(current, part)
        if nodes.get(current) is None:
            return
        _zdx_install_check_access(current, os.R_OK | os.X_OK, "publication needs read and search")


def _zdx_install_plan(inputs, announce=False):
    source, original_home, omz, custom, profile = [_zdx_install_path(value) for value in inputs]
    nodes = {}
    hashes = {}
    home = _zdx_install_resolve_aliases(original_home, nodes, allow_leaf=True)
    source = _zdx_install_resolve_aliases(source, nodes, allow_leaf=True)

    def home_path(value):
        if value == original_home or value.startswith(original_home.rstrip("/") + "/"):
            return os.path.normpath(os.path.join(home, value[len(original_home):].lstrip("/")))
        return _zdx_install_resolve_aliases(value, nodes, home=home)

    # Resolve aliases at the HOME boundary, then inspect every descendant.
    omz, custom = home_path(omz), home_path(custom)
    target = os.path.join(custom, "plugins", "zdx-suite")

    def reserve(path):
        # Even a currently absent file must not become a plugin directory.
        if target.startswith(path + "/"):
            raise InstallError("plugin directory would replace a file path: " + path)

    def record(path, optional=False, own=False, private=False):
        reserve(path)
        if optional and _zdx_install_inspect(path, nodes, optional=True, own=own, private=private) is None:
            nodes[path] = None
            return None
        data = _zdx_install_read(path, nodes, own=own, private=private)
        hashes[path] = hashlib.sha256(data).hexdigest()
        return data

    def record_source(path):
        if not record(path):
            raise InstallError("empty source file: " + path)
        # Zsh may prefer compiled code, even when the source is still present.
        record(path + ".zwc", optional=True)

    _zdx_install_inspect(home, nodes, directory=True, own=True)
    source_info = os.lstat(source)
    if source_info.st_uid == os.geteuid() and not _zdx_install_owner_only_write(source_info):
        # The files of such a checkout share the problem, so name one remedy.
        raise InstallError("other users can write in the checkout; restrict it with: chmod -R -- go-w "
                           + shlex.quote(source))
    source_info = _zdx_install_inspect(source, nodes, directory=True)
    _zdx_install_inspect(omz, nodes, directory=True)
    record_source(os.path.join(omz, "oh-my-zsh.sh"))
    for relative in ("scripts/install.sh", "scripts/install.zsh", "scripts/install_fs.py",
                     ".config/zdx/config.zsh.example"):
        record(os.path.join(source, relative))
    record_source(os.path.join(source, "functions.zsh"))
    record_source(os.path.join(source, "zdx-suite.plugin.zsh"))
    for module in _MODULES:
        record_source(os.path.join(source, "functions", module + ".zsh"))
    completions = os.path.join(source, "completions")
    _zdx_install_inspect(completions, nodes, directory=True, own=True)
    for name in ("_dev-menu", "_sys-menu", "_zdx-menu"):
        path = os.path.join(completions, name)
        declaration, newline, _ = record(path, own=True).partition(b"\n")
        if not newline or not re.fullmatch(rb"#compdef( [a-z][a-z0-9-]*)+", declaration):
            raise InstallError("invalid completion declaration: " + path)

    parent = os.path.dirname(target)
    _zdx_install_inspect(parent, nodes, optional=True, directory=True)
    try:
        target_info = os.lstat(target)
    except FileNotFoundError:
        target_info = None
    if target_info is None:
        _zdx_install_check_creation(target, nodes)
        nodes[target] = None
        link_needed = True
    elif stat.S_ISLNK(target_info.st_mode):
        linked = os.path.join(parent, os.readlink(target))
        if (target_info.st_uid != os.geteuid()
                or _zdx_install_resolve_aliases(linked, nodes, home=home) != source
                or not os.path.samestat(source_info, os.stat(target))):
            raise InstallError("plugin target is a different or untrusted symlink: " + target)
        nodes[target] = _zdx_install_identity(target_info)
        link_needed = False
    elif target == source and stat.S_ISDIR(target_info.st_mode):
        link_needed = False
    else:
        raise InstallError("plugin target already belongs to another path: " + target)
    config_dir = os.path.join(home, ".config", "zdx")
    config = os.path.join(config_dir, "config.zsh")
    # The installer never opens these files, but the user creates them later.
    for path in (os.path.join(config_dir, "overrides.zsh"),
                 os.path.join(config_dir, "overrides.zsh.zwc"),
                 os.path.join(os.path.realpath(profile), ".zshrc")):
        reserve(path)
    _zdx_install_inspect(config_dir, nodes, optional=True, directory=True, own=True)
    config_data = record(config, optional=True, private=True, own=True)
    compiled = record(config + ".zwc", optional=True, own=True)
    if config_data is None:
        if compiled is not None:
            raise InstallError("compiled configuration without its source: " + config + ".zwc")
        _zdx_install_check_creation(config, nodes)
    if not _SEARCH_ONLY:
        for path in (parent, config_dir):
            _zdx_install_check_reading(path, nodes)
    plan = {"inputs": inputs, "source": source, "target": target, "config": config,
            "link_needed": link_needed, "config_needed": config_data is None,
            "nodes": nodes, "hashes": hashes}
    if announce:
        print("installer: validated local integration plan", file=sys.stderr)
        print("  Checkout: " + source, file=sys.stderr)
        print("  Plugin: " + ("create link " if link_needed else "preserve ") + target, file=sys.stderr)
        print("  Config: " + ("create private file " if config_data is None else "preserve ") + config, file=sys.stderr)
        if config_data is not None:
            info = os.lstat(config)
            if info.st_mode & 0o004 or info.st_mode & 0o040 and not _zdx_install_private_group(info):
                print("  Warning: other users can read " + config + "; restrict it with: chmod -- 600 "
                      + shlex.quote(config), file=sys.stderr)
        print("  Missing parent directories will be created with mode 700; shell profiles remain for manual activation.", file=sys.stderr)
    return plan


def _zdx_install_open_dir(path, plan, created):
    """Pin validated directories; create missing components without replacing names."""
    descriptor = os.open("/", _OPEN_DIRECTORY)
    current = "/"
    try:
        for part in path.strip("/").split("/"):
            if not part:
                continue
            current = os.path.join(current, part)
            expected = created.get(current, plan["nodes"].get(current))
            made = False
            try:
                child = os.open(part, _OPEN_DIRECTORY, dir_fd=descriptor)
            except FileNotFoundError:
                if expected is not None:
                    raise InstallError("directory disappeared before publication: " + current)
                os.mkdir(part, 0o700, dir_fd=descriptor)
                created[current] = None
                made = True
                child = os.open(part, _OPEN_DIRECTORY, dir_fd=descriptor)
            try:
                info = os.fstat(child)
                _zdx_install_safe(info, current, directory=True, own=made)
                if made:
                    if info.st_mode & 0o777 != 0o700:
                        raise InstallError("new directory is not private: " + current)
                    created[current] = _zdx_install_identity(info)
                elif _zdx_install_identity(info) != expected:
                    raise InstallError("directory changed before publication: " + current)
            except BaseException:
                os.close(child)
                raise
            os.close(descriptor)
            descriptor = child
        return descriptor
    except BaseException:
        os.close(descriptor)
        raise


def _zdx_install_revalidate(plan, created, parents):
    for path, identity in {**plan["nodes"], **created}.items():
        if identity is None:
            try:
                os.lstat(path)
            except FileNotFoundError:
                continue
            raise InstallError("path appeared before publication: " + path)
        elif _zdx_install_identity(os.lstat(path)) != identity:
            raise InstallError("path changed before publication: " + path)
    for path, digest in plan["hashes"].items():
        private = path == plan["config"]
        data = _zdx_install_read(path, {}, private=private, own=private)
        if hashlib.sha256(data).hexdigest() != digest:
            raise InstallError("file changed before publication: " + path)
    for path, descriptor in parents:
        if _zdx_install_identity(os.lstat(path)) != _zdx_install_identity(os.fstat(descriptor)):
            raise InstallError("publication parent moved: " + path)


def _zdx_install_unstage(staging, identity, config_fd):
    info = os.stat(staging, dir_fd=config_fd, follow_symlinks=False)
    # Publishing adds one hard link. Every other identity field must match.
    if _zdx_install_identity(info)[:4] != identity[:4]:
        raise InstallError("staging identity changed")
    os.unlink(staging, dir_fd=config_fd)


def _zdx_install_apply(plan):
    fresh = _zdx_install_plan(plan["inputs"])
    if fresh != plan:
        raise InstallError("installation paths or source changed; review a new --dry-run")
    # Track the expected state after each publication without changing the preview.
    plan = fresh
    # Only this short-lived helper's mask changes; preserve the invoking shell.
    os.umask(0o077)
    created = {}
    published = []
    config_fd = None
    staging = None
    staging_identity = None
    try:
        # Pin both publication parents before publishing either final object.
        target_fd = _zdx_install_open_dir(os.path.dirname(plan["target"]), plan, created)
        try:
            config_fd = _zdx_install_open_dir(os.path.dirname(plan["config"]), plan, created)
            template = os.path.join(plan["source"], ".config/zdx/config.zsh.example")
            data = _zdx_install_read(template, {})
            parents = ((os.path.dirname(plan["target"]), target_fd),
                       (os.path.dirname(plan["config"]), config_fd))
            _zdx_install_revalidate(plan, created, parents)
            if hashlib.sha256(data).hexdigest() != plan["hashes"][template]:
                raise InstallError("configuration template changed before publication")
            if plan["config_needed"]:
                staging = ".zdx-install-" + secrets.token_hex(16)
                descriptor = os.open(staging, os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                                     0o600, dir_fd=config_fd)
                with os.fdopen(descriptor, "w+b") as stream:
                    staging_identity = _zdx_install_identity(os.fstat(descriptor))
                    os.fchmod(descriptor, 0o600)
                    staging_identity = _zdx_install_identity(os.fstat(descriptor))
                    stream.write(data)
                    stream.flush()
                    os.fsync(stream.fileno())
                    _zdx_install_revalidate(plan, created, parents)
                    stream.seek(0)
                    named = os.stat(staging, dir_fd=config_fd, follow_symlinks=False)
                    if (_zdx_install_identity(named) != staging_identity
                            or _zdx_install_identity(os.fstat(stream.fileno())) != staging_identity
                            or hashlib.sha256(stream.read(len(data) + 1)).hexdigest() != plan["hashes"][template]):
                        raise InstallError("configuration staging changed before publication")
                    os.link(staging, "config.zsh", src_dir_fd=config_fd, dst_dir_fd=config_fd, follow_symlinks=False)
                published.append(plan["config"])
                _zdx_install_unstage(staging, staging_identity, config_fd)
                staging = None
                plan["nodes"][plan["config"]] = staging_identity
                plan["hashes"][plan["config"]] = plan["hashes"][template]
                _zdx_install_revalidate(plan, created, parents)
            if plan["link_needed"]:
                os.symlink(plan["source"], "zdx-suite", dir_fd=target_fd)
                published.append(plan["target"])
        finally:
            os.close(target_fd)
    except BaseException:
        if published or created:
            print("installer: interrupted or failed after creating these paths; review them and retry:", file=sys.stderr)
            for path in list(created) + published:
                print("  " + path, file=sys.stderr)
        raise
    finally:
        if config_fd is not None:
            pending_error = sys.exc_info()[1]
            try:
                if staging is not None and staging_identity is not None:
                    _zdx_install_unstage(staging, staging_identity, config_fd)
            except FileNotFoundError:
                pass
            except (OSError, InstallError) as error:
                retained = os.path.join(os.path.dirname(plan["config"]), staging)
                messages = ("private staging cleanup failed: " + str(error),
                            "retained " + retained + "; review it and " + plan["config"]
                            + " before retrying; a published config may still have two hard links.")
                if pending_error is None:
                    raise InstallError("; ".join(messages))
                for message in messages:
                    print("installer: " + message, file=sys.stderr)
            finally:
                os.close(config_fd)


def _zdx_install_main():
    def interrupted(signum, _frame):
        raise KeyboardInterrupt(signum)
    for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(signum, interrupted)
    try:
        if sys.version_info < (3, 8):
            raise InstallError("Python 3.8 or newer is required")
        if len(sys.argv) == 7 and sys.argv[1] == "plan":
            print(json.dumps(_zdx_install_plan(sys.argv[2:], announce=True), sort_keys=True))
        elif sys.argv[1:] == ["apply"]:
            _zdx_install_apply(json.load(sys.stdin))
        else:
            raise InstallError("private installer helper: invalid invocation")
        return 0
    except KeyboardInterrupt as error:
        signum = error.args[0] if error.args else signal.SIGINT
        print("installer: interrupted; integration was not declared complete.", file=sys.stderr)
        return 130 if signum == signal.SIGINT else 143
    except (InstallError, OSError, ValueError, KeyError) as error:
        print("installer: " + str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(_zdx_install_main())
