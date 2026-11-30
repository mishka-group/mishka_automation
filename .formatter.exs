# Used by "mix format"
[
  # Rewrites deprecated syntax (`unless`, charlists, bitstring modifiers, pipe call parens), so
  # `mix format --check-formatted` fails on it.
  migrate: true,
  inputs: ["{mix,.formatter}.exs", "{config,lib,test}/**/*.{ex,exs}"]
]
