#!/usr/bin/env zsh
# =============================================================================
# Developer Cleanup: planned removal of project artifacts and OS metadata
# =============================================================================
#
# Loaded by dev-menu.zsh after dev-common.zsh.
# Safe to re-source; defines functions only.
#

if [[ -n "${_DEV_CLEAN_SOURCED:-}" ]] \
  && (( ${+functions[_dev_clean_workflow]} && ${+functions[dev-clean-junk]} )); then
  typeset -g +x _DEV_CLEAN_SOURCED
  return 0 2>/dev/null || exit 0
fi
unset _DEV_CLEAN_SOURCED

# Artifact discovery stops at this depth. OS metadata can be left at any
# depth by a file copy, so only the time and record bounds apply there.
typeset -g DEV_CLEAN_DEPTH="${DEV_CLEAN_DEPTH-12}"

# Cleanup inventories and the final combined plan are bounded independently
# from traversal depth. The value remains a string until strict validation so
# configuration content is never evaluated as an arithmetic expression.
typeset -g DEV_CLEAN_MAX_TARGETS="${DEV_CLEAN_MAX_TARGETS-10000}"

# Set only by dev-clean-py and dev-clean-all from their --keep-build flag.
typeset -gi _DEV_CLEAN_KEEP_BUILD=0

_dev_validate_clean_depth() {
  _dev_validate_bounded_integer DEV_CLEAN_DEPTH "$DEV_CLEAN_DEPTH" 1 64
}

_dev_validate_clean_limit() {
  _dev_validate_bounded_integer \
    DEV_CLEAN_MAX_TARGETS "$DEV_CLEAN_MAX_TARGETS" 1 50000
}

# --- Stable filesystem identities ------------------------------------------

# Sets `reply` to device, inode, and object type using lstat semantics. The
# Zsh stat module avoids GNU/BSD `stat` flag differences.
_dev_clean_lstat() {
  local target="$1"
  reply=()

  zmodload -F zsh/stat b:zstat 2>/dev/null || {
    _dev_error "The Zsh stat module is required for safe cleanup."
    return 1
  }

  local -A stat_info=()
  zstat -L -H stat_info -- "$target" 2>/dev/null || return 1

  local object_type=""
  local -i type_bits=$(( stat_info[mode] & 8#170000 ))
  if (( type_bits == 8#40000 )); then
    object_type="directory"
  elif (( type_bits == 8#100000 )); then
    object_type="file"
  elif (( type_bits == 8#120000 )); then
    object_type="symlink"
  else
    object_type="other"
  fi

  reply=(
    "${stat_info[device]}"
    "${stat_info[inode]}"
    "$object_type"
  )
}

# Captures one immutable cleanup-root snapshot:
#   real-path, device, inode, type
# The literal final path component may not be a symlink. Ancestor links are
# resolved once; all planned removals are subsequently anchored to the open
# working directory rather than recanonicalized through the pathname.
_dev_clean_capture_root() {
  reply=()

  local literal_root="${PWD:a}"
  [[ ! -L "$literal_root" ]] || {
    _dev_error "Refusing a symlinked cleanup root."
    return 1
  }

  _dev_scan_root >/dev/null || return 1
  local real_root="${PWD:A}"

  local -a root_identity=()
  _dev_clean_lstat "$real_root" || {
    _dev_error "Unable to inspect the cleanup root."
    return 1
  }
  root_identity=("${reply[@]}")
  [[ "${root_identity[3]}" == "directory" ]] || {
    _dev_error "The cleanup root is not a real directory."
    return 1
  }

  local -a cwd_identity=()
  _dev_clean_lstat . || {
    _dev_error "Unable to inspect the current working directory."
    return 1
  }
  cwd_identity=("${reply[@]}")
  [[ "${cwd_identity[1]}" == "${root_identity[1]}" \
    && "${cwd_identity[2]}" == "${root_identity[2]}" \
    && "${cwd_identity[3]}" == "${root_identity[3]}" ]] || {
    _dev_error "The cleanup root changed while it was being resolved."
    return 1
  }

  reply=("$real_root" "${root_identity[@]}")
}

# Revalidates both the open working-directory anchor and its original absolute
# pathname without following a replacement final symlink.
_dev_clean_revalidate_root() {
  local root="$1"
  local expected_device="$2"
  local expected_inode="$3"
  local expected_type="$4"

  local -a current=()
  _dev_clean_lstat . || {
    _dev_error "The cleanup root anchor is no longer inspectable."
    return 1
  }
  current=("${reply[@]}")
  [[ "${current[1]}" == "$expected_device" \
    && "${current[2]}" == "$expected_inode" \
    && "${current[3]}" == "$expected_type" ]] || {
    _dev_error "The cleanup root anchor changed after planning."
    return 1
  }

  _dev_clean_lstat "$root" || {
    _dev_error "The cleanup root pathname changed after planning."
    return 1
  }
  current=("${reply[@]}")
  [[ "${current[1]}" == "$expected_device" \
    && "${current[2]}" == "$expected_inode" \
    && "${current[3]}" == "$expected_type" ]] || {
    _dev_error \
      "The cleanup root pathname was replaced after planning."
    return 1
  }
  return 0
}

# Converts an absolute discovered target into a literal path relative to the
# frozen root. No symlink or canonical-path resolution occurs here.
_dev_clean_relative_is_safe() {
  local relative="$1"
  [[ -n "$relative" && "$relative" != /* \
    && "$relative" != "." && "$relative" != "./"* \
    && "$relative" != */./* && "$relative" != */. \
    && "$relative" != ".." && "$relative" != ../* \
    && "$relative" != */../* && "$relative" != */.. ]]
}

_dev_clean_relative_target() {
  local root="$1"
  local candidate="$2"
  local prefix="${root}/"
  REPLY=""

  [[ "$candidate" == "${prefix}"* ]] || return 1
  local relative="${candidate#"$prefix"}"
  _dev_clean_relative_is_safe "$relative" || return 1
  REPLY="$relative"
}

# Sets `reply` to the device:inode identity of every directory between the
# frozen root and a relative target, outermost first. Each one must be a real
# directory: a relative removal resolves these components again, so a
# symlinked parent would carry it out of the reviewed tree.
_dev_clean_parent_identities() {
  local relative="$1"
  local -a segments=("${(@s:/:)relative}") identities=()
  local prefix=""
  local -i position=0
  reply=()

  for (( position = 1; position < ${#segments[@]}; position++ )); do
    [[ -n "${segments[position]}" ]] || return 1
    prefix+="${prefix:+/}${segments[position]}"
    _dev_clean_lstat "$prefix" || return 1
    if [[ "${reply[3]}" != directory ]]; then
      reply=()
      return 1
    fi
    identities+=("${reply[1]}:${reply[2]}")
  done
  reply=("${identities[@]}")
  return 0
}

# Proves that every directory between the frozen root and a planned target is
# still the real directory that _dev_clean_build_plan recorded in the caller's
# _dev_clean_plan_parents table. A nested target without a record is refused.
_dev_clean_parents_unchanged() {
  local relative="$1"
  [[ "$relative" == */* ]] || return 0
  (( ${+parameters[_dev_clean_plan_parents]} )) || return 1
  (( ${+_dev_clean_plan_parents[$relative]} )) || return 1

  local -a reply=()
  _dev_clean_parent_identities "$relative" || return 1
  [[ "${(j:/:)reply}" == "${_dev_clean_plan_parents[$relative]}" ]]
}

# --- Cleanup scope ----------------------------------------------------------

# Status 0 when the project in a directory proves that a category applies. A
# root target/ is Cargo output only when Cargo.toml or Cargo's own CACHEDIR.TAG
# marker proves it; otherwise it may be project data. dbt output is proven only
# by a regular, non-symlinked dbt_project.yml. Other categories need no marker.
_dev_clean_category_applies() {
  case "$1" in
    rust) [[ -f "$2/Cargo.toml" || -f "$2/target/CACHEDIR.TAG" ]] ;;
    dbt)  [[ -f "$2/dbt_project.yml" && ! -L "$2/dbt_project.yml" ]] ;;
  esac
}

# True when <directory> is a bare Git repository.
_dev_clean_bare_repository() {
  [[ -f "$1/HEAD" && -d "$1/objects" && -d "$1/refs" ]]
}

# True when <root> is, or lies inside, the data of a Git repository: a bare one
# or a .git directory. A worktree ends the search, wherever it is checked out.
_dev_clean_root_is_repository_data() {
  local directory="$1"
  while [[ "$directory" != / ]]; do
    [[ ! -e "$directory/.git" && ! -L "$directory/.git" ]] || return 1
    ! _dev_clean_bare_repository "$directory" || return 0
    directory="${directory:h}"
  done
  return 1
}

# True when a directory between the root and a relative target is a repository.
_dev_clean_inside_repository() {
  local parent="${1:h}"
  while [[ "$parent" != . ]]; do
    [[ ! -e "$parent/.git" && ! -L "$parent/.git" ]] || return 0
    ! _dev_clean_bare_repository "$parent" || return 0
    parent="${parent:h}"
  done
  return 1
}

# Rechecks what put a planned target in scope, from the categories recorded in
# the caller's _dev_clean_target_categories table. REPLY names the reason when
# a directory above the target became a repository, which only OS junk may be
# inside, or when no selecting category still finds its project marker. A call
# without that table checks only the directories.
_dev_clean_still_in_scope() {
  local relative="$1" category=""
  local -i recorded=${+parameters[_dev_clean_target_categories]}
  local -a categories=()
  (( recorded )) \
    && categories=(${(s: :)_dev_clean_target_categories[$relative]-})
  REPLY=""

  if (( ! ${categories[(Ie)junk]} )) \
    && _dev_clean_inside_repository "$relative"; then
    REPLY="is inside a nested repository"
    return 1
  fi

  (( recorded )) || return 0
  for category in "${categories[@]}"; do
    _dev_clean_category_applies "$category" . && return 0
  done
  REPLY="no longer has its project marker"
  return 1
}

# --- Protected targets ------------------------------------------------------

# Status 0 when no state directory exists at an absolute path. Only a lookup in
# a directory that can be searched proves that. Status 1 is a refused lookup:
# the path could still be another spelling of a cleanup target. A link whose
# target could not be reached is followed by its text.
_dev_clean_state_absent() {
  local state_path="$1" missing=""
  local -i links=0
  local -a link_text=()

  while (( links++ < 40 )); do
    missing=""
    until [[ -e "$state_path" || -L "$state_path" ]]; do
      missing="/${state_path:t}$missing"
      state_path="${state_path:h}"
    done
    if [[ -e "$state_path" ]]; then
      [[ ! -d "$state_path" || ( -n "$missing" && -x "$state_path" ) ]]
      return
    fi
    zstat -LA link_text +link -- "$state_path" 2>/dev/null || return 1
    [[ "${link_text[1]}" == /* ]] \
      || link_text[1]="${state_path:h}/${link_text[1]}"
    state_path="${link_text[1]}$missing"
  done
  return 1
}

# Sets `reply` to interleaved guard records for the Developer state
# directories, DEV_BACKUP_DIR and DEV_REPORT_DIR, below the cleanup root:
#   path       <subject>  literal absolute path, whether or not it exists
#   directory  <subject>  device:inode of the existing state directory
#   parent     <subject>  device:inode of a directory between it and the root
# The literal path is the configured value read against the frozen root. The
# identities belong to the directory that value resolves to and to each of
# its parents up to the working-directory anchor, so another spelling of the
# same directory, such as a symlinked path, is covered too. The parents are
# named from the resolved path, never through the state directory, which may
# be unreadable. A state directory outside the root needs no guard.
# Status 1 means a state directory could be neither inspected nor proven
# absent.
_dev_clean_state_guards() {
  local root="$1"
  local subject="" configured="" absolute="" literal="" physical=""
  local walk_path="" identity=""
  local -a guards=() pending=()
  local -A walk_info=()
  reply=()

  _dev_clean_lstat . || return 1
  local root_identity="${reply[1]}:${reply[2]}"
  reply=()

  for subject configured in \
    "backup directory (DEV_BACKUP_DIR)" "${DEV_BACKUP_DIR-}" \
    "report directory (DEV_REPORT_DIR)" "${DEV_REPORT_DIR-}"; do
    [[ -n "$configured" ]] || continue

    absolute="$configured"
    [[ "$configured" == /* ]] || absolute="$root/$configured"
    literal="${absolute:a}"
    [[ "$literal" == "$root"/* ]] && guards+=(path "$subject" "$literal")

    physical="${absolute:A}"
    # An upward walk ends at the filesystem root only for an absolute path.
    [[ "$physical" == /* ]] || return 1
    if [[ ! -d "$physical" ]]; then
      _dev_clean_state_absent "$physical" || return 1
      continue
    fi
    walk_path="$physical"
    pending=()
    while true; do
      walk_info=()
      zstat -H walk_info -- "$walk_path" 2>/dev/null || return 1
      identity="${walk_info[device]}:${walk_info[inode]}"
      if [[ "$identity" == "$root_identity" ]]; then
        guards+=("${pending[@]}")
        break
      fi
      # Reaching the filesystem root means this directory is outside.
      [[ "$walk_path" != / ]] || break
      if [[ "$walk_path" == "$physical" ]]; then
        pending+=(directory "$subject" "$identity")
      else
        pending+=(parent "$subject" "$identity")
      fi
      walk_path="${walk_path:h}"
    done
  done

  reply=("${guards[@]}")
  return 0
}

# Status 0 with REPLY naming the reason when a cleanup target must be kept: a
# file whose name marks DuckDB data, or a target that is, is inside, or
# contains a Developer state directory. The trailing arguments are the guard
# records of _dev_clean_state_guards. A directory's own name and contents are
# checked by _dev_clean_directory_safe_to_remove. A target whose identity
# cannot be read is kept.
_dev_clean_protected_reason() {
  local root="$1" relative="$2" object_type="$3"
  shift 3
  local -a guards=("$@")
  local candidate="$root/$relative"
  local kind="" subject="" value=""
  local -i needs_identity=0
  REPLY=""

  if [[ "$object_type" != directory ]]; then
    case "${relative:t}" in
      *.duckdb*|duckdb_temp*)
        REPLY="is DuckDB data"
        return 0
        ;;
    esac
  fi

  (( ${#guards[@]} > 0 )) || return 1
  if (( ${#guards[@]} % 3 != 0 )); then
    REPLY="could not be completely checked for protected data"
    return 0
  fi

  for kind subject value in "${guards[@]}"; do
    if [[ "$kind" != path ]]; then
      needs_identity=1
      continue
    fi
    if [[ "$candidate" == "$value" ]]; then
      REPLY="is the $subject"
    elif [[ "$candidate" == "$value"/* ]]; then
      REPLY="is inside the $subject"
    elif [[ "$value" == "$candidate"/* ]]; then
      REPLY="contains the $subject"
    else
      continue
    fi
    return 0
  done
  (( needs_identity )) || return 1
  # A target that is already gone is reported as absent by its caller.
  [[ -e "$relative" || -L "$relative" ]] || return 1

  local -a reply=() parents=()
  if ! _dev_clean_parent_identities "$relative"; then
    REPLY="could not be completely checked for protected data"
    return 0
  fi
  parents=("${reply[@]}")
  if ! _dev_clean_lstat "$relative"; then
    REPLY="could not be completely checked for protected data"
    return 0
  fi
  local own_identity="${reply[1]}:${reply[2]}"

  for kind subject value in "${guards[@]}"; do
    case "$kind" in
      directory)
        if [[ "$own_identity" == "$value" ]]; then
          REPLY="is the $subject"
          return 0
        fi
        if (( ${parents[(Ie)$value]} )); then
          REPLY="is inside the $subject"
          return 0
        fi
        ;;
      parent)
        if [[ "$own_identity" == "$value" ]]; then
          REPLY="contains the $subject"
          return 0
        fi
        ;;
    esac
  done
  return 1
}

# The same decision immediately before a removal, from fresh guard records.
_dev_clean_target_protected() {
  local root="$1" relative="$2" object_type="$3"
  local -a reply=()
  if ! _dev_clean_state_guards "$root"; then
    REPLY="could not be completely checked for protected data"
    return 0
  fi
  _dev_clean_protected_reason \
    "$root" "$relative" "$object_type" "${reply[@]}"
}

# Reads only the four-byte AppleDouble signature. Check the opened regular
# file itself so a replaced link or FIFO cannot redirect or stall the read.
_dev_clean_appledouble() {
  emulate -L zsh
  unsetopt multibyte force_float
  local file="$1" signature=""
  local -i fd
  local -A info=()
  zmodload -F zsh/system b:sysopen b:sysread || return 1
  [[ -f "$file" && ! -L "$file" ]] || return 1
  sysopen -r -o "$_DEV_OPEN_OPTIONS" -u fd -- "$file" 2>/dev/null || return 1
  {
    zstat -H info -f "$(( fd ))" 2>/dev/null || return 1
    (( (info[mode] & 8#170000) == 8#100000 )) || return 1
    if (( $# == 3 )); then
      [[ "${info[device]}" == "$2" && "${info[inode]}" == "$3" ]] || return 1
    fi
    sysread -i "$(( fd ))" -s 4 signature 2>/dev/null \
      && [[ "$signature" == $'\x00\x05\x16\x07' ]]
  } always {
    exec {fd}<&-
  }
}

# --- Target discovery -------------------------------------------------------

# Escapes a literal pathname for find's -path pattern language.
_dev_clean_find_path_pattern() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\*/\\*}"
  value="${value//\?/\\?}"
  value="${value//\[/\\[}"
  REPLY="$value"
}

# Reuse the patterns passed to find. A corrupt or stale discovery record
# must not widen the inventory, even to another file inside the project.
_dev_clean_junk_path_allowed() {
  emulate -L zsh
  setopt extendedglob
  local LC_ALL=C relative="$1" leaf="${1:t}" directory="${1:h}" pattern
  if (( _DEV_CLEAN_KEEP_BUILD )) && [[ "$relative" == (build|dist|target)/* ]]; then
    return 1
  fi
  for pattern in "${pruned_names[@]}"; do
    [[ "/$directory/" == */${~pattern}/* ]] && return 1
  done
  for pattern in "${selected_names[@]}"; do
    [[ "$leaf" == ${~pattern} ]] && return 0
  done
  return 1
}

# Copies at most `limit` NUL-delimited records from stdin to stdout. Returning
# as soon as record limit+1 is observed also terminates the producer through
# its pipe instead of first materializing an unbounded command substitution.
_dev_clean_limit_nul_stream() {
  local label="$1"
  local -i limit="$2"
  local candidate parent REPLY
  local -i count=0

  while IFS= read -r -d '' candidate; do
    if [[ "${3:-}" == junk ]]; then
      # Never open an AppleDouble candidate from a malformed inventory.
      if ! _dev_clean_relative_target "$root" "$candidate" \
        || ! _dev_clean_junk_path_allowed "$REPLY" \
        || [[ "${candidate:A}" != "$candidate" ]]; then
        _dev_error "$label contains an out-of-scope path."
        return 1
      fi
      # An earlier category may cover this file or a directory above it.
      (( ${+_dev_clean_candidate_types[$candidate]} )) && continue
      parent="${candidate:h}"
      while [[ "$parent" != "$root" && "$parent" != / && "$parent" != . ]]; do
        if [[ "${_dev_clean_candidate_types[$parent]-}" == directory ]]; then
          continue 2
        fi
        parent="${parent:h}"
      done
      [[ "${candidate:t}" != ._* ]] || _dev_clean_appledouble "$candidate" || continue
    fi
    count=$(( count + 1 ))
    if (( count > limit )); then
      _dev_error "$label exceeds the safe limit of $limit entries."
      return 1
    fi
    print -rn -- "$candidate"$'\0'
  done
  if [[ -n "$candidate" ]]; then
    _dev_error "$label contains an incomplete record."
    return 1
  fi
  return 0
}

# Sets `reply` to nested repository roots discovered from .git markers.
# Generated dependency and vendored trees are pruned before marker discovery.
# A bare repository has no such marker; _dev_clean_collect leaves out what
# lies inside one.
_dev_clean_repository_roots() {
  local root="$1"
  local depth="$2"
  reply=()

  _dev_validate_clean_limit || return 1
  local -i limit=$(( 10#$DEV_CLEAN_MAX_TARGETS ))
  # A repository root at the target scan boundary has its .git marker one
  # level deeper. Inspect exactly that extra level so the boundary itself
  # cannot be selected as a cleanup artifact.
  local -i marker_depth=$(( depth + 1 ))
  local markers=""
  markers=$(
    _dev_pipe_producer _dev_find warn --timeout 15 "$root" \
      -mindepth 1 -maxdepth "$marker_depth" \
      \( -name '.git' -print0 -prune \) -o \
      \( -type d \( \
        -name '.venv' -o -name 'node_modules' \
        -o -name 'vendor' -o -name 'vendored' \
        -o -name 'site-packages' -o -name 'dist-packages' \
        -o -name '.tox' -o -name '.nox' \
        -o -name '*.git' \
      \) -prune \) \
      | _dev_clean_limit_nul_stream \
        "Nested repository marker inventory" "$limit"
    local -a pipeline_status=("${pipestatus[@]}")
    (( pipeline_status[1] == 194 )) && return 130
    (( pipeline_status[1] == 143 )) && return 143
    (( pipeline_status[1] == 0 && pipeline_status[2] == 0 ))
  ) || {
    local -i rc=$?
    (( rc == 130 || rc == 143 )) && return $rc
    _dev_error "Unable to discover nested repository boundaries."
    return 1
  }

  local -a marker_paths=(${(0)markers})
  local -A seen=()
  local marker repository_root
  for marker in "${marker_paths[@]}"; do
    [[ -n "$marker" ]] || continue
    repository_root="${marker:h}"
    [[ "$repository_root" != "$root" ]] || continue
    _dev_clean_relative_target "$root" "$repository_root" || continue

    (( ${+seen[$repository_root]} )) && continue
    seen[$repository_root]=1
    reply+=("$repository_root")
  done
  return 0
}

# Recheck everything a directory removal would erase, without the discovery
# prunes or depth limit. REPLY explains a refusal; no partial inventory can
# authorize deletion. Generated clone exceptions affect only repositories.
_dev_clean_directory_safe_to_remove() {
  local scan_path="$1" allow_repositories="${2:-0}"
  local observation="" marker="" repository="" find_program=""
  local -i probe_rc=0
  REPLY="could not be completely checked for protected data"
  # The deadline service would run a shell function of this name.
  find_program=$(builtin whence -p -- find 2>/dev/null) || return 1
  _dev_validate_clean_limit || return 1
  local -i limit=$(( 10#$DEV_CLEAN_MAX_TARGETS ))
  [[ "$scan_path" == /* ]] || scan_path="./$scan_path"
  observation=$(
    _dev_pipe_producer _dev_run_with_timeout 15 "$find_program" "$scan_path" \
      \( -name '.git' -o -name HEAD \
        -o -name '*.duckdb*' -o -name 'duckdb_temp*' \) -print0 \
      2>/dev/null \
      | _dev_clean_limit_nul_stream "Cleanup protected-data inventory" "$limit"
    local -a scan_status=("${pipestatus[@]}")
    (( scan_status[1] == 194 )) && return 130
    (( scan_status[1] == 143 )) && return 143
    (( scan_status[1] == 0 && scan_status[2] == 0 ))
  ) || probe_rc=$?
  (( probe_rc == 0 )) || return "$probe_rc"
  for marker in ${(0)observation}; do
    case "${marker:t}" in
      *.duckdb*|duckdb_temp*)
        REPLY="contains DuckDB data"
        return 1
        ;;
      .git)
        (( allow_repositories )) && continue
        REPLY="contains a nested repository"
        return 1
        ;;
      HEAD)
        (( allow_repositories )) && continue
        repository="${marker:h}"
        if _dev_clean_bare_repository "$repository"; then
          REPLY="contains a nested repository"
          return 1
        fi
        ;;
    esac
  done
  REPLY=""
  return 0
}

# Emits NUL-delimited absolute paths. A junk scan visits nested worktrees
# without entering Git metadata or installed dependencies.
_dev_clean_find() {
  local root="$1"
  local node_type="$2"
  local depth="$3"
  shift 3

  local -a name_expression=() depth_options=() selected_names=()
  [[ "$depth" == junk ]] || depth_options=(-maxdepth "$depth")
  local pattern
  for pattern in "$@"; do
    (( ${#name_expression[@]} > 0 )) && name_expression+=(-o)
    case "$pattern" in
      Thumbs.db|ehthumbs.db|ehthumbs_vista.db|desktop.ini)
        name_expression+=(-iname "$pattern")
        selected_names+=("(#i)$pattern") ;;
      *)
        name_expression+=(-name "$pattern")
        selected_names+=("$pattern") ;;
    esac
  done
  (( ${#name_expression[@]} > 0 )) || return 0

  local -a repository_roots=()
  if [[ "$depth" != junk ]]; then
    if (( ${+parameters[_dev_clean_pruned_repositories]} )); then
      repository_roots=("${_dev_clean_pruned_repositories[@]}")
    else
      local -a reply=()
      _dev_clean_repository_roots "$root" "$depth" || return $?
      repository_roots=("${reply[@]}")
    fi
  fi

  # Installed-package trees (any virtualenv, not only .venv) and tox/nox
  # environments hold package metadata such as *.egg-info; never scan them.
  local -a pruned_names=(
    .git '*.git' .venv node_modules vendor vendored site-packages dist-packages .tox .nox
  )
  local -a exclusions=(\( -type d \()
  for pattern in "${pruned_names[@]}"; do
    exclusions+=(-name "$pattern" -o)
  done
  exclusions[-1]=()
  exclusions+=(\) -prune \) -o)
  local repository_root
  for repository_root in "${repository_roots[@]}"; do
    _dev_clean_find_path_pattern "$repository_root"
    exclusions+=(\( -path "$REPLY" -prune \) -o)
  done
  # --keep-build keeps the root build outputs whole, including their contents.
  if (( _DEV_CLEAN_KEEP_BUILD )); then
    local kept_directory
    for kept_directory in build dist target; do
      _dev_clean_find_path_pattern "$root/$kept_directory"
      exclusions+=(\( -path "$REPLY" -prune \) -o)
    done
  fi

  _dev_validate_clean_limit || return 1
  local -i limit=$(( 10#$DEV_CLEAN_MAX_TARGETS ))
  local mode=quiet
  [[ "$depth" == junk ]] && mode=warn
  _dev_pipe_producer _dev_find "$mode" --timeout 15 "$root" \
    -mindepth 1 "${depth_options[@]}" \
    "${exclusions[@]}" \
    -type "$node_type" \( "${name_expression[@]}" \) -print0 \
    | _dev_clean_limit_nul_stream "Cleanup discovery" "$limit" "$depth"
  local -a pipeline_status=("${pipestatus[@]}")
  (( pipeline_status[1] == 194 )) && return 130
  (( pipeline_status[1] == 143 )) && return 143
  if (( pipeline_status[1] != 0 || pipeline_status[2] != 0 )); then
    return 1
  fi
  return 0
}

# Sets `reply` to every path matching one cleanup category. The category name
# is validated here so a caller cannot introduce an unplanned pattern set.
_dev_clean_collect() {
  local root="$1"
  local category="$2"
  reply=()

  local -i depth=0
  if [[ "$category" != junk ]]; then
    _dev_validate_clean_depth || return 1
    depth=$(( 10#$DEV_CLEAN_DEPTH ))
  fi
  _dev_validate_clean_limit || return 1
  local -i limit=$(( 10#$DEV_CLEAN_MAX_TARGETS ))

  local directories="" files=""

  case "$category" in
    py)
      # .hypothesis is deliberately absent: its example database reproduces
      # failures and is not a disposable cache.
      directories=$(_dev_clean_find "$root" d "$depth" \
        '__pycache__' '.pytest_cache' '.mypy_cache' '.ruff_cache' \
        '*.egg-info' '.ipynb_checkpoints') || {
        local -i rc=$?
        (( rc == 130 || rc == 143 )) && return $rc
        _dev_error "Python directory discovery failed."
        return 1
      }
      files=$(_dev_clean_find "$root" f "$depth" '*.pyc' '*.pyo') || {
        local -i rc=$?
        (( rc == 130 || rc == 143 )) && return $rc
        _dev_error "Python file discovery failed."
        return 1
      }

      # Coverage output is only selected at the project root. A nested
      # directory with the same name may belong to a fixture or vendored tree.
      local coverage_dirs="" coverage_files=""
      coverage_dirs=$(_dev_clean_find "$root" d 1 'htmlcov') || {
        local -i rc=$?
        (( rc == 130 || rc == 143 )) && return $rc
        _dev_error "Coverage directory discovery failed."
        return 1
      }
      coverage_files=$(_dev_clean_find "$root" f 1 \
        '.coverage' '.coverage.*') || {
        local -i rc=$?
        (( rc == 130 || rc == 143 )) && return $rc
        _dev_error "Coverage data discovery failed."
        return 1
      }
      directories="${directories}${coverage_dirs}"
      files="${files}${coverage_files}"

      # build/ and dist/ are only removed at the project root. Nested
      # directories with those names usually belong to vendored sources.
      if (( ! _DEV_CLEAN_KEEP_BUILD )); then
        local build_dirs=""
        build_dirs=$(_dev_clean_find "$root" d 1 'build' 'dist') || {
          local -i rc=$?
          (( rc == 130 || rc == 143 )) && return $rc
          _dev_error "Root build-artifact discovery failed."
          return 1
        }
        directories="${directories}${build_dirs}"
      fi
      ;;
    junk)
      files=$(_dev_clean_find "$root" f junk \
        '*:Zone.Identifier' '.DS_Store' '._*' 'Thumbs.db' 'ehthumbs.db' \
        'ehthumbs_vista.db' 'desktop.ini') || {
        local -i rc=$?
        (( rc == 130 || rc == 143 )) && return $rc
        _dev_error "OS junk file discovery failed."
        return 1
      }
      ;;
    terraform)
      directories=$(_dev_clean_find "$root" d "$depth" '.terraform') || {
        local -i rc=$?
        (( rc == 130 || rc == 143 )) && return $rc
        _dev_error "Terraform directory discovery failed."
        return 1
      }
      # .terraform.lock.hcl is deliberately preserved: it pins provider
      # versions and belongs in version control.
      files=$(_dev_clean_find "$root" f "$depth" \
        '*.tfplan' 'crash.log' 'crash.*.log' '*.tfstate.backup') || {
        local -i rc=$?
        (( rc == 130 || rc == 143 )) && return $rc
        _dev_error "Terraform file discovery failed."
        return 1
      }
      ;;
    rust)
      if (( ! _DEV_CLEAN_KEEP_BUILD )) \
        && _dev_clean_category_applies rust "$root"; then
        directories=$(_dev_clean_find "$root" d 1 'target') || {
          local -i rc=$?
          (( rc == 130 || rc == 143 )) && return $rc
          _dev_error "Cargo build-artifact discovery failed."
          return 1
        }
      fi
      ;;
    dbt)
      # Only root target/, dbt_packages/, and dbt's own log files are
      # selected: logs/ may hold other tools' logs. --keep-build keeps
      # target/, whose manifest.json serves state comparison (--defer).
      _dev_clean_category_applies dbt "$root" || return 0
      local -a dbt_directory_names=(dbt_packages)
      (( _DEV_CLEAN_KEEP_BUILD )) || dbt_directory_names+=(target)
      local dbt_directories=""
      dbt_directories=$(_dev_clean_find "$root" d 1 \
        "${dbt_directory_names[@]}") || {
        local -i rc=$?
        (( rc == 130 || rc == 143 )) && return $rc
        _dev_error "dbt artifact discovery failed."
        return 1
      }

      # A DuckDB database, its WAL, and its temporary files are data, not
      # build output, even inside target/: a directory holding one is kept.
      local dbt_directory="" duckdb_entry=""
      for dbt_directory in ${(0)dbt_directories}; do
        [[ -n "$dbt_directory" ]] || continue
        duckdb_entry=$(_dev_find quiet --timeout 15 "$dbt_directory" -maxdepth "$depth" \
          \( -name '*.duckdb*' -o -name 'duckdb_temp*' \) -print -quit) || {
          local -i rc=$?
          (( rc == 130 || rc == 143 )) && return $rc
          _dev_warn "Skipping a dbt directory that could not be checked for DuckDB data: $(_dev_display_escape "${dbt_directory#$root/}")"
          continue
        }
        if [[ -n "$duckdb_entry" ]]; then
          _dev_warn "Skipping a dbt directory that contains DuckDB data: $(_dev_display_escape "${dbt_directory#$root/}")"
          continue
        fi
        directories+="${dbt_directory}"$'\0'
      done

      # A logs/ directory that is itself a repository is left alone.
      if [[ -d "$root/logs" && ! -L "$root/logs" \
        && ! -e "$root/logs/.git" && ! -L "$root/logs/.git" ]]; then
        local dbt_logs="" dbt_log=""
        dbt_logs=$(_dev_clean_find "$root/logs" f 1 'dbt.log' 'dbt.log.*') || {
          local -i rc=$?
          (( rc == 130 || rc == 143 )) && return $rc
          _dev_error "dbt log discovery failed."
          return 1
        }
        for dbt_log in ${(0)dbt_logs}; do
          [[ -n "$dbt_log" && "${dbt_log:t}" != *.duckdb* ]] \
            && files+="${dbt_log}"$'\0'
        done
      fi
      ;;
    *)
      _dev_error "Unknown cleanup category: $category"
      return 2
      ;;
  esac

  local -a collected=(${(0)directories})
  local -i directory_count=${#collected[@]} target_index=0
  collected+=(${(0)files})
  if (( ${#collected[@]} > limit )); then
    _dev_error \
      "Cleanup category inventory exceeds the safe limit of $limit entries."
    return 1
  fi

  local -a nested_repositories=()
  (( ${+parameters[_dev_clean_pruned_repositories]} )) \
    && nested_repositories=("${_dev_clean_pruned_repositories[@]}")

  # The suite's own backups and reports are never cleanup output, whatever
  # their directory is called or wherever below the root it was configured.
  local -a state_guards=()
  _dev_clean_state_guards "$root" || {
    _dev_error "Unable to inspect the Developer state directories."
    return 1
  }
  state_guards=("${reply[@]}")
  reply=()

  local candidate nested_repository relative object_type
  local -i contains_repository=0 directory_rc=0 allow_repositories=0
  for candidate in "${collected[@]}"; do
    (( ++target_index ))
    [[ -n "$candidate" ]] || continue
    # Scope is a literal prefix proof. Recanonicalizing here could resolve a
    # replacement root and turn an old plan into a different target set.
    _dev_clean_relative_target "$root" "$candidate" || {
      _dev_warn "Skipping out-of-scope target: $candidate"
      continue
    }
    relative="$REPLY"
    object_type=file
    (( target_index <= directory_count )) && object_type=directory
    if _dev_clean_protected_reason \
      "$root" "$relative" "$object_type" "${state_guards[@]}"; then
      _dev_warn "Skipping a target that $REPLY: $(_dev_display_escape "$relative")"
      continue
    fi
    if [[ "$object_type" == directory ]]; then
      allow_repositories=0
      if [[ "${candidate:t}" == .terraform \
        || ( "$category" == dbt && "$candidate" == "$root/dbt_packages" ) ]]; then
        allow_repositories=1
      fi
      directory_rc=0
      _dev_clean_directory_safe_to_remove \
        "$candidate" "$allow_repositories" || directory_rc=$?
      (( directory_rc == 130 || directory_rc == 143 )) && return "$directory_rc"
      if (( directory_rc != 0 )); then
        _dev_warn "Skipping a target that $REPLY: $(_dev_display_escape "${candidate#$root/}")"
        continue
      fi
    fi
    # Discovery prunes repositories by their .git marker, which a bare one
    # lacks. Only OS junk may be inside either.
    if [[ "$category" != junk ]] && _dev_clean_inside_repository "$relative"; then
      continue
    fi

    # Removing a directory would also remove a nested repository inside it.
    # Terraform's module cache and dbt's package directory legitimately
    # contain the Git clones that `terraform init` and `dbt deps` recreate.
    contains_repository=0
    if [[ "${candidate:t}" != .terraform \
      && ( "$category" != dbt || "$candidate" != "$root/dbt_packages" ) ]]; then
      for nested_repository in "${nested_repositories[@]}"; do
        if [[ "$nested_repository" == "$candidate"/* ]]; then
          contains_repository=1
          break
        fi
      done
    fi
    if (( contains_repository )); then
      _dev_warn "Skipping a target that contains a nested repository: $(_dev_display_escape "${candidate#$root/}")"
      continue
    fi
    if [[ "$category" == junk && "${relative:t}" == ._* ]]; then
      _dev_clean_appledouble_files[$relative]=1
    fi
    _dev_clean_candidate_types[$candidate]="$object_type"
    _dev_clean_target_categories[$relative]+=" $category"
    reply+=("$candidate")
  done

  return 0
}

_dev_clean_category_label() {
  case "$1" in
    py)        print -r -- "Python caches and build artifacts" ;;
    dbt)       print -r -- "dbt build artifacts and logs" ;;
    junk)      print -r -- "OS junk files" ;;
    terraform) print -r -- "Terraform caches, plans, and state backups" ;;
    rust)      print -r -- "Cargo build artifacts" ;;
    *)         print -r -- "$1" ;;
  esac
}

# --- Plan presentation ------------------------------------------------------

# Converts discovered absolute paths into immutable interleaved records:
#   relative-path, device, inode, type
# Relative paths keep every mutation anchored to the original open working
# directory even if its pathname is renamed after confirmation. The identities
# of the directories between that anchor and each nested target are frozen
# too, in the caller's dynamically scoped _dev_clean_plan_parents table
# (relative-path -> device:inode/device:inode/...). A call without that table
# validates the directories and publishes nothing.
_dev_clean_build_plan() {
  local root="$1"
  shift
  local -a candidates=("$@")
  reply=()
  local -a plan=()
  local -A seen=()

  (( ${+parameters[_dev_clean_plan_parents]} )) \
    || local -A _dev_clean_plan_parents
  _dev_clean_plan_parents=()

  _dev_validate_clean_limit || return 1
  local -i limit=$(( 10#$DEV_CLEAN_MAX_TARGETS ))

  local candidate relative
  local -a identity=()
  for candidate in "${candidates[@]}"; do
    _dev_clean_relative_target "$root" "$candidate" || {
      _dev_error "Refusing an out-of-scope cleanup target."
      return 1
    }
    relative="$REPLY"

    (( ${+seen[$relative]} )) && continue
    seen[$relative]=1
    if (( ${#seen} > limit )); then
      _dev_error \
        "Combined cleanup plan exceeds the safe limit of $limit targets."
      reply=()
      return 1
    fi

    if [[ ! -e "$relative" && ! -L "$relative" ]]; then
      _dev_dim \
        "Skipping target that disappeared before planning: $(_dev_display_escape "$relative")"
      continue
    fi

    _dev_clean_lstat "$relative" || {
      _dev_error \
        "Unable to inspect target: $(_dev_display_escape "$relative")"
      return 1
    }
    identity=("${reply[@]}")
    if [[ "${identity[3]}" != (directory|file) ]] \
      || { (( ${+parameters[_dev_clean_candidate_types]} )) \
        && [[ "${identity[3]}" != "${_dev_clean_candidate_types[$candidate]-}" ]]; }; then
      _dev_error \
        "Target changed to an unsafe type: $(_dev_display_escape "$relative")"
      return 1
    fi
    # Discovery never descends through a link, so a parent that is one now
    # was replaced after the target was found.
    _dev_clean_parent_identities "$relative" || {
      _dev_error \
        "Refusing a target below a symlinked or replaced directory: $(_dev_display_escape "$relative")"
      reply=()
      return 1
    }
    [[ "$relative" != */* ]] \
      || _dev_clean_plan_parents[$relative]="${(j:/:)reply}"
    plan+=("$relative" "${identity[@]}")
  done
  reply=("${plan[@]}")
  return 0
}

# One display word only; never use it as a filesystem path or mutation argv.
# Quote control bytes before building TSV rows so a path stays in one cell.
_dev_clean_display_path() {
  local target_path="$1" display_home="${HOME-}" suffix=""
  [[ "$display_home" == / ]] || display_home="${display_home%/}"
  if [[ -n "$display_home" && "$display_home" != / \
    && "$target_path" == "$display_home" ]]; then
    REPLY="~"
  elif [[ -n "$display_home" && "$display_home" != / \
    && "$target_path" == "$display_home"/* ]]; then
    suffix="${target_path#"$display_home"/}"
    REPLY="~/${(q+)suffix}"
  else
    REPLY="${(q+)target_path}"
  fi
  return 0
}

# REPLY is one presentation-only TSV row. Detail strings are fixed UI text;
# raw target identities and relative paths remain in the original plan.
_dev_clean_result_row() {
  local index="$1" outcome="$2" root="$3" relative="$4" detail="$5"
  _dev_clean_display_path "$root/$relative"
  REPLY="$index"$'\t'"$outcome"$'\t'"$REPLY"$'\t'"$detail"
  return 0
}

# An authorized plan can stop before apply starts. No deletion was attempted.
_dev_clean_not_run_results() {
  local root="$1" detail="$2"
  shift 2
  local -a records=("$@") rows=()
  local -i offset=0 index=0
  local REPLY
  for (( offset = 1; offset <= ${#records[@]}; offset += 4 )); do
    index=$(( index + 1 ))
    _dev_clean_result_row "$index" not-run "$root" "${records[offset]}" "$detail"
    rows+=("$REPLY")
  done
  _dev_table --outcome-column 2 $'#\tResult\tTarget\tDetail' "${rows[@]}"
}

_dev_clean_show_plan() {
  local root="$1"
  shift
  (( $# % 4 == 0 )) || {
    _dev_error "Internal cleanup plan is malformed."
    return 1
  }
  local -a records=("$@")
  local -i target_count=$(( ${#records[@]} / 4 ))

  local REPLY
  _dev_clean_display_path "$root"
  _dev_label Project "$REPLY"
  _dev_count_noun "$target_count" target || return 1
  _dev_info "Removal plan ($REPLY):"

  local -a rows=()
  local -i offset=0 index=0
  for (( offset = 1; offset <= ${#records[@]}; offset += 4 )); do
    index=$(( index + 1 ))
    _dev_clean_display_path "$root/${records[offset]}"
    rows+=("$index"$'\t'"${records[offset + 3]}"$'\t'"$REPLY")
  done
  _dev_table $'#\tType\tTarget' "${rows[@]}"
}

# --- Plan execution --------------------------------------------------------

# Returns non-zero when any target could not be removed. Targets are
# revalidated immediately before deletion because the plan was calculated
# earlier and the tree may have changed since. An interrupted contents scan or
# removal (status 130 or 143) stops the loop: the remaining targets are
# reported as not run and that status is returned.
_dev_clean_apply() {
  local root="$1"
  local expected_root_device="$2"
  local expected_root_inode="$3"
  local expected_root_type="$4"
  shift 4
  (( $# % 4 == 0 )) || {
    _dev_error "Internal cleanup plan is malformed."
    return 1
  }
  local -a records=("$@")

  local -i removed=0 skipped=0 failed=0 directory_rc=0 allow_repositories=0
  local -i completed=0 not_run=0 apply_status=0 next_record=0 removal_failed=0
  local -i removal_rc=0
  local -i target_count=$(( ${#records[@]} / 4 )) index=0
  local relative expected_device expected_inode expected_type protected_reason
  local parent=""
  local -a current_identity=() result_rows=()
  local -A removed_targets=()
  local REPLY

  local -i record_index
  for (( record_index = 1; record_index <= ${#records[@]}; record_index += 4 )); do
    index=$(( (record_index + 3) / 4 ))
    relative="${records[record_index]}"
    expected_device="${records[record_index + 1]}"
    expected_inode="${records[record_index + 2]}"
    expected_type="${records[record_index + 3]}"

    if ! _dev_clean_relative_is_safe "$relative"; then
      _dev_warn \
        "Refusing unsafe target: $(_dev_display_escape "$relative")"
      failed=$(( failed + 1 ))
      _dev_clean_result_row "$index" blocked "$root" "$relative" "unsafe relative path"
      result_rows+=("$REPLY")
      continue
    fi

    if [[ ! -e "$relative" && ! -L "$relative" ]]; then
      # A parent removed by this plan took the target along. Otherwise only the
      # recorded parents, still searchable, prove that the target is gone.
      parent="${relative:h}"
      while [[ "$parent" != . ]] && (( ! ${+removed_targets[$parent]} )); do
        parent="${parent:h}"
      done
      if [[ "$parent" != . ]] || { [[ -x "${relative:h}" ]] \
        && _dev_clean_parents_unchanged "$relative"; }; then
        skipped=$(( skipped + 1 ))
        _dev_clean_result_row "$index" skipped "$root" "$relative" "already absent"
      else
        _dev_warn \
          "Refusing a target below a directory changed after planning: $(_dev_display_escape "$relative")"
        failed=$(( failed + 1 ))
        _dev_clean_result_row "$index" blocked "$root" "$relative" "parent directory changed after planning"
      fi
      result_rows+=("$REPLY")
      continue
    fi

    _dev_clean_lstat "$relative" || {
      _dev_warn \
        "Could not inspect target: $(_dev_display_escape "$relative")"
      failed=$(( failed + 1 ))
      _dev_clean_result_row "$index" failed "$root" "$relative" "could not inspect target"
      result_rows+=("$REPLY")
      continue
    }
    current_identity=("${reply[@]}")
    if [[ "${current_identity[1]}" != "$expected_device" \
      || "${current_identity[2]}" != "$expected_inode" \
      || "${current_identity[3]}" != "$expected_type" ]]; then
      _dev_warn \
        "Refusing target changed after planning: $(_dev_display_escape "$relative")"
      failed=$(( failed + 1 ))
      _dev_clean_result_row "$index" blocked "$root" "$relative" "changed after planning"
      result_rows+=("$REPLY")
      continue
    fi

    if [[ "$expected_type" == directory ]]; then
      allow_repositories=0
      if [[ "${relative:t}" == .terraform ]] \
        || { [[ "$relative" == dbt_packages ]] \
          && _dev_clean_category_applies dbt .; }; then
        allow_repositories=1
      fi
      directory_rc=0
      _dev_catch_interrupt _dev_clean_directory_safe_to_remove \
        "$relative" "$allow_repositories" || directory_rc=$?
      if (( directory_rc == 130 || directory_rc == 143 )); then
        failed=$(( failed + 1 ))
        apply_status=$directory_rc
        _dev_clean_result_row "$index" interrupted "$root" "$relative" "status $directory_rc"
        result_rows+=("$REPLY")
        next_record=$(( record_index + 4 ))
        break
      fi
      if (( directory_rc != 0 )); then
        _dev_warn "Refusing a target that $REPLY: $(_dev_display_escape "$relative")"
        failed=$(( failed + 1 ))
        _dev_clean_result_row "$index" blocked "$root" "$relative" "protected data or incomplete inspection"
        result_rows+=("$REPLY")
        continue
      fi
      # The bounded contents observation must not renew a replaced target.
      _dev_clean_lstat "$relative" || {
        failed=$(( failed + 1 ))
        _dev_clean_result_row "$index" failed "$root" "$relative" "could not inspect target after checking contents"
        result_rows+=("$REPLY")
        continue
      }
      if [[ "${reply[1]}" != "$expected_device" \
        || "${reply[2]}" != "$expected_inode" \
        || "${reply[3]}" != "$expected_type" ]]; then
        _dev_warn "Refusing target changed after planning: $(_dev_display_escape "$relative")"
        failed=$(( failed + 1 ))
        _dev_clean_result_row "$index" blocked "$root" "$relative" "changed while checking contents"
        result_rows+=("$REPLY")
        continue
      fi
    fi

    # The relative removal resolves every directory between the anchor and
    # the target again. Each one must still be the real directory the plan
    # recorded, or the removal could reach a tree that was moved elsewhere.
    if ! _dev_clean_parents_unchanged "$relative"; then
      _dev_warn \
        "Refusing a target below a directory changed after planning: $(_dev_display_escape "$relative")"
      failed=$(( failed + 1 ))
      _dev_clean_result_row "$index" blocked "$root" "$relative" "parent directory changed after planning"
      result_rows+=("$REPLY")
      continue
    fi

    # Discovery already left out nested repositories, output without its
    # project marker, the suite's own state and DuckDB file names. The frozen
    # record is checked again against what is there now.
    if ! _dev_clean_still_in_scope "$relative" \
      || _dev_clean_target_protected "$root" "$relative" "$expected_type"; then
      protected_reason="$REPLY"
      _dev_warn \
        "Refusing a target that $protected_reason: $(_dev_display_escape "$relative")"
      failed=$(( failed + 1 ))
      _dev_clean_result_row "$index" blocked "$root" "$relative" "$protected_reason"
      result_rows+=("$REPLY")
      continue
    fi

    if [[ "$expected_type" == file && "${relative:t}" == ._* \
      && ${+_dev_clean_appledouble_files[$relative]} == 1 ]] \
      && ! _dev_clean_appledouble "$relative" "$expected_device" "$expected_inode"; then
      (( ++failed ))
      _dev_clean_result_row "$index" blocked "$root" "$relative" "AppleDouble signature changed or unreadable"
      result_rows+=("$REPLY")
      continue
    fi

    removal_failed=0
    # This is deliberately the final operation before rm. The deletion uses
    # the relative record through the original cwd anchor, never the movable
    # absolute root pathname.
    _dev_clean_revalidate_root \
      "$root" "$expected_root_device" "$expected_root_inode" \
      "$expected_root_type" || {
      failed=$(( failed + 1 ))
      apply_status=1
      _dev_clean_result_row "$index" blocked "$root" "$relative" "root changed before removal"
      result_rows+=("$REPLY")
      next_record=$(( record_index + 4 ))
      break
    }

    removal_rc=0
    if [[ "$expected_type" == "directory" ]]; then
      _dev_catch_interrupt command rm -rf -- "$relative" 2>/dev/null \
        || removal_rc=$?
    else
      _dev_catch_interrupt command rm -f -- "$relative" 2>/dev/null \
        || removal_rc=$?
    fi
    if (( removal_rc == 130 || removal_rc == 143 )); then
      # An interrupted removal ends the cleanup. No later target is removed,
      # and the signal status is returned instead of an ordinary failure.
      failed=$(( failed + 1 ))
      apply_status=$removal_rc
      _dev_clean_result_row "$index" interrupted "$root" "$relative" "status $removal_rc"
      result_rows+=("$REPLY")
      next_record=$(( record_index + 4 ))
      break
    fi
    if (( removal_rc == 0 )); then
      removed=$(( removed + 1 ))
      removed_targets[$relative]=1
    elif [[ "$expected_type" == "directory" ]]; then
      _dev_warn \
        "Could not remove directory: $(_dev_display_escape "$relative")"
      failed=$(( failed + 1 ))
      removal_failed=1
    else
      _dev_warn \
        "Could not remove file: $(_dev_display_escape "$relative")"
      failed=$(( failed + 1 ))
      removal_failed=1
    fi

    _dev_clean_revalidate_root \
      "$root" "$expected_root_device" "$expected_root_inode" \
      "$expected_root_type" || {
      apply_status=1
      if (( removal_failed )); then
        _dev_clean_result_row "$index" failed "$root" "$relative" "removal failed; root verification failed"
      else
        failed=$(( failed + 1 ))
        _dev_clean_result_row "$index" failed "$root" "$relative" "removal completed; root verification failed"
      fi
      result_rows+=("$REPLY")
      next_record=$(( record_index + 4 ))
      break
    }

    if (( removal_failed )); then
      _dev_clean_result_row "$index" failed "$root" "$relative" "removal failed"
    else
      completed=$(( completed + 1 ))
      _dev_clean_result_row "$index" done "$root" "$relative" "removed"
    fi
    result_rows+=("$REPLY")
  done

  if (( next_record > 0 )); then
    for (( record_index = next_record; record_index <= ${#records[@]}; record_index += 4 )); do
      index=$(( (record_index + 3) / 4 ))
      not_run=$(( not_run + 1 ))
      _dev_clean_result_row "$index" not-run "$root" "${records[record_index]}" "cleanup stopped before this target"
      result_rows+=("$REPLY")
    done
  fi
  _dev_table --outcome-column 2 $'#\tResult\tTarget\tDetail' "${result_rows[@]}"

  _dev_count_noun "$removed" target
  local removed_label="$REPLY"
  if (( skipped > 0 )); then
    _dev_count_noun "$skipped" target
    _dev_dim "$REPLY already absent."
  fi
  if (( not_run > 0 )); then
    _dev_count_noun "$not_run" target
    _dev_dim "$REPLY not run."
  fi
  if (( apply_status == 130 || apply_status == 143 )); then
    _dev_report_result interrupted "status $apply_status; $removed_label removed" \
      "Cleanup interrupted (status $apply_status): $removed_label removed."
    return "$apply_status"
  fi

  if (( failed > 0 )); then
    _dev_count_noun "$target_count" target
    local failure_counts="$failed of $REPLY failed"
    if (( completed > 0 )); then
      if (( ${+functions[_zdx_timed_mark_partial]} )); then
        _zdx_timed_mark_partial 2>/dev/null || true
      fi
      _dev_report_result failed "$failure_counts" \
        "Cleanup completed with partial failures: $failure_counts."
    else
      _dev_report_result failed "$failure_counts" \
        "Cleanup failed: $failure_counts."
    fi
    return 1
  fi

  _dev_report_result done "removed $removed_label" \
    "Cleanup completed: $removed_label removed."
  return 0
}

# --- Shared cleanup workflow ------------------------------------------------

# Implements the destructive-command sequence for every dev cleanup: compute
# the exact target set without mutating, reject an unusable root, show the
# scope, then require confirmation immediately before execution.
_dev_clean_workflow() {
  local title="$1"
  local -i dry_run="$2"
  local -i auto_yes="$3"
  shift 3
  local -a categories=("$@")

  local -i depth=0
  if [[ "$1" != junk ]] || (( $# != 1 )); then
    _dev_validate_clean_depth || return 1
    depth=$(( 10#$DEV_CLEAN_DEPTH ))
  fi
  _dev_validate_clean_limit || return 1

  local REPLY
  local -a reply=()
  _dev_clean_capture_root || return 1
  local root="${reply[1]}"
  local root_device="${reply[2]}"
  local root_inode="${reply[3]}"
  local root_type="${reply[4]}"
  _dev_clean_display_path "$root"
  local root_display="$REPLY"

  # A branch or tag there can have the name of an artifact, such as build.
  if (( depth )) && _dev_clean_root_is_repository_data "$root"; then
    _dev_warn "This directory holds the data of a Git repository, so no project artifact is planned."
    categories=(${(M)categories:#junk})
  fi

  local -a _dev_clean_pruned_repositories=()
  if (( depth )); then
    _dev_clean_repository_roots "$root" "$depth" || return $?
    _dev_clean_pruned_repositories=("${reply[@]}")
  fi
  _dev_clean_revalidate_root \
    "$root" "$root_device" "$root_inode" "$root_type" || return 1

  local -a targets=() category_counts=()
  local -A _dev_clean_candidate_types=() _dev_clean_appledouble_files=()
  local -A _dev_clean_target_categories=()
  local category
  for category in "${categories[@]}"; do
    reply=()
    _dev_clean_collect "$root" "$category" || return $?
    category_counts+=("$category" "${#reply[@]}")
    targets+=("${reply[@]}")
  done

  _dev_clean_revalidate_root \
    "$root" "$root_device" "$root_inode" "$root_type" || return 1

  # Filled by _dev_clean_build_plan and read back by _dev_clean_apply.
  local -A _dev_clean_plan_parents=()
  reply=()
  _dev_clean_build_plan "$root" "${targets[@]}" || return 1
  local -a plan=("${reply[@]}")
  _dev_clean_revalidate_root \
    "$root" "$root_device" "$root_inode" "$root_type" || return 1

  local -i target_count=$(( ${#plan[@]} / 4 ))
  if (( target_count == 0 )); then
    _dev_report_result current "nothing to clean" \
      "Nothing to clean under $root_display."
    return 0
  fi

  _dev_header "$title"
  if (( _DEV_CLEAN_KEEP_BUILD )); then
    if [[ "${categories[(r)rust]}" == rust ]]; then
      _dev_info "Preserving root build/, dist/, and target/ (--keep-build)."
    else
      _dev_info "Preserving root build/, dist/, and dbt target/ (--keep-build)."
    fi
  fi
  local count
  for category count in "${category_counts[@]}"; do
    if (( count )); then
      _dev_count_noun "$count" target
      _dev_info "$(_dev_clean_category_label "$category"): $REPLY"
    elif ! _dev_step_quiet; then
      _dev_dim "$(_dev_clean_category_label "$category"): nothing to remove"
    fi
  done
  _dev_clean_show_plan "$root" "${plan[@]}" || return 1

  _dev_count_noun "$target_count" target
  local target_label="$REPLY"
  if (( dry_run )); then
    _dev_report_result planned "$target_label" \
      "Dry run: $target_label planned; nothing was removed."
    return 0
  fi

  local -i previous_auto_yes=$_DEV_AUTO_YES
  local outcome="declined"
  {
    (( auto_yes )) && _DEV_AUTO_YES=1
    _dev_confirm_outcome "Remove $target_label under $root_display?" || return $?
    outcome="$REPLY"
  } always {
    _DEV_AUTO_YES=$previous_auto_yes
  }

  case "$outcome" in
    confirmed) ;;
    unavailable)
      # Fail closed rather than reporting a cancellation: a scripted caller
      # that omitted --yes asked for a removal and did not get one.
      _dev_error "Non-interactive cleanup requires --yes."
      return 1
      ;;
    *)
      _dev_report_result skipped "cancelled; nothing removed" \
        "Cancelled: nothing was removed."
      return 0
      ;;
  esac

  _dev_clean_revalidate_root \
    "$root" "$root_device" "$root_inode" "$root_type" || {
    _dev_clean_not_run_results "$root" "root changed before execution" "${plan[@]}"
    _dev_report_result blocked "project root changed before execution" \
      "Cleanup blocked: the project root changed before any removal."
    return 1
  }

  _dev_clean_apply \
    "$root" "$root_device" "$root_inode" "$root_type" "${plan[@]}"
}

_dev_clean_usage() {
  local command_name="$1"
  local extra="${2:-}"

  local build_flag=""
  [[ -z "$extra" ]] || build_flag=" [--keep-build]"
  print -u2 -r -- "Usage: $command_name [--dry-run] [-y|--yes]${build_flag} [-h|--help]"
  if [[ "$command_name" == dev-clean-junk ]]; then
    print -u2 -r -- "  Scan regular files at any depth, including nested worktrees."
    print -u2 -r -- "  Select .DS_Store, *:Zone.Identifier and ._* with the AppleDouble signature."
    print -u2 -r -- "  Windows names (case-insensitive): Thumbs.db, ehthumbs.db, ehthumbs_vista.db, desktop.ini."
  elif [[ "$command_name" == dev-clean-all ]]; then
    print -u2 -r -- "  Combine Python, dbt, Terraform, Cargo and OS junk in one removal plan."
    print -u2 -r -- "  OS junk discovery includes nested worktrees at any depth."
  fi
  if [[ "$command_name" == (dev-clean-junk|dev-clean-all) ]]; then
    print -u2 -r -- "  Matching files can be tracked by Git. Review the plan before removal."
  fi
  print -u2 -r -- "  --dry-run    Show the removal plan and exit without deleting."
  print -u2 -r -- "  -y, --yes    Skip the confirmation prompt (validation still runs)."
  [[ -n "$extra" ]] && print -u2 -r -- "$extra"
  print -u2 -r -- "  -h, --help   Show command usage."
}

# Shared option parser. Sets _dev_clean_opt_dry_run, _dev_clean_opt_auto_yes,
# and _dev_clean_opt_keep_build for the calling public command.
_dev_clean_parse_options() {
  local command_name="$1"
  local -i allow_keep_build="$2"
  shift 2

  _dev_validate_help_alone "$@" || return 2
  _dev_clean_opt_dry_run=0
  _dev_clean_opt_auto_yes=0
  _dev_clean_opt_keep_build=0

  while (( $# > 0 )); do
    case "$1" in
      -h|--help)
        if (( allow_keep_build )); then
          if [[ "$command_name" == "dev-clean-all" ]]; then
            _dev_clean_usage "$command_name" \
              "  --keep-build Preserve root build/, dist/, and target/ (Cargo or dbt)."
          else
            _dev_clean_usage "$command_name" \
              "  --keep-build Preserve root build/, dist/, and dbt target/."
          fi
        else
          _dev_clean_usage "$command_name"
        fi
        return 3
        ;;
      --dry-run) _dev_clean_opt_dry_run=1 ;;
      --yes|-y)  _dev_clean_opt_auto_yes=1 ;;
      --keep-build)
        if (( ! allow_keep_build )); then
          _dev_error "Unknown option: $1"
          return 2
        fi
        _dev_clean_opt_keep_build=1
        ;;
      *)
        _dev_argument_error "$command_name" "$1"
        return 2
        ;;
    esac
    shift
  done
  return 0
}

# --- Public commands --------------------------------------------------------

# dev-clean-py
#   Arguments: --dry-run | --yes | --keep-build | --help
#   stdout:    none. Plan, prompts, and results go to stderr.
#   Effects:   removes Python caches, compiled files, notebook checkpoints,
#              and root build artifacts, plus root dbt output (target/,
#              dbt_packages/, logs/dbt.log*) beside a dbt_project.yml.
#              DuckDB data, nested repositories, and the DEV_BACKUP_DIR and
#              DEV_REPORT_DIR state directories are always kept.
#   Status:    0 on success or cancellation, 1 on partial failure, 2 bad args,
#              130 or 143 when a contents scan or a removal is interrupted.
dev-clean-py() {
  emulate -L zsh

  local -i _dev_clean_opt_dry_run=0 _dev_clean_opt_auto_yes=0
  local -i _dev_clean_opt_keep_build=0
  local -i parse_status=0

  _dev_clean_parse_options dev-clean-py 1 "$@" || parse_status=$?
  (( parse_status == 3 )) && return 0
  (( parse_status != 0 )) && return $parse_status

  local -i _DEV_CLEAN_KEEP_BUILD=$_dev_clean_opt_keep_build
  _dev_clean_workflow "Cleaning Python Artifacts" \
    "$_dev_clean_opt_dry_run" "$_dev_clean_opt_auto_yes" py dbt
}

# dev-clean-terraform
#   Arguments: --dry-run | --yes | --help
#   Effects:   removes .terraform directories, plan files, crash logs, and
#              state backups. .terraform.lock.hcl is always preserved.
dev-clean-terraform() {
  emulate -L zsh

  local -i _dev_clean_opt_dry_run=0 _dev_clean_opt_auto_yes=0
  local -i _dev_clean_opt_keep_build=0
  local -i parse_status=0

  _dev_clean_parse_options dev-clean-terraform 0 "$@" || parse_status=$?
  (( parse_status == 3 )) && return 0
  (( parse_status != 0 )) && return $parse_status

  _dev_clean_workflow "Cleaning Terraform Artifacts" \
    "$_dev_clean_opt_dry_run" "$_dev_clean_opt_auto_yes" terraform
}

# dev-clean-all
#   Arguments: --dry-run | --yes | --keep-build | --help
#   Effects:   one combined plan across Python, dbt, Terraform, and root
#              Cargo build artifacts, plus OS junk files, confirmed once.
dev-clean-all() {
  emulate -L zsh

  local -i _dev_clean_opt_dry_run=0 _dev_clean_opt_auto_yes=0
  local -i _dev_clean_opt_keep_build=0
  local -i parse_status=0

  _dev_clean_parse_options dev-clean-all 1 "$@" || parse_status=$?
  (( parse_status == 3 )) && return 0
  (( parse_status != 0 )) && return $parse_status

  local -i _DEV_CLEAN_KEEP_BUILD=$_dev_clean_opt_keep_build
  _dev_clean_workflow "Cleaning All Project Artifacts" \
    "$_dev_clean_opt_dry_run" "$_dev_clean_opt_auto_yes" py dbt terraform rust junk
}

# dev-clean-junk
#   Arguments: --dry-run | --yes (-y) | --help (-h).
#   stdout:    none. Plans, prompts and results go to stderr.
#   Effects:   removes matching regular OS metadata files below the project.
#   Status:    0 on success or cancellation, 1 on failure, 2 on invalid
#              arguments, 3 on picker failure, 130 or 143 on interruption.
dev-clean-junk() {
  emulate -L zsh

  local -i _dev_clean_opt_dry_run=0 _dev_clean_opt_auto_yes=0
  local -i _dev_clean_opt_keep_build=0 parse_status=0
  _dev_clean_parse_options dev-clean-junk 0 "$@" || parse_status=$?
  (( parse_status == 3 )) && return 0
  (( parse_status != 0 )) && return $parse_status

  _dev_clean_workflow "Cleaning OS Junk Files" \
    "$_dev_clean_opt_dry_run" "$_dev_clean_opt_auto_yes" junk
}

typeset -g _DEV_CLEAN_SOURCED=1
typeset -g +x _DEV_CLEAN_SOURCED
