#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# try.sh <folder with the file>
#
# Starts the packed runner in a plain container of Debian or Ubuntu, with the two packages it asks for.
set -eu

if command -v elixir || command -v erl; then
  echo "This system has Elixir or Erlang, so it proves nothing." >&2
  exit 1
fi

apt-get update -qq
apt-get install -qq --yes --no-install-recommends ca-certificates libssl3 >/dev/null

cd "$(mktemp -d)"
tar -xzf "$1"/mishka-runner-*-linux-"$(uname -m)".tar.gz
runner=$(echo "$PWD"/mishka-runner-*/bin/mishka-runner)

"$runner" version
"$runner" status | grep "not paired yet"
