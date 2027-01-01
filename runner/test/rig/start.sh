#!/bin/sh
# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Starts the Docker of the rig, the way to a site on the computer around it, and builds the example image.
set -eu

# A group of processes that has members of its own can give its groups no limits, so all move one down.
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
  mkdir -p /sys/fs/cgroup/rig
  xargs -rn1 </sys/fs/cgroup/cgroup.procs >/sys/fs/cgroup/rig/cgroup.procs || :
  sed -e 's/ / +/g' -e 's/^/+/' </sys/fs/cgroup/cgroup.controllers >/sys/fs/cgroup/cgroup.subtree_control
fi

# A container that was stopped leaves both behind, and with either the next Docker does not come up.
rm -f /var/run/docker.pid /run/docker/containerd/containerd.pid
dockerd >/var/log/dockerd.log 2>&1 &

if [ -n "${SITE_PORT:-}" ]; then
  socat "TCP-LISTEN:$SITE_PORT,bind=127.0.0.1,reuseaddr,fork" "TCP:host.docker.internal:$SITE_PORT" &
fi

tries=0
until docker info >/dev/null 2>&1; do
  tries=$((tries + 1))
  [ "$tries" -lt 60 ] || { tail -n 20 /var/log/dockerd.log; exit 1; }
  sleep 1
done

docker image inspect "$MISHKA_RUNNER_IMAGE" >/dev/null 2>&1 ||
  docker build --tag "$MISHKA_RUNNER_IMAGE" /opt/image

echo "The rig is ready."
wait
