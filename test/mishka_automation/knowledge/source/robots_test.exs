# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.RobotsTest do
  @moduledoc """
  The rules of a site's `robots.txt` for a crawl (#238), with nothing fetched; a crawl that obeys
  them is in `MishkaAutomation.Knowledge.SourcesTest`.
  """
  use ExUnit.Case, async: true

  doctest MishkaAutomation.Knowledge.Source.Robots

  alias MishkaAutomation.Knowledge.Source.Robots

  describe "robots.txt" do
    test "our own group wins over *, and the longest rule wins, Allow on a tie" do
      text = """
      User-agent: *
      Disallow: /

      User-agent: MishkaAutomation-Knowledge
      Disallow: /docs/private
      Allow: /docs/private/open
      Disallow: /*.pdf$
      Crawl-delay: 60
      """

      {rules, delay} = Robots.parse(text)

      assert delay == 10
      assert Robots.allowed?(rules, "/docs/refunds")
      refute Robots.allowed?(rules, "/docs/private/keys")
      assert Robots.allowed?(rules, "/docs/private/open/faq")
      refute Robots.allowed?(rules, "/docs/terms.pdf")
      assert Robots.allowed?(rules, "/docs/terms.pdf?page=2")
    end

    test "with no group for us, * holds; with none at all, everything is allowed" do
      {rules, nil} = Robots.parse("User-agent: *\nDisallow: /admin\n")
      refute Robots.allowed?(rules, "/admin/users")
      assert Robots.allowed?(rules, "/blog")

      {none, nil} = Robots.parse("# nothing here\n")
      assert Robots.allowed?(none, "/anything")
    end

    test "each * takes anything, and $ holds the last part at the end of the path" do
      {rules, nil} = Robots.parse("User-agent: *\nDisallow: /a*b*b$\nDisallow: /x**y\n")

      refute Robots.allowed?(rules, "/abb")
      refute Robots.allowed?(rules, "/a-b-b-b")
      assert Robots.allowed?(rules, "/ab")
      assert Robots.allowed?(rules, "/abbc")
      refute Robots.allowed?(rules, "/x/1/y/2")
      assert Robots.allowed?(rules, "/x/1")
    end

    test "an empty Disallow allows everything" do
      {rules, nil} = Robots.parse("User-agent: *\nDisallow:\n")
      assert Robots.allowed?(rules, "/")
    end
  end
end
