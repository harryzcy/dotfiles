#!/usr/bin/env bash
# Shared setup for unit tests.
#
# Functions run under `hermetic`, whose PATH holds only the stubs a test
# creates and the real tools linked in by setup_common. Commands that touch the
# network or the system (curl, sudo) exist only as stubs, so tests run offline
# and never write outside BATS_TEST_TMPDIR.

bats_require_minimum_version 1.5.0

DOTFILE_DIR=$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)
export DOTFILE_DIR

# real tools the functions under test may use
REAL_TOOLS=(awk cat chmod cp cut gpg gpgv grep gzip head install ln minisign mkdir mktemp perl rm sed sha256sum shasum sort tail tar tr xz)

setup_common() {
  STUB_BIN="${BATS_TEST_TMPDIR}/bin"
  STUB_LOG="${BATS_TEST_TMPDIR}/stub.log"
  CURL_SERVE_DIR="${BATS_TEST_TMPDIR}/serve"
  mkdir -p "$STUB_BIN" "$CURL_SERVE_DIR" "${BATS_TEST_TMPDIR}/tmp" "${BATS_TEST_TMPDIR}/home"
  : >"$STUB_LOG"
  export STUB_BIN STUB_LOG CURL_SERVE_DIR
  # mktemp -d creates its directories here, so tests can check they are cleaned up
  export TMPDIR="${BATS_TEST_TMPDIR}/tmp"
  export HOME="${BATS_TEST_TMPDIR}/home"

  link_real "${REAL_TOOLS[@]}"
  stub_uname Linux x86_64
}

# hermetic <command> [args...] runs a command with only the stub PATH
hermetic() {
  PATH="$STUB_BIN" "$@"
}

# link_real <command>... makes real commands available to hermetic, skipping missing ones
link_real() {
  local cmd path
  for cmd in "$@"; do
    if path=$(command -v "$cmd"); then
      ln -sf "$path" "${STUB_BIN}/${cmd}"
    fi
  done
}

# hide <command>... hides commands from hermetic
hide() {
  local cmd
  for cmd in "$@"; do
    rm -f "${STUB_BIN:?}/${cmd}"
  done
}

# stub <command> [script] replaces a command with one that logs its arguments and runs script
stub() {
  # remove first: writing through a link from link_real would overwrite the real command
  rm -f "${STUB_BIN:?}/$1"
  # shellcheck disable=SC2016 # expanded by the stub
  printf '#!/bin/bash\necho "%s $*" >>"$STUB_LOG"\n%s\n' "$1" "${2:-}" >"${STUB_BIN}/$1"
  chmod +x "${STUB_BIN}/$1"
}

# stub_uname <kernel name> <machine>
stub_uname() {
  stub uname "case \$1 in -m) echo '$2' ;; *) echo '$1' ;; esac"
}

# stub_curl replaces curl with one that serves files from CURL_SERVE_DIR by the
# last segment of each URL, and fails like `curl -f` on a 404 for a missing file
# or for a name matching CURL_FAIL
stub_curl() {
  ln -sf "${BATS_TEST_DIRNAME}/stubs/curl" "${STUB_BIN}/curl"
}

# serve <name> [source file] makes curl serve a file, read from stdin without a source
serve() {
  if [ $# -ge 2 ]; then
    cp "$2" "${CURL_SERVE_DIR}/$1"
  else
    cat >"${CURL_SERVE_DIR}/$1"
  fi
}

# assert_requested <url> succeeds if curl was asked for url, whatever the flags
assert_requested() {
  if ! awk -v url="$1" '$1 == "curl" { for (i = 2; i <= NF; i++) if ($i == url) found = 1 } END { exit !found }' "$STUB_LOG"; then
    printf 'expected curl to request: %s\nstub log:\n' "$1"
    cat "$STUB_LOG"
    return 1
  fi
}

# assert_log_has <line> succeeds if a stub was called with exactly these arguments
assert_log_has() {
  if ! grep -qxF -- "$1" "$STUB_LOG"; then
    printf 'expected stub call: %s\nstub log:\n' "$1"
    cat "$STUB_LOG"
    return 1
  fi
}

# assert_log_lacks <pattern> succeeds if no stub call matches the extended regex
assert_log_lacks() {
  if grep -qE -- "$1" "$STUB_LOG"; then
    printf 'unexpected stub call matching: %s\nstub log:\n' "$1"
    cat "$STUB_LOG"
    return 1
  fi
}

# assert_empty_dir <dir> succeeds if dir has no entries
assert_empty_dir() {
  local entries
  entries=$(ls -A "$1")
  if [ -n "$entries" ]; then
    printf '%s is not empty:\n%s\n' "$1" "$entries"
    return 1
  fi
}

# assert_output_contains <text> checks the output of the last `run`
assert_output_contains() {
  # shellcheck disable=SC2154 # set by bats' run
  if [[ "$output" != *"$1"* ]]; then
    printf 'expected output to contain: %s\noutput:\n%s\n' "$1" "$output"
    return 1
  fi
}

# sha256 <file> prints the sha256 of file with whichever tool the host has
sha256() {
  if command -v sha256sum &>/dev/null; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}
