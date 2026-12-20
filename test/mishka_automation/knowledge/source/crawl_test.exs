# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.CrawlTest do
  @moduledoc """
  A crawl's link rules (#238), with nothing fetched; its runs are in
  `MishkaAutomation.Knowledge.SourcesTest`.
  """
  use ExUnit.Case, async: true

  doctest MishkaAutomation.Knowledge.Source.Crawl

  alias MishkaAutomation.Knowledge.Source.Crawl

  describe "a crawl's links" do
    test "are made whole against their page, without their fragment" do
      base = "https://docs.example.com/guide/start"

      assert Crawl.normalize("../refunds#top", base) == "https://docs.example.com/refunds"
      assert Crawl.normalize("/a?b=1", base) == "https://docs.example.com/a?b=1"
      assert Crawl.normalize("https://DOCS.example.com/x", base) == "https://docs.example.com/x"
    end

    test "that are not https pages are left out" do
      base = "https://docs.example.com/"

      for href <- [
            "mailto:a@example.com",
            "javascript:void(0)",
            "http://docs.example.com/",
            "ftp://x"
          ] do
        assert Crawl.normalize(href, base) == nil, href
      end

      assert Crawl.normalize("#top", base) == base
    end

    test "stay on the start's site unless it allows others" do
      start = "https://docs.example.com/"

      assert Crawl.same_site?("https://docs.example.com/a", start)
      assert Crawl.same_site?("https://www.docs.example.com/a", start)
      refute Crawl.same_site?("https://evil.example.org/a", start)
      refute Crawl.same_site?("https://docs.example.com.evil.org/a", start)
    end
  end
end
