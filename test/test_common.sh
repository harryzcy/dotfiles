#!/usr/bin/env zsh

check_git() {
  check_command git
  check_file "$HOME/.gitconfig"
  check_file "$HOME/.gitignore_global"
}

check_ssh() {
  check_command ssh
  check_file "$HOME/.ssh/config"

  local kex alg
  kex=$(ssh -F "$HOME/.ssh/config" -G example.com 2>/dev/null | awk '$1 == "kexalgorithms" { print $2 }')
  for alg in ${(s:,:)kex}; do
    case $alg in
    mlkem768x25519-sha256 | sntrup761x25519-sha512 | sntrup761x25519-sha512@openssh.com) ;;
    *)
      echo "ssh key exchange $alg is not post-quantum"
      exit 1
      ;;
    esac
  done
}

check_zsh() {
  check_command zsh
  check_sym_link "$HOME/.zshrc"
  check_directory "$HOME/.oh-my-zsh"
}
