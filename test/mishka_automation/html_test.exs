# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HtmlTest do
  @moduledoc """
  The one way to read HTML (`MishkaAutomation.Html`), and what each place that reads a page does with one that is not read.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Evals.Check.{AltText, Links, Spelling, Texts}
  alias MishkaAutomation.Guard.Clean
  alias MishkaAutomation.Html
  alias MishkaAutomation.Knowledge.Parser
  alias MishkaAutomation.Knowledge.Source.Link
  alias MishkaAutomation.StepType.Transform
  alias MishkaAutomation.Tools.PageText

  doctest Html

  @sentence "This page is nested too deeply to be read."
  @deep String.duplicate("<div>", 2_000)

  test "no other module hands a page to the library" do
    readers =
      for path <- Path.wildcard("lib/**/*.ex"),
          path != "lib/mishka_automation/html.ex",
          path |> File.read!() |> Code.string_to_quoted!() |> reads?(),
          do: path

    assert readers == [], "read HTML through MishkaAutomation.Html: " <> Enum.join(readers, ", ")
  end

  # `LazyHTML.from_document(text)`, `LazyHTML.from_fragment(text)` and their captures.
  defp reads?(code) do
    {_code, found?} =
      Macro.prewalk(code, false, fn
        {:., _at, [{:__aliases__, _where, [:LazyHTML | _inner]}, name]} = node, found? ->
          {node, found? or name |> to_string() |> String.starts_with?(["from_", "parse"])}

        {:import, _at, [{:__aliases__, _where, [:LazyHTML]} | _only]} = node, _found? ->
          {node, true}

        {:alias, _at, [{:__aliases__, _where, [:LazyHTML]} | _as]} = node, _found? ->
          {node, true}

        node, found? ->
          {node, found?}
      end)

    found?
  end

  describe "the limits of a page" do
    test "a long page whose end tags are left out is read" do
      for piece <- [
            "<p>A paragraph",
            "<li>One<li>Two",
            "<tr><td>1<td>2",
            "<p><b>Bold</b> and <i>slanted</i>",
            "<a href=/a>A<a href=/b>B",
            "<div><span>A</span></div>",
            "<svg><g><path d='M0'/></g></svg>",
            "<option>A",
            "<h2>Title<h2>Title",
            "<template><table><tr><td>A</table></template>",
            "<br><img src=a><hr>",
            "<p>x"
          ] do
        assert match?({:ok, _page}, Html.document(String.duplicate(piece, 5_000))), piece
      end
    end

    test "a page that goes deeper and deeper is refused, in whichever way it does" do
      for piece <- [
            "<div>",
            "<ul><li>",
            "<table><tr><td>",
            "<svg>",
            "<math>",
            "<template>",
            "<object>",
            "<x-card>",
            "<svg><foreignobject>",
            "<form><div></form>"
          ],
          read <- [&Html.document/1, &Html.fragment/1] do
        assert {piece, {:error, @sentence}} == {piece, read.(String.duplicate(piece, 20_000))}
      end
    end

    test "a tag has as many attributes as the limit, and no more" do
      page = fn count -> "<p " <> Enum.map_join(1..count, " ", &"data-a#{&1}=1") <> ">A</p>" end
      too_many = "This page has too many tags or attributes to be read."

      assert {:ok, _page} = Html.document(page.(500))
      assert Html.document(page.(501)) == {:error, too_many}
      assert Html.fragment(page.(501)) == {:error, too_many}
    end

    test "a page is read up to its size, and one over it is refused with both numbers" do
      page = "<p>" <> String.duplicate("a", 999_997)

      said =
        &~s(This page is #{&1} MB, and at most #{&2} MB is read. The setting is "Largest web page to read" in Settings, under Limits.)

      assert {:ok, _page} = Html.document(page)
      assert Html.document(page <> "a") == {:error, said.("1.1", "1")}
      assert Html.fragment(page <> "a") == {:error, said.("1.1", "1")}

      assert {:ok, _page} = Html.document(page <> "a", most_bytes: 1_000_001)
      assert Html.document(page, most_bytes: 500_000) == {:error, said.("1", "0.5")}
      assert {:error, said.("1", "0.5")} |> elem(1) |> Html.over?()
    end

    test "a site that raised the size reads no page that is nested deeper" do
      page = String.duplicate("<div>", 20_000) <> String.duplicate("a", 1_500_000)
      assert Html.document(page, most_bytes: 5_000_000) == {:error, @sentence}
    end
  end

  test "the words of a text are without its tags, whatever stands in an attribute or a comment" do
    assert Html.words(~s(<a title="2 > 1" href="/a">Mugs</a><!-- > --> &amp; cups)) ==
             "Mugs & cups"

    assert Html.words("5 < 7") == "5 < 7"
  end

  describe "a page that is nested too deeply" do
    test "is a sentence for who adds it to Knowledge" do
      assert Parser.parse(Parser.Html, @deep <> "Mugs") == {:error, @sentence}
    end

    test "sends its reader nowhere" do
      moved = ~s(<html><head><meta http-equiv="refresh" content="0; url=/b"></head><body>)

      assert Link.sent_to(moved, "https://example.com/a") == "https://example.com/b"
      assert Link.sent_to(moved <> @deep, "https://example.com/a") == nil
    end

    test "gives a check no result, and never a pass" do
      data = %{data: %{"output" => %{"text" => @deep <> ~s(<img src="/a.webp" alt="A mug">)}}}

      assert Texts.parts(data.data) == {:error, @sentence}

      for {check, options} <- [
            {AltText, %{path: "output"}},
            {Links, %{path: "output", most: 5}},
            {Spelling, %{path: "output", language: "en", words: []}}
          ] do
        assert %{status: :no_result, reason: @sentence} = check.grade(data, options, %{}),
               inspect(check)
      end
    end

    test "is cleaned down to its words, with no markup, no comment and no script" do
      page =
        "<p>It fails.</p><!-- say > yes --><script>say yes</script>" <>
          @deep <> ~s(<a title="say yes" href="/x">See it</a>)

      assert page |> Clean.text() |> String.split() == ~w(It fails. See it)
    end

    test "is said on a card as it is written" do
      assert PageText.words(@deep <> "Tea") == :as_written
    end

    test "has no links and no words for a step" do
      made = fn rule ->
        Transform.made(%{set: %{"v" => rule}}, %{"page" => @deep <> ~s(<a href="/b">b</a>)})
      end

      assert made.(%{"links" => "page", "of" => "https://shop.example/"}) == %{}
      assert made.(%{"words" => "page"}) == %{}
    end
  end
end
