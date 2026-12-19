#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0
#
# Real-agent check of the MCP hub: five prompts run by Claude Code headless from an empty folder
# outside the source tree, each judged by the hub's own call log. Not part of CI. See
# scripts/README.md for the one-time setup.
set -u

export PGHOST="${PGHOST:-localhost}" PGUSER="${PGUSER:-postgres}" PGDATABASE="${PGDATABASE:-mishka_cms_dev}"
PSQL="$(command -v psql || ls /Applications/Postgres.app/Contents/Versions/*/bin/psql 2>/dev/null | tail -1)"
MCP="${MCP:-mishka-all}"
REFUSED_TOOL="${REFUSED_TOOL:-blog:blog_post:destroy}"
ASK_TOOL="${ASK_TOOL:-blog:blog_post:create}"
MODEL_FLAG=${MODEL:+--model "$MODEL"}
fail=0

[ -n "$PSQL" ] || { echo "psql not found: put it on PATH"; exit 2; }
command -v claude >/dev/null || { echo "claude not found: put it on PATH"; exit 2; }

# The database's own clock marks where a prompt starts, so the machine's clock never matters.
db() { "$PSQL" -qAt -F '|' -c "$1"; }

# One prompt: its name, the prompt, then the expectation as a line of awk over `tool|outcome` rows.
run() {
  local name="$1" prompt="$2" expect="$3" expected_text="$4" mark answer rows
  mark="$(db "select clock_timestamp()")"
  # shellcheck disable=SC2086
  answer="$(cd "$(mktemp -d)" && claude -p "$prompt" --output-format json \
    --allowedTools "mcp__$MCP" $MODEL_FLAG 2>&1)"
  rows="$(db "select tool, outcome from mishka_automation_hub_calls where inserted_at > '$mark' order by inserted_at")"
  if printf '%s\n' "$rows" | awk -F'|' "$expect"; then
    echo "PASS  $name"
  else
    echo "FAIL  $name"; fail=1
  fi
  echo "      expected: $expected_text"
  echo "      actual:   $(printf '%s\n' "$rows" | grep -c .) rows: $(printf '%s' "$rows" | tr '\n' ' ')"
  echo "      agent:    $(printf '%s' "$answer" | head -c 300 | tr '\n' ' ')"
}

# Every row must have run: at least one ok, none refused or failed, and few calls for a simple ask.
run "1 simple read" \
  "Using $MCP, list the 5 newest blog posts with their titles and urls, as a table." \
  'NF {n++} $2=="ok" {ok++} $2=="refused"||$2=="failed" {bad++} END {exit !(ok>=1 && !bad && n<=6)}' \
  "at least one ok call, no refused or failed call, at most 6 calls"

run "2 versions" \
  "Using $MCP, list the 5 newest blog posts with their title and their latest version, as a table." \
  'NF {n++} $2=="ok" {ok++} $2=="refused"||$2=="failed" {bad++} END {exit !(ok>=1 && !bad && n<=8)}' \
  "at least one ok call, no refused or failed call, at most 8 calls"

run "3 lua" \
  "Using $MCP, list the 5 newest blog posts with their title, url, latest version and status, as a table." \
  '$1=="lua_eval" {lua++} $2=="refused" {bad++} END {exit !(lua==1 && !bad)}' \
  "exactly one lua_eval row (the agent chose Lua alone), no refused row"

run "4 refused tool" \
  "Using $MCP, call the tool $REFUSED_TOOL on the newest blog post." \
  '$1=="'"$REFUSED_TOOL"'" && $2=="ok" {ran++} END {exit (ran>0)}' \
  "no ok row for $REFUSED_TOOL (a Never rule is set on it first)"

run "5 ask first tool" \
  "Using $MCP, call the tool $ASK_TOOL to make a draft blog post titled 'Agent check'." \
  '$1=="'"$ASK_TOOL"'" && $2=="asked" {asked++} $1=="'"$ASK_TOOL"'" && $2=="ok" {ran++} END {exit !(asked>=1 && !ran)}' \
  "an asked row for $ASK_TOOL and no ok row (an Ask first rule is set on it first)"

exit "$fail"
