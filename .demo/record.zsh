#!/usr/bin/env zsh
# =============================================================================
# ZDX Demo: isolated rendering and validated README media publication
# =============================================================================
#
# Run with zsh -f .demo/record.zsh [summary|health], normally through just demo.
# The tour selects the one System action of the recording: summary runs
# sys-info and health runs sys-health, which prints no host inventory.
# Safe to source; defines private recording helpers only.
#

if [[ -n "${_ZDX_DEMO_RECORD_SOURCED:-}" ]] && (( ${+functions[_zdx_demo_record]} )); then
  return 0 2>/dev/null || exit 0
fi

_zdx_demo_dir_identity() {
  local directory="$1"
  local -A details
  REPLY=''
  [[ -d "$directory" && ! -L "$directory" && -O "$directory" ]] || return 1
  zmodload -F zsh/stat b:zstat || return 1
  zstat -H details -- "$directory" || return 1
  (( (details[mode] & 8#777) == 8#700 )) || return 1
  REPLY="${details[device]}:${details[inode]}:${details[uid]}:${details[mode]}"
}

# REPLY identifies the exact existing GIF or the absence of any destination.
_zdx_demo_media_state() {
  emulate -L zsh
  local file="$1" checksum=""
  local -A state=()
  REPLY=absent
  [[ ! -L "$file" ]] || return 1
  [[ -e "$file" ]] || return 0
  [[ -f "$file" && -O "$file" ]] || return 1
  zmodload -F zsh/stat b:zstat || return 1
  zstat -LH state -- "$file" || return 1
  (( state[nlink] == 1 )) || return 1
  checksum=$(command cksum < "$file") || return 1
  REPLY="${state[device]}:${state[inode]}:${state[mode]}:$checksum"
}

_zdx_demo_python_suitable() {
  [[ "$1" == /* && -f "$1" && -x "$1" ]] || return 1
  [[ "$OSTYPE" != darwin* || ! "$1" -ef /usr/bin/python3 ]] || return 1
  command "$1" -B -I -S -c \
    'import sys; raise SystemExit(sys.version_info < (3, 11))' 2>/dev/null
}

# Builds the synthetic workspace: a uv project without dependencies whose lock
# and environment uv creates offline.
_zdx_demo_workspace() {
  emulate -L zsh
  local runtime="$1" locale="$2"
  local project="$runtime/home/workspace/zdx-demo"
  local -a uv_command=(
    command env -i "HOME=$runtime/home" "PATH=$runtime/bin:/usr/bin:/bin"
    "LC_ALL=$locale" "XDG_CACHE_HOME=$runtime/cache"
    'UV_NO_CONFIG=1' 'UV_PYTHON_DOWNLOADS=never' "$runtime/bin/uv"
  )
  command mkdir -p -- "$project/src" || return 1
  print -rl -- '# zdx-demo' '' 'A small project for the README tour.' \
    > "$project/README.md" || return 1
  print -rl -- 'def greet(name: str) -> str:' '    return f"Hello, {name}!"' \
    > "$project/src/app.py" || return 1
  print -rl -- '[project]' 'name = "zdx-demo"' 'version = "0.1.0"' \
    'requires-python = ">=3.11"' 'dependencies = []' '' '[tool.uv]' \
    'package = false' > "$project/pyproject.toml" || return 1
  # No dependencies, so the lock and the environment need no network.
  "${uv_command[@]}" --directory "$project" --quiet lock --offline || return 1
  "${uv_command[@]}" --directory "$project" --quiet sync --offline || return 1
}

_zdx_demo_record() {
  emulate -L zsh
  setopt localtraps
  umask 077
  local source_root="$1" tour="${2-health}" tape system_action
  local tool resolved browser="${ZDX_DEMO_BROWSER:-}"
  local runtime='' identity='' result=0 codec destination normalized
  local publication='' stage='' previous='' locale=C.UTF-8 REPLY=''
  [[ $OSTYPE != darwin* ]] || locale=en_US.UTF-8
  local temporary_parent="${TMPDIR:-/tmp}"
  temporary_parent="${temporary_parent:A}"
  local -A programs details
  # The pre-commit large-file check refuses anything above 1 MiB.
  local -i media_limit=1048576
  local -a candidates clean_environment

  case "$tour" in
    summary) tape=demo.tape system_action=sys-info ;;
    health)  tape=demo-health.tape system_action=sys-health ;;
    *)
      print -u2 -r -- "demo: unknown tour: $tour (expected summary or health)"
      return 2
      ;;
  esac
  destination="$source_root/.demo/demo.gif"
  _zdx_demo_media_state "$destination" || {
    print -u2 -r -- 'demo: unsafe GIF destination.'
    return 1
  }
  previous="$REPLY"
  for tool in zsh vhs ttyd ffmpeg ffprobe fzf git uv; do
    resolved=$(builtin whence -p -- "$tool") || {
      print -u2 -r -- "demo: required executable not found: $tool"
      return 1
    }
    programs[$tool]="${resolved:A}"
  done
  # The demo project needs Python 3.11 or newer, and the health check prints
  # the interpreter's path. /usr/bin is on the private PATH, so a suitable
  # /usr/bin/python3 serves as it is and the recording shows that plain path.
  # macOS ships an older one or a Command Line Tools placeholder there, so
  # expose the first suitable interpreter as python3 instead.
  local system_python=''
  [[ "$OSTYPE" != darwin* && -x /usr/bin/python3 ]] \
    && _zdx_demo_python_suitable /usr/bin/python3 && system_python=/usr/bin/python3
  if [[ -z "$system_python" ]]; then
    for tool in python3.15 python3.14 python3.13 python3.12 python3.11 python3; do
      resolved=$(builtin whence -p -- "$tool") || continue
      _zdx_demo_python_suitable "$resolved" || continue
      programs[python3]="${resolved:A}"
      break
    done
    (( ${+programs[python3]} )) || {
      print -u2 -r -- 'demo: Python 3.11 or newer is required for the demo project.'
      return 1
    }
  fi
  # Expose installed optional tools to passive menu availability checks only.
  for tool in jq; do
    resolved=$(builtin whence -p -- "$tool") && programs[$tool]="${resolved:A}"
  done
  if [[ -z "$browser" ]]; then
    for tool in chrome google-chrome chromium chromium-browser; do
      resolved=$(builtin whence -p -- "$tool") || continue
      browser="$resolved"
      break
    done
    if [[ -z "$browser" ]]; then
      candidates=(
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
        '/Applications/Chromium.app/Contents/MacOS/Chromium'
        "$HOME"/.cache/rod/browser/chromium-*/chrome(N)
        "$HOME"/.cache/ms-playwright/chromium-*/chrome-linux64/chrome(N)
      )
      for resolved in "${candidates[@]}"; do
        [[ -f "$resolved" && -x "$resolved" ]] || continue
        browser="$resolved"
        break
      done
    fi
  fi
  [[ "$browser" == /* && -f "$browser" && -x "$browser" ]] || {
    print -u2 -r -- 'demo: install Chromium/Chrome or set ZDX_DEMO_BROWSER to its absolute executable.'
    return 1
  }
  browser="${browser:A}"
  runtime=$(command mktemp -d "$temporary_parent/zdx-demo.XXXXXXXX") || return 1
  runtime="${runtime:A}"
  _zdx_demo_dir_identity "$runtime" || return 1
  identity="$REPLY"
  print -r -- zdx-demo > "$runtime/.owner" || return 1
  trap 'return 130' INT
  trap 'return 143' TERM HUP

  {
    command mkdir -p -- "$runtime"/{bin,home,zdotdir,tmp,config,data,cache,state,run,output/.demo} \
      "$runtime/home/workspace/zdx-demo" || return 1
    for tool in ${(k)programs}; do
      command ln -s -- "${programs[$tool]}" "$runtime/bin/$tool" || return 1
    done
    command ln -s -- "$browser" "$runtime/bin/chrome" || return 1
    _zdx_demo_workspace "$runtime" "$locale" || {
      print -u2 -r -- 'demo: could not prepare the private demo workspace.'
      return 1
    }
    clean_environment=(
      "PATH=$runtime/bin:/usr/bin:/bin:/usr/sbin:/sbin" "HOME=$runtime/home"
      "ZDOTDIR=$runtime/zdotdir" "TMPDIR=$runtime/tmp"
      "XDG_CONFIG_HOME=$runtime/config" "XDG_DATA_HOME=$runtime/data"
      "XDG_CACHE_HOME=$runtime/cache" "XDG_STATE_HOME=$runtime/state"
      "XDG_RUNTIME_DIR=$runtime/run" "SHELL=${programs[zsh]}"
      'TERM=xterm-256color' "LANG=$locale" "LC_ALL=$locale"
      "ZDX_DEMO_ROOT=$runtime" "ZDX_DEMO_SOURCE_ROOT=$source_root"
      "ZDX_DEMO_SYSTEM_ACTION=$system_action"
      'FZF_DEFAULT_OPTS=' 'FZF_DEFAULT_OPTS_FILE=' 'FZF_DEFAULT_COMMAND='
      'ZDX_TELEMETRY=0' 'UV_NO_CONFIG=1' 'UV_PYTHON_DOWNLOADS=never'
    )
    (
      builtin cd -- "$runtime/output" || exit 1
      command env -i "${clean_environment[@]}" "${programs[vhs]}" "$source_root/.demo/$tape" >&2
    )
    result=$?
    (( result == 0 )) || return "$result"
    [[ -f "$runtime/session.complete" && ! -L "$runtime/session.complete" \
      && "$(<"$runtime/session.complete")" == 0 ]] || {
      print -u2 -r -- 'demo: the recorded menu sequence did not complete.'
      return 1
    }
    # Normalize the recorded GIF before enforcing the README artifact limit.
    resolved="$runtime/output/.demo/demo.gif"
    [[ -f "$resolved" && ! -L "$resolved" && -O "$resolved" ]] || return 1
    zstat -H details -- "$resolved" || return 1
    (( details[nlink] == 1 && details[size] > 0 )) || return 1
    codec=$(command env -i "${clean_environment[@]}" "${programs[ffprobe]}" \
      -v error -show_entries stream=codec_name -of default=nw=1:nk=1 "$resolved") || return 1
    [[ "$codec" == gif ]] || return 1
    normalized="$runtime/output/.demo/normalized.gif"
    [[ ! -e "$normalized" && ! -L "$normalized" ]] || return 1
    command env -i "${clean_environment[@]}" "${programs[ffmpeg]}" \
      -v error -nostdin -n -i "$resolved" \
      -filter_complex 'fps=10,split[pixels][palette];[palette]palettegen=max_colors=64[colors];[pixels][colors]paletteuse=dither=none[demo]' \
      -map '[demo]' -an -fps_mode vfr -loop 0 "$normalized"
    result=$?
    (( result == 0 )) || {
      print -u2 -r -- 'demo: GIF conversion failed; previous media preserved.'
      return "$result"
    }
    [[ -f "$normalized" && ! -L "$normalized" && -O "$normalized" ]] || return 1
    zstat -H details -- "$normalized" || return 1
    (( details[nlink] == 1 )) || return 1
    (( details[size] > 0 && details[size] <= media_limit )) || {
      print -u2 -r -- \
        "demo: gif is ${details[size]} bytes; expected 1..${media_limit} bytes."
      return 1
    }
    codec=$(command env -i "${clean_environment[@]}" "${programs[ffprobe]}" \
      -v error -show_entries stream=codec_name -of default=nw=1:nk=1 "$normalized") || return 1
    [[ "$codec" == gif ]] || return 1
    # Stage the final basename, so a late directory cannot receive a nested
    # file. A first publication must also refuse a new concurrent writer.
    stage=$(command mktemp -d "$source_root/.demo/.publish-gif.XXXXXXXX") || return 1
    publication="$stage/demo.gif"
    command cp -- "$normalized" "$publication" || return 1
    command chmod -- 644 "$publication" || return 1
    if ! _zdx_demo_media_state "$destination" || [[ "$REPLY" != "$previous" ]]; then
      print -u2 -r -- 'demo: destination changed during rendering. Existing media preserved.'
      return 1
    fi
    if [[ "$previous" == absent ]]; then
      command ln -- "$publication" "$source_root/.demo/" || return 1
    else
      command mv -f -- "$publication" "$source_root/.demo/" || return 1
    fi
    print -u2 -r -- 'demo: published .demo/demo.gif'
  } always {
    result=$?
    [[ -z "$publication" || ! -f "$publication" || -L "$publication" ]] \
      || command rm -f -- "$publication"
    [[ -z "$stage" ]] || command rmdir -- "$stage" || result=1
    # VHS may return just before Chromium finishes flushing its private profile.
    command sleep 1
    if _zdx_demo_dir_identity "$runtime" && [[ "$REPLY" == "$identity" \
      && -f "$runtime/.owner" && ! -L "$runtime/.owner" \
      && "$(<"$runtime/.owner")" == zdx-demo ]]; then
      command rm -rf -- "$runtime" || result=1
    else
      print -u2 -r -- "demo: temporary directory identity changed; retained $runtime"
      result=1
    fi
  }
  return "$result"
}

typeset -g _ZDX_DEMO_RECORD_SOURCED=1
typeset -g +x _ZDX_DEMO_RECORD_SOURCED
if [[ "${ZSH_EVAL_CONTEXT:-}" == toplevel ]]; then
  (( $# <= 1 )) || {
    print -u2 -r -- 'Usage: zsh -f .demo/record.zsh [summary|health]'
    exit 2
  }
  _zdx_demo_record "${0:A:h:h}" "$@"
  exit $?
fi
