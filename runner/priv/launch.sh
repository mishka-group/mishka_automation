#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# launch.sh <seconds> <folder> <program> [argument]…
#
# Runs the program in a process group of its own, with <folder>/input as its input and what it
# complains about in <folder>/errors. It ends the whole group (TERM, and KILL after <seconds>) as
# soon as a line, or the end, comes in here: so a stop reaches everything the program started, and
# nothing goes on without the runner when the runner itself dies.

seconds=$1
folder=$2
shift 2

# The shell's own remarks about what was ended are for nobody.
exec 3<&0 2>/dev/null

# The one before, which a runner that died left behind, has its seconds to end. Two of them would
# write in the same copy.
if before=$(cat "$folder/group"); then
  tries=$((seconds * 10 + 10))
  while [ "$tries" -gt 0 ] && kill -s 0 -- "-$before"; do
    sleep 0.1
    tries=$((tries - 1))
  done
fi

if command -v setsid >/dev/null 2>&1; then
  setsid "$@" <"$folder/input" 2>"$folder/errors" 3<&- &
else
  set -m
  "$@" <"$folder/input" 2>"$folder/errors" 3<&- &
  set +m
fi

group=$!
echo "$group" >"$folder/group"

# From here on only the end of the program ends this one.
trap '' HUP INT TERM

{
  read -r _ <&3
  kill -s TERM -- "-$group"
  sleep "$seconds"
  kill -s KILL -- "-$group"
} >/dev/null &

watcher=$!
exec 3<&-

wait "$group"
code=$?

# What the program left running has nobody to read it any more.
kill -s KILL -- "-$group"
kill -s KILL "$watcher"
rm -f "$folder/group"
exit "$code"
