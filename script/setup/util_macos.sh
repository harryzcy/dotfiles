#!/usr/bin/env bash

install_homebrew() {
  if ! command -v brew &>/dev/null; then
    echo "installing homebrew"
    # pinned to a Homebrew/install commit, which Renovate updates
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/0a396a4ee5b538f409de666af904fa0570b53949/install.sh)"
  fi
}

run_brew_install() {
  package_name=$1

  if ! command -v brew &>/dev/null; then
    echo "brew is not installed"
    exit 1
  fi

  if brew list "$package_name" &>/dev/null; then
    echo "already installed: $package_name"
  else
    echo "installing $package_name"
    brew install "$package_name"
  fi
}

iina_latest_version() {
  curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/iina/iina/releases/latest | sed 's|.*/tag/||'
}

# verify_app <app path> checks an app's code signature and Gatekeeper assessment
verify_app() {
  if ! codesign --verify --deep --strict "$1"; then
    echo "Code signature verification failed for $1"
    return 1
  fi
  if ! spctl --assess --type execute "$1"; then
    echo "Gatekeeper rejected $1"
    return 1
  fi
}

# install_dmg <name> <url> <check file> installs the app that check file is in
# from a disk image, after verifying it, unless check file already exists
install_dmg() {
  package_name="$1"
  url="$2"
  check_file="$3"
  app_path="${check_file%%.app/*}.app"

  if [ -f "$check_file" ]; then
    return 0
  fi

  echo "installing $package_name"
  tmp_dir=$(mktemp -d)
  if ! curl -fsSL -o "${tmp_dir}/${package_name}.dmg" "$url"; then
    echo "Failed to download $package_name"
    rm -rf "$tmp_dir"
    return 1
  fi
  mount_dir="${tmp_dir}/mount"
  mkdir "$mount_dir"
  if ! hdiutil attach -nobrowse -readonly -mountpoint "$mount_dir" "${tmp_dir}/${package_name}.dmg" >/dev/null; then
    echo "Failed to mount the $package_name disk image"
    rm -rf "$tmp_dir"
    return 1
  fi

  result=1
  if verify_app "${mount_dir}/${app_path##*/}" && cp -R "${mount_dir}/${app_path##*/}" "${app_path%/*}"; then
    result=0
  fi
  hdiutil detach -quiet "$mount_dir"
  rm -rf "$tmp_dir"
  return $result
}

# install_zip <name> <url> <check file> installs the app that check file is in
# from a zip archive, after verifying it, unless check file already exists
install_zip() {
  package_name="$1"
  url="$2"
  check_file="$3"
  app_path="${check_file%%.app/*}.app"

  if [ -f "$check_file" ]; then
    return 0
  fi

  echo "installing $package_name"
  tmp_dir=$(mktemp -d)
  if ! curl -fsSL -o "${tmp_dir}/${package_name}.zip" "$url"; then
    echo "Failed to download $package_name"
    rm -rf "$tmp_dir"
    return 1
  fi
  if ! unzip -q "${tmp_dir}/${package_name}.zip" -d "${tmp_dir}/extract"; then
    echo "Failed to unzip $package_name"
    rm -rf "$tmp_dir"
    return 1
  fi

  result=1
  if verify_app "${tmp_dir}/extract/${app_path##*/}" && cp -R "${tmp_dir}/extract/${app_path##*/}" "${app_path%/*}"; then
    result=0
  fi
  rm -rf "$tmp_dir"
  return $result
}
