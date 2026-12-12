# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Used by "mix format"
[
  import_deps: [
    :ash_ai,
    :ash_lua,
    :ash_state_machine,
    :ash_postgres,
    :ash_phoenix,
    :ash,
    :mishka_gervaz,
    :guarded_struct
  ],
  subdirectories: ["priv/*/migrations"],
  plugins: [Spark.Formatter, Phoenix.LiveView.HTMLFormatter],
  # Rewrites deprecated syntax (`unless`, charlists, bitstring modifiers, pipe call parens), so
  # `mix format --check-formatted` fails on it.
  migrate: true,
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{heex,ex,exs}"]
]
