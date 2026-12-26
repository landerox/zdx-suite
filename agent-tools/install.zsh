#!/usr/bin/env zsh
# =============================================================================
# Agent tooling: register repository skills and client lifecycle hooks
# =============================================================================
#
# Explicit contributor setup, separate from the ZDX product installer.
# Sourcing defines functions only. --dry-run previews; --yes applies the plan.
#

if [[ -n ${_ZDX_AGENT_INSTALL_SOURCED:-} ]] \
  && (( ${+functions[_zdx_agent_install_main]} )); then
  typeset -g +x _ZDX_AGENT_INSTALL_SOURCED
  return 0 2>/dev/null || exit 0
fi
typeset -g _ZDX_AGENT_INSTALL_ROOT=${${(%):-%x}:A:h:h}

_zdx_agent_install_dir() {
  emulate -L zsh
  local directory=$1 parent=${1:h}
  if [[ ! -e $directory && ! -L $directory ]]; then
    _zdx_agent_resolve_trusted_dir "$parent" || return 1
    [[ $REPLY == ${parent:A} ]] || return 1
    _zdx_agent_directory_safe "$REPLY" || return 1
    command mkdir -m 700 -- "$directory" || return 1
  fi
  [[ ! -L $directory && -d $directory && -O $directory ]] || return 1
  _zdx_agent_resolve_trusted_dir "$directory" || return 1
  _zdx_agent_directory_safe "$REPLY"
}

_zdx_agent_install_config() {
  emulate -L zsh
  local destination=$1 client=$2 apply=$3 dir=${1:h} stage scratch input='{}'
  local original_digest='' original_identity=''
  if [[ -e $destination || -L $destination ]]; then
    [[ ! -L $destination && -f $destination && -O $destination ]] || return 1
    local -A metadata=()
    zstat -LH metadata -- "$destination" 2>/dev/null || return 1
    (( metadata[nlink] == 1 && metadata[size] <= 1048576 )) \
      && _zdx_agent_owner_only_write "${metadata[uid]}" "${metadata[gid]}" \
        "${metadata[mode]}" || return 1
    original_identity="${metadata[device]}:${metadata[inode]}:${metadata[mode]}"
    original_digest=$(command git hash-object --no-filters -- "$destination") || return 1
    input=$(<"$destination")
  fi
  # Without slurping, jq judges only the last of several documents in a file.
  print -r -- "$input" | jq -es 'length == 1 and (.[0] | type == "object" and ((.hooks // {}) | type == "object") and
    ([((.hooks // {}) | to_entries[]) | (.value | type == "array") and
      all(.value[]; type == "object" and (.hooks | type == "array"))] | all))' >/dev/null || return 1
  print -ru2 -- "Agent setup: merge $client hooks into $destination"
  [[ $apply == yes ]] || return 0
  _zdx_agent_install_dir "$dir" || return 1
  # Publish to the verified parent by basename. If the destination becomes
  # a directory, neither ln nor mv may put a file inside that directory.
  stage=$(mktemp -d "$dir/.zdx-agent-hooks.XXXXXXXX") || return 1
  scratch="$stage/${destination:t}"
  {
    [[ -d $stage && ! -L $stage && -O $stage ]] || return 1
    : > "$scratch" || return 1
    chmod -- 600 "$scratch" || return 1
    print -r -- "$input" | jq --arg script "$_ZDX_AGENT_INSTALL_ROOT/agent-tools/hook.zsh" --arg client "$client" '
      ("zsh -f " + ($script | @sh) + " " + $client) as $command |
      .hooks = (.hooks // {}) |
      reduce ["SessionStart", "PreToolUse", "PostToolUse", "Stop"][] as $event (. ;
        .hooks[$event] = (
          ((.hooks[$event] // []) | map(
            if any(.hooks[]?; .command == $command) then
              .hooks |= map(select(.command != $command)) |
              select(.hooks | length > 0)
            else . end
          )) +
          [({hooks:[{type:"command",command:$command,timeout:60}]} +
            (if $event == "PreToolUse" or $event == "PostToolUse" then
              {matcher:"^(Bash|Edit|Write|apply_patch|mcp__.*)$"} else {} end))]
        )
      )' > "$scratch" || return 1
    # Configurations can include local permissions; never print their contents.
    [[ ! -L $destination ]] || return 1
    if [[ -n $original_digest ]]; then
      [[ -f $destination && -O $destination ]] || return 1
      metadata=()
      zstat -LH metadata -- "$destination" 2>/dev/null || return 1
      [[ "${metadata[device]}:${metadata[inode]}:${metadata[mode]}" == "$original_identity" \
        && ${metadata[nlink]} == 1 ]] || return 1
      [[ $(command git hash-object --no-filters -- "$destination") == $original_digest ]] || {
        print -ru2 -- "Agent setup: configuration changed during merge; preserved: $destination"
        return 1
      }
      command mv -f -- "$scratch" "$dir/" || return 1
    else
      # A newly appeared configuration belongs to its writer, never clobber it.
      command ln -- "$scratch" "$dir/" || return 1
    fi
    [[ -f $destination && ! -L $destination && -O $destination ]] || return 1
  } always {
    [[ ! -f $scratch ]] || command rm -f -- "$scratch"
    command rmdir -- "$stage" || return 1
  }
}

_zdx_agent_install_main() {
  emulate -L zsh
  setopt local_options pipe_fail
  local apply=no base directory skill target
  local -a skills=("$_ZDX_AGENT_INSTALL_ROOT"/agent-tools/skills/*(/N))
  if (( $# != 1 )); then
    print -ru2 -- 'Usage: zsh -f agent-tools/install.zsh --dry-run|--yes'
    return 2
  fi
  case ${1:-} in
    --dry-run) ;;
    --yes) apply=yes ;;
    -h|--help)
      print -ru2 -- 'Usage: zsh -f agent-tools/install.zsh --dry-run|--yes'
      return 0 ;;
    *) print -ru2 -- 'Usage: zsh -f agent-tools/install.zsh --dry-run|--yes'; return 2 ;;
  esac
  (( ${#skills} == 5 )) || return 1
  (( $+commands[jq] && $+commands[git] )) || return 1
  builtin source "$_ZDX_AGENT_INSTALL_ROOT/agent-tools/hooks/checks.zsh" || return 1
  # Codex user scope avoids the read-only project configuration mount. Skills
  # describe only this repository; the hook exits immediately in other roots.
  for base in "$HOME/.codex" "$_ZDX_AGENT_INSTALL_ROOT/.claude"; do
    if [[ -e $base || -L $base ]]; then
      [[ ! -L $base && -d $base && -O $base ]] || return 1
      _zdx_agent_resolve_trusted_dir "$base" || return 1
      _zdx_agent_directory_safe "$REPLY" || return 1
    else
      _zdx_agent_resolve_trusted_dir "${base:h}" || return 1
    fi
    directory=$base/skills
    [[ ! -L $directory ]] || return 1
    if [[ -e $directory ]]; then
      _zdx_agent_resolve_trusted_dir "$directory" || return 1
      _zdx_agent_directory_safe "$REPLY" || return 1
    fi
    for skill in "${skills[@]}"; do
      target=$directory/${skill:t}
      print -ru2 -- "Agent setup: $target -> $skill"
      if [[ -e $target || -L $target ]]; then
        [[ -L $target && ${target:A} == $skill ]] || {
          print -ru2 -- "Agent setup: unrelated existing skill preserved: $target"
          return 1
        }
      fi
    done
  done
  # Validate both JSON files before publishing either one.
  _zdx_agent_install_config "$HOME/.codex/hooks.json" codex no || return 1
  _zdx_agent_install_config "$_ZDX_AGENT_INSTALL_ROOT/.claude/settings.local.json" claude no || return 1
  print -ru2 -- 'Agent setup: link the five repository skills for Codex and Claude Code.'
  print -ru2 -- 'Agent setup: preserve existing hooks and permissions; do not change hook trust.'
  [[ $apply == yes ]] || return 0
  for base in "$HOME/.codex" "$_ZDX_AGENT_INSTALL_ROOT/.claude"; do
    _zdx_agent_install_dir "$base" || return 1
    directory=$base/skills
    _zdx_agent_install_dir "$directory" || return 1
    for skill in "${skills[@]}"; do
      target=$directory/${skill:t}
      [[ -L $target && ${target:A} == $skill ]] && continue
      command ln -s -- "$skill" "$directory/" || return 1
      [[ -L $target && ${target:A} == $skill ]] || return 1
    done
  done
  _zdx_agent_install_config "$HOME/.codex/hooks.json" codex yes || return 1
  _zdx_agent_install_config "$_ZDX_AGENT_INSTALL_ROOT/.claude/settings.local.json" claude yes || return 1
  print -ru2 -- 'Agent setup: registered. In a new Codex session, review and trust the definitions with /hooks. Start a fresh Claude Code session as well.'
}

typeset -g _ZDX_AGENT_INSTALL_SOURCED=1
typeset -g +x _ZDX_AGENT_INSTALL_SOURCED _ZDX_AGENT_INSTALL_ROOT
if [[ ${ZSH_EVAL_CONTEXT:-} != *:file ]]; then
  _zdx_agent_install_main "$@"
  exit $?
fi
