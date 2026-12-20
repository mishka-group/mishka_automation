# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.FeedTest do
  @moduledoc """
  A feed's entries (#238), with nothing fetched; its runs are in
  `MishkaAutomation.Knowledge.SourcesTest`.
  """
  use ExUnit.Case, async: true

  doctest MishkaAutomation.Knowledge.Source.Feed

  alias MishkaAutomation.Knowledge.Source.Feed

  describe "a feed's entries" do
    test "of an RSS feed: title, link, guid and its text" do
      rss = """
      <?xml version="1.0"?>
      <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel>
        <title>News</title>
        <item>
          <title>Refunds take 14 days</title>
          <link>https://docs.example.com/news/refunds</link>
          <guid>news-1</guid>
          <description>Short.</description>
          <content:encoded><![CDATA[<p>They take <b>14 days</b>.</p>]]></content:encoded>
        </item>
        <item><title>No link or guid</title></item>
      </channel></rss>
      """

      assert {:ok, [first, second]} = Feed.parse(rss)
      assert first.title == "Refunds take 14 days"
      assert first.link == "https://docs.example.com/news/refunds"
      assert first.id == "news-1"
      assert first.content =~ "14 days"
      assert first.summary == "Short."
      assert second.title == "No link or guid"
    end

    test "of an Atom feed: the alternate link, not the others" do
      atom = """
      <feed xmlns="http://www.w3.org/2005/Atom">
        <title>Blog</title>
        <link href="https://blog.example.com/"/>
        <entry>
          <id>tag:blog.example.com,2026:1</id>
          <title>Release</title>
          <link rel="edit" href="https://blog.example.com/edit/1"/>
          <link rel="alternate" href="https://blog.example.com/release"/>
          <summary>What is new.</summary>
        </entry>
      </feed>
      """

      assert {:ok, [entry]} = Feed.parse(atom)
      assert entry.link == "https://blog.example.com/release"
      assert entry.id == "tag:blog.example.com,2026:1"
      assert entry.summary == "What is new."
    end

    test "a feed with entities of its own or that is not XML is not read" do
      bomb = """
      <?xml version="1.0"?>
      <!DOCTYPE lolz [<!ENTITY lol "lol"><!ENTITY lol2 "&lol;&lol;">]>
      <rss><channel><item><title>&lol2;</title></item></channel></rss>
      """

      assert {:error, "The feed declares entities of its own, so it is not read."} =
               Feed.parse(bomb)

      assert {:error, _sentence} = Feed.parse("<html><body>not a feed")
    end
  end
end
