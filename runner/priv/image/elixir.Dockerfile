# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# The image beside this one with Elixir in it, for repositories of Elixir. Build that one first, then this:
#
#     docker build --tag my-runner runner/priv/image
#     docker build --tag my-elixir --file runner/priv/image/elixir.Dockerfile runner/priv/image
#
# Take the versions your repositories use. A compiler of C is in it, since some packages build a part in C.

ARG BASE=my-runner
FROM hexpm/elixir:1.20.5-erlang-29.1.2-debian-trixie-20261123-slim AS elixir
FROM ${BASE}

RUN apt-get update \
  && apt-get install --yes --no-install-recommends \
    build-essential libncurses6 libsctp1 libssl3t64 libstdc++6 \
  && rm -rf /var/lib/apt/lists/*

COPY --from=elixir /usr/local/lib/erlang /usr/local/lib/erlang
COPY --from=elixir /usr/local/lib/elixir /usr/local/lib/elixir
RUN ln -s /usr/local/lib/erlang/bin/erl /usr/local/lib/erlang/bin/erlc \
    /usr/local/lib/erlang/bin/epmd /usr/local/lib/erlang/bin/escript \
    /usr/local/lib/elixir/bin/elixir /usr/local/lib/elixir/bin/elixirc \
    /usr/local/lib/elixir/bin/iex /usr/local/lib/elixir/bin/mix /usr/local/bin/

ENV LANG=C.UTF-8
RUN mix --version
