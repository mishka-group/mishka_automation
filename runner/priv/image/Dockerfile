# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# An example of the image of `MISHKA_RUNNER_IMAGE`: git, a shell, the way out (socat) and the three agents.
# Take out the agents you do not use and add what your repositories need. Nobody publishes it: whoever builds
# it takes the agents from their makers, under the terms of these.
#
#     docker build --tag my-runner runner/priv/image      # in a download: ~/mishka-runner-<version>/image

FROM node:26.15.1-trixie-slim

RUN apt-get update \
  && apt-get install --yes --no-install-recommends bash ca-certificates curl git ripgrep socat \
  && rm -rf /var/lib/apt/lists/*

RUN npm install --global \
  @anthropic-ai/claude-code@2.1.358 \
  @openai/codex@0.180.0 \
  @opencode/cli@2.6.7 \
  && npm cache clean --force
