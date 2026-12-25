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
RELEASE_DISTRIBUTION=none
export RELEASE_DISTRIBUTION

exec "$here/mishka_runner" eval 'MishkaRunner.CLI.release()' "$@"
