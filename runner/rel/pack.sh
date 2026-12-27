#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# pack.sh <release> <to>
#
# Packs a release as mishka-runner-<version>-linux-<processor>.tar.gz, the processor in the words of
# `uname -m`. Names, owners and times are the same on each computer; the time is SOURCE_DATE_EPOCH.
set -eu

: "${SOURCE_DATE_EPOCH:?the time of the commit, in seconds}"

release=$1
to=$2
version=$(cut -d' ' -f2 "$release/releases/start_erl.data")
name=mishka-runner-$version

mkdir -p "$to"
tar --create --directory "$release" --transform "s,^\.,$name," \
  --sort=name --format=gnu --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner --mode=go-w . |
  gzip --best --no-name >"$to/$name-linux-$(uname -m).tar.gz"
