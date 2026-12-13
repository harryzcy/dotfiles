#!/usr/bin/env bats

load test_helper

setup() {
  setup_common
  stub_curl
  link_real unzip
  # shellcheck source=SCRIPTDIR/../../script/setup/util_macos.sh
  source "${DOTFILE_DIR}/script/setup/util_macos.sh"

  APPS_DIR="${BATS_TEST_TMPDIR}/Applications"
  CHECK_FILE="${APPS_DIR}/Test.app/Contents/MacOS/Test"
  mkdir -p "$APPS_DIR"

  # the app the disk image and the zip archive hold
  IMAGE_DIR="${BATS_TEST_TMPDIR}/image"
  mkdir -p "${IMAGE_DIR}/Test.app/Contents/MacOS"
  echo test >"${IMAGE_DIR}/Test.app/Contents/MacOS/Test"
  export IMAGE_DIR

  echo dmg | serve Test.dmg
  if command -v zip >/dev/null; then
    (cd "$IMAGE_DIR" && zip -qr "${CURL_SERVE_DIR}/Test.zip" Test.app)
  fi

  # attach copies IMAGE_DIR to the mount point, or fails with HDIUTIL_STATUS
  # shellcheck disable=SC2016 # expanded by the stub
  stub hdiutil '
if [ "$1" = attach ]; then
  [ "${HDIUTIL_STATUS:-0}" -eq 0 ] || exit "$HDIUTIL_STATUS"
  while [ $# -gt 0 ]; do
    if [ "$1" = -mountpoint ]; then cp -R "${IMAGE_DIR}/." "$2"; fi
    shift
  done
fi'
  # shellcheck disable=SC2016 # expanded by the stub
  stub codesign 'exit "${CODESIGN_STATUS:-0}"'
  # shellcheck disable=SC2016 # expanded by the stub
  stub spctl 'exit "${SPCTL_STATUS:-0}"'
}

assert_installed() {
  [ "$(cat "$CHECK_FILE")" = test ]
  assert_empty_dir "$TMPDIR"
}

assert_not_installed() {
  assert_empty_dir "$APPS_DIR"
  assert_empty_dir "$TMPDIR"
}

# assert_verified <dir> checks that the app was verified in dir before install
assert_verified() {
  grep -qE "^codesign --verify --deep --strict .*/$1/Test.app$" "$STUB_LOG"
  grep -qE "^spctl --assess --type execute .*/$1/Test.app$" "$STUB_LOG"
}

@test "install_dmg installs a verified app" {
  run hermetic install_dmg Test https://example.com/Test.dmg "$CHECK_FILE"
  [ "$status" -eq 0 ]
  assert_requested https://example.com/Test.dmg
  assert_verified mount
  assert_log_has "hdiutil detach -quiet $(grep -o '/[^ ]*/mount' "$STUB_LOG" | head -n 1)"
  assert_installed
}

@test "install_dmg skips an installed app" {
  mkdir -p "${CHECK_FILE%/*}"
  echo installed >"$CHECK_FILE"
  run hermetic install_dmg Test https://example.com/Test.dmg "$CHECK_FILE"
  [ "$status" -eq 0 ]
  assert_log_lacks "^curl "
  [ "$(cat "$CHECK_FILE")" = installed ]
}

@test "install_dmg fails on an HTTP error" {
  CURL_FAIL=Test.dmg run hermetic install_dmg Test https://example.com/Test.dmg "$CHECK_FILE"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to download Test"
  assert_log_lacks "^hdiutil "
  assert_not_installed
}

@test "install_dmg fails when the disk image doesn't mount" {
  HDIUTIL_STATUS=1 run hermetic install_dmg Test https://example.com/Test.dmg "$CHECK_FILE"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to mount the Test disk image"
  assert_not_installed
}

@test "install_dmg rejects an app with a bad code signature" {
  CODESIGN_STATUS=1 run hermetic install_dmg Test https://example.com/Test.dmg "$CHECK_FILE"
  [ "$status" -eq 1 ]
  assert_output_contains "Code signature verification failed"
  assert_log_lacks "^spctl "
  assert_log_has "hdiutil detach -quiet $(grep -o '/[^ ]*/mount' "$STUB_LOG" | head -n 1)"
  assert_not_installed
}

@test "install_dmg rejects an app Gatekeeper rejects" {
  SPCTL_STATUS=3 run hermetic install_dmg Test https://example.com/Test.dmg "$CHECK_FILE"
  [ "$status" -eq 1 ]
  assert_output_contains "Gatekeeper rejected"
  assert_not_installed
}

@test "install_zip installs a verified app" {
  command -v zip >/dev/null || skip "zip is not installed"
  run hermetic install_zip Test https://example.com/Test.zip "$CHECK_FILE"
  [ "$status" -eq 0 ]
  assert_requested https://example.com/Test.zip
  assert_verified extract
  assert_installed
}

@test "install_zip fails on an HTTP error" {
  CURL_FAIL=Test.zip run hermetic install_zip Test https://example.com/Test.zip "$CHECK_FILE"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to download Test"
  assert_not_installed
}

@test "install_zip fails on a download that isn't a zip archive" {
  echo "<html>error</html>" | serve Test.zip
  run hermetic install_zip Test https://example.com/Test.zip "$CHECK_FILE"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to unzip Test"
  assert_not_installed
}

@test "install_zip rejects an app with a bad code signature" {
  command -v zip >/dev/null || skip "zip is not installed"
  CODESIGN_STATUS=1 run hermetic install_zip Test https://example.com/Test.zip "$CHECK_FILE"
  [ "$status" -eq 1 ]
  assert_output_contains "Code signature verification failed"
  assert_not_installed
}

@test "install_zip rejects an app Gatekeeper rejects" {
  command -v zip >/dev/null || skip "zip is not installed"
  SPCTL_STATUS=3 run hermetic install_zip Test https://example.com/Test.zip "$CHECK_FILE"
  [ "$status" -eq 1 ]
  assert_output_contains "Gatekeeper rejected"
  assert_not_installed
}
