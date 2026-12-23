# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

import Config

config :logger, :default_formatter, format: "$time [$level] $message\n"

if config_env() == :test do
  config :logger, level: :warning

  config :mishka_runner,
    boxes: [MishkaRunner.Test.OpenBox, MishkaRunner.Boxes.Container],
    git_protocols: "https:file"
end
