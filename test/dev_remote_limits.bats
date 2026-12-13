#!/usr/bin/env bats
# Byte limits on what a remote service can make the Developer suite write.
# The curl mock streams a body of undeclared length and ignores
# --max-filesize, as curl before 8.4.0 does for such a response, so only a
# limit that holds while the body is written can stop it. No network is used.
# shellcheck disable=SC2016

setup() {
  load test_helper
  export TMPDIR="$TEST_TEMP_DIR/pypi-tmp"
  mkdir -m 700 "$TMPDIR"
  export CURL_WRITE_LOG="$TEST_TEMP_DIR/curl-write.log"
  : > "$CURL_WRITE_LOG"
}

teardown() {
  cleanup_sandbox
}

# Streams CURL_BODY_BYTES bytes of one JSON document to the -o file, then
# records the status of that write and the size the file reached. A refused
# write ends the mock with curl's own write-error status.
write_streaming_curl_mock() {
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/curl"
  cat >> "$TEST_MOCK_BIN/curl" <<'EOF'
set -u -o pipefail
output_file=""
while (( $# > 0 )); do
  case "$1" in
    -o)
      output_file="${2:-}"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done
[[ -n "$output_file" && "$output_file" != /dev/null ]] || exit 97

prefix='{"info":{"version":"4.5.6"},"pad":"'
suffix='"}'
padding=$(( CURL_BODY_BYTES - ${#prefix} - ${#suffix} ))
(( padding >= 0 )) || exit 98
{
  printf '%s' "$prefix" \
    && head -c "$padding" /dev/zero | LC_ALL=C tr '\0' 'a' \
    && printf '%s' "$suffix"
} > "$output_file"
write_status=$?
size=$(wc -c < "$output_file") || exit 99
printf '%s %s\n' "$write_status" "$(( size ))" >> "$CURL_WRITE_LOG"
(( write_status == 0 )) || exit 23
EOF
  chmod +x "$TEST_MOCK_BIN/curl"
}

@test "dev remote limits: a PyPI response of undeclared length cannot grow past 20 MiB on disk" {
  write_streaming_curl_mock
  export CURL_BODY_BYTES=22020096

  run run_zsh '
    DEV_PYPI_RETRIES=0
    {
      _dev_pypi_latest demo
    } always {
      _dev_pypi_cache_cleanup
    }
  '

  [ "$status" -eq 1 ]
  [[ "$output" != *"4.5.6"* ]]
  [ "$(grep -c '' "$CURL_WRITE_LOG")" -eq 1 ]
  local write_status written
  read -r write_status written < "$CURL_WRITE_LOG"
  [ "$written" -gt 0 ]
  [ "$written" -le 20971520 ]
  # The write is refused with an error; the transfer is not killed by SIGXFSZ.
  [ "$write_status" -gt 0 ]
  [ "$write_status" -lt 128 ]
}

@test "dev remote limits: a PyPI response of exactly 20 MiB is still read" {
  write_streaming_curl_mock
  export CURL_BODY_BYTES=20971520

  run run_zsh '
    DEV_PYPI_RETRIES=0
    {
      _dev_pypi_latest demo
    } always {
      _dev_pypi_cache_cleanup
    }
  '

  [ "$status" -eq 0 ]
  [ "$output" = "4.5.6" ]
  [ "$(cat "$CURL_WRITE_LOG")" = "0 20971520" ]
}

@test "dev remote limits: the PyPI write limit never reaches the calling shell" {
  write_streaming_curl_mock
  export CURL_BODY_BYTES=4096

  run run_zsh '
    local before="" after="" latest=""
    before="$(ulimit -S -f):$(ulimit -H -f)" || exit 91
    # A runner can start the shell with a signal already ignored, so the
    # trap list is compared with itself instead of expected to be empty.
    trap > "$HOME/traps.before" || exit 92
    DEV_PYPI_RETRIES=0
    {
      _dev_pypi_latest demo > "$HOME/latest" || exit 93
    } always {
      _dev_pypi_cache_cleanup
    }
    latest=$(<"$HOME/latest") || exit 94
    [[ "$latest" == "4.5.6" ]] || exit 95
    after="$(ulimit -S -f):$(ulimit -H -f)" || exit 96
    [[ "$before" == "$after" ]] || exit 97
    trap > "$HOME/traps.after" || exit 98
    command cmp -s -- "$HOME/traps.before" "$HOME/traps.after" || exit 99
    print -r -- "limits=<$after>"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == "limits=<"*":"*">" ]]
}

@test "dev remote limits: a stricter file-size limit of the caller is kept for PyPI transfers" {
  write_streaming_curl_mock
  local write_status written
  # 2048 blocks of 512 bytes: the caller already allows only 1 MiB per file,
  # as a soft limit alone and then with the hard limit lowered as well.
  export CALLER_HARD_LIMIT
  for CALLER_HARD_LIMIT in 0 1; do
    # A small body is still read: the transfer does not need the 20 MiB.
    export CURL_BODY_BYTES=4096
    run run_zsh '
      ulimit -S -f 2048 || exit 91
      (( ! CALLER_HARD_LIMIT )) || ulimit -H -f 2048 || exit 92
      DEV_PYPI_RETRIES=0
      {
        _dev_pypi_latest demo
      } always {
        _dev_pypi_cache_cleanup
      }
    '
    [ "$status" -eq 0 ]
    [ "$output" = "4.5.6" ]

    # A larger body stops at the caller's megabyte, which is never raised.
    : > "$CURL_WRITE_LOG"
    export CURL_BODY_BYTES=3145728
    run run_zsh '
      ulimit -S -f 2048 || exit 91
      (( ! CALLER_HARD_LIMIT )) || ulimit -H -f 2048 || exit 92
      DEV_PYPI_RETRIES=0
      {
        _dev_pypi_latest demo
      } always {
        _dev_pypi_cache_cleanup
      }
    '
    [ "$status" -eq 1 ]
    [ "$(grep -c '' "$CURL_WRITE_LOG")" -eq 1 ]
    read -r write_status written < "$CURL_WRITE_LOG"
    [ "$written" -gt 0 ]
    [ "$written" -le 1048576 ]
  done
}
