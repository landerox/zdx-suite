#!/usr/bin/env zsh
# =============================================================================
# Primitive sync: copies canonical core primitives into their standalone owners
# =============================================================================
#
# functions.zsh owns one canonical copy of each shared primitive between
# `# >>> zdx-primitive NAME` and `# <<< zdx-primitive NAME` markers. Standalone
# owners keep generated copies between the same markers, renamed to their
# prefixes, so they still work when sourced without the core. Their wrappers
# call the core copy when it is loaded. The two generators share the
# snapshot and publication helpers in command-surface.zsh.
#
# Usage: zsh -f scripts/sync-primitives.zsh [--check]
#   --check  report generated copies that differ and exit 1; change nothing
#

emulate -L zsh
setopt err_return no_unset pipe_fail

typeset root="${0:A:h:h}"
typeset mode=write
if (( $# == 1 )) && [[ "$1" == --check ]]; then
  mode=check
elif (( $# )); then
  print -u2 -r -- "Usage: zsh -f scripts/sync-primitives.zsh [--check]"
  exit 2
fi

builtin source "$root/scripts/command-surface.zsh" || exit 1
_zs_tool=sync-primitives
_zs_root="$root"
zmodload -F zsh/stat b:zstat || exit 1

# Each primitive: its canonical function and the files that keep a copy, as
# file:prefix pairs; the copy is named <prefix><canonical without _zdx>. The
# launcher keeps the canonical name, because it defines a copy only without the
# core.
typeset -a primitives=(
  owner-only-write picker-capture confirm-prompt catch-interrupt pipe-producer
  probe-resolve
)
typeset -A canonical_functions=(
  owner-only-write _zdx_owner_only_write
  picker-capture _zdx_picker_capture
  confirm-prompt _zdx_confirm_prompt
  catch-interrupt _zdx_catch_interrupt
  pipe-producer _zdx_pipe_producer
  probe-resolve _zdx_probe_resolve
)
typeset -A primitive_targets=(
  owner-only-write "functions/sys-common.zsh:_sys functions/dev-common.zsh:_dev functions/zdx-common.zsh:_zdx agent-tools/hooks/checks.zsh:_zdx_agent"
  picker-capture "functions/sys-common.zsh:_sys functions/dev-common.zsh:_dev functions/zdx-common.zsh:_zdx_menu"
  confirm-prompt "functions/sys-common.zsh:_sys functions/dev-common.zsh:_dev"
  catch-interrupt "functions/sys-common.zsh:_sys functions/dev-common.zsh:_dev"
  pipe-producer "functions/sys-common.zsh:_sys functions/dev-common.zsh:_dev"
  probe-resolve "functions/zdx-common.zsh:_zdx"
)

# REPLY: one complete, non-overlapping block including both markers.
_zdx_sync_extract() {
  local file="$1" primitive="$2" line="" inside=0 found=0
  local -a block=()
  for line in "${(@f)_ZS_ORIG[$file]}"; do
    if [[ "$line" == "# >>> zdx-primitive $primitive" ]]; then
      (( ! inside && ! found )) || return 1
      inside=1
      found=1
    elif [[ "$line" == "# <<< zdx-primitive $primitive" ]]; then
      (( inside )) || return 1
      block+=("$line")
      inside=0
    elif (( inside )) && [[ "$line" == '# >>> zdx-primitive '* || "$line" == '# <<< zdx-primitive '* ]]; then
      return 1
    fi
    (( inside )) && block+=("$line")
  done
  (( found && ! inside )) || return 1
  REPLY="${(F)block}"
}

typeset -a updates=()
typeset primitive="" canonical="" target_file="" target_prefix=""
typeset expected="" current="" target="" content="" name="" copy=""
_zdx_surface_original functions.zsh || exit 1
for primitive in "${primitives[@]}"; do
  _zdx_sync_extract functions.zsh "$primitive" || {
    _zdx_surface_error "functions.zsh has no complete $primitive block."
    exit 1
  }
  canonical="$REPLY"
  name="${canonical_functions[$primitive]}"
  if [[ "$canonical" != *$'\n'"${name}() {"$'\n'* ]]; then
    _zdx_surface_error "functions.zsh has no $name definition in its $primitive block."
    exit 1
  fi
  for target in ${=primitive_targets[$primitive]}; do
    target_file="${target%%:*}"
    target_prefix="${target#*:}"
    _zdx_surface_original "$target_file" || exit 1
    _zdx_sync_extract "$target_file" "$primitive" || {
      _zdx_surface_error "$target_file has no complete $primitive block."
      exit 1
    }
    current="$REPLY"
    copy="${target_prefix}${name#_zdx}"
    if [[ "$current" != *$'\n'"${copy}() {"$'\n'* ]]; then
      _zdx_surface_error "$target_file has no $copy definition in its $primitive block."
      exit 1
    fi
    expected="${canonical//$name/$copy}"
    [[ "$current" == "$expected" ]] && continue
    # Two blocks can share one target. Plan both before replacing it once.
    content="${_ZS_NEW[$target_file]-${_ZS_ORIG[$target_file]}}"
    _ZS_NEW[$target_file]="${content/"$current"/$expected}"
    updates+=("sync-primitives: updated $primitive in $target_file")
    if [[ "$mode" == check ]]; then
      _zdx_surface_error "$target_file differs from the canonical $primitive."
    fi
  done
done

(( ${#updates} )) || exit 0
[[ "$mode" == write ]] || exit 1
_zdx_surface_validate || exit 1
_zdx_surface_write || exit 1
print -rl -- "${updates[@]}"
exit 0
