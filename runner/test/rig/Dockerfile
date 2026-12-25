# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# A Linux machine for a test on a computer that is none, such as a Mac: the runner and a Docker of its own in
# one container. It has to be privileged, so it is for a test and never the way to run a runner. The key of a
# model is given to it when it starts, by its name, and is in no layer. From the folder `runner`:
#
#     docker build --file test/rig/Dockerfile --tag mishka-runner-rig .
#     export MAKER_API_KEY
#     docker run --detach --name rig --privileged --memory 3g --cpus 2 \
#       --env MAKER_API_KEY --env MISHKA_RUNNER_OPENCODE_KEY=MAKER_API_KEY \
#       --env MISHKA_RUNNER_OPENCODE_MODEL=maker/some-model \
#       --env MISHKA_RUNNER_OPENCODE_ADDRESS=https://api.maker.example/v1 \
#       --env SITE_PORT=4000 mishka-runner-rig
#     docker logs --follow rig      # until it says that it is ready
#     docker exec --user runner rig mishka-runner pair --site http://localhost:4000 --code ABCD-1234
#     docker exec --user runner rig mishka-runner run
#
# `SITE_PORT` is the port of a site on the computer itself: in here it is at the same port of localhost.
# `docker rm --force --volumes rig` takes everything of it away but the image.

FROM hexpm/elixir:1.20.5-erlang-29.1.2-debian-trixie-20261123-slim AS release
ENV MIX_ENV=prod
WORKDIR /runner
RUN mix local.hex --force && mix local.rebar --force
COPY mix.exs mix.lock ./
RUN mix deps.get --only prod && mix deps.compile
COPY config config
COPY priv priv
COPY rel rel
COPY lib lib
RUN mix release

FROM debian:trixie-20261123-slim
RUN apt-get update \
  && apt-get install --yes --no-install-recommends \
    ca-certificates curl docker.io docker-cli git iptables libncurses6 libsctp1 libssl3t64 libstdc++6 procps socat \
  && rm -rf /var/lib/apt/lists/* \
  && useradd --create-home --groups docker runner
COPY --from=release /runner/_build/prod/rel/mishka_runner /opt/mishka_runner
COPY priv/image /opt/image
COPY test/rig/start.sh /usr/local/bin/rig-start
RUN chmod 755 /usr/local/bin/rig-start
ENV LANG=C.UTF-8 MISHKA_RUNNER_IMAGE=my-runner PATH=/opt/mishka_runner/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
VOLUME /var/lib/docker
CMD ["rig-start"]
