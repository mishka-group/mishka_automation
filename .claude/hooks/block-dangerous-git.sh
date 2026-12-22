#!/bin/bash
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
#
# Refuses the git commands that lose work, any force push, and a push to master (owner, 2026-12-22:
# branches are pushed, master changes only through a PR). It reads the text of the command, so it stops
# a slip and not a person who means to get around it. Exit 2 refuses and tells the agent why.
# The test is test/mishka_automation/agent_files_test.exs.
set -f
INPUT=$(jq -r '(.cwd // ""), (.tool_input.command // "")')
DIR=${INPUT%%$'\n'*}
COMMAND=${INPUT#*$'\n'}
[ -n "$DIR" ] || DIR=$PWD

refuse() {
  echo "BLOCKED: $1. Hand it to the owner instead of trying another spelling." >&2
  exit 2
}

# One simple command a line: here-document bodies dropped, quotes taken off, and a separator inside
# quotes kept from cutting a commit message in two.
simple_commands() {
  awk '
    skip != "" { line = $0; gsub(/^[ \t]+|[ \t]+$/, "", line); if (line == skip) skip = ""; next }
    { text = text $0 "\n" }
    match($0, /<<-?[ \t]*["\047\\]?[A-Za-z_]+/) {
      skip = substr($0, RSTART, RLENGTH); gsub(/^<<-?[ \t]*["\047\\]?/, "", skip)
    }
    END {
      gsub(/\\\n/, " ", text)
      for (i = 1; i <= length(text); i++) {
        c = substr(text, i, 1)
        if (quote != "") { if (c == quote) quote = ""; else out = out (c ~ /[\n;&|()`]/ ? " " : c) }
        else if (c == "\"" || c == "\047") quote = c
        else out = out (c ~ /[;&|()`{}]/ ? "\n" : c)
      }
      print out
    }'
}

to_master() {
  local ref=${1##*:}
  case "${ref#refs/heads/}" in master | main) return 0 ;; esac
  return 1
}

check_push() {
  local dir=$1 refs=0 remote="" arg branch
  shift
  branch=$(git -C "$dir" symbolic-ref --short -q HEAD 2>/dev/null)
  while [ $# -gt 0 ]; do
    arg=$1
    shift
    case "$arg" in
      --force* | +* | --mirror) refuse "a force push rewrites what others have" ;;
      --all | --branches) refuse "this pushes master too; name the branch" ;;
      --tags | --follow-tags | refs/tags/* | v[0-9]*.[0-9]*) refuse "a tag starts a release, which is the owner's" ;;
      --delete | -d | :*) refuse "deleting a branch on the server can lose work" ;;
      -o | --push-option | --repo | --receive-pack | --exec) shift ;;
      --*) ;;
      -*f*) refuse "a force push rewrites what others have" ;;
      -*) ;;
      *)
        if [ -z "$remote" ]; then
          remote=$arg
        else
          refs=$((refs + 1))
          to_master "$arg" && refuse "master changes only through a PR; push a branch"
          case "$arg" in HEAD | @) to_master "$branch" && refuse "this is master, which changes only through a PR" ;; esac
        fi
        ;;
    esac
  done
  [ "$refs" -gt 0 ] || ! to_master "$branch" || refuse "this is master, which changes only through a PR"
}

check_git() {
  local dir=$DIR sub args
  while [ $# -gt 0 ]; do
    case "$1" in
      -C) case "$2" in /*) dir=$2 ;; *) dir=$dir/$2 ;; esac; shift 2 || return ;;
      -c | --git-dir | --work-tree | --namespace) shift 2 || return ;;
      -*) shift ;;
      *) break ;;
    esac
  done
  sub=$1
  shift
  args=" $* "
  case "$sub" in
    push) check_push "$dir" "$@" ;;
    reset) case "$args" in *" --hard"*) refuse "a hard reset loses uncommitted work" ;; esac ;;
    clean) case "$args" in *" --dry-run "* | *" -n "*) ;; *) refuse "git clean deletes files git does not hold" ;; esac ;;
    branch) case "$args" in *" -D"* | *" -d"*" -f"* | *" -f"*" -d"* | *" --delete"*" --force"* | *" --force"*" --delete"*) refuse "this deletes a branch that may not be merged" ;; esac ;;
    checkout | switch) case "$args" in *" . "* | *" -- "* | *" -f "* | *" --force "* | *" --discard-changes "*) refuse "this throws uncommitted changes away" ;; esac ;;
    restore) case "$args" in *" . "* | *" :/ "*) refuse "this throws uncommitted changes away" ;; esac ;;
    stash) case "$args" in " drop "* | " clear "*) refuse "a dropped stash is lost work" ;; esac ;;
  esac
}

while read -r -a words; do
  [ ${#words[@]} -gt 0 ] || continue
  if [ "${words[0]}" = cd ] && [ -n "${words[1]}" ]; then
    case "${words[1]}" in /*) DIR=${words[1]} ;; *) DIR=$DIR/${words[1]} ;; esac
    continue
  fi
  for i in "${!words[@]}"; do
    case "${words[$i]}" in
      git | */git)
        check_git "${words[@]:$((i + 1))}"
        # The rest of a git command is its arguments; only a shell's text may hold a second command.
        case " ${words[*]} " in *"sh -c "* | " eval "*) ;; *) break ;; esac
        ;;
    esac
  done
done < <(printf '%s\n' "$COMMAND" | simple_commands)
exit 0
