#!/usr/bin/env zsh
# =============================================================================
# zdx: Oh My Zsh custom plugin wrapper
# =============================================================================
#
# Loaded by Oh My Zsh. Sources the core and registers the three completions.
# Safe to re-source after a failed registration.
#

if [[ -n "${_ZDX_PLUGIN_SOURCED:-}" ]] \
  && (( ${+functions[zdx]} && ${+functions[zdx-menu]} \
    && ${+functions[sys-menu]} && ${+functions[dev-menu]} )); then
  return 0 2>/dev/null || exit 0
fi

unset _ZDX_PLUGIN_SOURCED
typeset _zdx_plugin_dir="${${(%):-%x}:A:h}"

typeset -i _zdx_plugin_source_rc=0
() {
  emulate -L zsh
  local core="$_zdx_plugin_dir/functions.zsh" candidate=""
  for candidate in "$core" "$core.zwc"; do
    [[ "$candidate" == "$core" || -e "$candidate" || -L "$candidate" ]] || continue
    [[ -f "$candidate" && -r "$candidate" && ! -L "$candidate" \
      && "${candidate:A}" == "$candidate" ]] || return 1
  done
} || _zdx_plugin_source_rc=1
if (( _zdx_plugin_source_rc == 0 )); then
  builtin source "$_zdx_plugin_dir/functions.zsh" || _zdx_plugin_source_rc=$?
fi
if (( _zdx_plugin_source_rc != 0 )); then
  print -u2 -r -- "zdx-suite.plugin.zsh: failed to load functions.zsh"
  {
    return $_zdx_plugin_source_rc 2>/dev/null || exit $_zdx_plugin_source_rc
  } always {
    unset _zdx_plugin_dir _zdx_plugin_source_rc
  }
fi

if (( ! ${+functions[zdx]} || ! ${+functions[zdx-menu]} \
  || ! ${+functions[sys-menu]} || ! ${+functions[dev-menu]} )); then
  print -u2 -r -- "zdx-suite.plugin.zsh: functions.zsh loaded incompletely"
  # Without its commands the core has not loaded; let a retry source it again.
  unset _zdx_plugin_dir _zdx_plugin_source_rc _ZDX_FUNCTIONS_SOURCED
  return 1
fi

# Oh My Zsh initializes completion before it sources plugin entrypoints. Add
# the directory for direct/manual loaders, then explicitly load and bind each
# owned declaration when compdef is already available.
() {
  emulate -L zsh
  unsetopt aliases
  typeset _zdx_completion_dir="$_zdx_plugin_dir/completions"
  typeset -A _zdx_completion_dir_state=()
  if ! zmodload -F zsh/stat b:zstat 2>/dev/null \
    || ! zstat -LH _zdx_completion_dir_state \
      -- "$_zdx_completion_dir" 2>/dev/null; then
    print -u2 -r -- \
      "zdx-suite.plugin.zsh: could not inspect the completions directory"
    unset _zdx_plugin_dir _zdx_plugin_source_rc _zdx_completion_dir
    unset _zdx_completion_dir_state
    return 1 2>/dev/null || exit 1
  fi
  if [[ ! -d "$_zdx_completion_dir" || -L "$_zdx_completion_dir" \
    || ! -O "$_zdx_completion_dir" \
    || "${_zdx_completion_dir:A}" != "$_zdx_completion_dir" ]] \
    || (( (_zdx_completion_dir_state[mode] & 8#170000) != 8#040000 \
      || _zdx_completion_dir_state[uid] != EUID )) \
    || ! _zdx_owner_only_write "${_zdx_completion_dir_state[uid]}" \
      "${_zdx_completion_dir_state[gid]}" \
      "${_zdx_completion_dir_state[mode]}"; then
    print -u2 -r -- \
      "zdx-suite.plugin.zsh: refusing an unsafe completions directory: ${(V)_zdx_completion_dir} must be a directory of yours that no other user can write. To restrict the checkout: chmod -R -- go-w ${(V)${(q-)_zdx_plugin_dir}}"
    unset _zdx_plugin_dir _zdx_plugin_source_rc _zdx_completion_dir
    unset _zdx_completion_dir_state
    return 1 2>/dev/null || exit 1
  fi
  unset _zdx_completion_dir_state
  if (( ${fpath[(Ie)$_zdx_completion_dir]} == 0 )); then
    fpath=("$_zdx_completion_dir" "${fpath[@]}")
  fi

  _zdx_register_completion_file() {
    emulate -L zsh
    # The completion text is parsed below; no user alias may change it.
    unsetopt aliases
    local MATCH="" MBEGIN=0 MEND=0
    local -a match=() mbegin=() mend=()
    local completion_file="$1"
    local completion_name="${completion_file:t}"
    local -A completion_state=()
    # Names are ASCII; Turkish collation leaves i outside [a-z].
    () { local LC_ALL=C; [[ "$completion_name" =~ '^_[a-z][a-z0-9-]*$' ]] } \
      || return 1
    [[ -f "$completion_file" && ! -L "$completion_file" \
      && -O "$completion_file" && -r "$completion_file" \
      && "${completion_file:A}" == "$completion_file" \
      && "${completion_file:A:h}" == "$_zdx_completion_dir" ]] \
      && zstat -LH completion_state -- "$completion_file" 2>/dev/null \
      && (( (completion_state[mode] & 8#170000) == 8#100000 \
        && completion_state[uid] == EUID \
        && completion_state[nlink] == 1 \
        && completion_state[size] >= 1 \
        && completion_state[size] <= 1024 * 1024 )) \
      && _zdx_owner_only_write "${completion_state[uid]}" \
        "${completion_state[gid]}" "${completion_state[mode]}" || return 1

    local declaration=""
    IFS= read -r declaration < "$completion_file" || return 1
    [[ "$declaration" == '#compdef '* \
      && "$declaration" != *[[:cntrl:]]* ]] || return 1
    local -a completion_commands=(
      "${(@s: :)${declaration#\#compdef }}"
    )
    (( ${#completion_commands[@]} > 0 )) || return 1
    local completion_command=""
    () {
      local LC_ALL=C
      for completion_command in "${completion_commands[@]}"; do
        [[ "$completion_command" =~ '^[a-z][a-z0-9-]*$' ]] || return 1
      done
    } || return 1

    # Bind this verified text even if fpath already contains another copy,
    # a compiled digest, or a function from a previous partial registration.
    functions[$completion_name]="$(<"$completion_file")" || return 1
    compdef "$completion_name" "${completion_commands[@]}"
  }

  if (( ${+functions[compdef]} )); then
    typeset _zdx_completion_file=""
    for _zdx_completion_file in "$_zdx_completion_dir"/_{dev,sys,zdx}-menu; do
      _zdx_register_completion_file "$_zdx_completion_file" || {
        _zdx_plugin_source_rc=$?
        print -u2 -r -- \
          "zdx-suite.plugin.zsh: failed to register ${_zdx_completion_file:t}"
        break
      }
    done
    unset _zdx_completion_file
    if (( _zdx_plugin_source_rc != 0 )); then
      unset -f _zdx_register_completion_file
      unset _zdx_plugin_dir _zdx_plugin_source_rc _zdx_completion_dir
      return 1 2>/dev/null || exit 1
    fi
  fi
  unset -f _zdx_register_completion_file
  return 0
}
_zdx_plugin_source_rc=$?
(( _zdx_plugin_source_rc == 0 )) || {
  unset _zdx_plugin_dir _zdx_plugin_source_rc _zdx_completion_dir
  return 1 2>/dev/null || exit 1
}

unset _zdx_plugin_dir _zdx_plugin_source_rc _zdx_completion_dir
typeset -g _ZDX_PLUGIN_SOURCED=1
typeset -g +x _ZDX_PLUGIN_SOURCED
