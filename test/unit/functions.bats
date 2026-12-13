#!/usr/bin/env bats

load test_helper

setup() {
  setup_common
  # shellcheck source=SCRIPTDIR/../../shared/.functions.sh
  source "${DOTFILE_DIR}/shared/.functions.sh"
}

@test "version_gt compares versions numerically" {
  version_gt 1.10 1.9
  version_gt 1.2.10 1.2.9
  version_gt 2.0.0 1.99.99
  version_gt 1.2.1 1.2
}

@test "version_gt fails for an older or equal version" {
  run ! version_gt 1.9 1.10
  run ! version_gt 1.2 1.2.1
  run ! version_gt 1.2.3 1.2.3
}

@test "detect_os maps Linux to linux" {
  stub_uname Linux x86_64
  run hermetic detect_os
  [ "$status" -eq 0 ]
  [ "$output" = linux ]
}

@test "detect_os maps Darwin to macos" {
  stub_uname Darwin arm64
  run hermetic detect_os
  [ "$status" -eq 0 ]
  [ "$output" = macos ]
}

@test "detect_os rejects other platforms" {
  stub_uname FreeBSD amd64
  run --separate-stderr hermetic detect_os
  [ "$status" -eq 1 ]
  [ "$output" = "" ]
  [ "$stderr" = "unsupported platform: FreeBSD" ]
}

@test "detect_arch maps aarch64 to arm64" {
  stub_uname Linux aarch64
  run hermetic detect_arch
  [ "$output" = arm64 ]
}

@test "detect_arch keeps arm64 and x86_64" {
  stub_uname Darwin arm64
  run hermetic detect_arch
  [ "$output" = arm64 ]

  stub_uname Linux x86_64
  run hermetic detect_arch
  [ "$output" = x86_64 ]
}

# sha256 of "hello\n"
HELLO_SHA256=5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03

@test "file_sha256 uses sha256sum" {
  command -v sha256sum >/dev/null || skip "sha256sum is not installed"
  hide shasum
  echo hello >"${BATS_TEST_TMPDIR}/file"
  run hermetic file_sha256 "${BATS_TEST_TMPDIR}/file"
  [ "$status" -eq 0 ]
  [ "$output" = "$HELLO_SHA256" ]
}

@test "file_sha256 falls back to shasum without sha256sum" {
  command -v shasum >/dev/null || skip "shasum is not installed"
  hide sha256sum
  echo hello >"${BATS_TEST_TMPDIR}/file"
  run hermetic file_sha256 "${BATS_TEST_TMPDIR}/file"
  [ "$status" -eq 0 ]
  [ "$output" = "$HELLO_SHA256" ]
}

@test "file_sha256 fails without sha256sum or shasum" {
  hide sha256sum shasum
  echo hello >"${BATS_TEST_TMPDIR}/file"
  run --separate-stderr hermetic file_sha256 "${BATS_TEST_TMPDIR}/file"
  [ "$status" -eq 1 ]
  [ "$output" = "" ]
  [ "$stderr" = "sha256sum or shasum is required to verify the download" ]
}
