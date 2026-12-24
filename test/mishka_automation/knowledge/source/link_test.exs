# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.LinkTest do
  @moduledoc """
  The capturing sources `link` and `file` (#237): what each takes before anything is fetched, and
  what a page's bytes are read as. Fetching itself is in `MishkaAutomation.Knowledge.CaptureTest`.
  """
  use ExUnit.Case, async: true
  doctest MishkaAutomation.Knowledge.Source.Link

  alias MishkaAutomation.Knowledge.Source

  test "a link starts with https:// and names a site" do
    assert :ok = Source.Link.check(%{url: "https://ash-hq.org/blog/mcp"})
    assert :ok = Source.Link.check(%{url: "  https://docs.example.com  "})

    for url <- ["http://example.com", "https://intranet", "ftp://example.com", "example.com", ""] do
      assert {:error, "A link starts with https:// and names a site."} =
               Source.Link.check(%{url: url}),
             url
    end

    for url <- ["https://localhost/x", "https://localhost.", "https://shop.LOCALHOST/"] do
      assert {:error, "The address points inside a private network."} =
               Source.Link.check(%{url: url}),
             url
    end

    assert {:error, _sentence} = Source.Link.check(%{})
  end

  test "a link with a space inside it says so; spaces around it are trimmed" do
    spaced = [
      "https://elixir-lang.org/my blog/",
      "https://elixir-lang.org/a\tb",
      "https://a b.com"
    ]

    for url <- spaced do
      assert {:error, "A link cannot have spaces in it."} = Source.Link.check(%{url: url}), url
    end

    assert :ok = Source.Link.check(%{url: "\n https://elixir-lang.org/blog/ \t"})
  end

  test "a page is read by its bytes: a PDF, a web page, else a text" do
    assert Source.Link.media_type("%PDF-1.7 ...") == "application/pdf"
    assert Source.Link.media_type("\n <html lang=en><body>") == "text/html"
    assert Source.Link.media_type("Plain words, no tags.") == "text/markdown"
  end

  test "a page that loads itself again, or sends on only after a while, stays the page that is read" do
    sent = fn content ->
      Source.Link.sent_to(
        ~s(<html><head><meta http-equiv="refresh" content="#{content}"></head><body>A</body></html>),
        "https://example.com/a/b"
      )
    end

    assert sent.("0;url=c") == "https://example.com/a/c"
    assert sent.("5, https://other.example/x#part") == "https://other.example/x"

    for stays <- [
          "30",
          "0; url=https://example.com/a/b",
          "0; url=#top",
          "60; url=/news",
          "soon",
          ""
        ],
        do: assert(sent.(stays) == nil, stays)

    noscript =
      ~s(<html><head><noscript><meta http-equiv="refresh" content="0; url=/plain"></noscript></head></html>)

    assert Source.Link.sent_to(noscript, "https://example.com/") == nil
  end

  test "a file is a media library's id, of the formats Knowledge reads, up to 20 MB" do
    assert {:error, "Choose a file first."} = Source.File.check(%{})
    assert {:error, "Choose a file first."} = Source.File.check(%{media_id: "not an id"})
    assert :ok = Source.File.check(%{media_id: Ecto.UUID.generate()})
    assert Source.File.max_bytes() == 20_000_000
    assert Enum.sort(~w(pdf md txt csv html)) -- Source.File.formats() == []
  end

  test "every core capturing source is one of the knowledge:sources kind's, with its kind of note" do
    kinds = Map.new(Source.capturing(), &{&1.source.key, &1.source.kind})

    assert %{"text" => :article, "link" => :web_page, "file" => :file, "chat_message" => :chat} =
             kinds

    assert Source.linked() |> Enum.map(& &1.source.key) |> Enum.filter(&Map.has_key?(kinds, &1)) ==
             []
  end
end
