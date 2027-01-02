# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Source.OfferedTest do
  @moduledoc """
  A page is read as Markdown where its site offers it (#432): by a link's fetch and by a crawl, in each of the three ways a site
  does, and from its HTML when what is offered is not a text.
  """
  use ExUnit.Case, async: true

  import MishkaAutomation.Test.Knowledge, only: [serve_page: 1, serve_site: 1]

  alias MishkaAutomation.Knowledge.Source.{Crawl, Link, Offered}

  doctest Offered

  @html ~s(<html><head><title>Mug</title></head><body><nav>Menu</nav><h1>Mug</h1><p>A blue mug.</p><a href="Cup.html">Cup</a></body></html>)

  defp fetched(url) do
    {:ok, fetched} = Link.fetch(%{url: url}, %{})
    fetched
  end

  describe "a link" do
    test "is asked for as Markdown first, and its settings are the note's" do
      serve_page(fn conn ->
        assert ["text/markdown, " <> _then_html] = Plug.Conn.get_req_header(conn, "accept")

        conn
        |> Plug.Conn.put_resp_content_type("text/markdown")
        |> Plug.Conn.send_resp(
          200,
          "---\ntitle: Blue mug\nupdated_at: 2026-12-02T10:00:00Z\n---\n\n# Mug\n\nA blue mug."
        )
      end)

      assert %{
               title: "Blue mug",
               date: ~D[2026-12-02],
               text: "# Mug\n\nA blue mug.",
               media_type: "text/markdown"
             } =
               fetched("https://docs.example.com/Mug")
    end

    test "that names its Markdown in its head is read from there" do
      serve_site(%{
        "/Mug" =>
          ~s(<html><head><link rel="alternate" type="text/markdown" href="/raw/Mug.txt"></head><body><p>A blue mug.</p></body></html>),
        "/raw/Mug.txt" => {"text/markdown", "A mug, blue."}
      })

      assert %{text: "A mug, blue.", source: "docs.example.com/Mug"} =
               fetched("https://docs.example.com/Mug")
    end

    test "that a list beside it names is read from there, and keeps the address of the page" do
      serve_site(%{
        "/mugs/Mug.html" => @html,
        "/mugs/Mug.md" => {"text/markdown", "# Mug\n\nA blue mug."},
        "/mugs/llms.txt" => {"text/plain", "- [Mug](Mug.md)\n- [Cup](Cup.md)"}
      })

      assert %{text: "# Mug\n\nA blue mug.", source: "docs.example.com/mugs/Mug.html"} =
               fetched("https://docs.example.com/mugs/Mug.html")
    end

    test "that is too large to be read is read from the Markdown its site offers" do
      serve_site(%{
        "/Mug.html" => "<!DOCTYPE html><p>" <> String.duplicate("Tea. ", 250_000),
        "/Mug.md" => {"text/markdown", "# Mug\n\nA blue mug."},
        "/llms.txt" => {"text/plain", "- [Mug](Mug.md)"}
      })

      assert %{text: "# Mug\n\nA blue mug."} = fetched("https://docs.example.com/Mug.html")
    end

    test "stays the web page when nothing else is a text" do
      for site <- [
            %{},
            %{"/llms.txt" => "<html><body>Not found</body></html>"},
            %{
              "/llms.txt" => {"text/plain", "- [Mug](Mug.md)"},
              "/Mug.md" => "<html><body>Not found</body></html>"
            },
            %{"/llms.txt" => {"text/plain", "- [Mug](Mug.md)"}, "/Mug.md" => 404},
            %{"/llms.txt" => {"text/plain", "- [Cup](Cup.md)"}},
            %{"/llms.txt" => {"text/plain", "- [Mug](https://other.example.org/Mug.md)"}}
          ] do
        serve_site(Map.put(site, "/Mug.html", @html))

        assert %{media_type: "text/html", text: @html} =
                 fetched("https://docs.example.com/Mug.html")
      end
    end
  end

  describe "a crawl" do
    defp crawled(address, depth) do
      {:ok, found} =
        Crawl.entries(%{address: address, depth: depth, other_sites: false}, %{site_id: "a-site"})

      {Map.new(found.entries, &{&1.key, &1.input.text}), found}
    end

    setup do
      serve_site(%{
        "/robots.txt" => {"text/plain", "User-agent: *\nDisallow: /Secret"},
        "/Mug.html" => @html,
        "/Mug.md" => {"text/markdown", "# Mug\n\nA blue mug. See the [cup](Cup.md)."},
        "/Cup.html" => "<html><body><nav>Menu</nav><p>Never read.</p></body></html>",
        "/Cup.md" => {"text/markdown", "# Cup\n\nA cup with no saucer."},
        "/Plate.md" => {"text/markdown", "# Plate\n\nA plate no page links to."},
        "/llms.txt" =>
          {"text/plain",
           "- [Mug](Mug.md)\n- [Cup](Cup.md)\n- [Plate](Plate.md)\n- [Secret](Secret.md)"}
      })
    end

    test "reads the pages of the list as Markdown, each under the page's own address" do
      {texts, found} = crawled("https://docs.example.com/Mug.html", :near)

      assert texts == %{
               "https://docs.example.com/Mug.html" =>
                 "# Mug\n\nA blue mug. See the [cup](Cup.md).",
               "https://docs.example.com/Cup.html" => "# Cup\n\nA cup with no saucer.",
               "https://docs.example.com/Plate.html" => "# Plate\n\nA plate no page links to."
             }

      assert found.complete
      refute_received {:served, "/Cup.html"}
      refute_received {:served, "/Secret.md"}
    end

    test "reads the Markdown of a page that is too large, and goes on to the others of the list" do
      serve_site(%{
        "/Mug.html" => "<!DOCTYPE html><p>" <> String.duplicate("Tea. ", 250_000),
        "/Mug.md" => {"text/markdown", "# Mug\n\nA blue mug."},
        "/Cup.md" => {"text/markdown", "# Cup\n\nA cup with no saucer."},
        "/llms.txt" => {"text/plain", "- [Mug](Mug.md)\n- [Cup](Cup.md)"}
      })

      assert {texts, %{failed: 0}} = crawled("https://docs.example.com/Mug.html", :near)

      assert texts == %{
               "https://docs.example.com/Mug.html" => "# Mug\n\nA blue mug.",
               "https://docs.example.com/Cup.html" => "# Cup\n\nA cup with no saucer."
             }
    end

    test "of one page reads that one alone" do
      assert {%{"https://docs.example.com/Mug.html" => "# Mug" <> _rest} = texts, _found} =
               crawled("https://docs.example.com/Mug.html", :page)

      assert map_size(texts) == 1
    end
  end
end
