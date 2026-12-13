#!/usr/bin/env zsh
# =============================================================================
# ZDX Launcher: public wrapper and suite router
# =============================================================================
#
# Public loader and command router for the unified ZDX wrapper.
# Usage: zdx [suite] [args]
#

if [[ -n "${_ZDX_MENU_SOURCED:-}" ]] \
  && (( ${+functions[zdx]} && ${+functions[zdx-menu]} && ${+functions[_zdx_usage]} )); then
  return 0 2>/dev/null || exit 0
fi

unset _ZDX_MENU_SOURCED
typeset -g _ZDX_MENU_SOURCE_DIR="${${(%):-%x}:A:h}"
typeset -g +x _ZDX_MENU_SOURCE_DIR

# Loading through the plugin link is valid. Inside the resolved directory
# the source file and any compiled companion must be local regular files.
_zdx_menu_source() {
  emulate -L zsh
  unsetopt aliases
  local module="$_ZDX_MENU_SOURCE_DIR/$1" candidate=""
  local -i rc=0
  for candidate in "$module" "$module.zwc"; do
    [[ "$candidate" == "$module" || -e "$candidate" || -L "$candidate" ]] || continue
    if [[ ! -f "$candidate" || ! -r "$candidate" || -L "$candidate" \
      || "${candidate:A}" != "$candidate" || "${candidate:h}" != "$_ZDX_MENU_SOURCE_DIR" ]]; then
      print -u2 -r -- "zdx-menu.zsh: failed to load $1"
      return 1
    fi
  done
  builtin source "$module" || rc=$?
  if (( rc != 0 )); then
    print -u2 -r -- "zdx-menu.zsh: failed to load $1"
    return $rc
  fi
}

if [[ -z "${_ZDX_COMMON_SOURCED:-}" || "${parameters[_ZDX_COMMON_SOURCED]-}" == *export* ]]; then
  _zdx_menu_source zdx-common.zsh || return $?
fi
if [[ -z "${_ZDX_COMMON_SOURCED:-}" ]] \
  || (( ! ${+functions[_zdx_interactive]} || ! ${+functions[_zdx_dispatch_suite]} )); then
  print -u2 -r -- "zdx-menu.zsh: zdx-common.zsh loaded incompletely"
  return 1
fi

_zdx_menu_usage() {
  emulate -L zsh
  print -u2 -r -- 'Usage:'
  print -u2 -r -- '  zdx-menu                 Open the interactive launcher'
  print -u2 -r -- ''
  print -u2 -r -- 'Options:'
  print -u2 -r -- '  -h, --help               Show this help'
  print -u2 -r -- ''
  print -u2 -r -- 'Use `zdx <suite> [args]` for direct suite dispatch.'
}

_zdx_usage() {
  emulate -L zsh
  print -u2 -r -- 'Usage:'
  print -u2 -r -- '  zdx                      Open the interactive launcher'
  print -u2 -r -- '  zdx <suite> [args]       Run a suite directly'
  print -u2 -r -- ''
  print -u2 -r -- 'Suites:'
  print -u2 -r -- '  dev                      Project checks, updates, and cleanup'
  print -u2 -r -- '  sys                      System diagnostics, updates, and cleanup'
  print -u2 -r -- ''
  print -u2 -r -- 'Options:'
  print -u2 -r -- '  -h, --help, help         Show this help'
  print -u2 -r -- '  -v, --version, version   Show the installed ZDX version'
}

_zdx_show_version() {
  emulate -L zsh
  if [[ -z "${_ZDX_RELEASE_VERSION:-}" ]] || (( ! ${+functions[_zdx_release_checkout]} )); then
    local -i load_rc=0
    _zdx_menu_source zdx-version.zsh || load_rc=$?
    case $load_rc in
      0) ;;
      130|143) return $load_rc ;;
      *) return 1 ;;
    esac
    if [[ -z "${_ZDX_RELEASE_VERSION:-}" ]] || (( ! ${+functions[_zdx_release_checkout]} )); then
      _zdx_error "zdx-menu.zsh: zdx-version.zsh loaded incompletely"
      return 1
    fi
  fi
  local checkout_text=""
  local -a reply=()
  local -i checkout_rc=0
  if (( ${+functions[_zdx_release_checkout]} )); then
    _zdx_release_checkout "${${_ZDX_FUNCTIONS_DIR:-$_ZDX_MENU_SOURCE_DIR}:h}" \
      || checkout_rc=$?
    case "$checkout_rc" in
      0) checkout_text=" (${reply[1]}${reply[2]:+, ${reply[2]}})" ;;
      130|143) return $checkout_rc ;;
    esac
  fi
  printf 'ZDX (Zsh Developer Experience) v%s%s\n' \
    "$_ZDX_RELEASE_VERSION" "$checkout_text"
}

zdx-menu() {
  if (( $# == 0 )); then
    _zdx_interactive
    return $?
  fi
  case "$1" in
    "")
      _zdx_error "zdx-menu requires a non-empty argument."
      return 2
      ;;
    -h|--help)
      (( $# == 1 )) || {
        _zdx_error "$1 must be the only argument."
        return 2
      }
      _zdx_menu_usage
      ;;
    -*)
      _zdx_error "Unknown option: $1"
      return 2
      ;;
    *)
      _zdx_error "Unexpected zdx-menu argument: '$1'."
      return 2
      ;;
  esac
}

zdx() {
  if (( $# == 0 )); then
    zdx-menu
    return $?
  fi
  case "$1" in
    "")
      _zdx_error "zdx requires a non-empty command argument."
      return 2
      ;;
    *:*)
      _zdx_error "Invalid zdx command: '$1'."
      return 2
      ;;
    -h|--help|help)
      (( $# == 1 )) || {
        _zdx_error "$1 must be the only argument."
        return 2
      }
      _zdx_usage
      ;;
    -v|--version|version)
      (( $# == 1 )) || {
        _zdx_error "$1 must be the only argument."
        return 2
      }
      _zdx_show_version
      ;;
    -*)
      _zdx_error "Unknown option: $1"
      return 2
      ;;
    *)
      _zdx_dispatch_suite "$@"
      ;;
  esac
}

typeset -g _ZDX_MENU_SOURCED=1
typeset -g +x _ZDX_MENU_SOURCED
