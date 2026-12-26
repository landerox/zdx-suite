#!/usr/bin/env zsh
# =============================================================================
# Dev Update Transaction: workspaces, fingerprints, publication, rollback
# =============================================================================
#
# Loaded by dev-menu.zsh after dev-common.zsh and dev-state.zsh.
# Safe to re-source; defines functions only.
#

if [[ -n "${_DEV_UPDATE_TRANSACTION_SOURCED:-}" ]] \
  && (( ${+functions[_dev_update_rollback_pyproject]} )); then
  typeset -g +x _DEV_UPDATE_TRANSACTION_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _DEV_UPDATE_TRANSACTION_SOURCED

# The size above which every pyproject.toml parser refuses the file (2 MiB).
# The update applies it to its first read, before any private snapshot.
typeset -gi _DEV_UPDATE_PYPROJECT_MAX_BYTES=2097152

# A child can receive a signal that this shell does not. Records the first 130
# or 143 in the caller's interrupted, so its checks stop and keep that status.
# Usage: _dev_update_note_signal <status>
# Status: 130 or 143 when <status> is one, and 1 otherwise.
_dev_update_note_signal() {
  (( $1 == 130 || $1 == 143 )) || return 1
  [[ "${interrupted-}" == 0 ]] && interrupted=$1
  return "$1"
}

# Fingerprints one regular, non-symlink file. Device and inode protect the
# selected object while the digest protects its exact contents. The open never
# blocks, so a FIFO or device at the path is refused instead of waited for.
# With <max-bytes>, a larger file is refused before its contents are read and
# the read stops once it passes the limit.
# Usage: _dev_update_file_fingerprint <file> [max-bytes]
# Status: 0 with the fingerprint in REPLY, 4 for a file above <max-bytes>,
#         130 or 143 on interruption, and 1 for any other refusal.
_dev_update_file_fingerprint() {
  local file_path="$1"
  local max_bytes="${2:-}"
  REPLY=""
  [[ -z "$max_bytes" || ( "$max_bytes" == <-> && ${#max_bytes} -le 15 ) ]] \
    || return 1

  # The commands that publish fingerprinted files already require the
  # metadata interpreter, so this resolution is normally remembered.
  _dev_python_toml_resolve || _dev_update_note_signal $? || return
  local fingerprint_python="$REPLY"
  REPLY=""

  local fingerprint=""
  local -i fingerprint_status=0
  fingerprint=$(command "$fingerprint_python" -I -S - "$file_path" \
    "$max_bytes" <<'PY_FINGERPRINT' 2>/dev/null
import hashlib
import os
import stat
import sys

path = sys.argv[1]
limit = int(sys.argv[2]) if sys.argv[2] else -1
flags = os.O_RDONLY | getattr(os, "O_CLOEXEC", 0)
flags |= getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
descriptor = os.open(path, flags)
try:
    before = os.fstat(descriptor)
    linked_before = os.lstat(path)
    if not stat.S_ISREG(before.st_mode):
        raise SystemExit(1)
    if (linked_before.st_dev, linked_before.st_ino) != (
        before.st_dev,
        before.st_ino,
    ):
        raise SystemExit(1)
    if 0 <= limit < before.st_size:
        raise SystemExit(4)

    digest = hashlib.sha256()
    length = 0
    while True:
        chunk = os.read(descriptor, 1024 * 1024)
        if not chunk:
            break
        length += len(chunk)
        if 0 <= limit < length:
            raise SystemExit(4)
        digest.update(chunk)

    after = os.fstat(descriptor)
    linked_after = os.lstat(path)
    stable_before = (
        before.st_dev,
        before.st_ino,
        before.st_size,
        before.st_mtime_ns,
        stat.S_IMODE(before.st_mode),
    )
    stable_after = (
        after.st_dev,
        after.st_ino,
        after.st_size,
        after.st_mtime_ns,
        stat.S_IMODE(after.st_mode),
    )
    if stable_before != stable_after:
        raise SystemExit(1)
    if (linked_after.st_dev, linked_after.st_ino) != (
        after.st_dev,
        after.st_ino,
    ):
        raise SystemExit(1)

    print(
        f"{after.st_dev}:{after.st_ino}:{after.st_size}:"
        f"{after.st_mtime_ns}:{stat.S_IMODE(after.st_mode)}:"
        f"{digest.hexdigest()}"
    )
finally:
    os.close(descriptor)
PY_FINGERPRINT
  ) || fingerprint_status=$?
  if (( fingerprint_status != 0 )); then
    if (( fingerprint_status == 130 || fingerprint_status == 143 )); then
      _dev_update_note_signal "$fingerprint_status"
      return
    fi
    [[ -n "$max_bytes" ]] && (( fingerprint_status == 4 )) && return 4
    return 1
  fi

  [[ -n "$fingerprint" ]] || return 1
  REPLY="$fingerprint"
}

# REPLY: the initial fingerprint shared by both specifier transactions.
_dev_update_pyproject_fingerprint() {
  # The first read enforces the parser's size limit through a non-blocking
  # descriptor, before the file is hashed whole or copied.
  local -i initial_status=0
  _dev_update_file_fingerprint "$1" \
    "$_DEV_UPDATE_PYPROJECT_MAX_BYTES" || initial_status=$?
  if (( initial_status == 130 || initial_status == 143 )); then
    return "$initial_status"
  elif (( initial_status == 4 )); then
    _dev_error "Refusing to parse a pyproject.toml larger than 2 MiB."
    return 1
  elif (( initial_status != 0 )); then
    _dev_error \
      "pyproject.toml must be a regular, non-symlink file before it can be updated."
    return 1
  fi
  return 0
}

# stdout: device:inode for an owner-controlled regular file.
_dev_update_file_object_identity() {
  local file_path="$1"
  local label="${2:-temporary file}"
  local owned_identity
  owned_identity=$(
    _dev_owned_file_identity "$file_path" "$label"
  ) || return 1
  [[ "$owned_identity" != "absent" ]] || return 1

  local device="${owned_identity%%:*}"
  local identity_tail="${owned_identity#*:}"
  local inode="${identity_tail%%:*}"
  print -r -- "${device}:${inode}"
}

_dev_update_fingerprint_mode() {
  local without_digest="${1%:*}"
  REPLY="${without_digest##*:}"
}

_dev_update_temp_root_identity() {
  _dev_temp_root_identity "$1"
}

# stdout: device:inode for one private workspace directly below temp_root.
_dev_update_workspace_identity() {
  local workspace_dir="$1"
  local temp_root="$2"
  local literal="${workspace_dir:a}"

  if [[ "$literal" != "${workspace_dir:A}" \
    || "${literal:h}" != "${temp_root:a}" \
    || ! -d "$literal" || -L "$literal" ]]; then
    return 1
  fi

  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A metadata=()
  zstat -H metadata -- "$literal" 2>/dev/null || return 1
  if (( metadata[uid] != EUID || (metadata[mode] & 8#77) != 0 )); then
    return 1
  fi

  print -r -- "${metadata[device]}:${metadata[inode]}"
}

_dev_update_workspace_validate() {
  local temp_root="$1"
  local expected_root_identity="$2"
  local workspace_dir="$3"
  local expected_workspace_identity="$4"

  local current_root_identity
  current_root_identity=$(
    _dev_update_temp_root_identity "$temp_root"
  ) || return 1
  [[ "$current_root_identity" == "$expected_root_identity" ]] || return 1

  local current_workspace_identity
  current_workspace_identity=$(
    _dev_update_workspace_identity "$workspace_dir" "$temp_root"
  ) || return 1
  [[ "$current_workspace_identity" == "$expected_workspace_identity" ]]
}

# Sets reply=(canonical_root root_identity) without creating any files.
_dev_update_workspace_root() {
  reply=()

  # Resolve trusted aliases such as macOS /var before inspecting the root.
  local temp_root="${TMPDIR:-/tmp}"
  local REPLY=""
  _dev_resolve_trusted_dir "$temp_root" || {
    _dev_error "TMPDIR must name a writable directory without untrusted symbolic links."
    return 1
  }
  temp_root="$REPLY"
  local root_identity
  root_identity=$(
    _dev_update_temp_root_identity "$temp_root"
  ) || return 1
  reply=("$temp_root" "$root_identity")
}

# Sets reply=(temp_root root_identity workspace_dir workspace_identity).
_dev_update_workspace_create() {
  # Never reuse preflight results for workspace creation or cleanup.
  _dev_update_workspace_root || return 1
  local temp_root="${reply[1]}" root_identity="${reply[2]}"
  reply=()

  local workspace_dir
  workspace_dir=$(command mktemp -d \
    "${temp_root}/zdx-dev-update.XXXXXX" 2>/dev/null) || {
    local -i create_status=$?
    _dev_error "Could not create a private update workspace."
    _dev_update_note_signal $create_status
    return
  }

  command chmod -- 700 "$workspace_dir" 2>/dev/null || {
    local -i restrict_status=$?
    _dev_error "Could not restrict the update workspace."
    command rmdir -- "$workspace_dir" 2>/dev/null
    _dev_update_note_signal $restrict_status
    return
  }

  local current_root_identity
  current_root_identity=$(
    _dev_update_temp_root_identity "$temp_root"
  ) || {
    command rmdir -- "$workspace_dir" 2>/dev/null
    return 1
  }
  if [[ "$current_root_identity" != "$root_identity" ]]; then
    _dev_error "TMPDIR changed while the update workspace was being created."
    command rmdir -- "$workspace_dir" 2>/dev/null
    return 1
  fi

  local workspace_identity
  workspace_identity=$(
    _dev_update_workspace_identity "$workspace_dir" "$temp_root"
  ) || {
    _dev_error "Could not validate the private update workspace."
    command rmdir -- "$workspace_dir" 2>/dev/null
    return 1
  }

  reply=(
    "$temp_root"
    "$root_identity"
    "$workspace_dir"
    "$workspace_identity"
  )
}

# Quarantines the exact proven workspace inode before recursive removal.
_dev_update_workspace_cleanup() {
  local temp_root="$1"
  local root_identity="$2"
  local workspace_dir="$3"
  local workspace_identity="$4"
  local current_root_identity=""

  [[ -n "$workspace_dir" ]] || return 0
  if [[ ! -e "$workspace_dir" && ! -L "$workspace_dir" ]]; then
    current_root_identity=$(
      _dev_update_temp_root_identity "$temp_root"
    ) || return 1
    if [[ "$current_root_identity" != "$root_identity" ]]; then
      _dev_error \
        "TMPDIR changed and the original update workspace cannot be located."
      return 1
    fi
    return 0
  fi

  if ! _dev_update_workspace_validate \
    "$temp_root" "$root_identity" "$workspace_dir" "$workspace_identity"; then
    _dev_error \
      "The update workspace changed identity; refusing recursive removal."
    return 1
  fi

  # Forked query workers inherit $$ and the same PRNG state. The actual
  # process identity keeps concurrent owned quarantines distinct.
  zmodload -F zsh/system p:sysparams 2>/dev/null || {
    _dev_error "Could not resolve the cleanup process identity."
    return 1
  }
  local cleanup_pid="${sysparams[pid]-}"
  [[ "$cleanup_pid" == <-> ]] && (( cleanup_pid > 0 )) || return 1
  local quarantine="${temp_root}/.zdx-dev-update.cleanup.${cleanup_pid}.${RANDOM}.${RANDOM}"
  if [[ -e "$quarantine" || -L "$quarantine" ]] \
    || ! command mv -- "$workspace_dir" "$quarantine" 2>/dev/null; then
    _dev_error "Could not quarantine the update workspace for safe removal."
    return 1
  fi

  current_root_identity=$(
    _dev_update_temp_root_identity "$temp_root"
  ) || return 1
  if [[ "$current_root_identity" != "$root_identity" ]]; then
    _dev_error "TMPDIR changed while the update workspace was quarantined."
    return 1
  fi

  local quarantined_identity
  quarantined_identity=$(
    _dev_update_workspace_identity "$quarantine" "$temp_root"
  ) || {
    _dev_error "The quarantined update workspace is no longer safe."
    return 1
  }
  if [[ "$quarantined_identity" != "$workspace_identity" ]]; then
    _dev_error "The quarantined update workspace changed identity."
    return 1
  fi

  command rm -rf -- "$quarantine" 2>/dev/null
  local -i remove_status=$?
  if (( remove_status != 0 )) || [[ -e "$quarantine" || -L "$quarantine" ]]; then
    _dev_error "Could not remove the quarantined update workspace."
    return 1
  fi
  return 0
}

# Copies one stable source into a private snapshot and proves content and mode.
# With <max-bytes>, a source above that size is refused before it is copied.
# Usage: _dev_update_copy_snapshot <source> <snapshot> <expected-fingerprint> \
#          [max-bytes]
# Status: 0 with the snapshot fingerprint in REPLY, 130 or 143 on
#         interruption, and non-zero for any other refusal.
_dev_update_copy_snapshot() {
  local source_file="$1"
  local snapshot_file="$2"
  local expected_source_fingerprint="$3"
  local max_bytes="${4:-}"
  REPLY=""

  _dev_update_file_fingerprint "$source_file" "$max_bytes" || return
  [[ "$REPLY" == "$expected_source_fingerprint" ]] || return 1
  command cp -p -- "$source_file" "$snapshot_file" 2>/dev/null \
    || _dev_update_note_signal $? || return
  _dev_update_file_fingerprint "$source_file" "$max_bytes" || return
  [[ "$REPLY" == "$expected_source_fingerprint" ]] || return 1

  local snapshot_fingerprint=""
  _dev_update_file_fingerprint "$snapshot_file" || return
  snapshot_fingerprint="$REPLY"
  _dev_update_fingerprint_mode "$expected_source_fingerprint"
  local expected_mode="$REPLY"
  _dev_update_fingerprint_mode "$snapshot_fingerprint"
  if [[ "${snapshot_fingerprint##*:}" != \
      "${expected_source_fingerprint##*:}" \
    || "$REPLY" != "$expected_mode" ]]; then
    return 1
  fi

  REPLY="$snapshot_fingerprint"
}

# Shows only the exact private original-to-candidate change, independently of
# Git, its index, external diff drivers, or pagers. stdout remains empty.
# Usage: _dev_update_show_planned_diff ORIGINAL ORIGINAL_FINGERPRINT \
#          CANDIDATE CANDIDATE_FINGERPRINT
_dev_update_show_planned_diff() {
  emulate -L zsh
  local original="$1" expected_original="$2"
  local candidate="$3" expected_candidate="$4"
  local REPLY="" diff_text="" diff_line
  _dev_python_toml_resolve || return $?
  # UTF-8 mode: the diff quotes pyproject.toml, which may hold characters that
  # a Latin-1 locale cannot encode.
  diff_text=$(command "$REPLY" -I -S -X utf8 - \
    "$original" "$expected_original" "$candidate" "$expected_candidate" \
    <<'PY_PLANNED_DIFF' 2>/dev/null
import difflib
import hashlib
import os
import re
import stat
import sys


def display_line(line):
    # Match the captured-output credential vocabulary, and withhold URL
    # authorities and query/fragment data even without a recognizable key.
    normalized = line.lower()
    sensitive = (
        "password", "passwd", "passphrase", "token", "secret",
        "authorization", "credential", "bearer", "api-key", "api_key",
        "apikey", "access-key", "access_key", "private key", "private-key",
        "private_key", "signature", "cookie",
    )
    if (
        any(word in normalized for word in sensitive)
        or re.search(r"://[^/@\s]*@", line)
        or re.search(r"[A-Za-z][A-Za-z0-9+.-]*://[^\s]*[?#]", line)
    ):
        return line[:1] + "[redacted potentially sensitive diff line]\n"
    return line


def read_snapshot(path, expected):
    flags = os.O_RDONLY | getattr(os, "O_CLOEXEC", 0)
    flags |= getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    descriptor = os.open(path, flags)
    try:
        before = os.fstat(descriptor)
        linked = os.lstat(path)
        if (
            not stat.S_ISREG(before.st_mode)
            or before.st_uid != os.geteuid()
            or before.st_nlink != 1
            or before.st_size > 2 * 1024 * 1024
            or (linked.st_dev, linked.st_ino) != (before.st_dev, before.st_ino)
        ):
            raise ValueError
        with os.fdopen(os.dup(descriptor), "rb") as stream:
            data = stream.read(2 * 1024 * 1024 + 1)
        after = os.fstat(descriptor)
        linked_after = os.lstat(path)

        def identity(value):
            return (
                value.st_dev, value.st_ino, value.st_size,
                value.st_mtime_ns, value.st_ctime_ns, value.st_mode,
                value.st_uid, value.st_nlink,
            )

        fingerprint = (
            f"{after.st_dev}:{after.st_ino}:{after.st_size}:"
            f"{after.st_mtime_ns}:{stat.S_IMODE(after.st_mode)}:"
            f"{hashlib.sha256(data).hexdigest()}"
        )
        if (
            identity(before) != identity(after)
            or (linked_after.st_dev, linked_after.st_ino)
            != (after.st_dev, after.st_ino)
            or len(data) != after.st_size
            or fingerprint != expected
        ):
            raise ValueError
        return data.decode("utf-8").splitlines(keepends=True)
    finally:
        os.close(descriptor)


try:
    original = read_snapshot(sys.argv[1], sys.argv[2])
    candidate = read_snapshot(sys.argv[3], sys.argv[4])
    for line in difflib.unified_diff(
        original, candidate,
        fromfile="pyproject.toml (original)",
        tofile="pyproject.toml (planned)",
    ):
        sys.stdout.write(display_line(line))
        if not line.endswith("\n"):
            sys.stdout.write("\n\\ No newline at end of file\n")
except (OSError, UnicodeError, ValueError):
    raise SystemExit(1)
PY_PLANNED_DIFF
  ) || {
    local -i diff_status=$?
    _dev_error "Could not read the exact private dependency diff."
    _dev_update_note_signal $diff_status
    return
  }
  [[ -n "$diff_text" ]] || return 0
  _dev_info "Planned changes to pyproject.toml:"
  for diff_line in "${(@f)diff_text}"; do
    _dev_dim "${(V)diff_line}"
  done
}

# Publishes a private planned snapshot only while the destination still matches
# the exact object inspected during planning and the source matches the exact
# finished plan. The same-directory temporary keeps publication atomic.
# Usage: _dev_update_publish_snapshot <source> <target> \
#          <expected-target-fingerprint> <expected-source-fingerprint> \
#          [target|source] [forward]
# With `forward`, a signal recorded before the rename publishes nothing. A
# rollback omits it, so it completes after an interruption.
# Status: 0  published and verified; REPLY is the published fingerprint.
#         1  nothing was published.
#         130 or 143  interrupted before the rename; nothing was published.
#         3  the staged file was renamed into place but the destination could
#            not be verified afterwards; REPLY is the staged fingerprint, the
#            identity a rollback must still find before it restores.
#         REPLY is meaningful only for status 0 and 3. The caller's local
#         interrupted records a stopped rename independently of that result.
_dev_update_publish_snapshot() {
  local source_file="$1"
  local target_file="$2"
  local expected_target_fingerprint="$3"
  local expected_source_fingerprint="$4"
  local metadata_policy="${5:-target}"
  local direction="${6:-}"
  REPLY=""

  [[ "$metadata_policy" == "target" || "$metadata_policy" == "source" ]] \
    || return 1

  _dev_update_file_fingerprint "$target_file" || return
  [[ "$REPLY" == "$expected_target_fingerprint" ]] || return 1
  _dev_owned_file_identity "$target_file" "snapshot destination" \
    >/dev/null || return 1

  _dev_update_file_fingerprint "$source_file" || return
  [[ "$REPLY" == "$expected_source_fingerprint" ]] || return 1
  _dev_owned_file_identity "$source_file" "planned snapshot" \
    >/dev/null || return 1

  local target_directory="${target_file:a:h}"
  local target_directory_identity
  target_directory_identity=$(
    _dev_write_directory_identity \
      "$target_directory" "snapshot destination directory"
  ) || return 1

  local publish_temp=""
  local publish_temp_identity=""
  publish_temp=$(command mktemp "${target_file}.zdx-publish.XXXXXX" 2>/dev/null) \
    || _dev_update_note_signal $? || return

  {
    publish_temp_identity=$(
      _dev_update_file_object_identity "$publish_temp" "publication temporary"
    ) || {
      _dev_error "Could not validate the publication temporary."
      return 1
    }

    if [[ "$metadata_policy" == "source" ]]; then
      command cp -p -- "$source_file" "$publish_temp" 2>/dev/null \
        || _dev_update_note_signal $? || return
    else
      # A planned file may be mode 600 inside the private workspace. Preserve
      # the live target's metadata and replace only the staged contents.
      command cp -p -- "$target_file" "$publish_temp" 2>/dev/null \
        || _dev_update_note_signal $? || return
      command cat -- "$source_file" > "$publish_temp" \
        || _dev_update_note_signal $? || return
    fi

    _dev_update_file_fingerprint "$source_file" || return
    [[ "$REPLY" == "$expected_source_fingerprint" ]] || return 1

    local staged_fingerprint=""
    _dev_update_file_fingerprint "$publish_temp" || return
    staged_fingerprint="$REPLY"
    local expected_metadata_fingerprint="$expected_target_fingerprint"
    [[ "$metadata_policy" == "source" ]] \
      && expected_metadata_fingerprint="$expected_source_fingerprint"
    _dev_update_fingerprint_mode "$expected_metadata_fingerprint"
    local expected_mode="$REPLY"
    _dev_update_fingerprint_mode "$staged_fingerprint"
    if [[ "${staged_fingerprint##*:}" != \
        "${expected_source_fingerprint##*:}" \
      || "$REPLY" != "$expected_mode" ]]; then
      return 1
    fi

    _dev_update_file_fingerprint "$target_file" || return
    [[ "$REPLY" == "$expected_target_fingerprint" ]] || return 1
    local current_directory_identity
    current_directory_identity=$(
      _dev_write_directory_identity \
        "$target_directory" "snapshot destination directory"
    ) || return 1
    [[ "$current_directory_identity" == "$target_directory_identity" ]] \
      || return 1
    local staged_identity
    staged_identity=$(
      _dev_update_file_object_identity "$publish_temp" "publication temporary"
    ) || return 1
    [[ "$staged_identity" == "$publish_temp_identity" ]] || return 1
    [[ "$direction" == forward ]] && (( interrupted )) && return $interrupted

    # The rename is the publication. A failed rename that leaves the staged
    # temporary in place published nothing. Once the temporary has left its
    # name, the staged identity is the record of what this call put in place,
    # so a destination that cannot be verified is reported with it instead of
    # as an ordinary failure.
    local -i rename_status=0
    command mv -f -- "$publish_temp" "$target_file" || rename_status=$?
    # A child can receive a signal without this shell receiving it. Keep
    # the first interruption, then determine whether recovery is necessary.
    if (( rename_status == 130 || rename_status == 143 )) \
      && [[ "${interrupted-}" == 0 ]]; then
      interrupted=$rename_status
    fi
    if (( rename_status != 0 )) \
      && [[ -e "$publish_temp" || -L "$publish_temp" ]]; then
      _dev_update_note_signal $rename_status
      return
    fi
    publish_temp=""
    publish_temp_identity=""

    # A same-directory rename preserves the staged fingerprint. An editor
    # may already have saved identical bytes into a different inode. Never
    # adopt that replacement as the object a later rollback can overwrite.
    local -i verify_status=0
    _dev_update_file_fingerprint "$target_file" || verify_status=$?
    if (( verify_status == 130 || verify_status == 143 )) \
      && [[ "${interrupted-}" == 0 ]]; then
      interrupted=$verify_status
    fi
    if (( verify_status )) || [[ "$REPLY" != "$staged_fingerprint" ]]; then
      REPLY="$staged_fingerprint"
      return 3
    fi

    return 0
  } always {
    if [[ -n "$publish_temp" \
      && ( -e "$publish_temp" || -L "$publish_temp" ) ]]; then
      local current_temp_identity=""
      current_temp_identity=$(
        _dev_update_file_object_identity \
          "$publish_temp" "publication temporary" 2>/dev/null
      )
      if [[ -n "$current_temp_identity" \
        && "$current_temp_identity" == "$publish_temp_identity" ]]; then
        command rm -f -- "$publish_temp" 2>/dev/null
      else
        _dev_error \
          "The publication temporary changed identity; refusing removal."
      fi
    fi
  }
}

# Verifies the backup that the preceding backup call recorded in
# _DEV_LAST_BACKUP_FILE and _DEV_LAST_BACKUP_MODE against the inspected file's
# fingerprint. Sets reply=(backup_file backup_fingerprint).
# Usage: _dev_update_verify_backup <label> <expected-fingerprint>
_dev_update_verify_backup() {
  local label="$1"
  local expected_fingerprint="$2"
  reply=()

  local backup_file="${_DEV_LAST_BACKUP_FILE:-}"
  if [[ -z "$backup_file" || ! -f "$backup_file" || -L "$backup_file" ]]; then
    _dev_error "The ${label} backup was not published safely."
    return 1
  fi
  _dev_owned_file_identity "$backup_file" "invocation backup" \
    >/dev/null || return 1

  local backup_fingerprint=""
  _dev_update_file_fingerprint "$backup_file" || {
    local -i verify_status=$?
    _dev_error "The invocation backup could not be verified."
    _dev_update_note_signal $verify_status
    return
  }
  backup_fingerprint="$REPLY"
  if [[ "${backup_fingerprint##*:}" != \
    "${expected_fingerprint##*:}" ]]; then
    _dev_error \
      "The invocation backup does not match the inspected ${label}."
    return 1
  fi

  _dev_update_fingerprint_mode "$expected_fingerprint"
  local expected_mode
  expected_mode=$(printf '%o' "$REPLY")
  if [[ -n "${_DEV_LAST_BACKUP_MODE:-}" \
    && "$_DEV_LAST_BACKUP_MODE" != "$expected_mode" ]]; then
    _dev_error "The invocation backup recorded the wrong source permissions."
    return 1
  fi

  reply=("$backup_file" "$backup_fingerprint")
}

# Sets reply=(backup_file backup_fingerprint) for the exact current invocation.
_dev_update_prepare_pyproject_backup() {
  local expected_fingerprint="$1"
  reply=()

  _DEV_LAST_BACKUP_FILE=""
  _DEV_LAST_BACKUP_MODE=""
  _dev_backup_pyproject || _dev_update_note_signal $? || return
  _dev_update_verify_backup "pyproject.toml" "$expected_fingerprint"
}

# Backs up one project file for the exact current invocation and verifies the
# copy against the fingerprint inspected during planning. Sets
# reply=(backup_file backup_fingerprint).
# Usage: _dev_update_prepare_file_backup <relative-path> <expected-fingerprint>
_dev_update_prepare_file_backup() {
  local relative_path="$1"
  local expected_fingerprint="$2"
  reply=()

  _DEV_LAST_BACKUP_FILE=""
  _DEV_LAST_BACKUP_MODE=""
  _dev_backup_project_file "$relative_path" \
    || _dev_update_note_signal $? || return
  _dev_update_verify_backup "$relative_path" "$expected_fingerprint"
}

# Restores one exact backup only while the live file is still the object this
# invocation published, then verifies both original contents and permissions.
# The restore helper receives the expected fingerprints and compares them
# again immediately before it replaces the file, so a save made after the
# checks here is never overwritten.
#
# The backup directory is shared: with a small DEV_BACKUP_RETENTION, a
# concurrent update of the same project can prune this invocation's backup
# while its lock runs. A caller that still holds its private original snapshot
# passes it as the fifth and sixth arguments; it is used only when the backup
# no longer exists, through the same compare-and-swap publication. A backup
# that exists but changed is still refused.
# Usage: _dev_update_rollback_pyproject <backup> <backup-fingerprint> \
#          <applied-fingerprint> <original-fingerprint> \
#          [private-original private-original-fingerprint]
# Status: 0 when the original contents and mode are back; REPLY is then
#         `backup` or `snapshot`, the source that restored them. 1 otherwise.
_dev_update_rollback_pyproject() {
  local backup_file="$1"
  local expected_backup_fingerprint="$2"
  local expected_applied_fingerprint="$3"
  local expected_original_fingerprint="$4"
  local private_original="${5:-}"
  local private_original_fingerprint="${6:-}"
  local pyproject_path="${PWD:A}/pyproject.toml"
  local -i use_private_original=0
  REPLY=""

  if [[ -n "$private_original" && -n "$private_original_fingerprint" \
    && ! -e "$backup_file" && ! -L "$backup_file" ]]; then
    use_private_original=1
  else
    _dev_update_file_fingerprint "$backup_file" || {
      _dev_error \
        "The invocation backup could not be fingerprinted for rollback."
      return 1
    }
    if [[ "$REPLY" != "$expected_backup_fingerprint" ]]; then
      _dev_error \
        "The invocation backup changed after creation; automatic rollback was refused."
      return 1
    fi
  fi

  _dev_update_file_fingerprint "$pyproject_path" || {
    _dev_error \
      "Could not fingerprint the applied file; automatic rollback was refused."
    (( use_private_original )) || _dev_info "Recovery backup: $backup_file"
    return 1
  }
  if [[ "$REPLY" != "$expected_applied_fingerprint" ]]; then
    _dev_error \
      "pyproject.toml changed after publication; automatic rollback was refused."
    (( use_private_original )) || _dev_info "Recovery backup: $backup_file"
    return 1
  fi

  if (( ! use_private_original )) && ! _dev_restore_pyproject "$backup_file" \
    "$expected_applied_fingerprint" "$expected_backup_fingerprint"; then
    # The backup can also be pruned between the checks above and the restore.
    if [[ -n "$private_original" && -n "$private_original_fingerprint" \
      && ! -e "$backup_file" && ! -L "$backup_file" ]]; then
      use_private_original=1
    else
      _dev_error "Could not restore pyproject.toml from the invocation backup."
      _dev_info "Recovery backup: $backup_file"
      return 1
    fi
  fi

  local restored_from="backup"
  if (( use_private_original )); then
    _dev_warn \
      "The invocation backup no longer exists; restoring pyproject.toml from this invocation's private original."
    # Status 3 means the original was renamed into place but not verified
    # there; the verification below decides that case.
    local -i snapshot_status=0
    _dev_update_publish_snapshot \
      "$private_original" "$pyproject_path" \
      "$expected_applied_fingerprint" "$private_original_fingerprint" \
      || snapshot_status=$?
    if (( snapshot_status != 0 && snapshot_status != 3 )); then
      _dev_error \
        "Could not restore pyproject.toml from this invocation's private original."
      return 1
    fi
    restored_from="snapshot"
  fi

  local restored_fingerprint=""
  _dev_update_file_fingerprint "$pyproject_path" || {
    _dev_error "Rollback completed but could not be verified."
    return 1
  }
  restored_fingerprint="$REPLY"
  _dev_update_fingerprint_mode "$expected_original_fingerprint"
  local expected_mode="$REPLY"
  _dev_update_fingerprint_mode "$restored_fingerprint"
  if [[ "${restored_fingerprint##*:}" != \
      "${expected_original_fingerprint##*:}" \
    || "$REPLY" != "$expected_mode" ]]; then
    _dev_error \
      "Rollback did not restore the original pyproject.toml contents and permissions."
    REPLY=""
    return 1
  fi
  REPLY="$restored_from"
  return 0
}

# The two specifier transactions have the same rollback and retention
# rules. Pass the stage and the six arguments of _dev_update_rollback_pyproject.
# Keep the caller's private workspace when its shared backup is no longer
# intact and the original cannot be put back. A successful restore still
# leaves the attempted update failed, which the caller reports to its parent.
_dev_update_recover_pyproject() {
  local stage="$1" backup="$2" backup_fingerprint="$3" original="$6"
  local failure="Lock failed" detail="lock failed" REPLY=""
  shift
  if [[ "$stage" == publication ]]; then
    failure="The publication could not be verified"
    detail="publication unverified"
  elif (( interrupted )); then
    failure="Interrupted"
    detail="lock interrupted"
  fi
  _dev_error "$failure — attempting an exact pyproject.toml rollback."

  if ! _dev_update_rollback_pyproject "$@"; then
    _dev_error "$failure and pyproject.toml rollback also failed."
    if ! _dev_update_file_fingerprint "$backup" \
      || [[ "$REPLY" != "$backup_fingerprint" ]]; then
      preserve_workspace=1
      _dev_info "Original snapshot retained: $original"
    fi
    _dev_report_result failed "$detail; pyproject.toml rollback failed"
    return 1
  fi

  if [[ "$REPLY" == snapshot ]]; then
    _dev_warn \
      "pyproject.toml was restored from this invocation's private original."
  else
    _dev_warn "pyproject.toml was restored from the exact invocation backup."
  fi
  _dev_report_result failed "$detail; pyproject.toml restored"
  return 0
}

typeset -g _DEV_UPDATE_TRANSACTION_SOURCED=1
typeset -g +x _DEV_UPDATE_TRANSACTION_SOURCED
