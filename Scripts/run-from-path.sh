#!/bin/sh
# Broker for the key helper: runs a program found on your PATH.
#
# A sandboxed app may only run scripts from its own scripts folder, and it
# runs them with a bare PATH (/usr/bin:/bin:/usr/sbin:/sbin). Put this file
# in that folder (install.sh does) and the app uses it to look a program up
# the way your terminal does. In Settings you just name the program:
#
#   Key helper:  my-token-tool --json
#
# Whatever the program prints is the helper's output: the token alone, or
# JSON such as {"token": "...", "base_url": "..."}.
#
# Know what this allows: with this file installed, the Key helper field can
# run any program on your PATH with any arguments, with your user rights.

if [ $# -eq 0 ]; then
  echo "run-from-path.sh: name the program to run, e.g. run-from-path.sh my-token-tool" >&2
  exit 64
fi

# The PATH your login shell sets up. The shell is asked for it separately so
# that anything it prints at start-up (a banner, a prompt) cannot end up in
# the helper's output.
shell="${SHELL:-/bin/zsh}"
user_path="$("$shell" -lic 'printf "\n%s\n" "$PATH"' 2>/dev/null </dev/null | tail -n 1)"

# The usual places as well, in case the shell could not be asked.
PATH="${user_path:+$user_path:}$HOME/.local/bin:$HOME/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

# A leading ~/ is not expanded for us; do it here.
case "$1" in
  "~/"*) first="$HOME/${1#\~/}"; shift; set -- "$first" "$@" ;;
esac

program="$1"
if ! command -v "$program" >/dev/null 2>&1; then
  echo "'$program' was not found on your PATH." >&2
  exit 127
fi

exec "$@"
