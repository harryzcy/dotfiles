#!/usr/bin/env bats

load test_helper

VERSION=0.14.0
TARBALL="zig-x86_64-linux-${VERSION}.tar.xz"

setup_file() {
  # throwaway minisign keys stand in for the Zig signing key, so tests run offline
  local n
  for n in 1 2; do
    minisign -G -W -p "${BATS_FILE_TMPDIR}/key${n}.pub" -s "${BATS_FILE_TMPDIR}/key${n}.sec" >/dev/null
  done
}

setup() {
  setup_common
  unset DOWNLOAD_DIR
  stub_curl
  stub sudo
  # extracting into /usr/local/zig is the step under sudo's chmod, so tar only logs
  stub tar
  # shellcheck source=SCRIPTDIR/../../shared/.functions.sh
  source "${DOTFILE_DIR}/shared/.functions.sh"
  ZIG_MINISIGN_PUBLIC_KEY=$(minisign_public_key 1)

  echo "https://mirror.invalid/zig" | serve community-mirrors.txt
  echo "zig ${VERSION}" | serve "$TARBALL"
  serve_signature "$TARBALL" 1 "$TARBALL"
}

minisign_public_key() {
  tail -n 1 "${BATS_FILE_TMPDIR}/key$1.pub"
}

# serve_signature <served tarball> <key number> <file name in the trusted comment>
serve_signature() {
  minisign -S -s "${BATS_FILE_TMPDIR}/key$2.sec" -m "${CURL_SERVE_DIR}/$1" \
    -x "${CURL_SERVE_DIR}/$1.minisig" -t "timestamp:1700000000	file:$3	hashed" >/dev/null
}

assert_not_installed() {
  assert_log_lacks "^tar "
  assert_log_lacks "^sudo mkdir"
  assert_empty_dir "$HOME"
}

@test "install_zig installs a verified release" {
  run hermetic install_zig "$VERSION"
  [ "$status" -eq 0 ]
  assert_log_has "curl -L https://mirror.invalid/zig/${TARBALL} -o ${HOME}/${TARBALL}"
  assert_log_has "sudo mkdir -p /usr/local/zig"
  assert_log_has "tar -C /usr/local/zig -xf ${HOME}/${TARBALL} --strip-components=1"
  assert_empty_dir "$HOME"
}

@test "install_zig downloads to DOWNLOAD_DIR" {
  mkdir "${BATS_TEST_TMPDIR}/downloads"
  DOWNLOAD_DIR="${BATS_TEST_TMPDIR}/downloads" run hermetic install_zig "$VERSION"
  [ "$status" -eq 0 ]
  assert_log_has "tar -C /usr/local/zig -xf ${BATS_TEST_TMPDIR}/downloads/${TARBALL} --strip-components=1"
  assert_empty_dir "${BATS_TEST_TMPDIR}/downloads"
}

@test "install_zig names the build by os and arch" {
  local tarball="zig-aarch64-macos-${VERSION}.tar.xz"
  echo "zig ${VERSION}" | serve "$tarball"
  serve_signature "$tarball" 1 "$tarball"
  stub_uname Darwin arm64
  run hermetic install_zig "$VERSION"
  [ "$status" -eq 0 ]
  assert_log_has "curl -L https://mirror.invalid/zig/${tarball} -o ${HOME}/${tarball}"
}

@test "install_zig rejects a tampered tarball" {
  echo tampered >>"${CURL_SERVE_DIR}/${TARBALL}"
  run hermetic install_zig "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_zig rejects a signature for a different release" {
  # validly signed, but the trusted comment names another release
  serve_signature "$TARBALL" 1 "zig-x86_64-linux-0.13.0.tar.xz"
  run hermetic install_zig "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature is for a different file than ${TARBALL}"
  assert_not_installed
}

@test "install_zig rejects a signature from another key" {
  serve_signature "$TARBALL" 2 "$TARBALL"
  run hermetic install_zig "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_zig fails without minisign" {
  hide minisign
  run hermetic install_zig "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_zig fails when the tarball download fails" {
  CURL_FAIL="$TARBALL" run hermetic install_zig "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to download https://mirror.invalid/zig/${TARBALL}"
  assert_not_installed
}

@test "install_zig fails when the signature download fails" {
  CURL_FAIL="*.minisig" run hermetic install_zig "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_zig rejects an unsupported architecture" {
  stub_uname Linux riscv64
  run hermetic install_zig "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Unsupported architecture: riscv64"
  assert_log_lacks "^curl "
}

@test "install_zig requires a version" {
  run hermetic install_zig
  [ "$status" -eq 1 ]
  [ "$output" = "Usage: install_zig <version>" ]
  assert_log_lacks "^(curl|sudo) "
}
