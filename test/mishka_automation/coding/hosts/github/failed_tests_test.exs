# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.FailedTestsTest do
  @moduledoc "The names of the failed tests in a job's log, as each test runner writes them."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Hosts.GitHub.FailedTests

  doctest FailedTests

  for {runner, line, name} <- [
        {"ExUnit", "  12) property holds for all (My.CartTest)", "holds for all (My.CartTest)"},
        {"ExUnit in color", "\e[31m  1) test adds (CartTest)\e[0m", "adds (CartTest)"},
        {"pytest", "FAILED tests/test_a.py::TestCart::test_b[1-2] - AssertionError",
         "tests/test_a.py::TestCart::test_b[1-2]"},
        {"Jest", "  ● Cart › adds two", "Cart › adds two"},
        {"Vitest", " FAIL  src/cart.test.ts > Cart > adds two",
         "src/cart.test.ts > Cart > adds two"},
        {"Playwright", "  1) [chromium] › tests/cart.spec.ts:3:1 › adds two ─────",
         "[chromium] › tests/cart.spec.ts:3:1 › adds two"},
        {"RSpec", "rspec ./spec/cart_spec.rb:12 # Cart adds two", "Cart adds two"},
        {"PHPUnit", "1) Tests\\CartTest::testAdds", "Tests\\CartTest::testAdds"},
        {"Go", "    --- FAIL: TestCart/adds (0.01s)", "TestCart/adds"},
        {"Rust", "test cart::adds ... FAILED", "cart::adds"}
      ] do
    test "#{runner} names its failed test" do
      log = "2026-12-21T04:26:41.3620569Z #{unquote(line)}\r\nmore"
      assert FailedTests.names(log) == [unquote(name)]
    end
  end

  test "a log of other bytes than text is read, and at most fifty names of it are taken" do
    many = Enum.map_join(1..80, "\n", &"test cart::t#{&1} ... FAILED")
    assert length(FailedTests.names(<<255, 254, 10>> <> many)) == 50
  end
end
