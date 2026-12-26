#!/usr/bin/env zsh
# =============================================================================
# ZDX Core: configuration, output, loading, timing, and telemetry
# =============================================================================
#
# Sourced by zdx-suite.plugin.zsh or directly by a Zsh startup file.
# Registers suite entrypoints and owner-local runtime helpers.
#

# Only a load that completed in this shell counts. Functions are never
# inherited, so a sentinel without the core's own definitions came through the
# environment and describes another shell.
if [[ -n "${_ZDX_FUNCTIONS_SOURCED:-}" ]]; then
  if (( ${+functions[_zdx_overrides_reapply]} )); then
    return 0 2>/dev/null || exit 0
  fi
  unset _ZDX_FUNCTIONS_SOURCED
fi

# Private: true when FILE is a release-owned module: a readable regular file
# directly inside the canonical functions directory, reached without any
# symbolic link. `source` runs a compiled FILE.zwc instead of FILE when that
# companion is at least as new (zshbuiltins(1), the `.` builtin), so a
# companion must meet the same rule.
_zdx_owned_module_file() {
  emulate -L zsh
  local module_file="${1-}" candidate=""
  for candidate in "$module_file" "$module_file.zwc"; do
    [[ "$candidate" == "$module_file" || -e "$candidate" || -L "$candidate" ]] \
      || continue
    [[ -n "${_ZDX_FUNCTIONS_DIR-}" && "$candidate" == /* \
      && "${candidate:h}" == "$_ZDX_FUNCTIONS_DIR" \
      && "${candidate:A}" == "$candidate" \
      && -f "$candidate" && ! -L "$candidate" && -r "$candidate" ]] || return 1
  done
}

# Private: source a release-owned module under its own options. Callers classify
# owned files before using this helper; user configuration and overrides must keep their current-shell source scope.
_zdx_source_builtin() {
  emulate -L zsh
  unsetopt aliases
  local MATCH="" MBEGIN=0 MEND=0 REPLY=""
  local -a match=() mbegin=() mend=() reply=()
  _zdx_owned_module_file "${1-}" || return 1
  builtin source "$1"
}

# All stubs retain their validated literal command identity. The body invokes
# a transparent dispatcher, with each later argument kept as one argument.
_zdx_register_lazy_stub() {
  emulate -L zsh
  local name="${1-}"
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  # Names are ASCII. Turkish collation leaves i outside [a-z].
  local LC_ALL=C
  [[ "$name" =~ '^[a-z0-9_-]+$' ]] || return 1
  functions[$name]="_zdx_lazy_dispatch ${(qq)name} \"\$@\""
}

# --- File Descriptors --------------------------------------------------------
# sysopen options for a file that exists: follow no link, do not wait on a FIFO
# and leave no descriptor to a child. Zsh has nonblock since 5.9, so a
# caller checks the file type before it opens the file.
() {
  emulate -L zsh
  typeset -g _ZDX_OPEN_OPTIONS=nofollow,cloexec
  [[ "$ZSH_VERSION" != (5.<9->*|<6->.*) ]] || _ZDX_OPEN_OPTIONS+=,nonblock
  typeset -g +x _ZDX_OPEN_OPTIONS
}

# --- Trust Helpers -----------------------------------------------------------
# User configuration and overrides are sourced only after these
# checks, so they come before the first user file.

# >>> zdx-primitive owner-only-write
# Private: true when only its owner and root can write an object with this
# owner, group and mode. Group write access passes only on an object of the
# current user, and only for a group that lets no other account in:
# - Linux: the current user is its only member. Debian, Ubuntu and Fedora give
#   every user such a group and the umask 002, so new files are group-writable.
#   /etc/passwd and /etc/group must name both, which excludes network accounts.
# - macOS: admin (80), the group of Homebrew's directories. Its members can
#   already become root.
# Access control lists are not read. Usage: _zdx_owner_only_write UID GID MODE
_zdx_owner_only_write() {
  emulate -L zsh
  setopt extended_glob
  local uid="${1-}" gid="${2-}" mode="${3-}"
  [[ "$uid" == <-> && "$gid" == <-> && "$mode" == <-> ]] || return 1
  (( (mode & 8#22) != 0 )) || return 0
  (( (mode & 8#22) == 8#20 && uid == EUID && EUID != 0 )) || return 1
  case "${OSTYPE:-}" in
    darwin*) (( gid == 80 )); return ;;
    linux*) ;;
    *) return 1 ;;
  esac
  [[ -r /etc/passwd && -r /etc/group ]] || return 1
  local -a accounts=(${(f)"$(</etc/passwd)"}) entries=() names=() members=()
  local -a malformed=()
  names=(${(M)accounts:#[^:]#:[^:]#:${EUID}(|:*)})
  members=(${(M)accounts:#[^:]#:[^:]#:[^:]#:${gid}(|:*)})
  entries=(${(M)${(f)"$(</etc/group)"}:#[^:]#:[^:]#:${gid}(|:*)})
  # A record that lacks its name or a field, or has one too many, proves nothing.
  accounts=($names $members)
  malformed=(${accounts:#[^:]##(:[^:]#)(#c6)} ${entries:#[^:]##(:[^:]#)(#c3)})
  (( ${#names} && ${#entries} && ! ${#malformed} )) || return 1
  # Its members are the accounts that have it as primary group and those listed.
  names=(${names%%:*})
  members=(${members%%:*} ${(s:,:)${(j:,:)entries##*:}})
  (( ${#members} )) || return 1
  members=(${members:|names})
  (( ${#members} == 0 ))
}
# <<< zdx-primitive owner-only-write

# Private: true when every ancestor of a canonical path is a real directory
# owned by root or the current user that no other user can write, except a
# root-owned sticky world-writable directory such as /tmp.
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
    (( parent_state[uid] == root_state[uid] || parent_state[uid] == EUID )) \
      || return 1
    _zdx_owner_only_write "${parent_state[uid]}" "${parent_state[gid]}" \
      "${parent_state[mode]}" \
      || (( parent_state[uid] == root_state[uid] \
        && (parent_state[mode] & 8#1000) != 0 \
        && (parent_state[mode] & 8#2) != 0 )) || return 1
    child_path="$parent_path"
  done
}

# Private: true when a canonical DIRECTORY passes the same owner and write
# rule as its ancestors, and every ancestor is trusted.
_zdx_directory_trusted() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local directory="${1-}"
  local -A directory_state=() root_state=()
  [[ "$directory" == /* && "$directory" == "${directory:A}" \
    && -d "$directory" && ! -L "$directory" ]] \
    && zstat -LH directory_state -- "$directory" 2>/dev/null \
    && zstat -LH root_state -- / 2>/dev/null || return 1
  (( directory_state[uid] == root_state[uid] || directory_state[uid] == EUID )) \
    || return 1
  _zdx_owner_only_write "${directory_state[uid]}" "${directory_state[gid]}" \
    "${directory_state[mode]}" \
    || (( directory_state[uid] == root_state[uid] \
      && (directory_state[mode] & 8#1000) != 0 \
      && (directory_state[mode] & 8#2) != 0 )) || return 1
  [[ "$directory" == / ]] || _zdx_ancestors_trusted "$directory"
}

# Private: true when every symbolic link met while resolving the absolute
# PATH is owned by root or the current user and sits in a trusted directory.
# Each link target is followed in turn, at most 40 links deep, so a dotfile
# manager's chain of links is checked hop by hop.
_zdx_path_links_trusted() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local literal="${1-}" prefix="" link_text="" rest=""
  local -i depth="${2:-0}" index=0
  (( depth <= 40 )) && [[ "$literal" == /* ]] || return 1
  local -a components=("${(@s:/:)literal}")
  components=("${(@)components:#}")
  local -A link_state=()
  for (( index = 1; index <= ${#components}; index++ )); do
    prefix="${prefix}/${components[index]}"
    [[ -L "$prefix" ]] || continue
    zstat -LH link_state -- "$prefix" 2>/dev/null || return 1
    (( link_state[uid] == 0 || link_state[uid] == EUID )) || return 1
    _zdx_directory_trusted "${prefix:h:A}" || return 1
    link_text="${link_state[link]-}"
    [[ -n "$link_text" ]] || return 1
    [[ "$link_text" == /* ]] || link_text="${prefix:h}/${link_text}"
    rest="${(j:/:)components[index+1,-1]}"
    _zdx_path_links_trusted "${link_text}${rest:+/$rest}" $(( depth + 1 ))
    return
  done
}

# Private: true for a canonical regular file below /nix/store, as home-manager
# links it: root owns the file and every store directory above it, nobody can
# write them, and /nix/store itself is root-owned, sticky, and not writable by
# other users. The store optimizer hard-links identical files, so the link
# count is not checked. Usage: _zdx_nix_store_file_trusted PATH UID MODE
_zdx_nix_store_file_trusted() {
  emulate -L zsh
  local target="${1-}" directory=""
  local -i file_uid="${2:--1}" file_mode="${3:-0}"
  [[ "$target" == /nix/store/?*/* ]] || return 1
  (( file_uid == 0 && (file_mode & 8#222) == 0 )) || return 1
  local -A directory_state=()
  directory="${target:h}"
  while [[ "$directory" != /nix/store ]]; do
    directory_state=()
    zstat -LH directory_state -- "$directory" 2>/dev/null \
      && (( (directory_state[mode] & 8#170000) == 8#040000 \
        && directory_state[uid] == 0 \
        && (directory_state[mode] & 8#222) == 0 )) || return 1
    directory="${directory:h}"
  done
  directory_state=()
  zstat -LH directory_state -- /nix/store 2>/dev/null \
    && (( (directory_state[mode] & 8#170000) == 8#040000 \
      && directory_state[uid] == 0 \
      && (directory_state[mode] & 8#1000) != 0 \
      && (directory_state[mode] & 8#2) == 0 )) || return 1
  directory_state=()
  zstat -LH directory_state -- /nix 2>/dev/null \
    && (( (directory_state[mode] & 8#170000) == 8#040000 \
      && directory_state[uid] == 0 \
      && (directory_state[mode] & 8#22) == 0 ))
}

# Private: true when the file at the absolute PATH may hold user code: every
# link on the way is trusted, and the resolved target is a readable regular
# file with one hard link that only the current user or root can write, in a
# trusted directory. A root-owned, read-only file below /nix/store is also
# accepted (see _zdx_nix_store_file_trusted).
_zdx_trusted_code_file() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local literal="${1-}" target=""
  local -A file_state=()
  [[ "$literal" == /* ]] && _zdx_path_links_trusted "$literal" || return 1
  target="${literal:A}"
  [[ -f "$target" && ! -L "$target" && -r "$target" ]] \
    && zstat -LH file_state -- "$target" 2>/dev/null \
    && (( (file_state[mode] & 8#170000) == 8#100000 )) || return 1
  _zdx_nix_store_file_trusted "$target" "${file_state[uid]}" \
    "${file_state[mode]}" && return 0
  (( (file_state[uid] == 0 || file_state[uid] == EUID) \
    && file_state[nlink] == 1 )) \
    && _zdx_owner_only_write "${file_state[uid]}" "${file_state[gid]}" \
      "${file_state[mode]}" \
    && _zdx_directory_trusted "${target:h}"
}

# Private: true when `source PATH` runs only trusted user code. Zsh runs a
# compiled PATH.zwc instead of PATH when that companion is at least as new
# (zshbuiltins(1), the `.` builtin), so a companion of any age must pass the
# same check as the file.
_zdx_trusted_source_file() {
  emulate -L zsh
  local literal="${1-}"
  _zdx_trusted_code_file "$literal" || return 1
  [[ -e "$literal.zwc" || -L "$literal.zwc" ]] || return 0
  _zdx_trusted_code_file "$literal.zwc"
}

# Private: announces a refused user file, or its compiled companion when the
# file itself passed. Usage: _zdx_refuse_user_file LABEL PATH
_zdx_refuse_user_file() {
  emulate -L zsh
  local label="$1" user_file="$2"
  if _zdx_trusted_code_file "$user_file"; then
    label="compiled $label"
    user_file+=".zwc"
  fi
  print -u2 -r -- \
    "zdx: refusing to load ${label} ${(V)user_file}: it must be a regular file with one hard link that only you or root can write, in directories only you or root can write."
  print -u2 -r -- \
    "zdx: fix the permissions, for example: chmod -- go-w ${(V)${(q-)user_file}} ${(V)${(q-)${user_file:A:h}}}; then open a new shell."
}

# Load optional user configuration
if [[ -e "$HOME/.config/zdx/config.zsh" || -L "$HOME/.config/zdx/config.zsh" ]] \
  && ! _zdx_trusted_source_file "$HOME/.config/zdx/config.zsh"; then
  _zdx_refuse_user_file "user configuration" "$HOME/.config/zdx/config.zsh"
elif [[ -f "$HOME/.config/zdx/config.zsh" \
  && -r "$HOME/.config/zdx/config.zsh" ]]; then
  builtin source "$HOME/.config/zdx/config.zsh" || {
    typeset -i _zdx_config_rc=$?
    print -u2 -r -- "zdx: failed to load user configuration"
    {
      return $_zdx_config_rc 2>/dev/null || exit $_zdx_config_rc
    } always {
      unset _zdx_config_rc
    }
  }
fi

# --- Centralized FZF Theme Helpers -------------------------------------------

_zdx_fzf_color_opts() {
  emulate -L zsh
  if [[ -n "${NO_COLOR:-}" || -n "${ZDX_FZF_PLAIN:-}" \
    || "${TERM:-}" == dumb ]]; then
    print -r -- '--no-color'
  elif [[ -n "${ZDX_FZF_THEME:-}" ]]; then
    print -r -- "--color=${ZDX_FZF_THEME}"
  else
    # Keep foreground and background paired with the terminal's own palette.
    # fzf before 0.66 draws borders, separators, and scrollbars in ANSI black
    # and the match counter in white, which vanish on dark or light profiles;
    # pin them to the values that newer releases already use by default.
    print -r -- '--color=16,fg:-1,bg:-1,fg+:-1,bg+:-1,border:-1:dim,info:yellow'
  fi
}

# REPLY: a --with-nth template that shows one field without its trailing
# delimiter, such as `--with-nth={1}` for `--with-nth=1`. fzf versions without
# templates keep the plain field and its delimiter. ZDX_FZF_TEMPLATES=auto (the
# default) probes the installed fzf with fixed input; 0 keeps the plain field
# and 1 always uses the template. Status 1 means no option applies.
_zdx_fzf_nth_template_option() {
  emulate -L zsh
  REPLY=""
  local arg="" nth=""
  for arg in "$@"; do
    [[ "$arg" == --with-nth=* ]] && nth="${arg#--with-nth=}"
  done
  [[ "$nth" == <1-99> ]] || return 1
  case "${ZDX_FZF_TEMPLATES:-auto}" in
    0) return 1 ;;
    1) REPLY="--with-nth={$nth}"; return 0 ;;
    auto) ;;
    *) return 1 ;;
  esac
  _zdx_fzf_supports template 'probe|field' --delimiter='[|]' \
    --with-nth='{1}' || return 1
  REPLY="--with-nth={$nth}"
}

# REPLY: the bindings that start a menu on its first action, such as
# `--bind=load:pos(2),change:first`, when its first records are section rows.
# The arguments are the menu records in display order. `--after N` starts on
# the first action below row N instead, which is how a menu reopens under a
# section row that was selected. fzf keeps the cursor's row number when the
# query changes, so the same option returns the cursor to the best match on
# every change. fzf versions without the load event and the pos action keep
# the cursor on the first row. ZDX_FZF_START_ROW=auto (the default) probes the
# installed fzf with fixed input; 0 keeps the first row and 1 always adds the
# bindings. Status 1 means no option applies.
_zdx_fzf_start_row_option() {
  emulate -L zsh
  REPLY=""
  local -i after=0
  if [[ "${1-}" == --after ]]; then
    [[ "${2-}" == <0-99999> ]] || return 1
    after=$2
    shift 2
  fi
  local record=""
  local -i row=0 first_action=0
  for record in "$@"; do
    (( ++row > after )) || continue
    [[ "${${record#*|}%%|*}" == ":" ]] && continue
    first_action=$row
    break
  done
  (( first_action > 1 )) || return 1
  case "${ZDX_FZF_START_ROW:-auto}" in
    0) return 1 ;;
    1) REPLY="--bind=load:pos($first_action),change:first"; return 0 ;;
    auto) ;;
    *) return 1 ;;
  esac
  _zdx_fzf_supports start-row probe --bind='load:pos(1),change:first' || return 1
  REPLY="--bind=load:pos($first_action),change:first"
}

# Private: true when the installed fzf accepts the ARGUMENTS on the SAMPLE
# input. Each shell asks once per feature and program. The answer belongs to
# the file behind the path, so an upgrade or a repointed link asks again.
# Usage: _zdx_fzf_supports FEATURE SAMPLE [ARGUMENT...]
_zdx_fzf_supports() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local feature="$1" key="" REPLY=""
  shift
  local -A state=()
  _zdx_probe_resolve fzf && zstat -H state -- "$REPLY" 2>/dev/null || return 1
  key="$feature:${state[device]}:${state[inode]}:${state[size]}:${state[mtime]}"
  typeset -gA _ZDX_FZF_PROBES
  if (( ! ${+_ZDX_FZF_PROBES[$key]} )); then
    local -i probe_status=0
    _zdx_fzf_probe "$REPLY" "$@" || probe_status=$?
    _ZDX_FZF_PROBES[$key]=$probe_status
  fi
  [[ "${_ZDX_FZF_PROBES[$key]}" == 0 ]]
}

# Only capability checks use a deadline. A picker still owns the terminal
# until the user makes a selection or cancels.
_zdx_fzf_probe() {
  emulate -L zsh
  local program="$1" sample="$2"
  shift 2
  print -r -- "$sample" | FZF_DEFAULT_OPTS='' FZF_DEFAULT_OPTS_FILE='' \
    FZF_DEFAULT_COMMAND='' SHELL=/bin/sh _zdx_probe_run 2 \
    "$program" "$@" --filter=probe >/dev/null 2>&1
}

# --- Command Output Services (docs/output-spec.md) ----------------------------
# Shared rendering for non-menu command output: outcome vocabulary, headings,
# step banners and results, summary tables, durations, counted nouns, step
# result slots, and private capture of child-tool output. Every service writes
# UI to stderr only and treats caller text as data. Suites call these through
# thin wrappers that keep a standalone fallback.

_zdx_ui_color_enabled() {
  emulate -L zsh
  [[ -t 2 && -z "${NO_COLOR:-}" && "${TERM:-}" != dumb ]]
}

# Only the exact value 1 enables verbose output.
_zdx_ui_verbose() {
  emulate -L zsh
  [[ "${ZDX_VERBOSE:-0}" == 1 ]]
}

# True inside an aggregate step, including subshells and captures of a step.
_zdx_step_active() {
  emulate -L zsh
  (( ${_ZDX_STEP_DEPTH:-0} > 0 ))
}

# Private delegation context: exact argv and streams in the current shell.
# Only the local depth unwinds; callback options, state and status stay intact.
# Usage: _zdx_delegate <command> [argument...]
_zdx_delegate() {
  (( $# > 0 )) || return 2
  [[ -n "${1-}" ]] || return 2
  local -i _ZDX_DELEGATION_DEPTH=$(( ${_ZDX_DELEGATION_DEPTH:-0} + 1 ))
  "$@"
}

# REPLY: one compact duration such as 0.4s, 24s, 1m 18s, 1h 02m, or 1d 02h.
# Integer arithmetic keeps LC_NUMERIC from changing the decimal point. Status
# 2 means the input is not an unsigned decimal number of seconds.
_zdx_format_duration() {
  emulate -L zsh
  unsetopt force_float
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local value="${1-}"
  local -i tenths=0 seconds=0 minutes=0 hours=0
  REPLY=""
  [[ ${#value} -le 32 \
    && "$value" =~ '^[0-9]+([.][0-9]*)?([eE][-+]?[0-9]+)?$' ]] || return 2
  (( value <= 1e9 )) || return 2
  (( tenths = value * 10 + 0.5 ))
  if (( tenths < 100 )); then
    REPLY="$(( tenths / 10 )).$(( tenths % 10 ))s"
    return 0
  fi
  # Round once to whole seconds and classify that value, so no branch can
  # print 60s or 60m.
  (( seconds = value + 0.5 ))
  if (( seconds < 60 )); then
    REPLY="${seconds}s"
  elif (( seconds < 3600 )); then
    REPLY="$(( seconds / 60 ))m ${(l:2::0:)$(( seconds % 60 ))}s"
  else
    (( minutes = (seconds + 30) / 60 ))
    if (( minutes < 1440 )); then
      REPLY="$(( minutes / 60 ))h ${(l:2::0:)$(( minutes % 60 ))}m"
    else
      # Round the original value directly, without compounding minute rounding.
      (( hours = value / 3600.0 + 0.5 ))
      REPLY="$(( hours / 24 ))d ${(l:2::0:)$(( hours % 24 ))}h"
    fi
  fi
}

# REPLY: "<count> <noun>" with the singular only for exactly one.
# Usage: _zdx_count_noun <count> <singular> [plural]
_zdx_count_noun() {
  emulate -L zsh
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local count="${1-}" singular="${2-}" plural="${3-}"
  REPLY=""
  [[ "$count" =~ '^(0|[1-9][0-9]{0,17})$' && -n "$singular" ]] || return 2
  [[ -n "$plural" ]] || plural="${singular}s"
  if [[ "$count" == 1 ]]; then
    REPLY="1 $singular"
  else
    REPLY="$count $plural"
  fi
}

# REPLY: the class of one outcome token: success, info, neutral, or failure.
_zdx_outcome_class() {
  emulate -L zsh
  REPLY=""
  case "${1-}" in
    updated|current|done|passed)              REPLY=success ;;
    delegated|planned)                        REPLY=info ;;
    skipped|not-run)                          REPLY=neutral ;;
    failed|blocked|interrupted|timed-out)     REPLY=failure ;;
    *)                                        return 2 ;;
  esac
}

# REPLY: the glyph and word shown for one outcome token.
_zdx_ui_outcome() {
  emulate -L zsh
  REPLY=""
  case "${1-}" in
    updated)     REPLY="✔ updated" ;;
    current)     REPLY="✔ current" ;;
    done)        REPLY="✔ done" ;;
    passed)      REPLY="✔ passed" ;;
    delegated)   REPLY="→ delegated" ;;
    planned)     REPLY="➜ planned" ;;
    skipped)     REPLY="⊘ skipped" ;;
    not-run)     REPLY="– not run" ;;
    failed)      REPLY="✘ failed" ;;
    blocked)     REPLY="✘ blocked" ;;
    interrupted) REPLY="✘ interrupted" ;;
    timed-out)   REPLY="✘ timed out" ;;
    *)           return 2 ;;
  esac
}

# REPLY: the SGR parameters for one outcome token.
_zdx_ui_outcome_sgr() {
  emulate -L zsh
  REPLY=""
  case "${1-}" in
    updated)                              REPLY="1;32" ;;
    current|done|passed)                  REPLY="0;32" ;;
    delegated|planned)                    REPLY="0;36" ;;
    skipped)                              REPLY="0;90" ;;
    not-run)                              REPLY="0;33" ;;
    failed|blocked|interrupted|timed-out) REPLY="1;31" ;;
    *)                                    return 2 ;;
  esac
}

# REPLY: a display-only command line. Each word is quoted only when needed and
# a leading $HOME is shown as ~. The result is never executed.
_zdx_ui_command_display() {
  emulate -L zsh
  (( $# > 0 )) || { REPLY=""; return 2; }
  local word home="${HOME-}" rendered=""
  local -a words=()
  for word in "$@"; do
    if [[ -n "$home" && "$home" != / && "$word" == "$home" ]]; then
      rendered="~"
    elif [[ -n "$home" && "$home" != / && "$word" == "$home"/* ]]; then
      rendered="~/${(q-)${word#$home/}}"
    else
      rendered="${(q-)word}"
    fi
    words+=("$rendered")
  done
  REPLY="${(j: :)words}"
}

# Private printer for the services below.
# Usage: _zdx_ui_say <success|info|warn|error|dim> <text>
_zdx_ui_say() {
  emulate -L zsh
  local level="${1-}" text="${(V)2-}" sgr="" glyph=""
  case "$level" in
    success) sgr="1;32" glyph="✔ " ;;
    info)    sgr="0;36" glyph="➜ " ;;
    warn)    sgr="1;33" glyph="⚠ " ;;
    error)   sgr="1;31" glyph="✘ " ;;
    dim)     sgr="0;90" glyph="  " ;;
    *)       return 2 ;;
  esac
  if _zdx_ui_color_enabled; then
    printf '\033[%sm%s%s\033[0m\n' "$sgr" "$glyph" "$text" >&2
  else
    printf '%s%s\n' "$glyph" "$text" >&2
  fi
}

# Top-level heading. Inside an aggregate step the step banner already names
# the work, so a child's heading is omitted unless ZDX_VERBOSE=1 asks for a
# demoted sub-heading.
_zdx_ui_heading() {
  emulate -L zsh
  unsetopt force_float
  local title="${1-}"
  [[ -n "$title" ]] || return 2
  title="${(V)title}"
  if _zdx_step_active; then
    _zdx_ui_verbose || return 0
    local indent=""
    printf -v indent '%*s' $(( 2 * ${_ZDX_STEP_DEPTH:-0} )) ''
    if _zdx_ui_color_enabled; then
      printf '%s\033[0;35m▸ %s\033[0m\n' "$indent" "$title" >&2
    else
      printf '%s▸ %s\n' "$indent" "$title" >&2
    fi
    return 0
  fi
  # A delegated heading stays visible outside a real aggregate step, without
  # a top-level frame. The existing step branch above always takes precedence.
  if (( ${_ZDX_DELEGATION_DEPTH:-0} > 0 )); then
    local indent=""
    printf -v indent '%*s' $(( 2 * ${_ZDX_DELEGATION_DEPTH:-0} )) ''
    if _zdx_ui_color_enabled; then
      printf '%s\033[0;35m▸ %s\033[0m\n' "$indent" "$title" >&2
    else
      printf '%s▸ %s\n' "$indent" "$title" >&2
    fi
    return 0
  fi
  if _zdx_ui_color_enabled; then
    printf '\n\033[1;35m════ %s ════\033[0m\n\n' "$title" >&2
  else
    printf '\n════ %s ════\n\n' "$title" >&2
  fi
}

# A sub-heading inside a report: one blank line, then "▸ Title", indented by
# the step depth. --first omits the blank line for the section that directly
# follows a heading, which already ends with one. Unlike a heading a section
# is content, so a step never omits it.
# Usage: _zdx_ui_section [--first] <title>
_zdx_ui_section() {
  emulate -L zsh
  unsetopt force_float
  local gap=$'\n'
  if [[ "${1-}" == --first ]]; then
    gap=""
    shift
  fi
  local title="${1-}"
  [[ -n "$title" ]] || return 2
  title="${(V)title}"
  local indent=""
  printf -v indent '%*s' $(( 2 * ${_ZDX_STEP_DEPTH:-0} )) ''
  if _zdx_ui_color_enabled; then
    printf '%s%s\033[1m▸ %s\033[0m\n' "$gap" "$indent" "$title" >&2
  else
    printf '%s%s▸ %s\n' "$gap" "$indent" "$title" >&2
  fi
}

# One key-value line: a two-space indent, the key with exactly one trailing
# colon padded to 18 display columns, a space, and the value. The key is bold
# in the terminal's own foreground, so it stays readable on light and dark
# themes. Usage: _zdx_ui_label <key> <value>
_zdx_ui_label() {
  emulate -L zsh
  unsetopt force_float
  local key="${1-}" value="${2-}"
  key="${key%:}"
  [[ -n "$key" ]] || return 2
  key="${(V)key}:"
  value="${(V)value}"
  local -i padding=$(( 19 - ${(m)#key} ))
  (( padding < 1 )) && padding=1
  if _zdx_ui_color_enabled; then
    printf '  \033[1m%s\033[0m%*s%s\n' "$key" "$padding" '' "$value" >&2
  else
    printf '  %s%*s%s\n' "$key" "$padding" '' "$value" >&2
  fi
}

# Returns 0 when "<index> <total>" is a valid step counter.
_zdx_ui_step_counter_valid() {
  emulate -L zsh
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  [[ "${1-}" =~ '^[1-9][0-9]{0,3}$' && "${2-}" =~ '^[1-9][0-9]{0,3}$' ]] \
    && (( ${1} <= ${2} ))
}

# Usage: _zdx_ui_step_banner [--first] <index> <total> <label>
# --first omits the leading blank line for the banner that directly follows a
# heading, which already ends with one.
_zdx_ui_step_banner() {
  emulate -L zsh
  unsetopt force_float
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local gap=$'\n'
  if [[ "${1-}" == --first ]]; then
    gap=""
    shift
  fi
  local index="${1-}" total="${2-}" label="${3-}"
  _zdx_ui_step_counter_valid "$index" "$total" && [[ -n "$label" ]] \
    || return 2
  label="${(V)label}"
  local indent=""
  printf -v indent '%*s' $(( 2 * ${_ZDX_STEP_DEPTH:-0} )) ''
  if _zdx_step_active; then
    # A nested aggregate keeps its counter without another full-width rule.
    printf '%s[%s/%s] %s\n' "$indent" "$index" "$total" "$label" >&2
    return 0
  fi
  local -i width=72
  if [[ "${COLUMNS-}" =~ '^[0-9]{1,4}$' ]] && (( COLUMNS >= 21 )); then
    width=$(( COLUMNS - 1 ))
  fi
  (( width > 72 )) && width=72
  local prefix="── [$index/$total] $label "
  local -i rule_length=$(( width - ${(m)#prefix} ))
  (( rule_length < 3 )) && rule_length=3
  local rule=""
  printf -v rule '%*s' "$rule_length" ''
  rule="${rule// /─}"
  if _zdx_ui_color_enabled; then
    printf '%s\033[0;90m──\033[0m \033[1m[%s/%s] %s\033[0m \033[0;90m%s\033[0m\n' \
      "$gap" "$index" "$total" "$label" "$rule" >&2
  else
    printf '%s%s%s\n' "$gap" "$prefix" "$rule" >&2
  fi
}

# Usage: _zdx_ui_step_result <index> <total> <label> <outcome> <detail> <seconds>
# Prints: <glyph> [i/n] <label> — <word>[: <detail>][ (<duration>)]
_zdx_ui_step_result() {
  emulate -L zsh
  unsetopt force_float
  (( $# == 6 )) || return 2
  local index="$1" total="$2" label="$3" outcome="$4" detail="$5"
  local seconds="$6" REPLY word="" sgr="" duration=""
  _zdx_ui_step_counter_valid "$index" "$total" && [[ -n "$label" ]] \
    || return 2
  _zdx_ui_outcome "$outcome" || return 2
  word="$REPLY"
  _zdx_ui_outcome_sgr "$outcome"
  sgr="$REPLY"
  if [[ -n "$seconds" ]]; then
    _zdx_format_duration "$seconds" || return 2
    duration=" ($REPLY)"
  fi
  local glyph="${word%% *}" name="${word#* }"
  local text="[$index/$total] ${(V)label} — $name${detail:+: ${(V)detail}}"
  local indent=""
  printf -v indent '%*s' $(( 2 * ${_ZDX_STEP_DEPTH:-0} )) ''
  if _zdx_ui_color_enabled; then
    printf '%s\033[%sm%s\033[0m %s\033[0;90m%s\033[0m\n' \
      "$indent" "$sgr" "$glyph" "$text" "$duration" >&2
  else
    printf '%s%s %s%s\n' "$indent" "$glyph" "$text" "$duration" >&2
  fi
}

# Renders aligned columns from TAB-separated rows on stderr.
# Usage: _zdx_ui_table [--outcome-column N] <header-tsv> [row-tsv...]
# Cells are escaped with (V) and measured by display width. Every column except
# the last is padded to its widest cell, capped at 40 columns; the last column
# is never padded or truncated. Outcome-column cells must be outcome tokens and
# render as glyph plus word. Any invalid row prints nothing and returns 2.
_zdx_ui_table() {
  emulate -L zsh
  unsetopt force_float
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local -i outcome_column=0
  if [[ "${1-}" == --outcome-column ]]; then
    [[ "${2-}" =~ '^[1-9][0-9]?$' ]] || return 2
    outcome_column="$2"
    shift 2
  fi
  (( $# >= 1 )) || return 2
  (( $# >= 2 )) || return 0
  local -a header=("${(@ps:\t:)1}")
  local -i columns=${#header} row_count=$(( $# - 1 )) column=0 cell_width=0
  (( columns >= 1 && columns <= 16 )) || return 2
  (( outcome_column <= columns )) || return 2
  local -a cells=() fields=() widths=() classes=()
  local row cell REPLY
  for (( column = 1; column <= columns; column++ )); do
    widths[column]=0
  done
  # First pass: validate, escape, and measure every cell.
  local -i row_index=0
  for row in "$@"; do
    fields=("${(@ps:\t:)row}")
    (( ${#fields} == columns )) || return 2
    for (( column = 1; column <= columns; column++ )); do
      cell="${(V)fields[column]}"
      if (( row_index > 0 && column == outcome_column )); then
        _zdx_ui_outcome "${fields[column]}" || return 2
        cell="$REPLY"
        _zdx_ui_outcome_sgr "${fields[column]}"
        classes[row_index]="$REPLY"
      fi
      cells+=("$cell")
      cell_width=${(m)#cell}
      (( cell_width > 40 )) && cell_width=40
      (( cell_width > widths[column] )) && widths[column]=$cell_width
    done
    (( row_index++ ))
  done
  # Second pass: render.
  local -i color=0 index=0 padding=0
  _zdx_ui_color_enabled && color=1
  local line="" rendered="" sgr=""
  for (( row_index = 0; row_index <= row_count; row_index++ )); do
    line="  "
    for (( column = 1; column <= columns; column++ )); do
      index=$(( row_index * columns + column ))
      cell="${cells[index]}"
      rendered="$cell"
      if (( color )); then
        if (( row_index == 0 )); then
          rendered=$'\e[1m'"$cell"$'\e[0m'
        elif (( column == outcome_column )); then
          sgr="${classes[row_index]}"
          rendered=$'\e['"${sgr}m${cell}"$'\e[0m'
        fi
      fi
      line+="$rendered"
      if (( column < columns )); then
        padding=$(( widths[column] - ${(m)#cell} ))
        (( padding < 0 )) && padding=0
        line+="${(l:padding:: :)}  "
      fi
    done
    line="${line%"${line##*[^ ]}"}"
    print -u2 -r -- "$line"
  done
}

# Prints an aggregate summary from "label<TAB>outcome<TAB>seconds<TAB>detail"
# records under its own heading; seconds may be empty. A nested aggregate,
# running inside an enclosing step, prints no table unless ZDX_VERBOSE=1: the
# enclosing summary already has its row. Status 2 means a malformed record.
# Usage: _zdx_ui_step_summary [--first-column NAME] <title> <record...>
_zdx_ui_step_summary() {
  emulate -L zsh
  local first_column=Step
  if [[ "${1-}" == --first-column ]]; then
    [[ -n "${2-}" && "${2-}" != *[[:cntrl:]]* ]] || return 2
    first_column="$2"
    shift 2
  fi
  local title="${1-}"
  [[ -n "$title" ]] || return 2
  shift
  (( $# > 0 )) || return 0
  _zdx_step_active && ! _zdx_ui_verbose && return 0
  local record REPLY time_label
  local -a fields=() rows=()
  for record in "$@"; do
    fields=("${(@ps:\t:)record}")
    (( ${#fields} >= 2 && ${#fields} <= 4 )) || return 2
    time_label=""
    if [[ -n "${fields[3]-}" ]]; then
      _zdx_format_duration "${fields[3]}" || return 2
      time_label="$REPLY"
    fi
    rows+=("${fields[1]}"$'\t'"${fields[2]}"$'\t'"$time_label"$'\t'"${fields[4]-}")
  done
  _zdx_ui_heading "$title"
  _zdx_ui_table --outcome-column 2 \
    "$first_column"$'\tResult\tTime\tDetail' "${rows[@]}"
}

# >>> zdx-primitive catch-interrupt
# Runs one command in the current shell. Ctrl-C ends that command at once, as
# anywhere in Zsh, and gives it status 130 instead of ending its callers too.
# Only a return from the always block resets the loop breaks that come with the
# signal, and its status is ignored, so a variable carries the interruption.
_zdx_catch_interrupt() {
  local -i zci_rc=0 zci_stopped=0
  () {
    { "$@" } always {
      if (( TRY_BLOCK_INTERRUPT )); then
        TRY_BLOCK_INTERRUPT=0
        zci_stopped=1
        return
      fi
    }
  } "$@" || zci_rc=$?
  (( zci_stopped )) && return 130
  return $zci_rc
}
# <<< zdx-primitive catch-interrupt

# >>> zdx-primitive pipe-producer
# Runs the first command of a pipeline that ends in a shell function. Zsh 5.8.1
# takes its exit status 130 or 131 for a signal and abandons the caller before
# it reads pipestatus. There, 194 stands for 130 and 195 for 131.
# Usage: _zdx_pipe_producer <command> [arguments...] | <function>
_zdx_pipe_producer() {
  local -i zpp_rc=0
  "$@" || zpp_rc=$?
  (( zpp_rc != 130 && zpp_rc != 131 )) || (( zpp_rc += 64 ))
  return $zpp_rc
}
# <<< zdx-primitive pipe-producer

# Runs one aggregate step with a dynamically scoped result slot.
# reply=(outcome detail seconds); returns the command's status, 130 after a
# Ctrl-C. It never redirects stdio: the caller decides whether a step keeps the
# terminal.
_zdx_step_exec() {
  if (( $# == 0 )); then
    reply=()
    return 2
  fi
  local _ZDX_STEP_OUTCOME="" _ZDX_STEP_DETAIL=""
  local -i _ZDX_STEP_DEPTH=$(( ${_ZDX_STEP_DEPTH:-0} + 1 ))
  local -i _ZDX_STEP_SHELL=$ZSH_SUBSHELL
  local _zdx_step_start="${EPOCHREALTIME:-$SECONDS}"
  local -i _zdx_step_rc=0
  _zdx_catch_interrupt "$@" || _zdx_step_rc=$?
  _zdx_step_finish "$_zdx_step_rc" "$_zdx_step_start" \
    "${EPOCHREALTIME:-$SECONDS}" "$_ZDX_STEP_OUTCOME" "$_ZDX_STEP_DETAIL"
  return $_zdx_step_rc
}

# Private: reconcile a reported outcome with the exit status, then set reply.
# The status always wins: an interruption or failure cannot report success,
# and an unreported success becomes "done".
_zdx_step_finish() {
  emulate -L zsh
  unsetopt force_float
  local -i rc="$1" elapsed_ms=0
  local start="$2" end="$3" outcome="$4" detail="$5" class="" REPLY
  (( elapsed_ms = (end - start) * 1000 + 0.5 ))
  (( elapsed_ms < 0 )) && elapsed_ms=0
  [[ -n "$outcome" ]] && _zdx_outcome_class "$outcome" && class="$REPLY"
  if (( rc == 130 || rc == 143 )); then
    [[ "$class" == failure && -n "$detail" ]] || detail="status $rc"
    outcome=interrupted
  elif (( rc != 0 )) && [[ "$class" != failure ]]; then
    if (( rc == 124 )); then
      outcome=timed-out
    else
      outcome=failed
    fi
    detail="status $rc"
  elif (( rc == 0 )) && [[ -z "$class" ]]; then
    outcome=done
    detail=""
  fi
  reply=("$outcome" "$detail" \
    "$(( elapsed_ms / 1000 )).${(l:3::0:)$(( elapsed_ms % 1000 ))}")
}

# Records one outcome in the active step slot. Status 0 records, 1 means no
# slot is reachable from this shell (the caller prints its own line), and 2
# rejects an invalid outcome. A report made from a subshell would be lost, so
# it returns 1 instead.
_zdx_step_report() {
  emulate -L zsh
  local outcome="${1-}" detail="${2-}" REPLY
  (( $# == 1 || $# == 2 )) || return 2
  _zdx_outcome_class "$outcome" || return 2
  (( ${+_ZDX_STEP_OUTCOME} && ${+_ZDX_STEP_SHELL} )) || return 1
  (( _ZDX_STEP_SHELL == ZSH_SUBSHELL )) || return 1
  detail="${detail//[[:cntrl:]]/ }"
  (( ${#detail} > 160 )) && detail="${detail[1,159]}…"
  _ZDX_STEP_OUTCOME="$outcome"
  _ZDX_STEP_DETAIL="$detail"
}

# True when the active slot in this shell already holds a report, so a
# delegating parent can keep its child's more specific result.
_zdx_step_reported() {
  emulate -L zsh
  (( ${+_ZDX_STEP_OUTCOME} && ${+_ZDX_STEP_SHELL} )) || return 1
  (( _ZDX_STEP_SHELL == ZSH_SUBSHELL )) && [[ -n "$_ZDX_STEP_OUTCOME" ]]
}

# --- Trusted directory resolution ---------------------------------------------
# _zdx_resolve_trusted_dir <absolute-path>
#
# REPLY is the canonical directory for an absolute, already-normalized path
# (trailing slashes are ignored). The path is resolved as the kernel does, with
# each link replaced by its target, so every link met on the way is checked,
# including the links that a target reaches, up to 40 links. A link is
# accepted only as a root-owned system alias, such as macOS /var and /tmp or
# Fedora Atomic /home, or above the final directory when the current user owns
# it inside a directory owned by root or the current user that no other user
# can write. Any other link refuses the path. Callers apply their own
# ownership, mode, and ancestor checks to the canonical result. Suites keep a
# private copy of this rule so they stay sourceable on their own; zdx-common.zsh
# repeats it only when the core runtime is absent.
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
        && _zdx_owner_only_write "${parent_state[uid]}" \
          "${parent_state[gid]}" "${parent_state[mode]}" || return 1
    fi
    link_text="${link_state[link]-}"
    [[ -n "$link_text" ]] || return 1
    [[ "$link_text" == /* ]] && resolved=""
    pending=("${(@s:/:)link_text}" "${pending[@]}")
  done
  [[ -n "$resolved" ]] || resolved=/
  local canonical="${requested:A}"
  if [[ "$resolved" != "$canonical" ]]; then
    # A volume that ignores letter case, such as APFS, reports its stored
    # spelling. Accept only that difference, and only for the same directory.
    () { local LC_ALL=C; [[ "${resolved:l}" == "${canonical:l}" ]] } \
      && [[ "$resolved" -ef "$canonical" ]] || return 1
  fi
  [[ -d "$resolved" && ! -L "$resolved" ]] || return 1
  REPLY="$canonical"
}

# --- Captured child-tool output ----------------------------------------------
# _zdx_run_captured <display> <max_bytes> <replay_lines> <command...>
# _zdx_run_captured_here <display> <max_bytes> <replay_lines> <command...>
#
# The command runs with closed stdin and its stdout and stderr captured in a
# private owner-only directory. On failure the final <replay_lines> lines are
# replayed escaped and credential-redacted; replay_lines 0 never shows output.
# Empty max_bytes or replay_lines select 262144 and 80. ZDX_VERBOSE=1 streams
# the output live to stderr instead (unredacted, except replay_lines 0). The
# _here variant runs without a pipeline so a shell function can change the
# current shell; it bounds only what it reads back, so use it for small output.

# Private: validate and normalize the capture arguments in the caller's scope.
_zdx_capture_check_args() {
  emulate -L zsh
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local -i command_words="${1:-0}"
  if [[ -z "$_zdx_cap_display" || "$_zdx_cap_display" == *$'\n'* ]] \
    || (( command_words == 0 )); then
    _zdx_ui_say error "Invalid command-capture arguments."
    return 2
  fi
  [[ -n "$_zdx_cap_max" ]] || _zdx_cap_max=262144
  [[ -n "$_zdx_cap_lines" ]] || _zdx_cap_lines=80
  if [[ ! "$_zdx_cap_max" =~ '^[1-9][0-9]{3,7}$' \
    || ! "$_zdx_cap_lines" =~ '^(0|[1-9][0-9]{0,3})$' ]] \
    || (( _zdx_cap_max < 4096 || _zdx_cap_max > 16777216 \
      || _zdx_cap_lines > 1000 )); then
    _zdx_ui_say error "Invalid command-capture arguments."
    return 2
  fi
}

# Private: REPLY is the canonical temporary root when it is owner-private or a
# root-owned sticky directory. TMPDIR may be reached through a trusted alias,
# such as macOS /var/folders or /tmp (see _zdx_resolve_trusted_dir).
_zdx_capture_parent_safe() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local parent="${TMPDIR:-/tmp}"
  REPLY=""
  _zdx_resolve_trusted_dir "$parent" || return 1
  parent="$REPLY"
  REPLY=""
  [[ -d "$parent" && ! -L "$parent" ]] || return 1
  local -A state=() root_state=()
  zstat -L -H state -- "$parent" 2>/dev/null || return 1
  zstat -LH root_state -- / 2>/dev/null || return 1
  if (( state[uid] == EUID )) \
    && _zdx_owner_only_write "${state[uid]}" "${state[gid]}" "${state[mode]}"; then
    :
  elif (( state[uid] == root_state[uid] \
    && (state[mode] & 8#1000) != 0 && (state[mode] & 8#2) != 0 )); then
    :
  else
    return 1
  fi
  _zdx_ancestors_trusted "$parent" || return 1
  REPLY="$parent"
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
# Usage: _zdx_picker_capture [--max-bytes N] [--write-limit] --tag TAG \
#          --noun TEXT --error FUNCTION --picker FUNCTION \
#          --temp-root FUNCTION -- [picker-argument...]
_zdx_picker_capture() {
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
  local zpc_read_options=nofollow,cloexec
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
    # Zsh before 5.9 cannot open without waiting. The picker inherits the write
    # end above, which therefore keeps blocking mode.
    [[ "$ZSH_VERSION" != (5.<9->*|<6->.*) ]] || zpc_read_options+=,nonblock
    if ! sysopen -r -o "$zpc_read_options" -u zpc_read_fd \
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

# >>> zdx-primitive confirm-prompt
# Asks one yes/no question on the terminal and returns 0 for yes, 1 for a
# decline or a cancelled picker, 2 when no terminal can answer (stdin or
# stderr is not a terminal, or input ended), and 3 when the picker failed.
# Line/key reads preserve returned interruption statuses 130 and 143.
# Only an exact Yes, or y or Y, confirms. --style picker offers No and Yes in
# an fzf picker through the given capture function when fzf is installed and
# otherwise asks for a line; --style line asks `? PROMPT [y/N]:` and reads a
# line; --style key reads a single key. --available names a suite function
# that replaces the terminal test. Generated copies in the suite common files
# keep a suite working without the core; `just sync-primitives` writes them.
# Usage: _zdx_confirm_prompt --style picker|line|key --error FUNCTION \
#          [--capture FUNCTION] [--available FUNCTION] -- PROMPT
_zdx_confirm_prompt() {
  emulate -L zsh
  unsetopt force_float
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local zcp_style="" zcp_error_function="" zcp_capture_function=""
  local zcp_available_function=""
  while (( $# > 0 )); do
    (( $# >= 2 )) || [[ "$1" == -- ]] || return 3
    case "$1" in
      --style) zcp_style="${2-}"; shift 2 ;;
      --available) zcp_available_function="${2-}"; shift 2 ;;
      --error) zcp_error_function="${2-}"; shift 2 ;;
      --capture) zcp_capture_function="${2-}"; shift 2 ;;
      --) shift; break ;;
      *) return 3 ;;
    esac
  done
  local zcp_prompt="${1:-Proceed?}"
  [[ "$zcp_style" == (picker|line|key) \
    && "$zcp_error_function" =~ '^_[a-z0-9_]+$' ]] \
    && (( ${+functions[$zcp_error_function]} )) || return 3
  if [[ "$zcp_style" == picker ]]; then
    [[ "$zcp_capture_function" =~ '^_[a-z0-9_]+$' ]] \
      && (( ${+functions[$zcp_capture_function]} )) || return 3
  fi
  if [[ -n "$zcp_available_function" ]]; then
    [[ "$zcp_available_function" =~ '^_[a-z0-9_]+$' ]] \
      && (( ${+functions[$zcp_available_function]} )) || return 3
    "$zcp_available_function" || return 2
  else
    [[ -t 0 && -t 2 ]] || return 2
  fi

  if [[ "$zcp_style" == picker ]] && whence -p fzf &>/dev/null; then
    local REPLY="" zcp_answer=""
    local -i zcp_picker_rc=0
    "$zcp_capture_function" \
      --height=20% \
      --layout=reverse \
      --border=rounded \
      --pointer='▶' \
      --preview='' \
      --preview-window=hidden \
      --header='Up/Down navigate | Enter confirm | Esc cancel' \
      "--prompt=${(V)zcp_prompt} > " \
      < <(print -rl -- No Yes) || zcp_picker_rc=$?
    zcp_answer="$REPLY"
    if (( zcp_picker_rc == 0 )); then
      case "$zcp_answer" in
        Yes) return 0 ;;
        No|"") return 1 ;;
      esac
      "$zcp_error_function" "fzf returned an answer outside the confirmation choices."
      return 3
    fi
    (( zcp_picker_rc == 1 || zcp_picker_rc == 130 )) && return 1
    "$zcp_error_function" "fzf failed while requesting confirmation (exit $zcp_picker_rc)."
    return 3
  fi

  if [[ -z "${NO_COLOR:-}" && "${TERM:-}" != dumb && -t 2 ]]; then
    printf '\033[1;33m? %s [y/N]: \033[0m' "${(V)zcp_prompt}" >&2
  else
    printf '? %s [y/N]: ' "${(V)zcp_prompt}" >&2
  fi
  local zcp_reply=""
  local -i zcp_read_rc=0
  if [[ "$zcp_style" == key ]]; then
    read -r -k 1 -u 0 zcp_reply || zcp_read_rc=$?
    if (( zcp_read_rc != 0 )); then
      print -u2 -r -- ""
      (( zcp_read_rc == 130 || zcp_read_rc == 143 )) && return $zcp_read_rc
      return 2
    fi
    print -u2 -r -- ""
  else
    IFS= read -r zcp_reply || zcp_read_rc=$?
    if (( zcp_read_rc != 0 )); then
      (( zcp_read_rc == 130 || zcp_read_rc == 143 )) && return $zcp_read_rc
      return 2
    fi
  fi
  [[ "$zcp_reply" == [Yy] ]]
}
# <<< zdx-primitive confirm-prompt

# Private: create the private directory and log in the caller's scope.
_zdx_capture_open() {
  emulate -L zsh
  unsetopt force_float
  local REPLY parent=""
  _zdx_capture_parent_safe || {
    _zdx_ui_say error \
      "TMPDIR must be an owner-private or root-owned sticky directory for command capture."
    return 1
  }
  parent="$REPLY"
  _zdx_cap_dir=$(umask 077; command mktemp -d \
    "$parent/zdx-capture.XXXXXX" 2>/dev/null) || {
    _zdx_cap_dir=""
    _zdx_ui_say error "A private command-capture directory could not be created."
    return 1
  }
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A state=()
  if [[ "${_zdx_cap_dir:h}" != "$parent" || ! -d "$_zdx_cap_dir" \
    || -L "$_zdx_cap_dir" ]] \
    || ! zstat -L -H state -- "$_zdx_cap_dir" 2>/dev/null \
    || (( state[uid] != EUID || (state[mode] & 8#077) != 0 )); then
    _zdx_ui_say error "The private command-capture directory failed validation."
    return 1
  fi
  _zdx_cap_dir_id="${state[device]}:${state[inode]}"
  _zdx_cap_log="$_zdx_cap_dir/output.log"
  if ! (umask 077; : >| "$_zdx_cap_log") 2>/dev/null \
    || [[ ! -f "$_zdx_cap_log" || -L "$_zdx_cap_log" ]] \
    || ! zstat -L -H state -- "$_zdx_cap_log" 2>/dev/null \
    || (( state[uid] != EUID || state[nlink] != 1 \
      || (state[mode] & 8#077) != 0 )); then
    _zdx_ui_say error "The private command-capture log failed validation."
    return 1
  fi
  _zdx_cap_log_id="${state[device]}:${state[inode]}"
}

# Private: announce the command before it runs.
_zdx_capture_announce() {
  emulate -L zsh
  unsetopt force_float
  local suffix="  (output shown on failure)"
  case "${1-}" in
    live)   suffix="" ;;
    hidden) suffix="  (output not shown)" ;;
  esac
  _zdx_ui_say dim "\$ ${_zdx_cap_display}${suffix}"
}

# Private: return the effective status from the pipeline statuses. An
# interruption wins; a failed sink fails an otherwise successful command.
_zdx_capture_finish() {
  emulate -L zsh
  unsetopt force_float
  local -i command_rc="${1:-1}" sink_rc="${2:-0}"
  if (( command_rc == 130 || command_rc == 143 )); then
    return $command_rc
  elif (( sink_rc == 130 || sink_rc == 143 )); then
    return $sink_rc
  elif (( command_rc == 0 && sink_rc != 0 )); then
    _zdx_ui_say dim "output capture failed (status $sink_rc)"
    return $sink_rc
  fi
  return $command_rc
}

# Private: true when a captured line may contain a credential.
_zdx_capture_line_sensitive() {
  emulate -L zsh
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  # A Turkish locale folds I to a dotless i and would miss API_KEY.
  local LC_ALL=C
  local normalized="${1:l}"
  [[ "$normalized" == *password* || "$normalized" == *passwd* \
    || "$normalized" == *passphrase* || "$normalized" == *token* \
    || "$normalized" == *secret* || "$normalized" == *authorization* \
    || "$normalized" == *credential* || "$normalized" == *bearer* \
    || "$normalized" == *api-key* || "$normalized" == *api_key* \
    || "$normalized" == *apikey* || "$normalized" == *access-key* \
    || "$normalized" == *access_key* || "$normalized" == *"private key"* \
    || "$normalized" == *private-key* || "$normalized" == *private_key* \
    || "$normalized" == *signature* || "$normalized" == *cookie* ]] \
    && return 0
  [[ "$normalized" =~ '://[^/@[:space:]]+:[^/@[:space:]]*@' ]]
}

# Private: replay the final lines of the captured log after a failure.
_zdx_capture_replay() {
  emulate -L zsh
  unsetopt force_float
  setopt EXTENDED_GLOB PIPE_FAIL
  local -i rc="${1:-1}"
  (( _zdx_cap_lines > 0 )) || return 0
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 0
  local -A state=()
  local -i read_fd=-1 log_size=0 window_bytes=0 truncated=0
  local window="" unverified="Captured output could not be verified and is not shown."
  {
    if ! zmodload -F zsh/system b:sysopen b:sysseek 2>/dev/null \
      || [[ ! -f "$_zdx_cap_log" || -L "$_zdx_cap_log" ]] \
      || ! sysopen -r -o "$_ZDX_OPEN_OPTIONS" -u read_fd -- "$_zdx_cap_log" 2>/dev/null \
      || ! zstat -H state -f "$read_fd" 2>/dev/null \
      || [[ "${state[device]}:${state[inode]}" != "$_zdx_cap_log_id" ]] \
      || (( (state[mode] & 8#170000) != 8#100000 || (state[mode] & 8#077) != 0 \
        || state[uid] != EUID || state[nlink] != 1 )); then
      _zdx_ui_say warn "$unverified"
      return 0
    fi
    log_size=$state[size]
    if (( log_size == 0 )); then
      _zdx_ui_say dim "no output (status $rc)"
      return 0
    fi
    # Freeze both ends of the read on the verified descriptor. A late
    # writer cannot move the byte boundary or make us read past it.
    window_bytes=$log_size
    if (( log_size > _zdx_cap_max )); then
      truncated=1
      window_bytes=$(( _zdx_cap_max + 1 ))
      sysseek -u "$read_fd" "$(( log_size - window_bytes ))" 2>/dev/null || {
        _zdx_ui_say warn "$unverified"
        return 0
      }
    fi
    window=$(
      command head -c "$window_bytes" <&$read_fd 2>/dev/null \
        | command tail -n "$(( _zdx_cap_lines + 1 ))" 2>/dev/null \
        && print -rn -- .
    ) || {
      _zdx_ui_say warn "Captured output could not be read and is not shown."
      return 0
    }
    state=()
    if ! zstat -H state -f "$read_fd" 2>/dev/null \
      || (( state[size] != log_size || state[nlink] != 1 )); then
      _zdx_ui_say warn "$unverified"
      return 0
    fi
  } always {
    (( read_fd < 0 )) || exec {read_fd}<&-
  }
  # The sentinel keeps trailing empty records through command substitution.
  window="${window%.}"
  window="${window%$'\n'}"
  local -a captured=("${(@f)window}")
  # The extra byte is either a newline or part of a record whose credential
  # marker may be missing. The extra line covers a tighter line limit.
  (( truncated || ${#captured} > _zdx_cap_lines )) && shift captured
  if (( ! ${#captured} )); then
    _zdx_ui_say dim "no complete output line (status $rc; earlier output truncated)"
    return 0
  fi
  local note="status $rc, last ${#captured} lines"
  (( ${#captured} == 1 )) && note="status $rc, last line"
  (( truncated )) && note+="; earlier output truncated"
  _zdx_ui_say dim "output ($note):"
  local line esc=$'\e'
  for line in "${captured[@]}"; do
    line="${line//${esc}\[[0-9;]#m/}"
    if _zdx_capture_line_sensitive "$line"; then
      _zdx_ui_say dim "│ [redacted potentially sensitive output]"
    else
      line="${line%$'\r'}"
      line="${line##*$'\r'}"
      (( ${#line} > 1000 )) && line="${line[1,1000]}…"
      _zdx_ui_say dim "│ $line"
    fi
  done
}

# Private: remove the exact private log and directory.
_zdx_capture_close() {
  emulate -L zsh
  unsetopt force_float
  zmodload -F zsh/stat b:zstat 2>/dev/null
  local -A state=()
  local -i failed=0
  if [[ -n "$_zdx_cap_log" && -e "$_zdx_cap_log" ]]; then
    if [[ -f "$_zdx_cap_log" && ! -L "$_zdx_cap_log" ]] \
      && zstat -L -H state -- "$_zdx_cap_log" 2>/dev/null \
      && [[ "${state[device]}:${state[inode]}" == "$_zdx_cap_log_id" ]]; then
      command rm -f -- "$_zdx_cap_log" 2>/dev/null || failed=1
    else
      failed=1
    fi
  fi
  if [[ -n "$_zdx_cap_dir" && -d "$_zdx_cap_dir" && ! -L "$_zdx_cap_dir" ]] \
    && zstat -L -H state -- "$_zdx_cap_dir" 2>/dev/null \
    && [[ "${state[device]}:${state[inode]}" == "$_zdx_cap_dir_id" ]]; then
    command rmdir -- "$_zdx_cap_dir" 2>/dev/null || failed=1
  elif [[ -n "$_zdx_cap_dir" && -e "$_zdx_cap_dir" ]]; then
    failed=1
  fi
  (( failed )) && _zdx_ui_say warn \
    "Could not remove the private output directory $_zdx_cap_dir; remove it manually."
  return 0
}

_zdx_run_captured() {
  local _zdx_cap_display="${1-}" _zdx_cap_max="${2-}" _zdx_cap_lines="${3-}"
  local _zdx_cap_dir="" _zdx_cap_log="" _zdx_cap_dir_id="" _zdx_cap_log_id=""
  local -i _zdx_cap_rc=0
  shift 3 2>/dev/null || { _zdx_ui_say error "Invalid command-capture arguments."; return 2; }
  _zdx_capture_check_args "$#" || return 2
  if (( _zdx_cap_lines > 0 )) && _zdx_ui_verbose; then
    _zdx_capture_announce live
    ( "$@") </dev/null >&2 || return $?
    return 0
  fi
  {
    _zdx_capture_open || return 1
    if (( _zdx_cap_lines == 0 )); then
      _zdx_capture_announce hidden
    else
      _zdx_capture_announce captured
    fi
    # Preserve the callback's PIPE_FAIL. Read both statuses even when the
    # pipeline fails, and retain one boundary byte for safe replay.
    local -i _zdx_cap_window=$(( _zdx_cap_max + 1 ))
    {
      "$@" </dev/null 2>&1 | command tail -c "$_zdx_cap_window" >|"$_zdx_cap_log"
      _zdx_capture_finish "${pipestatus[@]}"
    } || _zdx_cap_rc=$?
    (( _zdx_cap_rc == 0 )) || _zdx_capture_replay "$_zdx_cap_rc"
  } always {
    [[ -n "$_zdx_cap_dir" ]] && _zdx_capture_close
  }
  return $_zdx_cap_rc
}

_zdx_run_captured_here() {
  local _zdx_cap_display="${1-}" _zdx_cap_max="${2-}" _zdx_cap_lines="${3-}"
  local _zdx_cap_dir="" _zdx_cap_log="" _zdx_cap_dir_id="" _zdx_cap_log_id=""
  local -i _zdx_cap_rc=0
  shift 3 2>/dev/null || { _zdx_ui_say error "Invalid command-capture arguments."; return 2; }
  _zdx_capture_check_args "$#" || return 2
  if (( _zdx_cap_lines > 0 )) && _zdx_ui_verbose; then
    _zdx_capture_announce live
    "$@" </dev/null >&2 || return $?
    return 0
  fi
  {
    _zdx_capture_open || return 1
    if (( _zdx_cap_lines == 0 )); then
      _zdx_capture_announce hidden
    else
      _zdx_capture_announce captured
    fi
    "$@" </dev/null >|"$_zdx_cap_log" 2>&1 || _zdx_cap_rc=$?
    _zdx_capture_finish "$_zdx_cap_rc" 0
    _zdx_cap_rc=$?
    (( _zdx_cap_rc == 0 )) || _zdx_capture_replay "$_zdx_cap_rc"
  } always {
    [[ -n "$_zdx_cap_dir" ]] && _zdx_capture_close
  }
  return $_zdx_cap_rc
}

# --- Bounded execution ---------------------------------------------------------
# _zdx_run_with_timeout <seconds> <command...>
#
# Runs one command with a wall-clock bound and returns its status, or 124 when
# the bound expired. <seconds> is an unsigned integer of at most six digits; 0
# runs the command without a bound. Invalid arguments return 2 before anything
# runs. A shell function or builtin runs in a watchdog child so a same-named
# executable cannot replace it. For external commands, GNU or BusyBox
# `timeout` is preferred, then `gtimeout` (Homebrew coreutils on macOS).
# Both get a two-second KILL grace, so a command that ignores TERM can end
# with 137. The Zsh watchdog sends TERM at the deadline, then KILL a second
# later to processes still in the tree or identified in both snapshots.
# Each process listing has a two-second deadline. The expiry marker lives
# below a validated TMPDIR. Without it, or without the secure marker builtins
# from zsh/system, the fallback returns 1 before starting the command. A caller
# whose command uses 1 as a result sets _zdx_timeout_start_failure to 125 to
# tell them apart. The command inherits the caller's stdin, stdout, and stderr;
# this service prints nothing on success.

# Private: REPLY lists PIDs, parents, groups and start times with an absolute
# two-second deadline. The wait goes in short slices and the remaining time is
# measured again after every wakeup, so neither a stalled ps nor signals that
# interrupt the read can stretch it. A listing that is not complete by then is
# abandoned: the descriptor is closed and its ps, whose PID this shell may no
# longer own, is never signaled. Status 1 without a complete listing, which
# includes a shell without zsh/system.
_zdx_timeout_ps_listing() {
  emulate -L zsh
  unsetopt force_float
  REPLY=""
  zmodload -F zsh/system b:sysread 2>/dev/null || return 1
  zmodload -F zsh/datetime p:EPOCHREALTIME 2>/dev/null || return 1
  local -i listing_fd=-1 read_rc=4 reads=0
  local -F deadline=$(( EPOCHREALTIME + 2 )) slice=0
  local chunk="" listing=""
  {
    { exec {listing_fd}< <(export LC_ALL=C; exec command ps -Ao pid=,ppid=,pgid=,lstart= 2>/dev/null) } \
      2>/dev/null || return 1
    while (( ++reads <= 4096 )); do
      slice=$(( deadline - EPOCHREALTIME ))
      if (( slice <= 0 )); then
        read_rc=4
        break
      fi
      (( slice > 0.05 )) && slice=0.05
      sysread -i "$listing_fd" -t "$slice" chunk
      read_rc=$?
      # 4: nothing within this slice, or an interrupted wait; 5: end of file.
      if (( read_rc == 0 )); then
        listing+="$chunk"
      elif (( read_rc != 4 )); then
        break
      fi
    done
  } always {
    # Closed on every path, an interrupt included.
    (( listing_fd < 0 )) || exec {listing_fd}<&-
  }
  (( read_rc == 5 )) || return 1
  REPLY="$listing"
}

# Private: reply is the PID and every descendant visible in one portable
# pid/ppid listing. The PID itself remains available without a listing.
_zdx_timeout_tree_pids() {
  emulate -L zsh
  local root_pid="${1-}" phase="${2-}" IFS=$' \t'
  [[ "$root_pid" == <2-> ]] || return 2
  reply=("$root_pid")
  local REPLY="" process_line="" process_pid="" parent_pid=""
  local -a fields=()
  local -A parents=() identities=() selected=()
  if ! _zdx_timeout_ps_listing; then
    [[ "$phase" == KILL ]] && (( stop_requested )) && reply=()
    return 0
  fi
  for process_line in "${(@f)REPLY}"; do
    fields=(${=process_line})
    (( ${#fields} == 8 )) || continue
    process_pid="$fields[1]"
    parent_pid="$fields[2]"
    [[ "$process_pid" == <2-> && "$parent_pid" == <-> && "$fields[3]" == <-> ]] || continue
    parents[$process_pid]="$parent_pid"
    identities[$process_pid]="${(j: :)fields[3,-1]}"
  done

  # A reparented child is still part of this operation only if both its
  # process group and start time match the first snapshot. A released root
  # is never targeted again, even if another process now has the same PID.
  if [[ "$phase" == KILL ]]; then
    for process_pid in "${(@k)_zdx_timeout_descendants}"; do
      [[ "${identities[$process_pid]-}" == "$_zdx_timeout_descendants[$process_pid]" ]] \
        && selected[$process_pid]=1
    done
    (( stop_requested )) && reply=()
  fi
  (( ${#reply} )) && selected[$root_pid]=1

  local -i changed=1 pass=0
  while (( changed && ++pass <= 64 )); do
    changed=0
    for process_pid in "${(@k)parents}"; do
      parent_pid="$parents[$process_pid]"
      if (( ${+selected[$parent_pid]} && ! ${+selected[$process_pid]} )); then
        selected[$process_pid]=1
        changed=1
      fi
    done
  done
  if [[ "$phase" == TERM ]] && (( ${+_zdx_timeout_descendants} )); then
    for process_pid in "${(@k)selected}"; do
      [[ "$process_pid" == "$root_pid" ]] && continue
      _zdx_timeout_descendants[$process_pid]="$identities[$process_pid]"
    done
  fi
  reply=("${(@k)selected}")
}

# Private: send one signal to a process and its visible descendants.
_zdx_timeout_signal_tree() {
  emulate -L zsh
  local root_pid="${1-}" signal_name="${2-}"
  local -a reply=()
  _zdx_timeout_tree_pids "$root_pid" "$signal_name" || return 1
  (( ${#reply} == 0 )) \
    || builtin kill "-$signal_name" "${reply[@]}" 2>/dev/null || :
  return 0
}

# Private: the caller and the watchdog each append their own token to the
# marker once, and the first token settles the deadline: the caller cancelled
# it, or the watchdog fired it. Status 0 when <token> is first, 1 when the
# other side's token is, and 2 when the recorded marker is unusable. The
# expected identity is device:inode:mode:uid:nlink, captured before either
# claimant starts. Neither opening follows a link or creates a missing file.
# Only a caller token cancels the deadline: with an unusable marker, as on a
# full disk, the watchdog still fires.
_zdx_timeout_claim() {
  emulate -L zsh
  unsetopt force_float
  local marker="${1-}" token="${2-}" identity="${3-}"
  local first="" content="" payload="${token}"$'\n'
  local -i write_fd=-1 read_fd=-1 claim_fd=-1 written=0
  local -A marker_state=() fd_state=()
  [[ "$marker" == /* && -n "$identity" \
    && ( "$token" == caller || "$token" == watchdog ) ]] || return 2
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 2
  zmodload -F zsh/system b:sysopen b:sysread b:syswrite 2>/dev/null || return 2
  zstat -LH marker_state -- "$marker" 2>/dev/null || return 2
  if (( (marker_state[mode] & 8#170000) != 8#100000 \
      || (marker_state[mode] & 8#777) != 8#600 \
      || marker_state[uid] != EUID || marker_state[nlink] != 1 \
      || marker_state[size] > 16 )) \
    || [[ "${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}" \
      != "$identity" ]]; then
    return 2
  fi
  {
    sysopen -w -a -o "$_ZDX_OPEN_OPTIONS" -u write_fd \
      -- "$marker" 2>/dev/null || return 2
    sysopen -r -o "$_ZDX_OPEN_OPTIONS" -u read_fd \
      -- "$marker" 2>/dev/null || return 2
    for claim_fd in "$write_fd" "$read_fd"; do
      fd_state=()
      zstat -H fd_state -f "$(( claim_fd ))" 2>/dev/null || return 2
      [[ "${fd_state[device]}:${fd_state[inode]}:${fd_state[mode]}:${fd_state[uid]}:${fd_state[nlink]}" \
        == "$identity" ]] && (( fd_state[size] <= 16 )) || return 2
    done
    # One short append preserves the first-token arbitration between the
    # caller and watchdog; a partial/error write cannot become a valid claim.
    syswrite -c written -o "$(( write_fd ))" "$payload" 2>/dev/null || return 2
    (( written == ${#payload} )) || return 2
    sysread -i "$(( read_fd ))" -s 17 content 2>/dev/null || return 2
    [[ "$content" == *$'\n'* ]] && (( ${#content} <= 16 )) || return 2
    first="${content%%$'\n'*}"
    [[ "$first" == caller || "$first" == watchdog ]] || return 2
    marker_state=()
    zstat -LH marker_state -- "$marker" 2>/dev/null || return 2
    [[ "${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}" \
      == "$identity" ]] || return 2
    [[ "$first" == "$token" ]] || return 1
    return 0
  } always {
    (( write_fd >= 0 )) && { exec {write_fd}>&- } 2>/dev/null
    (( read_fd >= 0 )) && { exec {read_fd}<&- } 2>/dev/null
  }
}

# Private: remove the marker while it is still the recorded object. A watchdog
# that could not claim it does so before its first signal, so that a later
# caller token cannot turn an expired command into one that finished in time.
_zdx_timeout_discard() {
  emulate -L zsh
  local marker="${1-}" identity="${2-}"
  local -A marker_state=()
  zstat -LH marker_state -- "$marker" 2>/dev/null || return 0
  [[ "${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}" \
    == "$identity" ]] || return 0
  command rm -f -- "$marker" 2>/dev/null || :
}

# Private: status 0 while <pid> is a running or stopped job of this shell. Zsh
# drops a job, or marks it done, only once it has reaped the process, so a
# PID that passes is still this shell's own to signal. Without zsh/parameter
# every PID passes.
_zdx_timeout_job_running() {
  emulate -L zsh
  local pid="${1-}" job=""
  [[ "$pid" == <1-> ]] || return 1
  zmodload -F zsh/parameter p:jobstates 2>/dev/null || return 0
  for job in "${(@k)jobstates}"; do
    [[ "${jobstates[$job]}" == *":${pid}="(running|suspended)* ]] && return 0
  done
  return 1
}

# Private, watchdog subshell only: wait at most a minute for the caller to
# stop the watchdog, so that the caller's signal finds it. The wait ends early
# once the caller is gone, that is, once <caller-pid>, read by the caller
# before the fork, is no longer the parent.
_zdx_timeout_linger() {
  emulate -L zsh
  setopt TRAPS_ASYNC
  local caller_pid="${1-}"
  local -i slice=0
  while (( slice++ < 60 )); do
    if [[ "$caller_pid" == <1-> && -n "${sysparams[ppid]-}" ]]; then
      [[ "${sysparams[ppid]}" == "$caller_pid" ]] || return 0
    fi
    if zmodload zsh/zselect 2>/dev/null; then
      zselect -t 100 2>/dev/null || :
    else
      command sleep 1
    fi
  done
  return 0
}

# Private: the Zsh watchdog for shell callbacks and hosts without timeout. The
# command keeps the caller's options, so with ERR_EXIT every expected failure
# below needs its own guard.
_zdx_timeout_watchdog() {
  setopt LOCAL_OPTIONS NO_MONITOR
  local -i seconds="${1-0}" start_failure=1
  shift
  [[ "${_zdx_timeout_start_failure-}" == 125 ]] && start_failure=125
  local REPLY="" parent="" timeout_marker="" timeout_marker_id=""
  _zdx_capture_parent_safe || {
    _zdx_ui_say error \
      "TMPDIR must be an owner-private or root-owned sticky directory for bounded commands."
    return $start_failure
  }
  parent="$REPLY"
  zmodload -F zsh/system b:sysopen b:sysread b:syswrite 2>/dev/null || return $start_failure
  timeout_marker=$(umask 077; command mktemp \
    "$parent/zdx-timeout.XXXXXX" 2>/dev/null) || return $start_failure
  [[ "${timeout_marker:h}" == "$parent" && -f "$timeout_marker" \
    && ! -L "$timeout_marker" ]] || return $start_failure
  local -A timeout_marker_state=()
  zstat -LH timeout_marker_state -- "$timeout_marker" 2>/dev/null || return $start_failure
  (( (timeout_marker_state[mode] & 8#170000) == 8#100000 \
    && (timeout_marker_state[mode] & 8#777) == 8#600 \
    && timeout_marker_state[uid] == EUID \
    && timeout_marker_state[nlink] == 1 && timeout_marker_state[size] == 0 )) \
    || return $start_failure
  timeout_marker_id="${timeout_marker_state[device]}:${timeout_marker_state[inode]}:${timeout_marker_state[mode]}:${timeout_marker_state[uid]}:${timeout_marker_state[nlink]}"
  local _zdx_timeout_ticks=""
  () {
    emulate -L zsh
    unsetopt force_float
    _zdx_timeout_ticks="$(( seconds * 100 ))"
  }
  local -i command_pid=0 watchdog_pid=0 command_rc=0 timed_out=0 claim_rc=0
  local -i watchdog_rc=0
  local caller_pid=""
  zmodload -F zsh/system p:sysparams 2>/dev/null \
    && caller_pid="${sysparams[pid]}"

  "$@" &
  command_pid=$!
  # The marker decides whether the caller cancelled or the watchdog fired.
  # After expiry the caller's TERM retires the root PID, but a surviving
  # descendant still gets a full grace period and a fresh identity check.
  (
    local -i in_pass=0 stop_requested=0 watchdog_claim=0
    emulate -L zsh
    unsetopt force_float err_exit err_return
    local -A _zdx_timeout_descendants=()
    setopt TRAPS_ASYNC
    # Until it fires, TERM ends the watchdog, whatever the caller does with it.
    trap - TERM
    if zmodload zsh/zselect 2>/dev/null; then
      zselect -t "$_zdx_timeout_ticks" 2>/dev/null || :
    else
      command sleep "$seconds"
    fi
    trap 'if (( in_pass )); then stop_requested=1; else exit 0; fi' TERM
    in_pass=1
    _zdx_timeout_claim "$timeout_marker" watchdog "$timeout_marker_id" \
      || watchdog_claim=$?
    (( watchdog_claim != 2 )) \
      || _zdx_timeout_discard "$timeout_marker" "$timeout_marker_id"
    if (( watchdog_claim != 1 )); then
      _zdx_timeout_signal_tree "$command_pid" TERM
      (( stop_requested && ! ${#_zdx_timeout_descendants} )) && exit 0
      if zmodload zsh/zselect 2>/dev/null \
        && zmodload -F zsh/datetime p:EPOCHREALTIME 2>/dev/null; then
        local -F grace=$(( EPOCHREALTIME + 1 ))
        local -i ticks=100
        while (( ticks > 0 )); do
          zselect -t "$ticks" 2>/dev/null || :
          (( stop_requested && ! ${#_zdx_timeout_descendants} )) && break
          ticks=$(( (grace - EPOCHREALTIME) * 100 ))
        done
      else
        command sleep 1
      fi
      (( stop_requested && ! ${#_zdx_timeout_descendants} )) && exit 0
      _zdx_timeout_signal_tree "$command_pid" KILL
    fi
    in_pass=0
    (( stop_requested )) && exit 0
    _zdx_timeout_linger "$caller_pid"
  ) &
  watchdog_pid=$!

  {
    wait "$command_pid" 2>/dev/null || command_rc=$?
  } always {
    _zdx_timeout_claim "$timeout_marker" caller "$timeout_marker_id" || claim_rc=$?
    # Only a job this shell has not reaped is signaled.
    if _zdx_timeout_job_running "$watchdog_pid"; then
      if (( claim_rc == 0 )); then
        # Cancelled: the watchdog signals nothing.
        builtin kill -KILL "$watchdog_pid" 2>/dev/null || :
      else
        # A fired watchdog must finish checking the other tree members.
        builtin kill -TERM "$watchdog_pid" 2>/dev/null || :
      fi
    fi
    wait "$watchdog_pid" 2>/dev/null || watchdog_rc=$?
    # An unusable marker recorded nothing. The watchdog exits with 0 only after
    # it fires; TERM ends one that still sleeps.
    (( claim_rc == 1 || ( claim_rc == 2 && watchdog_rc == 0 ) )) && timed_out=1
    if _zdx_timeout_job_running "$command_pid"; then
      _zdx_timeout_signal_tree "$command_pid" TERM || :
      wait "$command_pid" 2>/dev/null || :
    fi
    _zdx_timeout_discard "$timeout_marker" "$timeout_marker_id"
  }

  (( timed_out )) && return 124
  return $command_rc
}

_zdx_run_with_timeout() {
  # No emulate here: a shell-function command keeps the caller's options.
  local seconds="${1-}"
  [[ -n "$seconds" && "$seconds" != *[^0-9]* && ${#seconds} -le 6 ]] \
    || return 2
  shift
  (( $# > 0 )) || return 2

  if (( seconds == 0 )); then
    "$@"
  elif (( ${+functions[$1]} || ${+builtins[$1]} )); then
    _zdx_timeout_watchdog "$seconds" "$@"
  elif whence -p -- timeout &>/dev/null; then
    # GNU coreutils and current BusyBox both support -k. Avoid capability
    # probes such as `timeout --help`: the probe itself could block forever.
    command timeout -k 2s "${seconds}s" "$@"
  elif whence -p -- gtimeout &>/dev/null; then
    command gtimeout -k 2s "${seconds}s" "$@"
  else
    _zdx_timeout_watchdog "$seconds" "$@"
  fi
}

# >>> zdx-primitive probe-resolve
# REPLY: one frozen absolute native executable. Discovery never executes it.
# A program that everyone can write, or a Windows one on WSL, is unavailable.
# Status: 0 available, 1 unavailable, 2 invalid private request.
_zdx_probe_resolve() {
  emulate -L zsh
  REPLY=""
  (( $# == 1 )) || return 2
  local token="$1" resolved="" canonical="" kernel=""
  [[ -n "$token" && "$token" != *$'\0'* ]] || return 2
  if [[ "$token" == /* ]]; then
    resolved="$token"
  else
    [[ "$token" != */* ]] || return 2
    resolved=$(whence -p -- "$token" 2>/dev/null) || return 1
  fi
  [[ "$resolved" == /* && -f "$resolved" && -x "$resolved" ]] || return 1
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A program_state=()
  zstat -H program_state -- "$resolved" 2>/dev/null \
    && (( (program_state[mode] & 8#2) == 0 )) || return 1
  # :P follows a PATH entry such as link/../bin as the system does.
  canonical="${resolved:P}"
  if [[ "${OSTYPE:-}" == linux* ]]; then
    if [[ -r /proc/sys/kernel/osrelease ]]; then
      IFS= read -r kernel < /proc/sys/kernel/osrelease || kernel=""
    fi
    if [[ -n "${WSL_DISTRO_NAME-}${WSL_INTEROP-}" || "${kernel:l}" == *microsoft* \
      || -e /proc/sys/fs/binfmt_misc/WSLInterop \
      || -e /proc/sys/fs/binfmt_misc/WSLInterop-late ]]; then
      [[ "$canonical" != /mnt/[a-zA-Z]/* && "${canonical:l}" != *.exe ]] || return 1
    fi
  fi
  REPLY="$resolved"
}
# <<< zdx-primitive probe-resolve

# Run a resolved program through an eligible backend. The caller supplies
# either closed stdin or the fixed sample for an fzf capability check.
_zdx_probe_run() {
  emulate -L zsh
  local seconds="$1" program="$2" backend="" REPLY=""
  (( ${+functions[_zdx_run_with_timeout]} && ! ${+functions[$program]} )) || return 125
  shift 2
  # The generic callback selector can pick a Windows executable. Use the
  # watchdog when that lookup is unsuitable.
  if whence -p -- timeout >/dev/null 2>&1; then
    backend=timeout
  elif whence -p -- gtimeout >/dev/null 2>&1; then
    backend=gtimeout
  fi
  if [[ -n "$backend" ]]; then
    if ! _zdx_probe_resolve "$backend"; then
      if (( ${+functions[_zdx_timeout_watchdog]} )); then
        _zdx_timeout_watchdog "$seconds" "$program" "$@"
        return $?
      fi
      for backend in timeout gtimeout; do
        _zdx_probe_resolve "$backend" || continue
        command "$REPLY" -k 2s "${seconds}s" "$program" "$@"
        return $?
      done
      return 125
    fi
  elif (( ! ${+functions[_zdx_timeout_watchdog]} )); then
    return 125
  fi
  _zdx_run_with_timeout "$seconds" "$program" "$@"
}

# A descendant can keep stdout open after its parent exits. Bound the reader
# independently to the command deadline plus the backend's two-second grace.
# Hold at most 1 MiB and keep NUL bytes and trailing newlines intact.
_zdx_probe_read() {
  emulate -L zsh
  unsetopt force_float
  local -F deadline=$(( EPOCHREALTIME + $1 + 2 )) remaining=0
  local -i count=0 total=0 rc=0
  local chunk="" payload=""
  while true; do
    remaining=$(( deadline - EPOCHREALTIME ))
    (( remaining > 0 )) || return 124
    rc=0
    sysread -t "$remaining" -s 65536 -c count chunk 2>/dev/null || rc=$?
    case "$rc" in
      0)
        (( count > 0 && (total += count) <= 1048576 )) || return 125
        payload+="$chunk"
        ;;
      4) continue ;;
      5) builtin print -rn -- "$payload" || return 125; return 0 ;;
      *) return 125 ;;
    esac
  done
}

# Owned read-only probes have closed stdin and hidden stderr. Status 125
# covers an unavailable service, an oversized response or the child's 125.
_zdx_probe_tool() {
  emulate -L zsh
  (( $# >= 2 )) || return 2
  local seconds="$1" program="$2" REPLY=""
  [[ -n "$seconds" && "$seconds" != 0* && "$seconds" != *[^0-9]* \
    && ${#seconds} -le 6 && "$program" == /* ]] || return 2
  _zdx_probe_resolve "$program" || return 127
  zmodload -F zsh/system b:sysread 2>/dev/null || return 125
  zmodload -F zsh/datetime p:EPOCHREALTIME 2>/dev/null || return 125
  local -a stages=()
  _zdx_pipe_producer _zdx_probe_run "$@" </dev/null 2>/dev/null \
    | _zdx_probe_read "$seconds"
  stages=("${pipestatus[@]}")
  (( ${#stages} == 2 )) || return 125
  # Undo the stand-ins of _zdx_pipe_producer.
  case "$stages[1]" in
    194) return 130 ;;
    195) stages[1]=131 ;;
    124|143) return "$stages[1]" ;;
  esac
  (( stages[2] == 0 )) || return "$stages[2]"
  return "$stages[1]"
}

# Only explicit 1 clears an already resolved candidate. A legacy negative
# CLT check is 0; 124 timeout, 125 unavailable, 130/143 interruption, 2 bad call.
# Service1 can also be a watchdog setup failure, so 0 is not physical proof
# that Apple's tools are absent. No primary executable runs in this classifier.
_zdx_probe_clt_placeholder() {
  emulate -L zsh
  (( $# == 2 )) || return 2
  local cmd="$1" resolved="$2" developer_dir="" secondary="" REPLY=""
  local -i probe_rc=0
  [[ -n "$cmd" && "$cmd" != */* && "$cmd" != *$'\0'* \
    && "$resolved" == /* ]] || return 2
  _zdx_probe_resolve "$resolved" || return 2
  case "$cmd" in git|python3) ;; *) return 1 ;; esac
  [[ "${OSTYPE:-}" == darwin* \
    && ( "$resolved" == "/usr/bin/$cmd" || "${resolved:P}" == "/usr/bin/$cmd") ]] \
    || return 1
  _zdx_probe_resolve xcode-select || return 0
  secondary="$REPLY"
  developer_dir=$(_zdx_probe_tool 3 "$secondary" -p) || probe_rc=$?
  case "$probe_rc" in
    0)
      developer_dir="${developer_dir%%$'\n'*}"
      [[ -n "$developer_dir" && -d "$developer_dir" ]] && return 1
      return 0
      ;;
    124|130|143) return $probe_rc ;;
    125|127) return 125 ;;
    *) return 0 ;;
  esac
}

# --- Public command loading --------------------------------------------------
# To minimize shell startup time, we define lightweight stubs for public commands.
# The real implementation file is only sourced on first execution of the command.
# Under test environments or when explicitly disabled, we fall back to eager loading.

typeset _zdx_core_dir="${${(%):-%x}:A:h}"
typeset -g _ZDX_FUNCTIONS_DIR="$_zdx_core_dir/functions"
# Core globals describe this shell only. Under ALL_EXPORT an assignment also
# exports, which would hand them to every child process.
typeset -g +x _ZDX_FUNCTIONS_DIR
# The release line that zdx --version reports. A version module that is not
# release-owned is never sourced.
if _zdx_owned_module_file "$_ZDX_FUNCTIONS_DIR/zdx-version.zsh"; then
  _zdx_source_builtin "$_ZDX_FUNCTIONS_DIR/zdx-version.zsh" || {
    typeset -i _zdx_source_rc=$?
    print -u2 -r -- "zdx: failed to load zdx-version.zsh"
    {
      return $_zdx_source_rc 2>/dev/null || exit $_zdx_source_rc
    } always {
      unset _zdx_source_rc _zdx_core_dir
    }
  }
fi

# Every public command and the loader that defines it: each suite's menu, then
# its direct commands in C order, then the zdx entrypoints. Both loading modes use the same inventory.
typeset -gA _ZDX_LAZY_FILES=(
  dev-menu dev-menu.zsh
  dev-check-health dev-menu.zsh
  dev-check-outdated dev-menu.zsh
  dev-check-types dev-menu.zsh
  dev-clean-all dev-menu.zsh
  dev-clean-junk dev-menu.zsh
  dev-clean-py dev-menu.zsh
  dev-clean-terraform dev-menu.zsh
  dev-run-all-checks dev-menu.zsh
  dev-run-audit dev-menu.zsh
  dev-run-bandit dev-menu.zsh
  dev-run-coverage dev-menu.zsh
  dev-run-hooks dev-menu.zsh
  dev-run-markdownlint dev-menu.zsh
  dev-run-ruff dev-menu.zsh
  dev-run-ruff-format dev-menu.zsh
  dev-run-shellcheck dev-menu.zsh
  dev-run-tests dev-menu.zsh
  dev-run-tflint dev-menu.zsh
  dev-update-actions dev-menu.zsh
  dev-update-all dev-menu.zsh
  dev-update-deps dev-menu.zsh
  dev-update-lock dev-menu.zsh
  dev-update-precommit dev-menu.zsh
  dev-update-python dev-menu.zsh
  dev-update-terraform dev-menu.zsh
  dev-update-tflint dev-menu.zsh
  sys-menu sys-menu.zsh
  clean-journal sys-menu.zsh
  clean-snaps sys-menu.zsh
  clean-system sys-menu.zsh
  sys-health sys-menu.zsh
  sys-info sys-menu.zsh
  sys-ports sys-menu.zsh
  sys-processes sys-menu.zsh
  sys-services sys-menu.zsh
  sys-startup sys-menu.zsh
  sys-telemetry sys-menu.zsh
  sys-wsl sys-menu.zsh
  update-apt sys-menu.zsh
  update-awscli sys-menu.zsh
  update-brew sys-menu.zsh
  update-fzf sys-menu.zsh
  update-gcloud sys-menu.zsh
  update-node sys-menu.zsh
  update-omz sys-menu.zsh
  update-pipx sys-menu.zsh
  update-rust sys-menu.zsh
  update-snap sys-menu.zsh
  update-starship sys-menu.zsh
  update-system sys-menu.zsh
  update-uv-system sys-menu.zsh
  update-zsh-plugins sys-menu.zsh
  zdx-menu zdx-menu.zsh
  zdx zdx-menu.zsh
)
typeset -g +x _ZDX_LAZY_FILES

# Check if eager loading is requested or if we are in a test sandbox
typeset -i _zdx_eager_load=0
if [[ "${ZDX_EAGER_LOAD:-}" == "1" || "${ZDX_LAZY_LOAD:-}" == "0" || -n "${TEST_TEMP_DIR:-}" || -n "${BATS_TEST_DIRNAME:-}" ]]; then
  _zdx_eager_load=1
fi

# Private: REPLY is the command that a stub with this DEFINITION loads. Status 1
# means the definition is not a stub. Usage: _zdx_lazy_stub_command DEFINITION
_zdx_lazy_stub_command() {
  emulate -L zsh
  REPLY=""
  local definition="${1#$'\t'}"
  [[ "$definition" == '_zdx_lazy_dispatch '* ]] || return 1
  local -a words=("${(@z)definition}")
  REPLY="${(Q)words[2]-}"
}

# Private: sources a registered module FILE. It has loaded only when each of its
# commands has a definition other than a stub, which a file that sources cleanly
# without them, such as an empty one, does not reach. A failed attempt removes
# the load guards it set, so that the next one sources every file again.
_zdx_load_module() {
  emulate -L zsh
  local module="$1" owner="" name="" REPLY=""
  local -a guards=() added=()
  local -i rc=0
  # Turkish folds i to a dotted capital.
  () { local LC_ALL=C; owner="${(U)module%%-*}" }
  guards=("${(@k)parameters[(I)_${owner}_*_SOURCED]}")
  _zdx_source_builtin "$_ZDX_FUNCTIONS_DIR/$module" || rc=$?
  if (( rc == 0 )); then
    for name in "${(@k)_ZDX_LAZY_FILES[(R)$module]}"; do
      if (( ! ${+functions[$name]} )) \
        || _zdx_lazy_stub_command "${functions[$name]}"; then
        rc=1
      fi
    done
  fi
  (( rc != 0 )) || return 0
  added=("${(@k)parameters[(I)_${owner}_*_SOURCED]}")
  for name in "${(@)added:|guards}"; do
    unset "$name"
  done
  return $rc
}

if (( _zdx_eager_load )); then
  # Source each registered module once; its entrypoint owns support modules.
  typeset _zdx_function_file
  typeset -a _zdx_function_files=()
  () {
    emulate -L zsh
    local LC_ALL=C
    _zdx_function_files=("${(@v)_ZDX_LAZY_FILES}")
    _zdx_function_files=("${(@ou)_zdx_function_files}")
  }
  typeset -i _zdx_source_rc=0
  for _zdx_function_file in "${_zdx_function_files[@]}"; do
    _zdx_load_module "$_zdx_function_file" || _zdx_source_rc=$?
    if (( _zdx_source_rc != 0 )); then
      print -u2 -r -- "zdx: failed to load $_zdx_function_file"
      unset _zdx_core_dir _zdx_eager_load _zdx_function_file _zdx_function_files
      {
        return $_zdx_source_rc 2>/dev/null || exit $_zdx_source_rc
      } always {
        unset _zdx_source_rc
      }
    fi
  done
  unset _zdx_function_file _zdx_function_files _zdx_source_rc
else
  # Lazy Loading: Register stubs for public commands to avoid shell startup penalties

  # Only preparation owns regex state and one-based shell semantics.
  _zdx_lazy_prepare() {
    emulate -L zsh
    local requested="${1-}"
    local MATCH="" MBEGIN=0 MEND=0
    local -a match=() mbegin=() mend=()
    # Names are ASCII. Turkish collation leaves i outside [a-z].
    local LC_ALL=C
    file_name="${_ZDX_LAZY_FILES[$requested]:-}"
    [[ -n "$file_name" && "$requested" =~ '^[a-z0-9-]+$' \
      && "$file_name" =~ '^[a-z0-9-]+[.]zsh$' ]] \
      && _zdx_owned_module_file "$_ZDX_FUNCTIONS_DIR/$file_name" || {
      print -u2 -r -- \
        "zdx: failed to resolve lazy command ${(V)requested}"
      return 1
    }
  }

  _zdx_lazy_load() {
    # The public call runs after this scope returns, with the caller's options.
    emulate -L zsh
    unsetopt aliases
    local function_name="$1" file_name=""
    _zdx_lazy_prepare "$function_name" || return

    # A failed entry point can already have installed sibling commands.
    # Restore the entire public surface for a clean retry.
    local name="" module="" definition="" REPLY=""
    local -A previous=()
    local -a members=()
    for name module in "${(@kv)_ZDX_LAZY_FILES}"; do
      [[ "$module" == "$file_name" ]] || continue
      members+=("$name")
      if (( ${+functions[$name]} )); then
        previous[$name]="${functions[$name]}"
      fi
    done
    unfunction "$function_name" || return 1
    local -i source_rc=0
    _zdx_load_module "$file_name" || source_rc=$?
    if (( source_rc != 0 )); then
      for name in "${members[@]}"; do
        # The reapply below puts back an override.
        (( ! ${+_ZDX_OVERRIDE_FUNCTIONS[$name]} )) || continue
        if (( ${+previous[$name]} )); then
          functions[$name]="${previous[$name]}"
        elif (( ${+functions[$name]} )); then
          unfunction "$name"
        fi
      done
      _zdx_overrides_reapply
      print -u2 -r -- \
        "zdx: failed to load ${(V)function_name} from ${(V)file_name}"
      return $source_rc
    fi

    # An override can keep a copy of a command, or put one on another command.
    # A copy taken before this load is a stub: keep the definition just loaded
    # for it instead, before any override takes that command's place.
    for name in "${(@k)_ZDX_OVERRIDE_FUNCTIONS}" "${funcstack[3]-}"; do
      [[ -n "$name" ]] || continue
      definition="${_ZDX_OVERRIDE_FUNCTIONS[$name]-${functions[$name]-}}"
      _zdx_lazy_stub_command "$definition" || continue
      [[ "$name" != "$REPLY" \
        && "${_ZDX_LAZY_FILES[$REPLY]-}" == "$file_name" ]] || continue
      _zdx_override_keep "$name" "$REPLY"
    done
    _zdx_overrides_reapply
  }

  _zdx_lazy_dispatch() {
    # Loading locals must leave scope before an export-inspecting command runs.
    # Preserve caller options and literal arguments through the public call.
    # The running stub, or its copy in an override, now has the loaded
    # definition. The offset is zero-based even under KSH_ARRAYS.
    _zdx_lazy_load "${1-}" || return
    shift
    "${funcstack[@]:1:1}" "$@"
  }

  () {
    emulate -L zsh
    local _zdx_lazy_name="" _zdx_lazy_file=""
    for _zdx_lazy_name _zdx_lazy_file in "${(@kv)_ZDX_LAZY_FILES}"; do
      # ZDX_DIRECT_COMMANDS=0 registers only the suite menus and the zdx
      # commands at startup; direct commands then appear when their suite loads.
      if [[ "${ZDX_DIRECT_COMMANDS:-1}" == 0 && "$_zdx_lazy_name" != zdx* \
        && "$_zdx_lazy_file" == *-menu.zsh \
        && "$_zdx_lazy_name" != "${_zdx_lazy_file%.zsh}" ]]; then
        continue
      fi
      # A partial startup may already have loaded this command or its stub.
      (( ${+functions[$_zdx_lazy_name]} )) \
        || _zdx_register_lazy_stub "$_zdx_lazy_name"
    done
  }
fi

unset _zdx_core_dir _zdx_eager_load

# --- Timing & Telemetry Helpers ----------------------------------------------

# Measures wall-clock duration of any command, logs it, and aggregates it
# to a local-only JSON log at ~/.config/zdx/telemetry.json if opted in.

# Ensure zsh/datetime is loaded for EPOCHREALTIME
zmodload zsh/datetime 2>/dev/null


# REPLY: one safe suite:command identifier. Only registered built-in commands
# and their owning loader may name records or timing footers.
_zdx_telemetry_label() {
  emulate -L zsh
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local input="${1-}" suite="" command_name="" owner="" loader=""
  REPLY="unknown:unknown"
  if [[ "$input" == *:* ]]; then
    suite="${input%%:*}"
    command_name="${input#*:}"
    case "$suite" in
      zdx|sys|dev) REPLY="${suite}:unknown" ;;
      *) return 0 ;;
    esac
  else
    command_name="$input"
  fi
  # Names are ASCII. Turkish collation leaves i outside [a-z].
  local LC_ALL=C
  [[ "$command_name" =~ '^[a-z][a-z0-9-]{0,95}$' ]] || return 0
  loader="${_ZDX_LAZY_FILES[$command_name]-}"
  case "$loader" in
    sys-menu.zsh) owner=sys ;;
    dev-menu.zsh) owner=dev ;;
    zdx-menu.zsh) owner=zdx ;;
    *) return 0 ;;
  esac
  [[ -z "$suite" || "$suite" == "$owner" ]] || return 0
  REPLY="${owner}:${command_name}"
}

# REPLY: the canonical destination below HOME. Existing ancestors must be
# safe before creation or chmod; .config and its children cannot be links.
_zdx_telemetry_dir_safe() {
  emulate -L zsh
  unsetopt force_float
  local target_dir="${1-}" home_abs="${HOME:A}" relative_dir=""
  local current_dir="$home_abs" component=""
  local -A directory_state=()
  REPLY=""
  [[ "$HOME" == /* && "$HOME" == "${HOME:a}" && "$home_abs" != / \
    && "$target_dir" == "${target_dir:a}" ]] || return 1
  _zdx_path_links_trusted "$HOME" \
    && _zdx_ancestors_trusted "$home_abs" || return 1
  [[ -d "$home_abs" && ! -L "$home_abs" ]] \
    && zstat -LH directory_state -- "$home_abs" 2>/dev/null \
    && (( directory_state[uid] == EUID )) \
    && _zdx_owner_only_write "${directory_state[uid]}" \
      "${directory_state[gid]}" "${directory_state[mode]}" || return 1
  if [[ "$target_dir" == "$HOME"/* ]]; then
    relative_dir="${target_dir#"$HOME"/}"
  elif [[ "$target_dir" == "$home_abs"/* ]]; then
    relative_dir="${target_dir#"$home_abs"/}"
  else
    return 1
  fi
  [[ -n "$relative_dir" ]] || return 1
  for component in "${(@s:/:)relative_dir}"; do
    [[ -n "$component" && "$component" != . && "$component" != .. ]] \
      || return 1
    current_dir+="/$component"
    [[ ! -L "$current_dir" ]] || return 1
    if [[ -e "$current_dir" ]]; then
      directory_state=()
      [[ -d "$current_dir" ]] \
        && zstat -LH directory_state -- "$current_dir" 2>/dev/null \
        && (( directory_state[uid] == EUID )) \
        && _zdx_owner_only_write "${directory_state[uid]}" \
          "${directory_state[gid]}" "${directory_state[mode]}" || return 1
    fi
  done
  [[ "${target_dir:A}" == "$home_abs"/* ]] || return 1
  REPLY="${target_dir:A}"
}

# REPLY: device:inode:mode:uid[:nlink]; reply: size, mtime, ctime. Directory
# link counts change during owned mkdir operations and are not identities.
_zdx_telemetry_snapshot() {
  emulate -L zsh
  unsetopt force_float
  local target="${1-}" kind="${2-}"
  local -A state=()
  REPLY=""
  reply=()
  [[ ! -L "$target" ]] \
    && zstat -LH state -- "$target" 2>/dev/null \
    && (( state[uid] == EUID )) || return 1
  case "$kind" in
    directory|private-directory)
      (( (state[mode] & 8#170000) == 8#040000 )) \
        && _zdx_owner_only_write "${state[uid]}" "${state[gid]}" \
          "${state[mode]}" || return 1
      if [[ "$kind" == private-directory ]]; then
        (( (state[mode] & 8#777) == 8#700 )) || return 1
      fi
      ;;
    file|stage)
      (( (state[mode] & 8#170000) == 8#100000 \
        && state[nlink] == 1 && (state[mode] & 8#077) == 0 )) \
        && [[ -r "$target" ]] || return 1
      if [[ "$kind" == stage ]]; then
        (( (state[mode] & 8#777) == 8#600 )) || return 1
      fi
      ;;
    *) return 1 ;;
  esac
  REPLY="${state[device]}:${state[inode]}:${state[mode]}:${state[uid]}"
  [[ "$kind" == file || "$kind" == stage ]] && REPLY+=":${state[nlink]}"
  reply=("${state[size]}" "${state[mtime]}" "${state[ctime]}")
}

# The coordinator owns only normalization and a current-shell warning latch.
# Private persistence runs with owned options and never changes command status.
_log_telemetry() {
  local REPLY="" label=""
  _zdx_telemetry_label "${1-}"
  label="$REPLY"
  if _zdx_telemetry_write "$label" "${2-}" "${3-}" 2>/dev/null; then
    return 0
  fi
  if [[ "${_ZDX_TELEMETRY_WARNED:-0}" != 1 ]]; then
    typeset -g _ZDX_TELEMETRY_WARNED=1
    typeset -g +x _ZDX_TELEMETRY_WARNED
    _zdx_ui_say warn "Telemetry could not be written; check its private state and lock."
  fi
  return 1
}

_zdx_telemetry_write() {
  emulate -L zsh
  unsetopt force_float
  setopt pipe_fail
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=() reply=()
  local label="${1-}" elapsed="${2-}" exit_code="${3-}"
  local literal_dir="$HOME/.config/zdx" log_dir="" log_file="" lock_dir=""
  local max_records="${ZDX_TELEMETRY_MAX_RECORDS:-1000}"
  local max_bytes="${ZDX_TELEMETRY_MAX_BYTES:-5242880}"
  local suite="" command_name=""
  local REPLY="" timestamp="" elapsed_ms=""
  _zdx_telemetry_label "$label"
  label="$REPLY"
  suite="${label%%:*}" command_name="${label#*:}"

  [[ "$max_records" =~ '^[0-9]+$' && "$max_records" != 0[0-9]* \
    && ${#max_records} -le 7 ]] \
    && (( max_records > 0 && max_records <= 1000000 )) || return 1
  [[ "$max_bytes" =~ '^[0-9]+$' && "$max_bytes" != 0[0-9]* \
    && ${#max_bytes} -le 9 ]] \
    && (( max_bytes > 0 && max_bytes <= 134217728 )) || return 1
  [[ "$elapsed" =~ '^[0-9]{1,8}([.][0-9]{1,9})?$' \
    && "$elapsed" != 0[0-9]* ]] || return 1
  [[ "$exit_code" =~ '^[0-9]+$' && "$exit_code" != 0[0-9]* \
    && ${#exit_code} -le 3 ]] && (( exit_code <= 255 )) || return 1
  LC_ALL=C builtin printf -v elapsed_ms '%.0f' "$(( elapsed * 1000 ))"
  [[ "$elapsed_ms" =~ '^[0-9]+$' && ${#elapsed_ms} -le 11 ]] \
    && (( elapsed_ms <= 31536000000 )) || return 1
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  if zmodload zsh/datetime 2>/dev/null; then
    timestamp=$(TZ=UTC builtin strftime '%Y-%m-%dT%H:%M:%SZ' "$EPOCHSECONDS") \
      || return 1
  else
    local date_program=""
    date_program=$(whence -p -- date 2>/dev/null) || return 1
    [[ "$date_program" == /* && -f "$date_program" && -x "$date_program" ]] \
      || return 1
    timestamp=$(_zdx_run_with_timeout 3 "$date_program" -u +'%Y-%m-%dT%H:%M:%SZ' \
      </dev/null 2>/dev/null) || return 1
  fi
  [[ "$timestamp" =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' ]] \
    || return 1

  local previous_umask="$(builtin umask)"
  local directory_id="" directory_location="" lock_id="" existing_id=""
  local telemetry_tmp="" telemetry_trim="" temporary_id="" trim_id="" published_id=""
  local existing_stamp="" current_stamp="" final_newline_count=""
  local -i write_rc=0 existing_bytes=0 pending_bytes=0
  {
    builtin umask 077
    _zdx_telemetry_dir_safe "$literal_dir" || return 1
    log_dir="$REPLY"
    log_file="$log_dir/telemetry.json"
    lock_dir="$log_dir/.telemetry.lock"
    command mkdir -p -- "$log_dir" 2>/dev/null || return 1
    _zdx_telemetry_dir_safe "$literal_dir" \
      && [[ "$REPLY" == "$log_dir" ]] || return 1
    _zdx_telemetry_snapshot "$log_dir" directory || return 1
    directory_location="${REPLY%:*:*}"
    command chmod -- 700 "$log_dir" 2>/dev/null || return 1
    _zdx_telemetry_snapshot "$log_dir" private-directory \
      && [[ "${REPLY%:*:*}" == "$directory_location" ]] || return 1
    directory_id="$REPLY"

    command mkdir -- "$lock_dir" 2>/dev/null || return 1
    _zdx_telemetry_snapshot "$lock_dir" private-directory || return 1
    lock_id="$REPLY"

    if [[ -e "$log_file" || -L "$log_file" ]]; then
      _zdx_telemetry_snapshot "$log_file" file || return 1
      existing_id="$REPLY"
      existing_stamp="$REPLY:${(j: :)reply}"
      existing_bytes="${reply[1]}"
      (( existing_bytes <= max_bytes )) || return 1
    fi

    telemetry_tmp=$(command mktemp "$log_dir/.telemetry.XXXXXX") || return 1
    [[ "${telemetry_tmp:h}" == "$log_dir" \
      && "${telemetry_tmp:t}" == .telemetry.?????? ]] || return 1
    _zdx_telemetry_snapshot "$telemetry_tmp" stage \
      && (( reply[1] == 0 )) || return 1
    temporary_id="$REPLY"
    command chmod -- 600 "$telemetry_tmp" 2>/dev/null || return 1
    _zdx_telemetry_snapshot "$telemetry_tmp" stage \
      && [[ "$REPLY" == "$temporary_id" ]] || return 1

    if (( existing_bytes > 0 && max_records > 1 )); then
      _zdx_telemetry_snapshot "$log_file" file || return 1
      current_stamp="$REPLY:${(j: :)reply}"
      [[ "$current_stamp" == "$existing_stamp" ]] || return 1
      final_newline_count=$(
        command tail -c 1 "$log_file" 2>/dev/null | command wc -l
      ) || return 1
      final_newline_count="${final_newline_count//[[:space:]]/}"
      _zdx_telemetry_snapshot "$log_file" file || return 1
      current_stamp="$REPLY:${(j: :)reply}"
      [[ "$current_stamp" == "$existing_stamp" ]] || return 1
      _zdx_telemetry_snapshot "$telemetry_tmp" stage \
        && [[ "$REPLY" == "$temporary_id" ]] || return 1
      if [[ "$final_newline_count" == 1 ]]; then
        command tail -n "$(( max_records - 1 ))" "$log_file" \
          >| "$telemetry_tmp" 2>/dev/null || return 1
      else
        command sed '$d' "$log_file" 2>/dev/null \
          | command tail -n "$(( max_records - 1 ))" \
            >| "$telemetry_tmp" 2>/dev/null || return 1
      fi
    fi
    _zdx_telemetry_snapshot "$telemetry_tmp" stage \
      && [[ "$REPLY" == "$temporary_id" ]] || return 1
    builtin printf '{"suite": "%s", "command": "%s", "duration_ms": %d, "exit_code": %d, "timestamp": "%s"}\n' \
      "$suite" "$command_name" "$elapsed_ms" "$exit_code" "$timestamp" \
      >> "$telemetry_tmp" || return 1
    _zdx_telemetry_snapshot "$telemetry_tmp" stage \
      && [[ "$REPLY" == "$temporary_id" ]] || return 1
    pending_bytes="${reply[1]}"
    if (( pending_bytes > max_bytes )); then
      telemetry_trim=$(command mktemp "$log_dir/.telemetry-trim.XXXXXX") || return 1
      [[ "${telemetry_trim:h}" == "$log_dir" \
        && "${telemetry_trim:t}" == .telemetry-trim.?????? ]] || return 1
      _zdx_telemetry_snapshot "$telemetry_trim" stage \
        && (( reply[1] == 0 )) || return 1
      trim_id="$REPLY"
      command chmod -- 600 "$telemetry_trim" 2>/dev/null || return 1
      _zdx_telemetry_snapshot "$telemetry_trim" stage \
        && [[ "$REPLY" == "$trim_id" ]] || return 1
      _zdx_telemetry_snapshot "$telemetry_tmp" stage \
        && [[ "$REPLY" == "$temporary_id" ]] || return 1
      command tail -c "$(( max_bytes + 1 ))" "$telemetry_tmp" 2>/dev/null \
        | command sed '1d' >| "$telemetry_trim" || return 1
      _zdx_telemetry_snapshot "$telemetry_trim" stage \
        && [[ "$REPLY" == "$trim_id" ]] || return 1
      pending_bytes="${reply[1]}"
      (( pending_bytes > 0 && pending_bytes <= max_bytes )) || return 1
      _zdx_telemetry_snapshot "$telemetry_tmp" stage \
        && [[ "$REPLY" == "$temporary_id" ]] || return 1
      command rm -f -- "$telemetry_tmp" 2>/dev/null || return 1
      telemetry_tmp="$telemetry_trim"
      temporary_id="$trim_id"
      telemetry_trim="" trim_id=""
    fi

    # The System clearer uses this same mkdir lock. Revalidate state before
    # replacing a name; final same-EUID path-operation races remain possible.
    _zdx_telemetry_dir_safe "$literal_dir" \
      && [[ "$REPLY" == "$log_dir" ]] || return 1
    _zdx_telemetry_snapshot "$log_dir" private-directory \
      && [[ "$REPLY" == "$directory_id" ]] || return 1
    _zdx_telemetry_snapshot "$lock_dir" private-directory \
      && [[ "$REPLY" == "$lock_id" ]] || return 1
    if [[ -n "$existing_id" ]]; then
      _zdx_telemetry_snapshot "$log_file" file || return 1
      current_stamp="$REPLY:${(j: :)reply}"
      [[ "$current_stamp" == "$existing_stamp" ]] || return 1
    else
      [[ ! -e "$log_file" && ! -L "$log_file" ]] || return 1
    fi
    _zdx_telemetry_snapshot "$telemetry_tmp" stage \
      && [[ "$REPLY" == "$temporary_id" ]] || return 1
    published_id="$temporary_id"
    command mv -f -- "$telemetry_tmp" "$log_file" 2>/dev/null || return 1
    telemetry_tmp="" temporary_id=""
    _zdx_telemetry_snapshot "$log_file" stage \
      && [[ "$REPLY" == "$published_id" ]] || return 1
  } always {
    write_rc=$?
    if [[ -n "$directory_id" ]] \
      && _zdx_telemetry_dir_safe "$literal_dir" \
      && [[ "$REPLY" == "$log_dir" ]] \
      && _zdx_telemetry_snapshot "$log_dir" private-directory \
      && [[ "$REPLY" == "$directory_id" ]]; then
      if [[ -n "$telemetry_tmp" && -n "$temporary_id" ]] \
        && _zdx_telemetry_snapshot "$telemetry_tmp" stage \
        && [[ "$REPLY" == "$temporary_id" ]]; then
        command rm -f -- "$telemetry_tmp" 2>/dev/null || write_rc=1
      fi
      if [[ -n "$telemetry_trim" && -n "$trim_id" ]] \
        && _zdx_telemetry_snapshot "$telemetry_trim" stage \
        && [[ "$REPLY" == "$trim_id" ]]; then
        command rm -f -- "$telemetry_trim" 2>/dev/null || write_rc=1
      fi
      if [[ -n "$lock_id" ]] \
        && _zdx_telemetry_snapshot "$lock_dir" private-directory \
        && [[ "$REPLY" == "$lock_id" ]]; then
        command rmdir -- "$lock_dir" 2>/dev/null || write_rc=1
      fi
    fi
    builtin umask "$previous_umask"
  }
  return "$write_rc"
}

_zdx_timed_mark_partial() {
  (( ${+_ZDX_TIMED_OUTCOME} )) || return 1
  _ZDX_TIMED_OUTCOME="partial"
}

_timed() {
  local label="$1"
  shift
  # A completed owned scope keeps REPLY and regex locals away from the
  # arbitrary callback. The callback still sees the caller's option state.
  () {
    local REPLY=""
    _zdx_telemetry_label "$label"
    label="$REPLY"
  }
  local _ZDX_TIMED_OUTCOME=""
  # Nested timers keep writing telemetry, but only the outermost timer outside
  # an aggregate step prints: step result lines already carry their durations.
  local -i _ZDX_TIMED_DEPTH=$(( ${_ZDX_TIMED_DEPTH:-0} + 1 ))

  local start_time="${EPOCHREALTIME:-}"
  if [[ -z "$start_time" ]]; then
    start_time=$(date +%s)
  fi

  "$@"
  local exit_code=$?

  local end_time="${EPOCHREALTIME:-}"
  if [[ -z "$end_time" ]]; then
    end_time=$(date +%s)
  fi

  local elapsed
  elapsed=$(( end_time - start_time ))
  (( elapsed >= 0 )) || elapsed=0

  # User code may assign a common dynamically scoped name such as label.
  # Normalize again before any display or persistence, preserving its REPLY.
  () {
    local REPLY=""
    _zdx_telemetry_label "$label"
    label="$REPLY"
  }

  if (( _ZDX_TIMED_DEPTH == 1 )) && ! _zdx_step_active \
    && (( ${_ZDX_DELEGATION_DEPTH:-0} <= 0 )); then
    local REPLY="" duration=""
    if _zdx_format_duration "$elapsed"; then
      duration="$REPLY"
    else
      LC_ALL=C printf -v duration '%.1fs' "$elapsed"
    fi

    # Print a status-aware timing message in dim gray.
    local timing_message
    if (( exit_code == 0 )); then
      timing_message="${(V)label} completed in ${duration}"
    elif [[ "$_ZDX_TIMED_OUTCOME" == "partial" ]]; then
      timing_message="${(V)label} completed with partial failures in ${duration} (status $exit_code)"
    else
      timing_message="${(V)label} failed after ${duration} (status $exit_code)"
    fi

    if _zdx_ui_color_enabled; then
      printf '\033[0;90m  %s\033[0m\n' "$timing_message" >&2
    else
      printf '  %s\n' "$timing_message" >&2
    fi
  fi

  # Log to telemetry if the user has opted in. sys-telemetry reads, previews
  # and clears the log, so it adds no record of its own.
  if [[ "$label" != sys:sys-telemetry \
    && ( "${ZDX_TELEMETRY:-}" == "1" || "${ZDX_TELEMETRY:-}" == "true" ) ]]; then
    local telemetry_elapsed
    # The record grammar requires a dot; LC_NUMERIC could produce a comma.
    LC_ALL=C printf -v telemetry_elapsed '%.9f' "$elapsed"
    if ! _log_telemetry "$label" "$telemetry_elapsed" "$exit_code"; then
      : # Persistence failure must not replace the wrapped status under ERR_EXIT.
    fi
  fi

  return $exit_code
}

# --- Safe User Overrides Loader ----------------------------------------------
# Safely sources user-defined overrides that take precedence over core functions

# Functions that overrides.zsh defined or replaced, by name, with their text.
# The lazy dispatcher puts them back after it loads a suite, so an override
# keeps winning over the suite's own definition in a lazy shell as in an eager
# one.
typeset -gA _ZDX_OVERRIDE_FUNCTIONS
typeset -gA _zdx_overrides_before
_zdx_overrides_before=()

# Private: copies a function as parsed. Parsing its text again would expand the
# aliases set since then and fails on a quote written under RC_QUOTES. Without
# an active emulation, Zsh 5.9 crashes on a function defined by `emulate -c`.
_zdx_function_copy() {
  emulate zsh -c 'builtin functions -c -- "$1" "$2"'
}

# Private: keeps the definition of SOURCE, by default the function itself, as
# the override NAME. An autoload stub is complete as text, and copying it would
# load its file. Usage: _zdx_override_keep NAME [SOURCE]
_zdx_override_keep() {
  emulate -L zsh
  local source_name="${2:-$1}"
  _ZDX_OVERRIDE_FUNCTIONS[$1]="${functions[$source_name]}"
  [[ "${functions[$source_name]}" == 'builtin autoload -X'* ]] \
    || _zdx_function_copy "$source_name" "_zdx_override:$1"
}

# Private: records every function that differs from the snapshot taken just
# before overrides.zsh was sourced.
_zdx_overrides_record() {
  emulate -L zsh
  local function_name=""
  for function_name in "${(@k)functions}"; do
    (( ${+_zdx_overrides_before[$function_name]} )) \
      && [[ "${functions[$function_name]}" \
        == "${_zdx_overrides_before[$function_name]}" ]] && continue
    _zdx_override_keep "$function_name"
  done
  _zdx_overrides_before=()
}

# Private: puts back the overrides that a load replaced.
_zdx_overrides_reapply() {
  emulate -L zsh
  unsetopt aliases
  local function_name="" definition=""
  for function_name definition in "${(@kv)_ZDX_OVERRIDE_FUNCTIONS}"; do
    [[ "${functions[$function_name]-}" != "$definition" ]] || continue
    if (( ${+functions[_zdx_override:$function_name]} )); then
      _zdx_function_copy "_zdx_override:$function_name" "$function_name"
    else
      functions[$function_name]="$definition"
    fi
  done
}

if [[ -e "$HOME/.config/zdx/overrides.zsh" || -L "$HOME/.config/zdx/overrides.zsh" ]] \
  && ! _zdx_trusted_source_file "$HOME/.config/zdx/overrides.zsh"; then
  _zdx_refuse_user_file "user overrides" "$HOME/.config/zdx/overrides.zsh"
elif [[ -f "$HOME/.config/zdx/overrides.zsh" && -r "$HOME/.config/zdx/overrides.zsh" ]]; then
  # The startup file's array options must not shape this snapshot.
  () { emulate -L zsh; _zdx_overrides_before=("${(@kv)functions}") }
  typeset -i _zdx_overrides_rc=0
  {
    builtin source "$HOME/.config/zdx/overrides.zsh" || _zdx_overrides_rc=$?
  } always {
    _zdx_overrides_record
  }
  if (( _zdx_overrides_rc != 0 )); then
    print -u2 -r -- "zdx: failed to load user overrides"
  fi
  unset _zdx_overrides_rc
fi

typeset -g _ZDX_FUNCTIONS_SOURCED=1
typeset -g +x _ZDX_FUNCTIONS_SOURCED _ZDX_OVERRIDE_FUNCTIONS
unset _zdx_overrides_before
