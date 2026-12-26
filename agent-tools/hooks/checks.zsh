#!/usr/bin/env zsh
# =============================================================================
# ZDX Agent Checks: focused validation and content-bound quality-gate evidence
# =============================================================================
#
# Loaded by the development-only agent hook dispatcher and check wrapper.
# Safe to re-source; defines private helpers only and never loads user config.
#
if [[ -n "${_ZDX_AGENT_CHECKS_SOURCED:-}" ]] \
  && (( ${+functions[_zdx_agent_gate_current]} )); then
  typeset -g +x _ZDX_AGENT_CHECKS_SOURCED
  return 0 2>/dev/null || exit 0
fi

# >>> zdx-primitive owner-only-write
# Private: true when only its owner and root can write an object with this
# owner, group and mode. Group write access passes only on an object of the
# current user, and only for a group that lets no other account in:
# - Linux: the current user is its only member. Debian, Ubuntu and Fedora give
#   every user such a group and the umask 002, so new files are group-writable.
#   /etc/passwd and /etc/group must name both, which excludes network accounts.
# - macOS: admin (80), the group of Homebrew's directories. Its members can
#   already become root.
# Access control lists are not read. Usage: _zdx_agent_owner_only_write UID GID MODE
_zdx_agent_owner_only_write() {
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

# Same resolver as the core; kept local to avoid sourcing executable user config.
_zdx_agent_resolve_trusted_dir() {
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
        && _zdx_agent_owner_only_write "${parent_state[uid]}" \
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

# Validate canonical directories through root, allowing a root-owned sticky /tmp.
_zdx_agent_directory_safe() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local directory="$1"
  local -A metadata=() root_metadata=()
  [[ "$directory" == "${directory:A}" ]] || return 1
  zstat -LH root_metadata -- / 2>/dev/null || return 1
  while true; do
    metadata=()
    [[ -d "$directory" && ! -L "$directory" ]] \
      && zstat -LH metadata -- "$directory" 2>/dev/null || return 1
    (( metadata[uid] == EUID || metadata[uid] == root_metadata[uid] )) || return 1
    _zdx_agent_owner_only_write "${metadata[uid]}" "${metadata[gid]}" \
      "${metadata[mode]}" \
      || (( metadata[uid] == root_metadata[uid] \
        && (metadata[mode] & 8#1002) == 8#1002 )) || return 1
    [[ "$directory" == / ]] && break
    directory="${directory:h}"
  done
}

# REPLY: the private, owned state directory. State is ignored development data.
_zdx_agent_state_dir() {
  emulate -L zsh
  local root="${1-}" directory=""
  _zdx_agent_resolve_trusted_dir "$root" || return 1
  root="$REPLY"
  _zdx_agent_directory_safe "$root" || return 1
  local -A metadata=()
  for directory in "$root/.tmp" "$root/.tmp/agent-tools"; do
    [[ ! -L "$directory" ]] || return 1
    if [[ ! -e "$directory" ]]; then
      # Another client can initialize the same private state concurrently.
      command mkdir -m 700 -- "$directory" 2>/dev/null || [[ -d "$directory" ]] || return 1
    fi
    _zdx_agent_directory_safe "$directory" || return 1
    metadata=()
    zstat -LH metadata -- "$directory" 2>/dev/null || return 1
    (( metadata[uid] == EUID )) || return 1
    if [[ "$directory" == */agent-tools ]]; then
      (( (metadata[mode] & 8#77) == 0 )) || return 1
    fi
  done
  REPLY="$directory"
}

# Existing evidence must be an owned, single-link private regular file.
_zdx_agent_state_file_safe() {
  emulate -L zsh
  zmodload -F zsh/stat b:zstat 2>/dev/null || return 1
  local -A metadata=()
  [[ -f "$1" && ! -L "$1" ]] \
    && zstat -LH metadata -- "$1" 2>/dev/null || return 1
  (( metadata[uid] == EUID && metadata[nlink] == 1 \
    && (metadata[mode] & 8#77) == 0 && metadata[size] <= 4096 ))
}

# Read the named checkout even when a hook or worktree exported Git overrides.
# These queries never need a credential helper, fsmonitor, external diff or lock.
_zdx_agent_git() (
  emulate -L zsh
  local variable=""
  for variable in "${(@k)parameters}"; do
    [[ "$variable" == GIT_* ]] || continue
    unset "$variable" 2>/dev/null || return 1
  done
  GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_OPTIONAL_LOCKS=0 \
    command git -c core.fsmonitor=false -C "$@"
)

# reply: tracked and nonignored untracked files, plus local agent configuration.
# Git paths stay NUL-delimited and never become shell program text.
_zdx_agent_inventory() {
  emulate -L zsh
  local root="$1" inventory="" file=""
  inventory=$(_zdx_agent_git "$root" ls-files -z --cached --others --exclude-standard --) \
    || return 1
  reply=("${(@0)inventory}")
  local -a local_files=(
    "$root"/.claude/agents/*.md(N)
    "$root"/.claude/hooks/*.zsh(N)
    "$root"/.claude/settings.local.json(N)
  )
  for file in "${local_files[@]}"; do
    reply+=("${file#$root/}")
  done
  reply=("${(@ou)reply}")
}

# REPLY: a Git object digest of path/type/mode/content, without writing objects.
# The digest detects stale checks; it is not an authenticity attestation.
_zdx_agent_fingerprint() {
  emulate -L zsh
  setopt local_options pipe_fail
  local root="${1-}" file="" full="" result=""
  local LC_ALL=C
  local -a reply=() files=() regular=() batch=()
  local -i bytes=0
  local -A metadata=()
  _zdx_agent_resolve_trusted_dir "$root" || return 1
  root="$REPLY"
  _zdx_agent_inventory "$root" || return 1
  files=("${reply[@]}")
  result=$(
    {
      printf 'zdx.agent-fingerprint.v2\0'
      for file in "${files[@]}"; do
        [[ -n "$file" && "$file" != /* && "$file" != ../* \
          && "$file" != .git/* && "$file" != .tmp/* ]] || continue
        full="$root/$file"
        [[ "${full:h}" == "${full:h:A}" ]] || return 1
        printf '%s\0' "$file"
        if [[ ! -e "$full" && ! -L "$full" ]]; then
          printf 'missing\0'
          continue
        fi
        metadata=()
        zstat -LH metadata -- "$full" 2>/dev/null || return 1
        printf '%s\0' "${metadata[mode]}"
        if [[ -L "$full" ]]; then
          printf 'link\0%s\0' "${metadata[link]}"
        elif [[ -f "$full" ]]; then
          printf 'file\0'
          regular+=("$full")
        else
          return 1
        fi
      done
      # A separate ordered stream of file digests keeps the result independent
      # of batch boundaries. Bound argv even for long or unusual pathnames.
      printf '\0contents\0'
      for full in "${regular[@]}"; do
        [[ -f "$full" && ! -L "$full" && "${full:h}" == "${full:h:A}" ]] || return 1
        batch+=("$full")
        (( bytes += ${#full} + 1 ))
        if (( bytes >= 32768 || ${#batch} >= 128 )); then
          _zdx_agent_git "$root" hash-object --no-filters -- "${batch[@]}" || return 1
          batch=()
          bytes=0
        fi
      done
      if (( ${#batch} )); then
        _zdx_agent_git "$root" hash-object --no-filters -- "${batch[@]}" || return 1
      fi
    } | _zdx_agent_git "$root" hash-object --stdin
  ) || return 1
  [[ ( ${#result} == 40 || ${#result} == 64 ) \
    && "$result" != *[^0-9a-f]* ]] || return 1
  REPLY="$result"
}

# Read-only checks selected from the current staged, unstaged and new paths.
# The dispatcher may debounce this function by the content fingerprint.
_zdx_agent_quick_check() {
  emulate -L zsh
  local root="$1" staged="" unstaged="" untracked="" file="" suite=""
  local -a files=() suites=() local_files=()
  local -i failed=0 primitives=0 all_suites=0
  _zdx_agent_resolve_trusted_dir "$root" || return 1
  root="$REPLY"
  staged=$(_zdx_agent_git "$root" diff --no-ext-diff --no-textconv --cached --name-only -z --) || return 1
  unstaged=$(_zdx_agent_git "$root" diff --no-ext-diff --no-textconv --name-only -z --) || return 1
  untracked=$(_zdx_agent_git "$root" ls-files --others --exclude-standard -z --) || return 1
  files=("${(@0)staged}" "${(@0)unstaged}" "${(@0)untracked}")
  local_files=("$root"/.claude/hooks/*.zsh(N))
  for file in "${local_files[@]}"; do files+=("${file#$root/}"); done
  files=("${(@ou)files}")
  for file in "${files[@]}"; do
    [[ -n "$file" ]] || continue
    if [[ "$file" == *.zsh || "$file" == completions/_* ]]; then
      if [[ -L "$root/$file" || "${${:-$root/$file}:h}" != "${${:-$root/$file}:h:A}" ]]; then
        print -u2 -r -- "agent-check: refusing a linked syntax-check path: ${(V)file}"
        failed=1
        continue
      fi
      if [[ -f "$root/$file" && ! -L "$root/$file" ]]; then
        command zsh -f -n -- "$root/$file" >&2 || failed=1
      fi
    fi
    case "$file" in
      functions.zsh|functions/*-common.zsh|agent-tools/hooks/checks.zsh) primitives=1 ;;
    esac
    case "$file" in
      functions.zsh|zdx-suite.plugin.zsh|functions/zdx-*.zsh|completions/_zdx*|scripts/command-surface.zsh)
        all_suites=1 ;;
    esac
    for suite in sys dev; do
      case "$file" in
        functions/$suite/*|functions/$suite-menu.zsh|functions/$suite-common.zsh|completions/_$suite-menu|test/fixtures/$suite-public-commands.tsv|docs/$suite-menu.md)
          suites+=("$suite") ;;
      esac
    done
  done
  if (( primitives )); then
    ( builtin cd -q -- "$root" && command just primitives-check ) >&2 || failed=1
  fi
  if (( all_suites )); then
    ( builtin cd -q -- "$root" && command just surfaces ) >&2 || failed=1
  elif (( ${#suites} )); then
    suites=("${(@ou)suites}")
    ( builtin cd -q -- "$root" && command just surfaces "${suites[@]}" ) >&2 || failed=1
  fi
  return "$failed"
}

# Atomic private evidence publication. JSON contains no paths or transcripts.
_zdx_agent_gate_write() {
  emulate -L zsh
  local root="$1" fingerprint="$2" result="$3" state_dir="" temporary=""
  _zdx_agent_state_dir "$root" || return 1
  state_dir="$REPLY"
  if [[ -e "$state_dir/gate.json" || -L "$state_dir/gate.json" ]]; then
    _zdx_agent_state_file_safe "$state_dir/gate.json" || return 1
  fi
  temporary=$(command mktemp "$state_dir/.gate.XXXXXX") || return 1
  [[ "$temporary" == "$state_dir"/.gate.* \
    && "$temporary" == "${temporary:A}" ]] || return 1
  {
    _zdx_agent_state_file_safe "$temporary" || return 1
    command chmod -- 600 "$temporary" || return 1
    command jq -cn --arg fingerprint "$fingerprint" --argjson result "$result" \
      '{schema:"zdx.agent-gate.v1",fingerprint:$fingerprint,exit_status:$result}' \
      > "$temporary" || return 1
    _zdx_agent_state_dir "$root" || return 1
    [[ "$REPLY" == "$state_dir" ]] || return 1
    if [[ -e "$state_dir/gate.json" || -L "$state_dir/gate.json" ]]; then
      _zdx_agent_state_file_safe "$state_dir/gate.json" || return 1
    fi
    command mv -f -- "$temporary" "$state_dir/gate.json" || return 1
    temporary=""
  } always {
    [[ -z "$temporary" ]] || command rm -f -- "$temporary"
  }
}

# Run the existing gate once; successful evidence must describe unchanged files.
_zdx_agent_gate() {
  emulate -L zsh
  setopt localtraps
  trap 'return 130' INT
  trap 'return 143' TERM HUP
  local root="$1" before="" after="" state_dir="" marker="" key=""
  local -A pending=() metadata=()
  local -i result=1
  _zdx_agent_state_dir "$root" || return 1
  state_dir="$REPLY"
  command mkdir -m 700 -- "$state_dir/gate.lock" 2>/dev/null || {
    print -u2 -r -- 'agent-check: another quality gate is running; retry after it finishes.'
    return 1
  }
  {
    # Retire only work that was pending at the start of this validation.
    # A concurrent writer atomically replaces a marker with a new inode.
    for marker in "$state_dir"/pending(N.) "$state_dir"/pending-*(N.); do
      key="${marker:t}"
      if [[ $key != pending ]]; then
        key=${key#pending-}
        [[ ( ${#key} == 40 || ${#key} == 64 ) && $key != *[^0-9a-f]* ]] || continue
      fi
      _zdx_agent_state_file_safe "$marker" || continue
      zstat -LH metadata -- "$marker" 2>/dev/null || continue
      pending[$marker]="${metadata[device]}:${metadata[inode]}"
    done
    _zdx_agent_fingerprint "$root" || return 1
    before="$REPLY"
    _zdx_agent_gate_write "$root" "$before" -1 || return 1
    (
      local variable=""
      for variable in "${(@k)parameters}"; do
        [[ "$variable" == GIT_* ]] || continue
        unset "$variable" 2>/dev/null || return 1
      done
      builtin cd -q -- "$root" && command just check
    ) >&2
    result=$?
    _zdx_agent_fingerprint "$root" || return 1
    after="$REPLY"
    if (( result == 0 )) && [[ "$before" != "$after" ]]; then
      print -u2 -r -- 'agent-check: files changed during just check; inspect the diff and rerun just agent-check.'
      result=1
    fi
    _zdx_agent_gate_write "$root" "$after" "$result" || return 1
    if (( result == 0 )); then
      _zdx_agent_state_dir "$root" && [[ $REPLY == "$state_dir" ]] || return 1
      for marker in "${(@k)pending}"; do
        _zdx_agent_state_file_safe "$marker" || continue
        zstat -LH metadata -- "$marker" 2>/dev/null || continue
        [[ ${metadata[device]}:${metadata[inode]} == "${pending[$marker]}" ]] || continue
        command rm -f -- "$marker" || return 1
      done
    fi
    return "$result"
  } always {
    _zdx_agent_state_dir "$root" \
      && [[ "$REPLY" == "$state_dir" && ! -L "$state_dir/gate.lock" ]] \
      && command rmdir -- "$state_dir/gate.lock" 2>/dev/null
  }
}

# Success only when current content matches a successful completed gate.
_zdx_agent_gate_current() {
  emulate -L zsh
  local root="$1" state_dir="" fingerprint=""
  _zdx_agent_state_dir "$root" || return 1
  state_dir="$REPLY"
  [[ ! -e "$state_dir/gate.lock" && ! -L "$state_dir/gate.lock" ]] || return 1
  _zdx_agent_state_file_safe "$state_dir/gate.json" || return 1
  _zdx_agent_fingerprint "$root" || return 1
  fingerprint="$REPLY"
  command jq -e --arg fingerprint "$fingerprint" \
    '.schema == "zdx.agent-gate.v1" and .exit_status == 0 and .fingerprint == $fingerprint' \
    "$state_dir/gate.json" >/dev/null 2>&1
}

typeset -g _ZDX_AGENT_CHECKS_SOURCED=1
typeset -g +x _ZDX_AGENT_CHECKS_SOURCED
