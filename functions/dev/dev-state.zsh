#!/usr/bin/env zsh
# =============================================================================
# Dev State: validated state directories, pyproject backups, and restore
# =============================================================================
#
# Loaded by dev-menu.zsh after dev-common.zsh.
# Safe to re-source; defines functions only.
#

if [[ -n "${_DEV_STATE_SOURCED:-}" ]] \
  && (( ${+functions[_dev_restore_pyproject]} )); then
  typeset -g +x _DEV_STATE_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _DEV_STATE_SOURCED

typeset -g _DEV_LAST_BACKUP_FILE=""
typeset -g _DEV_LAST_BACKUP_MODE=""

# --- Filesystem identity helpers -------------------------------------------

# stdout: device:inode for an owner-controlled, non-symlinked directory.
_dev_directory_identity() {
  local target_path="$1"
  local label="${2:-directory}"
  local literal="${target_path:a}"
  local resolved="${target_path:A}"

  if [[ -z "$literal" || "$literal" != "$resolved" \
    || ! -d "$literal" || -L "$literal" ]]; then
    _dev_error "Refusing to use a missing or symlinked $label: $literal"
    return 1
  fi

  zmodload -F zsh/stat b:zstat 2>/dev/null || {
    _dev_error "The zsh/stat module is required to validate $label identity."
    return 1
  }

  local -A metadata=()
  zstat -H metadata -- "$literal" 2>/dev/null || {
    _dev_error "Could not inspect $label: $literal"
    return 1
  }

  if (( metadata[uid] != EUID )); then
    _dev_error "Refusing a $label not owned by the current user: $literal"
    return 1
  fi

  print -r -- "${metadata[device]}:${metadata[inode]}"
}

# stdout: device:inode for an owner-controlled directory that is safe for
# pathname-based temporary publication. Other users must not be able to
# replace entries between validation and the final same-directory rename.
_dev_write_directory_identity() {
  local target_path="$1"
  local label="${2:-write directory}"
  local identity
  identity=$(_dev_directory_identity "$target_path" "$label") || return 1

  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A metadata=()
  zstat -H metadata -- "$target_path" 2>/dev/null || return 1
  if (( (metadata[mode] & 8#1000) == 0 )) \
    && ! _dev_owner_only_write "${metadata[uid]}" "${metadata[gid]}" \
      "${metadata[mode]}"; then
    _dev_error \
      "Refusing a $label that other users can write: ${(V)${target_path:a}}. To restrict it: chmod -- go-w ${(V)${(q-)${target_path:a}}}"
    _dev_drvfs_mode_hint "$target_path"
    return 1
  fi

  print -r -- "$identity"
}

# stdout: "absent" or a stable identity for an owner-controlled regular file.
_dev_owned_file_identity() {
  local target_path="$1"
  local label="${2:-file}"

  if [[ ! -e "$target_path" && ! -L "$target_path" ]]; then
    print -r -- "absent"
    return 0
  fi

  if [[ "${target_path:a}" != "${target_path:A}" \
    || ! -f "$target_path" || -L "$target_path" ]]; then
    _dev_error "Refusing an unsafe $label: ${target_path:a}"
    return 1
  fi

  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A metadata=()
  zstat -H metadata -- "$target_path" 2>/dev/null || return 1
  if (( metadata[uid] != EUID )); then
    _dev_error \
      "Refusing a $label not owned by the current user: ${target_path:a}"
    return 1
  fi

  print -r -- \
    "${metadata[device]}:${metadata[inode]}:${metadata[mode]}:${metadata[nlink]}"
}

# Sets REPLY to the identity and checksum of one validated file. Open the
# inspected object once, without following a link or waiting for a writer.
# The descriptor and pathname must still agree after the bounded read.
_dev_file_checksum() {
  emulate -L zsh
  # A descriptor number must not print as a float.
  unsetopt force_float
  local IFS=$' \t\n\0'
  local target_path="$1" label="$2" policy="$3" checksum_program=""
  REPLY=""
  checksum_program=$(builtin whence -p -- cksum 2>/dev/null) || return 1
  zmodload -F zsh/stat b:zstat 2>/dev/null \
    && zmodload -F zsh/system b:sysopen 2>/dev/null || return 1
  local -A before=() opened=() after=() named=()
  local -i input_fd=-1 checksum_status=0
  local field="" checksum=""
  zstat -LH before -- "$target_path" 2>/dev/null || return 1
  (( (before[mode] & 8#170000) == 8#100000 && before[uid] == EUID )) \
    || return 1
  if [[ "$policy" == private ]]; then
    (( before[nlink] == 1 && (before[mode] & 8#77) == 0 )) || return 1
  fi
  sysopen -r -o "$_DEV_OPEN_OPTIONS" -u input_fd \
    -- "$target_path" 2>/dev/null || return 1
  {
    zstat -H opened -f "$(( input_fd ))" 2>/dev/null || return 1
    [[ "${target_path:a}" == "${target_path:A}" ]] || return 1
    for field in device inode uid mode nlink size mtime ctime; do
      [[ "${opened[$field]}" == "${before[$field]}" ]] || return 1
    done
    checksum=$(_dev_run_with_timeout 15 "$checksum_program" \
      <&$(( input_fd )) 2>/dev/null) \
      || checksum_status=$?
    (( checksum_status == 130 || checksum_status == 143 )) \
      && return "$checksum_status"
    (( checksum_status == 0 )) || return 1
    zstat -H after -f "$(( input_fd ))" 2>/dev/null \
      && zstat -LH named -- "$target_path" 2>/dev/null || return 1
    [[ "${target_path:a}" == "${target_path:A}" ]] || return 1
    for field in device inode uid mode nlink size mtime ctime; do
      if [[ "${after[$field]}" != "${before[$field]}" \
        || "${named[$field]}" != "${before[$field]}" ]]; then
        _dev_error "$label changed while its content was inspected."
        return 1
      fi
    done
  } always {
    exec {input_fd}<&-
  }

  local -a checksum_fields=(${=checksum})
  if (( ${#checksum_fields[@]} != 2 )) \
    || [[ "${checksum_fields[1]}" != <-> \
      || "${checksum_fields[2]}" != "${after[size]}" ]]; then
    _dev_error "Could not fingerprint $label."
    return 1
  fi
  REPLY="${after[device]}:${after[inode]}:${after[mode]}:${after[nlink]}:${after[size]}:${after[mtime]}:${after[ctime]}:${checksum_fields[1]}:${checksum_fields[2]}"
}

# stdout: "absent" or a stable identity plus checksum for one owner-controlled
# regular file. This detects in-place edits that preserve the inode and mode.
_dev_owned_file_fingerprint() {
  local target_path="$1"
  local label="${2:-file}"
  local REPLY=""

  if [[ ! -e "$target_path" && ! -L "$target_path" ]]; then
    print -r -- "absent"
    return 0
  fi

  _dev_owned_file_identity "$target_path" "$label" >/dev/null || return 1
  _dev_file_checksum "$target_path" "$label" owned || return $?
  print -r -- "$REPLY"
}

# stdout: device:inode for a private state directory.
_dev_state_directory_identity() {
  local target_path="$1"
  local label="$2"
  local identity
  identity=$(
    _dev_directory_identity "$target_path" "$label directory"
  ) || return 1

  zmodload -F zsh/stat b:zstat 2>/dev/null || {
    _dev_error "The zsh/stat module is required to validate state permissions."
    return 1
  }
  local -A metadata=()
  zstat -H metadata -- "$target_path" 2>/dev/null || {
    _dev_error "Could not inspect the $label directory: $target_path"
    return 1
  }

  if (( (metadata[mode] & 8#7777) != 8#700 )); then
    _dev_error \
      "The $label directory must be private (mode 700): $target_path"
    _dev_drvfs_mode_hint "$target_path"
    return 1
  fi

  print -r -- "$identity"
}

_dev_state_assert_directory_identity() {
  local target_path="$1"
  local label="$2"
  local expected="$3"
  local current
  current=$(
    _dev_state_directory_identity "$target_path" "$label"
  ) || return 1

  if [[ "$current" != "$expected" ]]; then
    _dev_error "The $label directory changed during the operation; refusing to continue."
    return 1
  fi
}

# Validates an existing owner-only regular file immediately below a state
# directory. Hard links are refused so a state write or prune cannot affect a
# second filesystem name.
#
# The optional fourth argument selects the permission policy: `private` (the
# default) requires no group or other bits; `legacy` additionally accepts a
# world-readable file created before state files were hardened. Only pruning
# uses `legacy`, because removing an owned stale copy discloses nothing, while
# reading or restoring one still requires the private mode.
_dev_state_validate_file() {
  local target_path="$1"
  local state_dir="$2"
  local label="${3:-state file}"
  local mode_policy="${4:-private}"
  local literal="${target_path:a}"
  local resolved="${target_path:A}"

  if [[ "$mode_policy" != "private" && "$mode_policy" != "legacy" ]]; then
    _dev_error "Unknown state file permission policy: $mode_policy"
    return 1
  fi

  if [[ "$literal" != "$resolved" || "${literal:h}" != "${state_dir:A}" \
    || ! -f "$literal" || -L "$literal" ]]; then
    _dev_error "Refusing an unsafe $label: $literal"
    return 1
  fi

  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A metadata=()
  zstat -H metadata -- "$literal" 2>/dev/null || {
    _dev_error "Could not inspect $label: $literal"
    return 1
  }

  local -i mode_accepted=1
  if [[ "$mode_policy" == "private" ]]; then
    (( (metadata[mode] & 8#77) == 0 )) || mode_accepted=0
  fi
  if (( metadata[uid] != EUID || metadata[nlink] != 1 || ! mode_accepted )); then
    _dev_error \
      "Refusing a non-private, multiply linked, or foreign-owned $label: $literal"
    (( mode_accepted )) || _dev_drvfs_mode_hint "$literal"
    return 1
  fi
}

# Sets REPLY to a stable identity and checksum for one validated state file.
_dev_state_file_fingerprint() {
  local target_path="$1"
  local state_dir="$2"
  local label="${3:-state file}"
  REPLY=""

  _dev_state_validate_file "$target_path" "$state_dir" "$label" || return 1
  _dev_file_checksum "$target_path" "$label" private
}

# stdout: device:inode for a private, singly linked regular temporary directly
# below an already validated write directory.
_dev_temporary_file_identity() {
  local target_path="$1"
  local parent_dir="$2"
  local label="${3:-temporary file}"
  local -i require_private="${4:-1}"

  if [[ "${target_path:a}" != "${target_path:A}" \
    || "${target_path:h}" != "${parent_dir:A}" \
    || ! -f "$target_path" || -L "$target_path" ]]; then
    _dev_error "Refusing an unsafe $label: ${target_path:a}"
    return 1
  fi

  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A metadata=()
  zstat -H metadata -- "$target_path" 2>/dev/null || return 1
  if (( metadata[uid] != EUID || metadata[nlink] != 1 \
    || (require_private && (metadata[mode] & 8#77) != 0) )); then
    _dev_error \
      "Refusing a non-private, multiply linked, or foreign-owned $label."
    (( require_private && (metadata[mode] & 8#77) != 0 )) \
      && _dev_drvfs_mode_hint "$target_path"
    return 1
  fi
  print -r -- "${metadata[device]}:${metadata[inode]}"
}

# Publishes <temporary> as <target> without replacing an existing file: a hard
# link is an atomic no-clobber publication. Status 0 means published, 1 means
# the name is taken and the caller may try its next unique name, and 2 means
# the link failed for another reason, such as a filesystem without hard
# links, which no other name can fix. Callers stop at 2 instead of retrying.
#
# The destination is exact. `ln` and Zsh's `zf_ln` both create the link inside
# a destination that is a directory, and only GNU `ln` has `-T`, so a name of
# any type that already exists is a collision before the link is attempted,
# and a link is accepted only when <target> itself is the temporary's file. A
# directory that appears between the check and the link receives the link;
# that one stray name is removed and the name counts as taken.
_dev_state_link_publish() {
  local temp_file="$1"
  local target_file="$2"
  [[ -e "$target_file" || -L "$target_file" ]] && return 1
  local -i link_status=0
  _dev_catch_interrupt command ln -- "$temp_file" "$target_file" 2>/dev/null \
    || link_status=$?
  if (( link_status == 130 || link_status == 143 )); then
    # A signal can also stop ln once the link exists.
    [[ ! "$target_file" -ef "$temp_file" ]] \
      || _dev_state_link_finish "$temp_file" 2>/dev/null || :
    return $link_status
  fi
  if (( link_status )); then
    [[ -e "$target_file" || -L "$target_file" ]] && return 1
    return 2
  fi
  if [[ -f "$target_file" && ! -L "$target_file" \
    && "$target_file" -ef "$temp_file" ]]; then
    return 0
  fi

  local stray_link="${target_file}/${temp_file:t}"
  if [[ -f "$stray_link" && ! -L "$stray_link" \
    && "$stray_link" -ef "$temp_file" ]]; then
    command rm -f -- "$stray_link" 2>/dev/null
  fi
  return 1
}

# Removes the private name of a file that is already published under another
# one. A signal can stop rm, so a second attempt leaves no copy behind; status
# 130 or 143 still reports a signal in either attempt.
# Usage: _dev_state_link_finish <temporary-file>
_dev_state_link_finish() {
  local -i first_status=0 second_status=0
  _dev_catch_interrupt command rm -f -- "$1" || first_status=$?
  (( first_status )) || return 0
  _dev_catch_interrupt command rm -f -- "$1" 2>/dev/null || second_status=$?
  (( first_status == 130 || first_status == 143 )) && return $first_status
  (( second_status == 130 || second_status == 143 )) && return $second_status
  return $(( second_status ? first_status : 0 ))
}

# Explains a publication that stopped at status 2 of _dev_state_link_publish.
_dev_state_link_unsupported() {
  local label="$1"
  local variable_name="$2"
  _dev_error \
    "Could not publish the $label: its filesystem refused the hard link that atomic no-clobber publication uses."
  _dev_info \
    "Set $variable_name to a directory on a local filesystem that supports hard links."
}

# --- State directory resolution -------------------------------------------

# Emits the validated absolute path on stdout. A configured directory must stay
# inside the project or the user's home so a stray override cannot direct
# writes at a system location.
_dev_state_resolve() {
  local configured="$1"
  local label="$2"

  if [[ -z "$configured" ]]; then
    _dev_error "$label directory is not configured."
    return 1
  fi

  if [[ "$configured" == ".." || "$configured" == ../* \
    || "$configured" == */../* || "$configured" == */.. ]]; then
    _dev_error "$label directory must not contain '..' segments: $configured"
    return 1
  fi

  local literal="${configured:a}"
  local resolved="${configured:A}"
  local project_root="${PWD:A}"
  local home_root="${HOME:A}"

  # Callers capture this path, and command substitution drops trailing
  # newlines, which would turn a validated path into a different one.
  if [[ "$configured" == *[[:cntrl:]]* || "$resolved" == *[[:cntrl:]]* ]]; then
    _dev_error "$label directory must not contain control characters: ${(V)configured}"
    return 1
  fi

  if [[ -z "$resolved" || "$resolved" == "/" ]]; then
    _dev_error "Refusing to use the filesystem root as the $label directory."
    return 1
  fi

  if [[ "$literal" != "$resolved" ]]; then
    _dev_error "Refusing to use a symlinked $label directory: $literal"
    return 1
  fi

  if [[ "$resolved" == "$project_root" || "$resolved" == "$home_root" ]]; then
    _dev_error \
      "$label directory must be a dedicated subdirectory, not $resolved"
    return 1
  fi

  if ! _dev_within_root "$project_root" "$resolved" \
    && ! _dev_within_root "$home_root" "$resolved"; then
    _dev_error \
      "$label directory must live inside the project or your home: $resolved"
    return 1
  fi

  print -r -- "$resolved"
}

# Writes a `.gitignore` containing `*` into a validated state directory so its
# backups or reports never appear as untracked project files. An existing
# entry of any type is left untouched. Creation is exclusive and does not
# follow links (O_CREAT|O_EXCL|O_NOFOLLOW), so a concurrent writer is never
# overwritten, and it needs no hard links. Status 0 means the file exists or
# was written; 1 means it could not be written, which callers only warn about.
_dev_state_write_gitignore() {
  emulate -L zsh
  local state_dir="$1"
  local label="$2"
  local expected_identity="$3"
  local ignore_file="${state_dir}/.gitignore"

  [[ -e "$ignore_file" || -L "$ignore_file" ]] && return 0
  zmodload zsh/system 2>/dev/null || return 1
  _dev_state_assert_directory_identity \
    "$state_dir" "$label" "$expected_identity" 2>/dev/null || return 1

  # The subshell's umask makes the new file exactly mode 600.
  local -i write_status=0
  (
    umask 077
    local -i ignore_fd=-1
    sysopen -w -o create,excl,nofollow,cloexec -m 600 -u ignore_fd \
      -- "$ignore_file" 2>/dev/null || exit 2
    local -i print_status=0
    print -r -u "$ignore_fd" -- '*' 2>/dev/null || print_status=1
    exec {ignore_fd}>&-
    exit $print_status
  ) || write_status=$?

  if (( write_status == 2 )); then
    # A concurrent writer that won the exclusive creation keeps its file.
    [[ -e "$ignore_file" || -L "$ignore_file" ]] && return 0
    return 1
  fi
  if (( write_status != 0 )) || ! _dev_state_validate_file \
    "$ignore_file" "$state_dir" "$label .gitignore" 2>/dev/null; then
    # Remove only a partial file this call created and still owns, so a
    # later invocation can try again.
    _dev_state_validate_file \
      "$ignore_file" "$state_dir" "$label .gitignore" 2>/dev/null \
      && command rm -f -- "$ignore_file" 2>/dev/null
    return 1
  fi
  return 0
}

# Resolves, creates, and restricts a state directory. Backups and reports can
# contain project metadata, so every component must remain owner-controlled
# and the final directory is fail-closed at mode 700.
#
# The optional third argument is the default directory name. A directory that
# this call creates, or one that already exists at that default location below
# the project, receives a `.gitignore` containing `*` once the identity and
# mode checks pass. A pre-existing custom directory is never written to, so a
# deliberately versioned DEV_REPORT_DIR keeps its own ignore rules.
_dev_state_prepare() {
  local configured="$1"
  local label="$2"
  local default_name="${3:-}"
  local resolved
  resolved=$(_dev_state_resolve "$configured" "$label") || return 1

  local -i created=0
  if [[ ! -d "$resolved" ]]; then
    ( umask 077; command mkdir -p -- "$resolved" ) 2>/dev/null || {
      local -i create_status=$?
      _dev_error "Could not create the $label directory: $resolved"
      return $(( create_status == 130 || create_status == 143 ? create_status : 1 ))
    }
    created=1
  fi

  local identity_before_chmod
  identity_before_chmod=$(
    _dev_directory_identity "$resolved" "$label directory"
  ) || return 1
  command chmod -- 700 "$resolved" 2>/dev/null || {
    local -i restrict_status=$?
    _dev_error "Could not restrict permissions on $resolved"
    return $(( restrict_status == 130 || restrict_status == 143 ? restrict_status : 1 ))
  }

  local identity_after_chmod
  identity_after_chmod=$(
    _dev_state_directory_identity "$resolved" "$label"
  ) || return 1
  if [[ "$identity_after_chmod" != "$identity_before_chmod" ]]; then
    _dev_error "The $label directory changed while permissions were applied."
    return 1
  fi

  if (( created )) || [[ -n "$default_name" \
    && "$resolved" == "${PWD:A}/${default_name}" ]]; then
    _dev_state_write_gitignore \
      "$resolved" "$label" "$identity_after_chmod" || _dev_warn \
      "Could not write a .gitignore into the $label directory; keep it out of version control: $resolved"
  fi
  print -r -- "$resolved"
}

_dev_backup_dir_path() {
  _dev_state_prepare "$DEV_BACKUP_DIR" "backup" ".dev-suite-backups"
}

_dev_report_dir_path() {
  _dev_state_prepare "$DEV_REPORT_DIR" "report" "dev-suite-reports"
}

# stdout: a filesystem-safe timestamp in YYYYMMDD_HHMMSS form. Output from an
# external date command is data and must be validated before path composition.
_dev_state_timestamp() {
  local timestamp
  timestamp=$(command date +%Y%m%d_%H%M%S 2>/dev/null) || {
    local -i date_status=$?
    _dev_error "Could not generate a state timestamp."
    return $(( date_status == 130 || date_status == 143 ? date_status : 1 ))
  }

  local date_part="${timestamp%%_*}"
  local time_part="${timestamp#*_}"
  if [[ ${#timestamp} -ne 15 \
    || ${#date_part} -ne 8 || "$date_part" != <-> \
    || ${#time_part} -ne 6 || "$time_part" != <-> ]]; then
    _dev_error "The generated state timestamp has an invalid format."
    return 1
  fi

  print -r -- "$timestamp"
}

# Read-only lookup for restore paths. A missing directory is a normal status-1
# absence; an unsafe existing path is diagnosed and refused.
_dev_state_existing() {
  local configured="$1"
  local label="$2"
  local resolved
  resolved=$(_dev_state_resolve "$configured" "$label") || return 1

  [[ -e "$resolved" || -L "$resolved" ]] || return 1
  _dev_state_directory_identity "$resolved" "$label" >/dev/null || return 1
  print -r -- "$resolved"
}

# --- Project file backup and restore ---------------------------------------

# _dev_backup_project_file <relative-path>
#   Private invocation backup of one project file. dev-update-deps and
#   dev-update-precommit reach it for pyproject.toml through
#   _dev_backup_pyproject; dev-update-actions backs up each workflow file it
#   will change through _dev_update_prepare_file_backup.
#   Arguments: a path relative to the project root without `..` segments.
#   stdout:    none. Progress and results go to stderr.
#   Effects:   creates DEV_BACKUP_DIR (mode 700, kept out of Git by its own
#              `.gitignore`; see _dev_state_prepare) and one unique,
#              atomically published .v2-<escaped-path>.<timestamp>[.<n>].bak.
#              '%' and '/' encode as %25/%2F, and leading dots as %2E.
#              Ambiguous legacy stems remain outside this reserved namespace.
#              It then prunes matching copies of the same file, keeping it
#              plus the newest DEV_BACKUP_RETENTION - 1 prior ones (default
#              total 5).
#              Records the published path and source mode in
#              _DEV_LAST_BACKUP_FILE and _DEV_LAST_BACKUP_MODE for an exact
#              rollback.
#   Status:    0 on success, 1 when input or state is unusable.
_dev_backup_project_file() {
  emulate -L zsh
  setopt LOCAL_OPTIONS EXTENDED_GLOB

  local relative_path="${1:-}"
  local REPLY
  _DEV_LAST_BACKUP_FILE=""
  _DEV_LAST_BACKUP_MODE=""
  if [[ -z "$relative_path" || "$relative_path" == /* \
    || "$relative_path" == */ || "$relative_path" == *//* \
    || "/$relative_path/" == */../* || "/$relative_path/" == */./* \
    || "$relative_path" == *[[:cntrl:]]* ]]; then
    _dev_error "Refusing to back up an invalid project path."
    return 1
  fi

  local project_root="${PWD:A}"
  local source_path="${project_root}/${relative_path}"
  _dev_require_file "$relative_path" || return 1
  if [[ -L "$source_path" ]]; then
    _dev_error "Refusing to back up a symlinked ${relative_path}."
    return 1
  fi
  _dev_owned_file_identity \
    "$source_path" "$relative_path" >/dev/null || return 1

  # Legacy stems discarded leading dots and conflated '/' with '%'. Keep
  # their ambiguous copies outside the namespace of all newly pruned files.
  local backup_stem="${relative_path//\%/%25}"
  backup_stem="${backup_stem//\//%2F}"
  local leading_dots=""
  while [[ "$backup_stem" == .* ]]; do
    leading_dots+="%2E"
    backup_stem="${backup_stem#.}"
  done
  backup_stem=".v2-${leading_dots}${backup_stem}"
  [[ -n "$backup_stem" ]] || {
    _dev_error "Refusing to back up an invalid project path."
    return 1
  }

  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A source_metadata=()
  zstat -H source_metadata -- "$source_path" 2>/dev/null || return 1
  local source_mode
  source_mode=$(printf '%o' $(( source_metadata[mode] & 8#777 )))

  local retention="$DEV_BACKUP_RETENTION"
  if [[ "$retention" != <-> ]] || (( retention < 1 || retention > 100 )); then
    _dev_error "DEV_BACKUP_RETENTION must be an integer between 1 and 100."
    return 1
  fi

  local backup_dir directory_identity
  backup_dir=$(_dev_backup_dir_path) || return
  directory_identity=$(
    _dev_state_directory_identity "$backup_dir" "backup"
  ) || return 1

  local timestamp
  timestamp=$(_dev_state_timestamp) || {
    local -i timestamp_status=$?
    _dev_error "Could not generate a backup timestamp."
    return $timestamp_status
  }

  local temp_file=""
  temp_file=$(command mktemp \
    "${backup_dir}/.${backup_stem}.XXXXXX" 2>/dev/null) || {
    local -i create_status=$?
    _dev_error "Could not create a temporary backup."
    return $(( create_status == 130 || create_status == 143 ? create_status : 1 ))
  }

  local published_file=""
  local temp_identity=""
  local -i temp_validated=0
  {
    temp_identity=$(
      _dev_temporary_file_identity \
        "$temp_file" "$backup_dir" "new backup temporary"
    ) || return 1
    temp_validated=1
    _dev_state_assert_directory_identity \
      "$backup_dir" "backup" "$directory_identity" || return 1
    command chmod -- 600 "$temp_file" 2>/dev/null || {
      local -i restrict_status=$?
      _dev_error "Could not make the temporary backup owner-only."
      return $(( restrict_status == 130 || restrict_status == 143 ? restrict_status : 1 ))
    }
    local source_identity_before source_identity_after
    source_identity_before=$(
      _dev_owned_file_identity "$source_path" "$relative_path"
    ) || return 1
    command cp -- "$source_path" "$temp_file" 2>/dev/null || {
      local -i copy_status=$?
      _dev_error "Could not copy ${relative_path} into the backup directory."
      return $(( copy_status == 130 || copy_status == 143 ? copy_status : 1 ))
    }
    source_identity_after=$(
      _dev_owned_file_identity "$source_path" "$relative_path"
    ) || return 1
    local -i compare_status=0
    command cmp -s -- "$source_path" "$temp_file" || compare_status=$?
    (( compare_status == 130 || compare_status == 143 )) && return $compare_status
    if [[ "$source_identity_after" != "$source_identity_before" ]] \
      || (( compare_status )); then
      _dev_error "${relative_path} changed while its backup was being created."
      return 1
    fi
    _dev_state_validate_file \
      "$temp_file" "$backup_dir" "temporary backup" || return 1
    local current_temp_identity
    current_temp_identity=$(
      _dev_temporary_file_identity \
        "$temp_file" "$backup_dir" "temporary backup"
    ) || return 1
    if [[ "$current_temp_identity" != "$temp_identity" ]]; then
      _dev_error "The temporary backup changed while it was being created."
      return 1
    fi
    _dev_state_assert_directory_identity \
      "$backup_dir" "backup" "$directory_identity" || return 1

    local -i suffix=0 published=0 link_status=0
    while (( suffix < 1000 )); do
      if (( suffix == 0 )); then
        published_file="${backup_dir}/${backup_stem}.${timestamp}.bak"
      else
        published_file="${backup_dir}/${backup_stem}.${timestamp}.${suffix}.bak"
      fi

      link_status=0
      _dev_state_link_publish "$temp_file" "$published_file" \
        || link_status=$?
      (( link_status == 130 || link_status == 143 )) && return $link_status
      if (( link_status == 0 )); then
        _dev_state_link_finish "$temp_file" || {
          local -i finalize_status=$?
          (( finalize_status == 130 || finalize_status == 143 )) && return $finalize_status
          _dev_error "Could not finalize the backup publication."
          return 1
        }
        temp_file=""
        published=1
        break
      fi
      if (( link_status == 2 )); then
        _dev_state_link_unsupported "backup" DEV_BACKUP_DIR
        return 1
      fi
      suffix=$(( suffix + 1 ))
    done

    if (( ! published )); then
      _dev_error "Could not allocate a unique backup filename."
      return 1
    fi

    _dev_state_assert_directory_identity \
      "$backup_dir" "backup" "$directory_identity" || return 1
    _dev_state_validate_file \
      "$published_file" "$backup_dir" "published backup" || return 1

    # The backup created by this invocation must survive pruning regardless of
    # clock skew or manipulated mtimes. Retention keeps it plus the newest
    # retention-1 pre-existing backups of the same file. The timestamp shape
    # keeps one file's pattern from matching another file whose stem merely
    # starts with the same text.
    #
    # Pruning is best effort. The invocation backup is already published and
    # validated above, so a stale copy that cannot be proven prunable is left
    # in place with a warning instead of failing the update that depends on
    # the new backup. Matching versioned copies remain prunable regardless of
    # mode when they are owned, singly linked, and regular.
    local -a backups=(
      "${backup_dir}/${backup_stem}".[0-9](#c8)_[0-9](#c6)(|.<->).bak(N.om.)
    )
    local -a previous_backups=()
    local candidate
    for candidate in "${backups[@]}"; do
      [[ "$candidate" == "$published_file" ]] \
        || previous_backups+=("$candidate")
    done
    local -i keep_previous=$(( retention - 1 ))
    if (( ${#previous_backups[@]} > keep_previous )); then
      local -a stale=("${previous_backups[@]:$keep_previous}")
      local -i pruned=0 retained=0
      for candidate in "${stale[@]}"; do
        _dev_state_assert_directory_identity \
          "$backup_dir" "backup" "$directory_identity" || return 1
        if ! _dev_state_validate_file \
          "$candidate" "$backup_dir" "backup selected for pruning" legacy \
          2>/dev/null; then
          retained=$(( retained + 1 ))
          _dev_warn "Left an unverified stale backup in place: $candidate"
          continue
        fi
        local -i prune_status=0
        command rm -f -- "$candidate" 2>/dev/null || prune_status=$?
        (( prune_status == 130 || prune_status == 143 )) && return $prune_status
        if (( prune_status )); then
          retained=$(( retained + 1 ))
          _dev_warn "Could not prune old backup: $candidate"
          continue
        fi
        pruned=$(( pruned + 1 ))
      done
      _dev_count_noun "$pruned" "old backup"
      _dev_debug "Pruned $REPLY."
      _dev_count_noun "$retained" "retained backup"
      (( retained == 0 )) || _dev_info \
        "Review $REPLY manually under: $backup_dir"
    fi

    _dev_state_assert_directory_identity \
      "$backup_dir" "backup" "$directory_identity" || return 1
    _dev_state_validate_file \
      "$published_file" "$backup_dir" "invocation backup" || return 1
    _DEV_LAST_BACKUP_FILE="$published_file"
    _DEV_LAST_BACKUP_MODE="$source_mode"
    _dev_success "Backup saved: $published_file"
  } always {
    if (( temp_validated )) \
      && [[ -n "$temp_file" && -e "$temp_file" ]]; then
      local cleanup_identity=""
      cleanup_identity=$(
        _dev_temporary_file_identity \
          "$temp_file" "$backup_dir" "backup temporary cleanup"
      ) 2>/dev/null
      if [[ -n "$cleanup_identity" \
        && "$cleanup_identity" == "$temp_identity" ]]; then
        command rm -f -- "$temp_file" 2>/dev/null
      else
        _dev_warn \
          "The backup temporary changed; refusing automatic cleanup: $temp_file"
      fi
    fi
  }
}

# _dev_backup_pyproject
#   Private invocation backup used by dev-update-deps and dev-update-precommit
#   through _dev_update_prepare_pyproject_backup: _dev_backup_project_file for
#   pyproject.toml, published as .v2-pyproject.toml.<timestamp>[.<n>].bak.
#   Status:    0 on success, 1 when input or state is unusable.
_dev_backup_pyproject() {
  _dev_backup_project_file "pyproject.toml"
}

# Compares the rollback backup and the live pyproject.toml with the exact
# fingerprints (_dev_update_file_fingerprint) that the calling transaction
# recorded for them. An empty expectation is not compared.
# Usage: _dev_restore_expectations_hold <backup> <expected-backup> \
#          <destination> <expected-destination>
# Status: 0 when every given expectation still holds, 1 after a diagnostic.
_dev_restore_expectations_hold() {
  local backup_file="$1" expected_backup="$2"
  local destination="$3" expected_destination="$4"
  local REPLY=""

  if [[ -n "$expected_backup" ]]; then
    _dev_update_file_fingerprint "$backup_file" || {
      _dev_error \
        "The invocation backup could not be fingerprinted for rollback."
      return 1
    }
    if [[ "$REPLY" != "$expected_backup" ]]; then
      _dev_error \
        "The invocation backup changed after creation; automatic rollback was refused."
      return 1
    fi
  fi
  if [[ -n "$expected_destination" ]]; then
    _dev_update_file_fingerprint "$destination" || {
      _dev_error \
        "Could not fingerprint the applied file; automatic rollback was refused."
      return 1
    }
    if [[ "$REPLY" != "$expected_destination" ]]; then
      _dev_error \
        "pyproject.toml changed after publication; automatic rollback was refused."
      return 1
    fi
  fi
  return 0
}

# Restores one exact invocation-owned backup. Selecting "the newest" backup is
# intentionally forbidden because concurrent update commands may share a state
# directory.
#
# A transaction passes the fingerprints it recorded for the file it published
# and for its backup. The destination and the backup are then compared with
# those originals, not with a baseline taken here, before staging and again
# immediately before the replacement, so a save made after the transaction's
# own check is refused instead of overwritten. Without them, the destination
# is compared with the state found when this call started.
# Usage: _dev_restore_pyproject <backup> [applied-fingerprint \
#          [backup-fingerprint]]
_dev_restore_pyproject() {
  emulate -L zsh

  local backup_file="${1:-}"
  local expected_destination="${2:-}"
  local expected_backup="${3:-}"
  if [[ -z "$backup_file" ]]; then
    _dev_error "An exact pyproject.toml backup is required for rollback."
    return 1
  fi
  if [[ -n "${expected_destination}${expected_backup}" ]] \
    && (( ! ${+functions[_dev_update_file_fingerprint]} )); then
    _dev_error \
      "The update fingerprint service is unavailable; automatic rollback was refused."
    return 1
  fi

  local backup_dir directory_identity
  backup_dir=$(_dev_state_existing "$DEV_BACKUP_DIR" "backup") || {
    _dev_error "The backup directory is unavailable for rollback."
    return 1
  }
  directory_identity=$(
    _dev_state_directory_identity "$backup_dir" "backup"
  ) || return 1
  _dev_state_validate_file \
    "$backup_file" "$backup_dir" "rollback backup" || return 1
  _dev_state_file_fingerprint \
    "$backup_file" "$backup_dir" "rollback backup" || return 1
  local backup_fingerprint="$REPLY"

  local project_root="${PWD:A}"
  local project_identity
  project_identity=$(
    _dev_write_directory_identity "$project_root" "project directory"
  ) || return 1

  local destination="${project_root}/pyproject.toml"
  local destination_identity
  destination_identity=$(
    _dev_owned_file_fingerprint "$destination" "pyproject.toml destination"
  ) || return 1
  # The baselines above are taken first, so a change before either one is
  # caught here and a later one by the checks before the replacement.
  _dev_restore_expectations_hold "$backup_file" "$expected_backup" \
    "$destination" "$expected_destination" || return 1
  local restore_mode="600"
  if [[ "$backup_file" == "$_DEV_LAST_BACKUP_FILE" \
    && "$_DEV_LAST_BACKUP_MODE" == <-> ]]; then
    restore_mode="$_DEV_LAST_BACKUP_MODE"
  elif [[ "$destination_identity" != "absent" ]]; then
    zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
    local -A destination_metadata=()
    zstat -H destination_metadata -- "$destination" 2>/dev/null || return 1
    restore_mode=$(printf '%o' $(( destination_metadata[mode] & 8#777 )))
  fi

  local temp_file=""
  temp_file=$(command mktemp \
    "${project_root}/.pyproject.toml.rollback.XXXXXX" 2>/dev/null) || {
    _dev_error "Could not create a temporary rollback file."
    return 1
  }
  local temp_identity=""
  {
    temp_identity=$(
      _dev_temporary_file_identity \
        "$temp_file" "$project_root" "rollback temporary"
    ) || return 1
    command cp -- "$backup_file" "$temp_file" 2>/dev/null || {
      _dev_error "Could not stage pyproject.toml from $backup_file"
      return 1
    }
    local current_project_identity
    current_project_identity=$(
      _dev_write_directory_identity "$project_root" "project directory"
    ) || return 1
    if [[ "$current_project_identity" != "$project_identity" ]]; then
      _dev_error "The project directory changed during rollback."
      return 1
    fi
    _dev_state_assert_directory_identity \
      "$backup_dir" "backup" "$directory_identity" || return 1
    _dev_state_validate_file \
      "$backup_file" "$backup_dir" "rollback backup" || return 1
    _dev_state_file_fingerprint \
      "$backup_file" "$backup_dir" "rollback backup" || return 1
    if [[ "$REPLY" != "$backup_fingerprint" ]]; then
      _dev_error "The rollback backup changed while it was being staged."
      return 1
    fi
    if ! command cmp -s -- "$backup_file" "$temp_file"; then
      _dev_error "The rollback backup changed while it was being staged."
      return 1
    fi
    local current_temp_identity
    current_temp_identity=$(
      _dev_temporary_file_identity \
        "$temp_file" "$project_root" "rollback temporary"
    ) || return 1
    if [[ "$current_temp_identity" != "$temp_identity" ]]; then
      _dev_error "The rollback temporary changed while it was being staged."
      return 1
    fi

    command chmod -- "$restore_mode" "$temp_file" 2>/dev/null || {
      _dev_error "Could not restore pyproject.toml permissions."
      return 1
    }

    # Staging is complete, so the replacement is next. The destination and the
    # backup are compared with the transaction's recorded fingerprints first,
    # because that comparison needs an interpreter. Only the two identity
    # checks after it, which need none, then separate it from the rename.
    _dev_restore_expectations_hold "$backup_file" "$expected_backup" \
      "$destination" "$expected_destination" || return 1
    local current_destination_identity
    current_destination_identity=$(
      _dev_owned_file_fingerprint "$destination" "pyproject.toml destination"
    ) || return 1
    if [[ "$current_destination_identity" != "$destination_identity" ]]; then
      _dev_error "pyproject.toml changed while rollback was being staged."
      return 1
    fi
    current_temp_identity=$(
      _dev_temporary_file_identity \
        "$temp_file" "$project_root" "rollback temporary" 0
    ) || return 1
    if [[ "$current_temp_identity" != "$temp_identity" ]]; then
      _dev_error "The rollback temporary changed while permissions were applied."
      return 1
    fi

    command mv -f -- "$temp_file" "$destination" 2>/dev/null || {
      _dev_error "Could not restore pyproject.toml from $backup_file"
      return 1
    }
    temp_file=""
    _dev_info "Restored from: $backup_file"
  } always {
    if [[ -n "$temp_file" && ( -e "$temp_file" || -L "$temp_file" ) ]]; then
      local cleanup_identity=""
      cleanup_identity=$(
        _dev_temporary_file_identity \
          "$temp_file" "$project_root" "rollback temporary" 0 2>/dev/null
      )
      if [[ -n "$cleanup_identity" \
        && "$cleanup_identity" == "$temp_identity" ]]; then
        command rm -f -- "$temp_file" 2>/dev/null
      else
        _dev_error \
          "The rollback temporary changed identity; refusing removal."
      fi
    fi
  }
}

typeset -g _DEV_STATE_SOURCED=1
typeset -g +x _DEV_STATE_SOURCED
