#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# launch.sh <seconds> <room> <look> <folder> <program> [argument]…
#
# Runs the program in a process group of its own, with <folder>/input as its input and the end of what
# it complains about in <folder>/errors. It ends the whole group (TERM, and KILL after <seconds>) as
# soon as a line, or the end, comes in here: so a stop reaches everything the program started, and
# nothing goes on without the runner when the runner itself dies. It ends it too once <folder> holds
# more than <room> kilobytes, which it looks at every <look> seconds; then there is a file <folder>/full.

seconds=$1
room=$2
look=$3
folder=$4
shift 4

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

# A program that complains without an end must not fill the disk, so only the last of it is written. It
# comes to tail through a pipe with no name: some open the file behind their input again, and for a program
# that is over nobody would ever write to that. Some tails drop one piece for every piece they read,
# whatever their sizes, so dd hands them equal ones: then what is kept is never more than about double.
said="$folder/said-$$"
rm -f "$folder/full"
mkfifo -m 600 "$said"
sh -c 'echo $$ >"$1/reader"; exec cat "$2"' sh "$folder" "$said" |
  dd ibs=8192 obs=4096 | tail -c 100000 >"$folder/errors" &
last=$!

if command -v setsid >/dev/null 2>&1; then
  setsid "$@" <"$folder/input" 2>"$said" 3<&- &
else
  set -m
  "$@" <"$folder/input" 2>"$said" 3<&- &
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

{
  while sleep "$look"; do
    used=$(du -sk "$folder" | tail -n 1 | cut -f 1)
    [ "${used:-0}" -gt "$room" ] || continue
    : >"$folder/full"
    kill -s TERM -- "-$group"
    sleep "$seconds"
    kill -s KILL -- "-$group"
    break
  done
} >/dev/null &

measurer=$!

wait "$group"
code=$?

# What the program left running has nobody to read it any more.
kill -s KILL -- "-$group"
kill -s KILL "$watcher" "$measurer"

# A program that left the group may still hold what it complains to. It has its seconds, then nobody listens.
{
  sleep "$seconds"
  kill -s KILL "$(cat "$folder/reader")"
} >/dev/null &

late=$!
wait "$last"
kill -s KILL "$late"
rm -f "$folder/group" "$folder/reader" "$said"
exit "$code"
