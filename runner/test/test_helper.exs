# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# The stand-ins of `test/support/bin` are found before the real programs could be.
System.put_env("PATH", "#{Path.expand("support/bin", __DIR__)}:#{System.get_env("PATH")}")

# The test with a real container needs Docker, and fetches a small image. GitHub's machines have it,
# and there it must run; elsewhere it runs with `mix test --include container`.
exclude = if System.get_env("CI"), do: [], else: [:container]

if exclude != [] and "--include" not in System.argv(),
  do:
    IO.puts(
      "Not checked here: a real container. GitHub checks it, or `mix test --include container`."
    )

ExUnit.start(assert_receive_timeout: 10_000, exclude: exclude)
