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
