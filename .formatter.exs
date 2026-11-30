# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# Used by "mix format"
[
  # Rewrites deprecated syntax (`unless`, charlists, bitstring modifiers, pipe call parens), so
  # `mix format --check-formatted` fails on it.
  migrate: true,
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"]
]
