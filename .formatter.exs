# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Used by "mix format". `mix spark.formatter` keeps this list of the agent rules' DSL.
spark_locals_without_parens = [line: 1, open: 1, rule: 2, rule: 3]

[
  import_deps: [
    :ash_ai,
    :ash_authentication,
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
  locals_without_parens: spark_locals_without_parens,
  export: [locals_without_parens: spark_locals_without_parens],
  # Rewrites deprecated syntax (`unless`, charlists, bitstring modifiers, pipe call parens), so
  # `mix format --check-formatted` fails on it.
  migrate: true,
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{heex,ex,exs}"]
]
