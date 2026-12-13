#!/usr/bin/env bats

load test_helper

VERSION=1.2.3
TARBALL="go${VERSION}.linux-amd64.tar.gz"

setup_file() {
  # throwaway gpg keys stand in for Google's signing key, so tests run offline;
  # a short home keeps gpg-agent's socket path under the macOS length limit
  GNUPGHOME=$(mktemp -d /tmp/bats-gpg.XXXXXX)
  export GNUPGHOME
  local n uid
  for n in 1 2; do
    uid="Test Key ${n} <key${n}@example.invalid>"
    gpg --batch --quiet --passphrase '' --quick-gen-key "$uid" ed25519 sign never 2>/dev/null
    export "GPG_KEY${n}_FPR=$(gpg --with-colons --fingerprint "$uid" | awk -F: '$1 == "fpr" { print $10; exit }')"
    export "GPG_KEY${n}_PUBLIC=$(gpg --armor --export "$uid")"
  done
}

teardown_file() {
  gpgconf --homedir "$GNUPGHOME" --kill all 2>/dev/null || true
  rm -rf "$GNUPGHOME"
}

setup() {
  setup_common
  unset DOWNLOAD_DIR
  stub_curl
  # sudo only logs, so extracting into /usr/local never happens
  stub sudo
  ZSH_BIN=$(command -v zsh)

  serve_release "$TARBALL" "go${VERSION}" 1
  echo "$GPG_KEY1_PUBLIC" | serve linux_signing_key.pub
}

# serve_release <tarball> <version in the archive> <signing key number>
# serves a Go release archive with its checksum and signature
serve_release() {
  local build="${BATS_TEST_TMPDIR}/build/$1"
  mkdir -p "${build}/go"
  printf '%s\ntime 2026-01-01T00:00:00Z\n' "$2" >"${build}/go/VERSION"
  tar -czf "${CURL_SERVE_DIR}/$1" -C "$build" go
  sha256 "${CURL_SERVE_DIR}/$1" | serve "$1.sha256"
  sign "$1" "$3"
}

# sign <served file> <key number> serves an armored detached signature for it
sign() {
  local fpr_var="GPG_KEY${2}_FPR"
  gpg --batch --quiet --yes --local-user "${!fpr_var}" --armor --detach-sign \
    --output "${CURL_SERVE_DIR}/$1.asc" "${CURL_SERVE_DIR}/$1"
}

# install_go is zsh code, so run it under zsh with the test key as Google's
run_install_go() {
  # shellcheck disable=SC2016 # expanded by zsh
  run hermetic "$ZSH_BIN" -f -c '
    source "$DOTFILE_DIR/shared/.functions_go.zsh"
    source "$DOTFILE_DIR/shared/.functions.sh"
    GOOGLE_LINUX_SIGNING_KEY_FINGERPRINT=$GPG_KEY1_FPR
    install_go "$@"' zsh "$@"
}

assert_not_installed() {
  assert_log_lacks "^sudo (rm|tar) "
  assert_empty_dir "$HOME"
  assert_empty_dir "$TMPDIR"
}

@test "install_go installs a verified release" {
  run_install_go "$VERSION"
  [ "$status" -eq 0 ]
  assert_log_has "curl -fL https://dl.google.com/go/${TARBALL} -o ${HOME}/${TARBALL}"
  assert_log_has "sudo rm -rf /usr/local/go"
  assert_log_has "sudo tar -C /usr/local -xzf ${HOME}/${TARBALL}"
  assert_empty_dir "$HOME"
  assert_empty_dir "$TMPDIR"
}

@test "install_go names the build by os and arch" {
  stub_uname Darwin arm64
  run_install_go "$VERSION"
  assert_log_has "curl -fsSL https://dl.google.com/go/go${VERSION}.darwin-arm64.tar.gz.sha256"
}

@test "install_go rejects a tarball that doesn't match its checksum" {
  echo tampered >>"${CURL_SERVE_DIR}/${TARBALL}"
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Checksum verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_go rejects a tampered tarball with a matching checksum" {
  echo tampered >>"${CURL_SERVE_DIR}/${TARBALL}"
  sha256 "${CURL_SERVE_DIR}/${TARBALL}" | serve "${TARBALL}.sha256"
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_go rejects a signature from another key" {
  sign "$TARBALL" 2
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_go rejects a downloaded signing key with the wrong fingerprint" {
  # the public key is downloaded too, so a swapped key with a matching signature must fail
  echo "$GPG_KEY2_PUBLIC" | serve linux_signing_key.pub
  sign "$TARBALL" 2
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_go rejects a signed archive of a different release" {
  # a genuinely signed older release served under the requested name
  serve_release "$TARBALL" go1.2.2 1
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Archive contains go1.2.2, expected go${VERSION}"
  assert_not_installed
}

@test "install_go fails when the checksum is missing" {
  CURL_FAIL="*.sha256" run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to fetch checksum for ${TARBALL}"
  assert_log_lacks "^curl -fL "
  assert_not_installed
}

@test "install_go fails when the checksum is malformed" {
  echo "<html>not found</html>" | serve "${TARBALL}.sha256"
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to fetch checksum for ${TARBALL}"
  assert_not_installed
}

@test "install_go fails when the tarball download fails" {
  CURL_FAIL="$TARBALL" run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Failed to download https://dl.google.com/go/${TARBALL}"
  assert_not_installed
}

@test "install_go fails when the signature download fails" {
  CURL_FAIL="*.asc" run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Signature verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_go fails without gpg" {
  hide gpg
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "gpg and gpgv are required to verify the download"
  assert_log_lacks "^curl "
}

@test "install_go fails without sha256sum or shasum" {
  hide sha256sum shasum
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Checksum verification failed for ${TARBALL}"
  assert_not_installed
}

@test "install_go rejects an unsupported architecture" {
  stub_uname Linux riscv64
  run_install_go "$VERSION"
  [ "$status" -eq 1 ]
  assert_output_contains "Unsupported architecture: riscv64"
  assert_log_lacks "^curl "
}

@test "install_go requires a version" {
  run_install_go
  [ "$status" -eq 1 ]
  [ "$output" = "Usage: install_go <version>" ]
  assert_log_lacks "^(curl|sudo) "
}
