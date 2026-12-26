# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Makes the file people download: the runner with its own Erlang, for Linux on the processor this runs on. The
# same commit gives the same bytes: the image and the dependencies are fixed, and no time of the build is in it.
# From the folder `runner`, with the time of the commit:
#
#     docker build --file rel/Dockerfile --output dist \
#       --build-arg SOURCE_DATE_EPOCH="$(git log -1 --format=%ct)" .
#
# On a computer with the other processor add `--platform linux/amd64 --build-arg ERL_FLAGS="+JMsingle true"`: without
# the flag Erlang does not start in Docker's emulation.
#
# Ubuntu 22.04 is the oldest system it is for: what is built on it runs on newer ones too, not the other way.

FROM hexpm/elixir:1.20.5-erlang-29.1.2-ubuntu-jammy-20261110@sha256:512bebc1f85e2a8c845ca92522da386b62d695495b1631b4ca3bb09a96199eb4 AS build
ARG SOURCE_DATE_EPOCH
ARG ERL_FLAGS
ENV MIX_ENV=prod LANG=C.UTF-8 ERL_COMPILER_OPTIONS=deterministic
WORKDIR /runner
RUN mix local.hex --force && mix local.rebar --force
COPY mix.exs mix.lock ./
RUN mix deps.get --only prod && mix deps.compile
COPY config config
COPY priv priv
COPY rel rel
COPY lib lib
RUN mix release && sh rel/pack.sh _build/prod/rel/mishka_runner /dist

FROM scratch
COPY --from=build /dist /
