#!/usr/bin/env bash
# Gives SSH sessions the job's environment: PATH and the named toolchain
# variables are written to ~/.debug-ssh-env, quoted by printf %q, and every
# login and non-login shell sources that file. The session starts in
# GITHUB_WORKSPACE. The session gets the job's toolchain, never its secrets:
# no other variable is written.
#
# Env: HOME, PATH, GITHUB_WORKSPACE, and the toolchain variables the job holds
# (FVM_*, PUB_CACHE, CARGO_HOME, RUSTUP_HOME, ANDROID_*, JAVA_HOME,
# DEVELOPER_DIR, FLUTTER_*).
# Prints one line: how many lines the file has and where it is.
#
# The offline test is write_session_env_test.sh; HOME is its only override.
set -euo pipefail

f="$HOME/.debug-ssh-env"
{
  printf 'export PATH=%q\n' "$PATH"
  for v in $(compgen -e | grep -E '^(FVM_|PUB_CACHE$|CARGO_HOME$|RUSTUP_HOME$|ANDROID_|JAVA_HOME$|DEVELOPER_DIR$|FLUTTER_)'); do
    printf 'export %s=%q\n' "$v" "${!v}"
  done
  printf 'cd %q 2>/dev/null || true\n' "$GITHUB_WORKSPACE"
} > "$f"
for rc in .bashrc .bash_profile .zshenv .profile; do
  grep -qs debug-ssh-env "$HOME/$rc" || echo '[ -f ~/.debug-ssh-env ] && . ~/.debug-ssh-env' >> "$HOME/$rc"
done
echo "session env: $(wc -l < "$f") lines in $f"
