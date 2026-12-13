#!/usr/bin/env bats

load test_helper

VERSION=2.0.0

setup() {
  # install_gh is Linux-only and checks the download with GNU sha256sum -c
  [ "$(uname)" = Linux ] || skip "install_gh only supports Linux"

  setup_common
  stub_curl
  # shellcheck source=SCRIPTDIR/../../shared/.functions.sh
  source "${DOTFILE_DIR}/shared/.functions.sh"
  # install into a scratch copy of the repo's dot/bin
  DOTFILE_DIR="${BATS_TEST_TMPDIR}/dotfiles"

  serve_release amd64
  serve_release arm64
}

# serve_release <arch> serves a gh release archive and adds it to the checksum file
serve_release() {
  local name="gh_${VERSION}_linux_$1"
  local build="${BATS_TEST_TMPDIR}/build"
  mkdir -p "${build}/${name}/bin"
  printf '#!/bin/sh\necho "gh version %s"\n' "$VERSION" >"${build}/${name}/bin/gh"
  tar -czf "${CURL_SERVE_DIR}/${name}.tar.gz" -C "$build" "$name"
  echo "$(sha256 "${CURL_SERVE_DIR}/${name}.tar.gz")  ${name}.tar.gz" >>"${CURL_SERVE_DIR}/gh_${VERSION}_checksums.txt"
}

assert_not_installed() {
  [ ! -e "${DOTFILE_DIR}/dot/bin/gh" ]
  assert_empty_dir "$TMPDIR"
}

@test "install_gh installs a verified release" {
  run hermetic install_gh "$VERSION"
  [ "$status" -eq 0 ]
  assert_log_has "curl -sfL -O https://github.com/cli/cli/releases/download/v${VERSION}/gh_${VERSION}_linux_amd64.tar.gz -O https://github.com/cli/cli/releases/download/v${VERSION}/gh_${VERSION}_checksums.txt"
  [ -x "${DOTFILE_DIR}/dot/bin/gh" ]
  [ "$("${DOTFILE_DIR}/dot/bin/gh")" = "gh version ${VERSION}" ]
  assert_empty_dir "$TMPDIR"
}

@test "install_gh downloads the arm64 build on aarch64" {
  stub_uname Linux aarch64
  run hermetic install_gh "$VERSION"
  [ "$status" -eq 0 ]
  assert_log_has "curl -sfL -O https://github.com/cli/cli/releases/download/v${VERSION}/gh_${VERSION}_linux_arm64.tar.gz -O https://github.com/cli/cli/releases/download/v${VERSION}/gh_${VERSION}_checksums.txt"
}

@test "install_gh rejects a tampered archive" {
  echo tampered >>"${CURL_SERVE_DIR}/gh_${VERSION}_linux_amd64.tar.gz"
  run hermetic install_gh "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to fetch and verify gh_${VERSION}_linux_amd64.tar.gz"
  assert_not_installed
}

@test "install_gh rejects a checksum file that doesn't list the archive" {
  grep -v linux_amd64 "${CURL_SERVE_DIR}/gh_${VERSION}_checksums.txt" >"${BATS_TEST_TMPDIR}/checksums.txt"
  serve "gh_${VERSION}_checksums.txt" "${BATS_TEST_TMPDIR}/checksums.txt"
  run hermetic install_gh "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to fetch and verify"
  assert_not_installed
}

@test "install_gh doesn't accept another archive's checksum" {
  # the arm64 line renamed to the amd64 archive must not verify it
  sed -n "s/linux_arm64/linux_amd64/p" "${CURL_SERVE_DIR}/gh_${VERSION}_checksums.txt" >"${BATS_TEST_TMPDIR}/checksums.txt"
  serve "gh_${VERSION}_checksums.txt" "${BATS_TEST_TMPDIR}/checksums.txt"
  run hermetic install_gh "$VERSION"
  [ "$status" -eq 1 ]
  assert_not_installed
}

@test "install_gh fails when a download fails" {
  CURL_FAIL="gh_${VERSION}_checksums.txt" run hermetic install_gh "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to fetch and verify"
  assert_not_installed
}

@test "install_gh fails without sha256sum" {
  hide sha256sum
  run hermetic install_gh "$VERSION"
  [ "$status" -eq 1 ]
  assert_not_installed
}

@test "install_gh requires a version" {
  run hermetic install_gh
  [ "$status" -eq 1 ]
  [ "$output" = "Usage: install_gh <version>" ]
  assert_log_lacks "^curl "
}

@test "install_gh refuses to run on macOS" {
  stub_uname Darwin arm64
  run hermetic install_gh "$VERSION"
  [ "$status" -eq 1 ]
  [ "$output" = "install_gh only supports linux, use homebrew on macOS" ]
  assert_log_lacks "^curl "
}
