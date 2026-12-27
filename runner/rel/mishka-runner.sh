#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# The command of a release. What was typed reaches the program as its arguments, never as code.
# It may be called through a link, such as one in ~/.local/bin.
self=$0
while [ -L "$self" ]; do
  link=$(readlink "$self")
  case $link in
    /*) self=$link ;;
    *) self=$(dirname -- "$self")/$link ;;
  esac
done
here=$(CDPATH= cd -- "$(dirname -- "$self")" && pwd)

# A release opens a port for other nodes unless it is told not to.
# Without that port its cookie opens nothing, so a release has none, and its script only wants a word there.
RELEASE_DISTRIBUTION=none
RELEASE_COOKIE=no-other-nodes
export RELEASE_DISTRIBUTION RELEASE_COOKIE

# Names of files are UTF-8, also on a computer whose language is set to nothing.
ELIXIR_ERL_OPTIONS="${ELIXIR_ERL_OPTIONS:-} +fnu"
export ELIXIR_ERL_OPTIONS

exec "$here/mishka_runner" eval 'MishkaRunner.CLI.release()' "$@"
