#!/usr/bin/env zsh
# =============================================================================
# ZDX Installer: integrate a reviewed local checkout without editing profiles
# =============================================================================
# Executed by scripts/install.sh; requires installed Zsh and Python 3.8+.
# Safe to re-source; defines private helpers only.
#
if [[ -n "${_ZDX_INSTALL_SOURCED:-}" ]] && (( ${+functions[_zdx_install_main]} )); then
  return 0 2>/dev/null || exit 0
fi

typeset -g _ZDX_INSTALL_SOURCE_FILE="${${(%):-%x}:P}"

_zdx_install_help() {
  print -u2 -r -- 'Usage: bash scripts/install.sh [--help | --dry-run | --yes]'
  print -u2 -r -- 'Integrate this reviewed local checkout with an existing Oh My Zsh installation.'
  print -u2 -r -- 'Requires Zsh and Python 3.8+; no downloads, updates, or shell-profile edits.'
  print -u2 -r -- '  --help     Show help without probing dependencies or installation paths.'
  print -u2 -r -- '  --dry-run  Validate and display the complete plan without writing files.'
  print -u2 -r -- '  --yes      Apply the validated plan without an interactive confirmation.'
  print -u2 -r -- 'With no option, a terminal confirmation is required. Flags are exclusive.'
  print -u2 -r -- 'Paths: HOME, ZSH (default $HOME/.oh-my-zsh), ZSH_CUSTOM (default $ZSH/custom).'
  print -u2 -r -- 'ZDOTDIR selects the shell-profile path shown in the activation instructions.'
}

# Bootstrap probes run before the core or Python is available. Use Zsh alone
# to limit each child to three seconds and 4 KiB without creating a timer file.
_zdx_install_probe() {
  emulate -L zsh
  setopt localtraps
  unsetopt multibyte
  zmodload -F zsh/system b:sysread && zmodload -F zsh/zselect b:zselect \
    && zmodload -F zsh/parameter p:jobstates || return 125
  local chunk="" output=""
  local -i probe_fd=-1 pid=0 read_rc=0 rc=0 interrupted=0
  local -F SECONDS=0
  trap 'interrupted=130' INT
  trap 'interrupted=143' TERM HUP
  REPLY=""
  {
    coproc exec "$@" </dev/null 2>/dev/null
    pid=$!
    exec {probe_fd}<&p || return 125
    while (( SECONDS < 3 && ! interrupted )); do
      sysread -i "$probe_fd" -s 4097 -t 0.1 chunk
      read_rc=$?
      case "$read_rc" in
        0)
          output+="$chunk"
          (( ${#output} <= 4096 )) || return 125
          ;;
        4) continue ;;
        5)
          # EOF can precede exit. Never enter a blocking wait on a live job.
          if [[ "${(j: :)jobstates}" == *":${pid}="(running|suspended)* ]]; then
            zselect -t 1 2>/dev/null
            continue
          fi
          wait "$pid" 2>/dev/null || rc=$?
          pid=0
          (( interrupted )) && return "$interrupted"
          (( rc == 0 )) && REPLY="${output%$'\n'}"
          return "$rc"
          ;;
        *) (( interrupted )) && return "$interrupted"; return 125 ;;
      esac
    done
    (( interrupted )) && return "$interrupted"
    return 124
  } always {
    (( probe_fd >= 0 )) && { exec {probe_fd}<&- } 2>/dev/null
    if (( pid > 0 )); then
      if [[ "${(j: :)jobstates}" == *":${pid}="(running|suspended)* ]]; then
        builtin kill -KILL "$pid" 2>/dev/null
      fi
      wait "$pid" 2>/dev/null
    fi
  }
}

# True on macOS when python3 is Apple's Command Line Tools placeholder: the
# /usr/bin/python3 shim while xcode-select reports no developer directory.
# Running the placeholder opens an installation dialog instead of Python.
_zdx_install_python_placeholder() {
  emulate -L zsh
  local python_path="${1-}" selector="" REPLY=""
  local -i rc=0
  [[ "$OSTYPE" == darwin* && ( "${python_path:P}" == /usr/bin/python3 \
      || "$python_path" -ef /usr/bin/python3 ) ]] || return 1
  selector=$(builtin whence -p -- xcode-select) || return 0
  [[ "$selector" == /* && -f "$selector" && -x "$selector" ]] || return 0
  _zdx_install_probe "$selector" -p || rc=$?
  case "$rc" in
    0) [[ "$REPLY" == /* && -d "$REPLY" ]] && return 1 ;;
    124|130|143) return "$rc" ;;
  esac
  return 0
}

# Returns 0 only when python3 runs and reports 3.8 or newer; otherwise prints
# one clear diagnosis before any planning. Interruptions keep 130 or 143.
_zdx_install_python_ready() {
  emulate -L zsh
  local python_path="${1-}" version_text="" REPLY=""
  local MATCH="" MBEGIN=0 MEND=0
  local -a match=() mbegin=() mend=()
  local -i placeholder_rc=0 version_rc=0 major=0 minor=0
  _zdx_install_python_placeholder "$python_path" || placeholder_rc=$?
  case "$placeholder_rc" in
    0)
      print -u2 -r -- "installer: ${(V)python_path} is the Apple Command Line Tools placeholder, not Python."
      print -u2 -r -- 'installer: to enable this interpreter, install the tools with xcode-select --install.'
      return 1 ;;
    130|143) return "$placeholder_rc" ;;
    1) ;;
    *) print -u2 -r -- "installer: xcode-select check failed (status $placeholder_rc)."; return 1 ;;
  esac
  _zdx_install_probe "$python_path" -I -S -B -c \
    'import sys; print("%d.%d" % sys.version_info[:2])' || version_rc=$?
  version_text="$REPLY"
  (( version_rc == 130 || version_rc == 143 )) && return $version_rc
  if (( version_rc != 0 )) || [[ ! "$version_text" =~ '^[0-9]{1,3}[.][0-9]{1,3}$' ]]; then
    print -u2 -r -- "installer: ${(V)python_path} did not run as Python 3 (status $version_rc)."
    return 1
  fi
  major="${version_text%%.*}"
  minor="${version_text#*.}"
  if (( major < 3 || (major == 3 && minor < 8) )); then
    print -u2 -r -- "installer: Python 3.8 or newer is required; ${(V)python_path} reports Python $version_text."
    return 1
  fi
}

_zdx_install_main() {
  emulate -L zsh
  setopt localtraps
  (( $# <= 1 )) || { _zdx_install_help; return 2; }
  case "$#:${1-}" in
    1:--help) _zdx_install_help; return 0 ;;
    0:|1:--dry-run|1:--yes) ;;
    *) print -u2 -r -- 'installer: unknown option; use --help.'; return 2 ;;
  esac

  trap 'return 130' INT
  trap 'return 143' TERM HUP
  local python_path="" directory="" candidate="" canonical="" kernel="" REPLY=""
  local -i probe_rc=0 wsl=0
  if [[ "$OSTYPE" == linux* ]]; then
    if [[ -r /proc/sys/kernel/osrelease ]]; then
      IFS= read -r kernel < /proc/sys/kernel/osrelease || kernel=""
    fi
    if [[ -n "${WSL_DISTRO_NAME-}${WSL_INTEROP-}" || "${kernel:l}" == *microsoft* \
      || -e /proc/sys/fs/binfmt_misc/WSLInterop || -e /proc/sys/fs/binfmt_misc/WSLInterop-late ]]; then
      wsl=1
    fi
  fi
  local -aU directories=("${path[@]}")
  for directory in "${directories[@]}"; do
    candidate="${directory%/}/python3"
    [[ "$directory" == /* && -f "$candidate" && -x "$candidate" ]] || continue
    if (( wsl )); then
      canonical="${candidate:P}"
      [[ "$canonical" != /mnt/[a-zA-Z]/* && "${canonical:l}" != *.exe ]] || continue
    fi
    if _zdx_install_python_ready "$candidate"; then
      python_path="$candidate"
      break
    else
      probe_rc=$?
      (( probe_rc == 130 || probe_rc == 143 )) && return "$probe_rc"
    fi
  done
  [[ -n "$python_path" ]] || {
    print -u2 -r -- 'installer: install Python 3.8 or newer and make python3 available on PATH, then retry.'
    return 1
  }
  local source_root="${_ZDX_INSTALL_SOURCE_FILE:h:h}"
  local home_root="${HOME-}" omz_root="${ZSH:-${HOME-}/.oh-my-zsh}"
  local custom_root="${ZSH_CUSTOM:-$omz_root/custom}" profile_root="${ZDOTDIR-$home_root}"
  [[ -n "$profile_root" ]] || profile_root=/
  local profile_file="${profile_root%/}/.zshrc"
  local plan
  plan=$(command "$python_path" -I -S -B "$source_root/scripts/install_fs.py" plan \
    "$source_root" "$home_root" "$omz_root" "$custom_root" "$profile_root") || return $?
  # Python runs an empty or truncated helper without an error.
  [[ "$plan" == '{'*'}' ]] || {
    print -u2 -r -- 'installer: scripts/install_fs.py returned no plan; restore the reviewed file.'
    return 1
  }
  [[ "${1-}" == --dry-run ]] && return 0
  if [[ "${1-}" != --yes ]]; then
    [[ -t 0 && -t 2 ]] || {
      print -u2 -r -- 'installer: a terminal confirmation is required; review --dry-run, then use --yes to apply unattended.'
      return 1
    }
    if ! read -q 'REPLY?Apply this installation plan? [y/N] '; then
      print -u2 -r -- $'\ninstaller: cancelled; no files changed.'
      return 0
    fi
    print -u2
  fi
  print -r -- "$plan" | command "$python_path" -I -S -B "$source_root/scripts/install_fs.py" apply || return $?
  print -u2 -r -- 'installer: local integration is ready.'
  print -u2 -r -- "Activation: edit ${(q)profile_file} and add zdx-suite to the plugins array before loading Oh My Zsh:"
  print -u2 -r -- '  plugins+=(zdx-suite)'
  print -u2 -r -- '  source "$ZSH/oh-my-zsh.sh"'
  print -u2 -r -- 'Preserve your other plugins and existing Oh My Zsh source line, then open a new Zsh terminal.'
  print -u2 -r -- 'Run zdx in the new terminal to open the launcher.'
  return 0
}

typeset -g _ZDX_INSTALL_SOURCED=1
typeset -g +x _ZDX_INSTALL_SOURCED _ZDX_INSTALL_SOURCE_FILE
if [[ "$ZSH_EVAL_CONTEXT" == toplevel ]]; then
  # A script read from standard input also runs here, but names no file.
  if [[ "${_ZDX_INSTALL_SOURCE_FILE:t}" != install.zsh || ! -f "$_ZDX_INSTALL_SOURCE_FILE" ]]; then
    print -u2 -r -- 'installer: run the local scripts/install.zsh file; do not pipe it.'
    exit 1
  fi
  _zdx_install_main "$@"
  exit $?
fi
