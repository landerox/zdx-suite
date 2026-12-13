# A slow external tool and bounded observations for the Zsh watchdog.
# All fixtures stay inside the private test sandbox.
# Literal child Zsh programs are expanded only by their isolated interpreter.
# shellcheck disable=SC2016

runtime_control_setup() {
  export RUNTIME_CONTROL_REAL_PYTHON RUNTIME_CONTROL_REAL_ZSH
  RUNTIME_CONTROL_REAL_PYTHON=$(_zdx_test_python_path) || return 1
  RUNTIME_CONTROL_REAL_ZSH=$(type -P zsh) || return 1
  local program
  for program in "$RUNTIME_CONTROL_REAL_PYTHON" "$RUNTIME_CONTROL_REAL_ZSH"; do
    [[ "$program" == /* && -f "$program" && -x "$program" ]] || return 1
  done
  make_core_probe_path || return 1
  printf '%s\n' 'Caller input remains unread by the bounded probe.' >"$HOME/runtime-control.stdin"
}

# A tool that needs eight seconds to answer. It records when it started and
# when it would finish, and the observer waits past that moment, so a case can
# prove that the tool was stopped instead of finishing unseen.
runtime_control_slow_tool() {
  cat >"$HOME/runtime-tool.py" <<'PY'
import json, pathlib, sys, time
home = pathlib.Path.home()
started = time.monotonic()
eof = sys.stdin.buffer.read(1) == b''
receipt = {'argv': sys.argv[1:], 'stdin_eof': eof,
           'started_monotonic': started, 'deadline_monotonic': started + 8.0}
(home / 'runtime-tool-started.json').write_text(json.dumps(receipt) + '\n')
if not eof or len(sys.argv) != 3 or sys.argv[2] != '--version':
    raise SystemExit(98)
time.sleep(max(0.0, receipt['deadline_monotonic'] - time.monotonic()))
(home / 'runtime-tool-completed').write_text('completed\n')
print('completed')
PY
  core_probe_program slow-tool <<'MOCK'
exec "$RUNTIME_CONTROL_REAL_PYTHON" -B -I "$HOME/runtime-tool.py" "$0" "$@"
MOCK
  cat >"$HOME/observe-tool-window.py" <<'PY'
import json, math, pathlib, sys, time
home = pathlib.Path.home()
receipt = json.loads((home / 'runtime-tool-started.json').read_text())
assert receipt['argv'] == [sys.argv[1], '--version']
assert receipt['stdin_eof'] is True
started, deadline = receipt['started_monotonic'], receipt['deadline_monotonic']
assert math.isfinite(started) and math.isfinite(deadline) and deadline == started + 8.0
now = time.monotonic()
assert started <= now and deadline - now <= 8.0
limit = now + 10.0
while time.monotonic() < deadline + 0.2:
    assert time.monotonic() < limit
    time.sleep(min(0.05, max(0.0, deadline + 0.2 - time.monotonic())))
observed = time.monotonic()
(home / 'runtime-observation.json').write_text(json.dumps({'observed_monotonic': observed,
    'deadline_monotonic': deadline}) + '\n')
assert observed >= deadline + 0.2
assert not (home / 'runtime-tool-completed').exists()
PY
}
