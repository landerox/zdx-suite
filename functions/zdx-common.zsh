#!/usr/bin/env zsh
# =============================================================================
# ZDX Common: launcher UI, capture, and fixed dispatch helpers
# =============================================================================
#
# Loaded by zdx-menu.zsh before defining the public ZDX wrapper.
# Private helpers only; not a standalone public command.
#

if [[ -n "${_ZDX_COMMON_SOURCED:-}" ]] \
  && (( ${+functions[_zdx_interactive]} && ${+functions[_zdx_dispatch_suite]} )); then
  return 0 2>/dev/null || exit 0
fi

# --- Private Logging & UI Helpers ---------------------------------------------

_zdx_color_enabled() {
  emulate -L zsh
  [[ -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" && -t 2 ]]
}

_zdx_info() {
  emulate -L zsh
  if _zdx_color_enabled; then
    printf '\033[0;36m➜ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '➜ %s\n' "${(V)1}" >&2
  fi
}

_zdx_error() {
  emulate -L zsh
  if _zdx_color_enabled; then
    printf '\033[1;31m✘ %s\033[0m\n' "${(V)1}" >&2
  else
    printf '✘ %s\n' "${(V)1}" >&2
  fi
}

_zdx_menu_field_safe() {
  emulate -L zsh
  local value="${1:-}"
  local -i maximum_length="${2:-2048}"

  (( maximum_length >= 1 && maximum_length <= 65536 \
    && ${#value} <= maximum_length )) \
    && [[ "$value" != *'|'* \
      && "$value" != *$'\n'* \
      && "$value" != *$'\r'* \
      && "$value" != *$'\0'* ]]
}

_zdx_menu_section() {
  emulate -L zsh
  local title="${1:-}"
  local description="${2:-}"

  if ! _zdx_menu_field_safe "$title" 256 \
    || ! _zdx_menu_field_safe "$description" 2048; then
    _zdx_error "Invalid menu section fields."
    return 2
  fi

  printf '── %s ──|:|%s\n' "$title" "$description"
}

_zdx_menu_entry() {
  emulate -L zsh
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local label="${1:-}"
  local command_name="${2:-}"
  local description="${3:-}"

  if ! _zdx_menu_field_safe "$label" 256 \
    || ! _zdx_menu_field_safe "$command_name" 128 \
    || ! _zdx_menu_field_safe "$description" 2048 \
    || [[ ! "$command_name" =~ '^[a-z0-9_-]+$' ]]; then
    _zdx_error "Invalid menu entry fields."
    return 2
  fi

  printf '  %s|%s|%s\n' "$label" "$command_name" "$description"
}

_zdx_fzf() {
  emulate -L zsh
  local -a fzf_options=(
    --height=80%
    --layout=reverse
    --border=rounded
    --delimiter='[|]'
    --with-nth=1
    --pointer='▶'
  )

  fzf_options+=('--color=16,fg:-1,bg:-1,fg+:-1,bg+:-1,border:-1:dim,info:yellow')

  if typeset -f _zdx_fzf_color_opts &>/dev/null; then
    local theme_option=""
    theme_option=$(_zdx_fzf_color_opts)
    [[ -n "$theme_option" ]] && fzf_options+=("$theme_option")
  fi

  # Compatibility settings are local to this picker and never change the shell.
  local -a terminal_options=()
  local terminal_locale="${LC_ALL:-${LC_CTYPE:-${LANG:-C}}}"
  if [[ -n "${ZDX_FZF_PLAIN:-}" || "$terminal_locale" == C \
    || "$terminal_locale" == POSIX || "${TERM:-}" == dumb ]]; then
    terminal_options+=(--no-unicode '--pointer=>' '--marker=+')
  fi
  if [[ -n "${NO_COLOR:-}" || -n "${ZDX_FZF_PLAIN:-}" \
    || "${TERM:-}" == dumb ]]; then
    terminal_options+=(--no-color)
  fi

  # fzf with templates hides the delimiter that trails a single shown field.
  local REPLY=""
  if typeset -f _zdx_fzf_nth_template_option &>/dev/null \
    && _zdx_fzf_nth_template_option "${fzf_options[@]}" "$@"; then
    terminal_options+=("$REPLY")
  fi

  FZF_DEFAULT_OPTS='' FZF_DEFAULT_OPTS_FILE='' FZF_DEFAULT_COMMAND='' \
    SHELL=/bin/sh command fzf "${fzf_options[@]}" "$@" "${terminal_options[@]}"
}

_zdx_root_uid() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1

  local -A root_state=()
  [[ -d / && ! -L / ]] \
    && zstat -LH root_state -- / 2>/dev/null \
    && (( (root_state[mode] & 8#170000) == 8#040000 )) || return 1
  REPLY="${root_state[uid]}"
}

# Standalone fallback for the core trusted-directory resolver; functions.zsh
# defines the same function first in a normal shell (see its docblock). A
# test compares both definitions so the copies cannot drift.
if (( ! ${+functions[_zdx_resolve_trusted_dir]} )); then
  _zdx_resolve_trusted_dir() {
    emulate -L zsh
    zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
    local requested="${1-}"
    REPLY=""
    while [[ "$requested" != / && "$requested" == */ ]]; do
      requested="${requested%/}"
    done
    [[ -n "$requested" && "$requested" == /* \
      && "$requested" == "${requested:a}" ]] || return 1

    local -A root_state=() link_state=() parent_state=()
    zstat -LH root_state -- / 2>/dev/null || return 1
    local -a pending=("${(@s:/:)requested}")
    local resolved="" component="" link_text=""
    local -i links=0
    while (( ${#pending} )); do
      component="${pending[1]}"
      shift pending
      case "$component" in
        ""|.) continue ;;
        ..) resolved="${resolved%/*}"; continue ;;
      esac
      if [[ ! -L "$resolved/$component" ]]; then
        resolved+="/$component"
        continue
      fi
      (( ++links <= 40 )) || return 1
      link_state=()
      zstat -LH link_state -- "$resolved/$component" 2>/dev/null || return 1
      if (( link_state[uid] != root_state[uid] )); then
        (( ${#${(@)pending:#(|.)}} && link_state[uid] == EUID )) || return 1
        parent_state=()
        zstat -LH parent_state -- "${resolved:-/}" 2>/dev/null || return 1
        (( parent_state[uid] == root_state[uid] || parent_state[uid] == EUID )) \
          && (( (parent_state[mode] & 8#22) == 0 )) || return 1
      fi
      link_text="${link_state[link]-}"
      [[ -n "$link_text" ]] || return 1
      [[ "$link_text" == /* ]] && resolved=""
      pending=("${(@s:/:)link_text}" "${pending[@]}")
    done
    [[ -n "$resolved" ]] || resolved=/
    [[ "$resolved" == "${requested:A}" && -d "$resolved" && ! -L "$resolved" ]] \
      || return 1
    REPLY="$resolved"
  }
fi

# Standalone copy of the core canonical ancestor policy. Normal loading
# keeps the core definition; platform_paths.bats compares both bodies.
if (( ! ${+functions[_zdx_ancestors_trusted]} )); then
_zdx_ancestors_trusted() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local child_path="${1-}" parent_path=""
  [[ "$child_path" == /* && "$child_path" == "${child_path:A}" ]] || return 1
  local -A root_state=() parent_state=()
  zstat -LH root_state -- / 2>/dev/null || return 1
  while [[ "$child_path" != / ]]; do
    parent_path="${child_path:h}"
    parent_state=()
    [[ -d "$parent_path" && ! -L "$parent_path" ]] \
      && zstat -LH parent_state -- "$parent_path" 2>/dev/null || return 1
    if (( (parent_state[uid] != root_state[uid] \
        && parent_state[uid] != EUID) \
      || ((parent_state[mode] & 8#22) != 0 \
        && ! (parent_state[uid] == root_state[uid] \
          && (parent_state[mode] & 8#1000) != 0 \
          && (parent_state[mode] & 8#2) != 0)) )); then
      return 1
    fi
    child_path="$parent_path"
  done
}
fi

# REPLY is the canonical temporary root. TMPDIR may be reached through a
# trusted alias, such as macOS /var/folders or /tmp; the ownership and sticky
# checks apply to the canonical directory.
_zdx_temp_parent_safe() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local temp_parent="${1:-}"
  REPLY=""

  _zdx_resolve_trusted_dir "$temp_parent" || return 1
  temp_parent="$REPLY"
  REPLY=""
  [[ -n "$temp_parent" && "$temp_parent" == /* \
    && "$temp_parent" == "${temp_parent:a}" \
    && "$temp_parent" == "${temp_parent:A}" \
    && -d "$temp_parent" && ! -L "$temp_parent" ]] || return 1

  _zdx_root_uid || return 1
  local -i root_uid=$REPLY
  REPLY=""
  local -A parent_state=()
  zstat -LH parent_state -- "$temp_parent" 2>/dev/null || return 1
  if (( parent_state[uid] == EUID \
    && (parent_state[mode] & 8#22) == 0 )); then
    :
  elif (( parent_state[uid] == root_uid \
    && (parent_state[mode] & 8#1000) != 0 \
    && (parent_state[mode] & 8#2) != 0 )); then
    :
  else
    return 1
  fi
  _zdx_ancestors_trusted "$temp_parent" || return 1
  REPLY="$temp_parent"
}

# Runs one ZDX picker in the terminal foreground and captures its
# selection privately: REPLY is the selection and the status is the picker's
# own, or 125 when the capture failed or was refused. The core
# _zdx_picker_capture owns the implementation; _zdx_menu_picker_capture below is its
# generated copy for a shell without the core.
_zdx_fzf_capture() {
  local -a zpc_options=(
    --max-bytes 65536 --tag zdx --noun ZDX --error _zdx_error
    --picker _zdx_fzf --temp-root _zdx_temp_parent_safe
  )
  if (( ${+functions[_zdx_picker_capture]} )); then
    _zdx_picker_capture "${zpc_options[@]}" -- "$@"
  else
    _zdx_menu_picker_capture "${zpc_options[@]}" -- "$@"
  fi
}

# >>> zdx-primitive picker-capture
# Runs one picker synchronously in the terminal foreground and captures only
# its selection stdout. The result file lives in a private mode-700
# directory below the validated temporary root, is opened without following
# links, and must keep its identity (device, inode, mode, owner, and one
# link) and stay within the byte limit. REPLY is the selection and the
# status is the picker's own. Status 125 means the capture failed or was
# refused: a private directory or file could not be created or verified, the
# result changed or grew past the limit, it could not be read, cleanup could
# not prove it removed only its own files, or a failed picker returned data.
# The one exception is the --expect key line that fzf prints when nothing
# matches (status 1): it carries no selection, so REPLY stays empty and the
# status stays 1. --write-limit also caps the file while the picker writes:
# the picker then runs in a synchronous foreground subshell whose soft and
# hard file-size limits are lowered to the byte limit, and a picker stopped
# by SIGXFSZ keeps that exact status with an empty REPLY. Generated copies in
# the suite common files keep a suite working without the core;
# `just sync-primitives` writes them.
# Usage: _zdx_menu_picker_capture [--max-bytes N] [--write-limit] --tag TAG \
#          --noun TEXT --error FUNCTION --picker FUNCTION \
#          --temp-root FUNCTION -- [picker-argument...]
_zdx_menu_picker_capture() {
  emulate -L zsh
  unsetopt force_float
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  REPLY=""
  local zpc_tag="" zpc_noun="" zpc_error_function="" zpc_picker_function=""
  local zpc_temp_root_function=""
  local -i zpc_max_bytes=65536 zpc_write_limit=0
  while (( $# > 0 )); do
    (( $# >= 2 )) || [[ "$1" == (--|--write-limit) ]] || return 2
    case "$1" in
      --write-limit) zpc_write_limit=1; shift ;;
      --max-bytes)
        [[ "${2-}" == <1-16777216> ]] || return 2
        zpc_max_bytes="$2"
        shift 2
        ;;
      --tag) zpc_tag="${2-}"; shift 2 ;;
      --noun) zpc_noun="${2-}"; shift 2 ;;
      --error) zpc_error_function="${2-}"; shift 2 ;;
      --picker) zpc_picker_function="${2-}"; shift 2 ;;
      --temp-root) zpc_temp_root_function="${2-}"; shift 2 ;;
      --) shift; break ;;
      *) return 2 ;;
    esac
  done
  [[ "$zpc_tag" =~ '^[a-z0-9]+(-[a-z0-9]+)*$' \
    && -n "$zpc_noun" && "$zpc_noun" != *[[:cntrl:]]* \
    && "$zpc_error_function" =~ '^_[a-z0-9_]+$' \
    && "$zpc_picker_function" =~ '^_[a-z0-9_]+$' \
    && "$zpc_temp_root_function" =~ '^_[a-z0-9_]+$' ]] \
    && (( ${+functions[$zpc_error_function]} && ${+functions[$zpc_picker_function]} \
      && ${+functions[$zpc_temp_root_function]} )) || return 2

  { zmodload -F zsh/stat b:zstat && zmodload zsh/system; } 2>/dev/null || {
    "$zpc_error_function" "Zsh file-descriptor support is required for $zpc_noun pickers."
    return 125
  }
  "$zpc_temp_root_function" "${TMPDIR:-/tmp}" 2>/dev/null || {
    "$zpc_error_function" "Refusing an unsafe temporary root for $zpc_noun pickers."
    return 125
  }
  local zpc_temp_root="${REPLY%/}"
  REPLY=""
  [[ -n "$zpc_temp_root" && "$zpc_temp_root" == /* ]] || {
    "$zpc_error_function" "Refusing an unsafe temporary root for $zpc_noun pickers."
    return 125
  }

  local zpc_capture_dir="" zpc_capture_file="" zpc_selection="" zpc_chunk=""
  local zpc_directory_identity="" zpc_file_identity=""
  local -i zpc_write_fd=-1 zpc_read_fd=-1 zpc_picker_rc=125 zpc_operation_rc=125
  local -i zpc_read_rc=0 zpc_read_bytes=0 zpc_chunk_bytes=0 zpc_cleanup_failed=0
  local -A zpc_directory_state=() zpc_file_state=()

  zpc_capture_dir=$(umask 077; command mktemp -d \
    "$zpc_temp_root/zdx-${zpc_tag}-fzf.XXXXXX" 2>/dev/null) || {
    "$zpc_error_function" "Could not create a private $zpc_noun picker directory."
    return 125
  }
  {
    if [[ "$zpc_capture_dir" != "${zpc_capture_dir:a}" \
      || "$zpc_capture_dir" != "${zpc_capture_dir:A}" \
      || "${zpc_capture_dir:h}" != "$zpc_temp_root" \
      || "${zpc_capture_dir:t}" != zdx-${zpc_tag}-fzf.?????? \
      || ! -d "$zpc_capture_dir" || -L "$zpc_capture_dir" ]] \
      || ! zstat -LH zpc_directory_state -- "$zpc_capture_dir" 2>/dev/null \
      || (( (zpc_directory_state[mode] & 8#170000) != 8#040000 \
        || zpc_directory_state[uid] != EUID \
        || (zpc_directory_state[mode] & 8#777) != 8#700 )); then
      "$zpc_error_function" "Refusing an unsafe $zpc_noun picker directory."
      return 125
    fi
    zpc_directory_identity="${zpc_directory_state[device]}:${zpc_directory_state[inode]}:"\
"${zpc_directory_state[mode]}:${zpc_directory_state[uid]}"

    zpc_capture_file=$(umask 077; command mktemp \
      "$zpc_capture_dir/result.XXXXXX" 2>/dev/null) || {
      "$zpc_error_function" "Could not create a private $zpc_noun picker result."
      return 125
    }
    if [[ "$zpc_capture_file" != "${zpc_capture_file:a}" \
      || "$zpc_capture_file" != "${zpc_capture_file:A}" \
      || "${zpc_capture_file:h}" != "$zpc_capture_dir" \
      || "${zpc_capture_file:t}" != result.?????? \
      || ! -f "$zpc_capture_file" || -L "$zpc_capture_file" ]] \
      || ! zstat -LH zpc_file_state -- "$zpc_capture_file" 2>/dev/null \
      || (( (zpc_file_state[mode] & 8#170000) != 8#100000 \
        || zpc_file_state[uid] != EUID || zpc_file_state[nlink] != 1 \
        || (zpc_file_state[mode] & 8#777) != 8#600 || zpc_file_state[size] != 0 )); then
      "$zpc_error_function" "Refusing an unsafe $zpc_noun picker result."
      return 125
    fi
    zpc_file_identity="${zpc_file_state[device]}:${zpc_file_state[inode]}:"\
"${zpc_file_state[mode]}:${zpc_file_state[uid]}:${zpc_file_state[nlink]}"

    if ! sysopen -w -o nofollow,cloexec -u zpc_write_fd \
      -- "$zpc_capture_file" 2>/dev/null; then
      "$zpc_error_function" "Could not open the $zpc_noun picker result safely."
      return 125
    fi
    if (( zpc_write_limit )); then
      (
        limit -s filesize "$(( (zpc_max_bytes + 1023) / 1024 ))k" || exit 125
        limit -hs filesize "$(( (zpc_max_bytes + 1023) / 1024 ))k" || exit 125
        "$zpc_picker_function" "$@"
      ) 1>&$(( zpc_write_fd ))
    else
      "$zpc_picker_function" "$@" 1>&$(( zpc_write_fd ))
    fi
    zpc_picker_rc=$?
    exec {zpc_write_fd}>&-
    zpc_write_fd=-1

    zpc_directory_state=()
    zpc_file_state=()
    if ! zstat -LH zpc_directory_state -- "$zpc_capture_dir" 2>/dev/null \
      || [[ "${zpc_directory_state[device]}:${zpc_directory_state[inode]}:"\
"${zpc_directory_state[mode]}:${zpc_directory_state[uid]}" != "$zpc_directory_identity" ]] \
      || ! zstat -LH zpc_file_state -- "$zpc_capture_file" 2>/dev/null \
      || [[ "${zpc_file_state[device]}:${zpc_file_state[inode]}:${zpc_file_state[mode]}:"\
"${zpc_file_state[uid]}:${zpc_file_state[nlink]}" != "$zpc_file_identity" ]] \
      || (( zpc_file_state[size] < 0 || zpc_file_state[size] > zpc_max_bytes )); then
      "$zpc_error_function" "The $zpc_noun picker result changed or exceeded its limit."
      return 125
    fi
    if ! sysopen -r -o nofollow,cloexec -u zpc_read_fd \
      -- "$zpc_capture_file" 2>/dev/null; then
      "$zpc_error_function" "Could not read the $zpc_noun picker result safely."
      return 125
    fi
    # The sysread builtin reads the result: $(<&fd) would run the host's
    # external cat, and not every cat reports a failed read. Status 5 marks
    # the end of the file. No read asks for more than one byte past the size
    # checked above, and a result of any other size counts as a failed read.
    while (( zpc_read_rc == 0 )); do
      zpc_chunk=""
      zpc_chunk_bytes=0
      sysread -c zpc_chunk_bytes -i "$zpc_read_fd" \
        -s "$(( zpc_file_state[size] - zpc_read_bytes + 1 ))" \
        zpc_chunk 2>/dev/null || zpc_read_rc=$?
      if (( zpc_read_rc == 0 )); then
        zpc_read_bytes+=zpc_chunk_bytes
        zpc_selection+="$zpc_chunk"
        (( zpc_chunk_bytes > 0 && zpc_read_bytes <= zpc_file_state[size] )) \
          || zpc_read_rc=1
      fi
    done
    (( zpc_read_rc == 5 && zpc_read_bytes == zpc_file_state[size] )) && zpc_read_rc=0
    exec {zpc_read_fd}>&-
    zpc_read_fd=-1
    if (( zpc_read_rc != 0 )); then
      "$zpc_error_function" "Could not read the $zpc_noun picker result."
      zpc_selection=""
    elif (( zpc_write_limit && zpc_picker_rc == 128 + ${signals[(i)XFSZ]} - 1 )); then
      "$zpc_error_function" "The $zpc_noun picker output exceeded $zpc_max_bytes bytes."
      zpc_selection=""
      zpc_operation_rc=$zpc_picker_rc
    elif (( zpc_picker_rc != 0 && zpc_file_state[size] > 0 )); then
      # Check the exact bytes before trimming. A no-match may carry just
      # one terminated line, either Enter or a key named by --expect.
      local zpc_keys="" zpc_key=""
      local -i zpc_index=0
      if (( zpc_picker_rc == 1 )); then
        for (( zpc_index=1; zpc_index <= $#; ++zpc_index )); do
          case "$argv[zpc_index]" in
            --expect) zpc_keys="${argv[zpc_index+1]-}" ;;
            --expect=*) zpc_keys="${argv[zpc_index]#--expect=}" ;;
          esac
        done
        if [[ -n "$zpc_keys" && "$zpc_keys" != *[[:cntrl:]]* ]]; then
          for zpc_key in "" "${(@s:,:)zpc_keys}"; do
            [[ "$zpc_selection" == "$zpc_key"$'\n' ]] && zpc_operation_rc=1
          done
        fi
      fi
      if (( zpc_operation_rc != 1 )); then
        "$zpc_error_function" "A failed $zpc_noun picker returned unexpected data."
      fi
      zpc_selection=""
    else
      # Remove every trailing newline, as command substitution does.
      () {
        setopt LOCAL_OPTIONS EXTENDED_GLOB NO_MULTIBYTE
        local -a match=() mbegin=() mend=()
        if [[ "$zpc_selection" == (#b)(*[^$'\n'])$'\n'# ]]; then
          zpc_selection="${match[1]}"
        else
          zpc_selection=""
        fi
      }
      zpc_operation_rc=$zpc_picker_rc
    fi
  } always {
    (( zpc_write_fd >= 0 )) && exec {zpc_write_fd}>&-
    (( zpc_read_fd >= 0 )) && exec {zpc_read_fd}>&-
    if [[ -n "$zpc_file_identity" ]]; then
      zpc_file_state=()
      if [[ -f "$zpc_capture_file" && ! -L "$zpc_capture_file" ]] \
        && zstat -LH zpc_file_state -- "$zpc_capture_file" 2>/dev/null \
        && [[ "${zpc_file_state[device]}:${zpc_file_state[inode]}:${zpc_file_state[mode]}:"\
"${zpc_file_state[uid]}:${zpc_file_state[nlink]}" == "$zpc_file_identity" ]]; then
        command rm -f -- "$zpc_capture_file" 2>/dev/null || zpc_cleanup_failed=1
      else
        zpc_cleanup_failed=1
      fi
    elif [[ -n "$zpc_capture_file" ]]; then
      zpc_cleanup_failed=1
    fi
    if [[ -n "$zpc_directory_identity" ]]; then
      zpc_directory_state=()
      if [[ -d "$zpc_capture_dir" && ! -L "$zpc_capture_dir" ]] \
        && zstat -LH zpc_directory_state -- "$zpc_capture_dir" 2>/dev/null \
        && [[ "${zpc_directory_state[device]}:${zpc_directory_state[inode]}:"\
"${zpc_directory_state[mode]}:${zpc_directory_state[uid]}" == "$zpc_directory_identity" ]]; then
        command rmdir -- "$zpc_capture_dir" 2>/dev/null || zpc_cleanup_failed=1
      else
        zpc_cleanup_failed=1
      fi
    else
      zpc_cleanup_failed=1
    fi
    (( zpc_cleanup_failed == 0 )) || zpc_operation_rc=125
  }

  REPLY="$zpc_selection"
  return $zpc_operation_rc
}
# <<< zdx-primitive picker-capture

_zdx_fzf_rc_is_cancel() {
  emulate -L zsh
  (( ${1:-0} == 1 || ${1:-0} == 130 ))
}

_zdx_require_suite_function() {
  emulate -L zsh
  local function_name="${1:-}"
  (( ${+functions[$function_name]} )) && return 0
  _zdx_error \
    "Suite entrypoint '$function_name' is unavailable in this shell."
  return 1
}

_zdx_dispatch_suite() {
  case "${1:-}" in
    dev)
      shift
      _zdx_require_suite_function dev-menu || return
      dev-menu "$@"
      ;;
    sys)
      shift
      _zdx_require_suite_function sys-menu || return
      sys-menu "$@"
      ;;
    :)       return 0 ;;
    *)       _zdx_error "Unknown suite or command: '${1-}'."; return 2 ;;
  esac
}

# --- Menu Model ---------------------------------------------------------------

_zdx_menu_model() {
  emulate -L zsh
  local -a definitions=(
    $'entry\tMaintain Project (dev)\tdev\tRun checks and audits, update dependencies, and clean artifacts.'
    $'entry\tMaintain System (sys)\tsys\tInspect host resources, update tools, and clean system caches.'
  )

  local -a menu_rows=()
  local definition=""
  local row_kind="" label="" command_name="" description="" extra="" row=""
  for definition in "${definitions[@]}"; do
    row_kind=""
    label=""
    command_name=""
    description=""
    extra=""
    IFS=$'\t' read -r \
      row_kind label command_name description extra <<< "$definition"
    [[ -z "$extra" ]] || {
      _zdx_error "Invalid internal ZDX menu definition."
      return 1
    }

    case "$row_kind" in
      section)
        row=$(_zdx_menu_section "$label" "$command_name") || return
        ;;
      entry)
        row=$(_zdx_menu_entry \
          "$label" "$command_name" "$description") || return
        ;;
      *)
        _zdx_error "Invalid internal ZDX menu definition type."
        return 1
        ;;
    esac
    menu_rows+=("$row")
  done

  printf '%s\n' "${menu_rows[@]}"
}

_zdx_selected_row_in_snapshot() {
  emulate -L zsh
  local selected="${1:-}"
  shift 2>/dev/null || true

  local snapshot_row=""
  for snapshot_row in "$@"; do
    [[ "$selected" == "$snapshot_row" ]] && return 0
  done
  return 1
}

_zdx_interactive_select() {
  emulate -L zsh
  # The caller owns one fresh non-exported local; the name is never code.
  (( $# == 1 )) && [[ "$1" == _zdx_selected_suite* \
    && "${1#_zdx_selected_suite}" != *[^_]* \
    && "${parameters[$1]-}" == scalar-local ]] || {
    _zdx_error "Unable to validate the launcher selection context."
    return 1
  }
  local REPLY=""
  command -v fzf &>/dev/null || {
    _zdx_error "fzf is required for the interactive launcher."
    _zdx_info "Install fzf with your platform package manager, or run 'zdx <suite>' directly."
    return 1
  }

  local menu_data=""
  menu_data=$(_zdx_menu_model) || return
  local -a menu_rows=("${(@f)menu_data}")
  (( ${#menu_rows[@]} > 0 )) || {
    _zdx_error "The ZDX menu model is empty."
    return 1
  }

  local selected=""
  local -i fzf_rc=0
  local menu_header="Directory: ${(V)${(D)PWD}}"$'\n'\
'Type to filter | Enter open | Esc cancel | Ctrl-/ details'
  _zdx_fzf_capture \
    --prompt='zdx > ' \
    --header="$menu_header" \
    --bind='ctrl-/:toggle-preview' \
    --preview='case {2} in :) printf "%s\n" {3} ;; *) printf "Command: zdx %s\n\n%s\n" {2} {3} ;; esac' \
    --preview-window='down:4:wrap' \
    < <(printf '%s\n' "${menu_rows[@]}") || fzf_rc=$?
  selected="$REPLY"

  if (( fzf_rc != 0 )); then
    _zdx_fzf_rc_is_cancel "$fzf_rc" && return 0
    _zdx_error "Unable to open the ZDX menu (status $fzf_rc)."
    return 1
  fi
  [[ -z "$selected" ]] && return 0
  _zdx_selected_row_in_snapshot "$selected" "${menu_rows[@]}" || {
    _zdx_error "The selected suite was not in the ZDX menu snapshot."
    return 1
  }

  local selected_fields="${selected#*|}"
  local suite_name="${selected_fields%%|*}"
  [[ "$suite_name" == ":" ]] && return 0
  [[ "${parameters[$1]-}" == scalar-local ]] || {
    _zdx_error "The launcher selection context changed while the picker was open."
    return 1
  }
  builtin typeset -g "$1=$suite_name"
  return 0
}

# The selection scope has returned before a suite is invoked.
_zdx_interactive() {
  # Positional state avoids hiding any export before the selected suite runs.
  set -- _zdx_selected_suite 1
  while (( ${+parameters[$1]} )); do
    (( $2 < 128 )) || {
      _zdx_error "Unable to allocate the launcher selection context; use 'zdx <suite>' directly."
      return 1
    }
    set -- "${1}_" "$(( $2 + 1 ))"
  done
  () {
    local "$1="
    builtin typeset +x "$1"
    _zdx_interactive_select "$1" || return
    [[ "${parameters[$1]-}" == scalar-local ]] || {
      _zdx_error "The launcher selection context changed while the picker was open."
      return 1
    }
    [[ -n "${(P)1}" ]] || return 0
    _zdx_dispatch_suite "${(P)1}"
  } "$1"
}

typeset -g _ZDX_COMMON_SOURCED=1
typeset -g +x _ZDX_COMMON_SOURCED
