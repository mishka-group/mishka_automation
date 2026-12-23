# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

# The stand-in agent of `test/support/bin` is found before a real one could be.
System.put_env("PATH", "#{Path.expand("support/bin", __DIR__)}:#{System.get_env("PATH")}")

ExUnit.start(assert_receive_timeout: 10_000)
