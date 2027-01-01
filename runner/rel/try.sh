#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# try.sh <folder with the file>
#
# Starts the packed runner in a plain container of Debian or Ubuntu, with the two packages it asks for, and sees
# that everything in the file has its licence beside it.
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

cd mishka-runner-*
for name in erlang asmjit pcre2 ryu stl zlib zstd unicode elixir $(ls lib); do
  case $name in
    asn1-* | compiler-* | crypto-* | kernel-* | public_key-* | sasl-* | ssl-* | stdlib-*) name=erlang ;;
    elixir-* | iex-* | logger-*) name=elixir ;;
  esac

  if ! ls "licenses/${name%-*}/"LICEN* >/dev/null 2>&1; then
    echo "There is no licence of $name in the file." >&2
    exit 1
  fi
done
