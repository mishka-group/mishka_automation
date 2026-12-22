# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.AnswerTest do
  @moduledoc """
  A written answer over the hits of a search (`MishkaAutomation.Knowledge.Answer`, #313), with no
  model: how hits become numbered sources, and what of a model's answer may be shown. Whatever the
  model answers, no number that is not a source and no sentence without one is kept.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias MishkaAutomation.Knowledge.Answer

  doctest Answer

  defp hit(title, passage, extra \\ %{}) do
    Map.merge(
      %{
        "title" => title,
        "passage" => passage,
        "note_id" => "note-#{title}",
        "cite" => %{"version" => 1, "address" => nil}
      },
      extra
    )
  end

  defp sources(count),
    do: 1..count//1 |> Enum.map(&hit("Note #{&1}", "Text #{&1}.")) |> Answer.sources()

  defp said(sentences), do: %{"answered" => true, "sentences" => sentences}
  defp sentence(text, numbers), do: %{"text" => text, "sources" => numbers}

  describe "sources/1" do
    test "numbers the hits in their order and says where a person opens each" do
      linked =
        hit("Post", "A post.", %{"note_id" => nil, "cite" => %{"address" => "/blog/post"}})

      captured = hit("Page", "A page.", %{"cite" => %{"address" => "https://example.com/a"}})

      assert [
               %{
                 "n" => 1,
                 "title" => "Refunds",
                 "address" => "/admin/dashboard/" <> _,
                 "from" => nil
               },
               %{"n" => 2, "address" => "/blog/post", "note_id" => nil},
               %{"n" => 3, "address" => "/admin/" <> _, "from" => "https://example.com/a"}
             ] = Answer.sources([hit("Refunds", "Thirty days."), linked, captured])
    end

    test "leaves out what is no hit, or a hit with no text" do
      assert [%{"n" => 1, "title" => "b"}] =
               Answer.sources([hit("a", " "), "a text", %{"title" => "c"}, hit("b", "Text.")])
    end

    test "takes the sources Knowledge.ask/3 answers" do
      asked = %{
        n: 1,
        title: "Refunds",
        scope: :site,
        passage: "Thirty days.",
        cite: %{note_id: "7", version: 3, address: nil}
      }

      assert [%{"n" => 1, "note_id" => "7", "version" => 3, "passage" => "Thirty days."}] =
               Answer.sources([asked])
    end
  end

  describe "checked/2" do
    test "an answer of two sources keeps its sentences and names the notes" do
      object = said([sentence("Thirty days.", [1]), sentence("Not for sales.", [3, 1])])

      assert {:ok, %{"sentences" => sentences, "cited" => cited, "removed" => 0}} =
               Answer.checked(object, sources(3))

      assert Answer.text(sentences) == "Thirty days [1]. Not for sales [1][3]."
      assert [%{"n" => 1, "title" => "Note 1"}, %{"n" => 3}] = cited
      refute Enum.any?(cited, &Map.has_key?(&1, "passage")), "the run keeps no second copy"
    end

    test "an invented number is taken out and counted, and a sentence left with none goes" do
      object = said([sentence("Thirty days.", [1, 7]), sentence("Always free.", [9])])

      assert {:ok, %{"sentences" => [%{"sources" => [1]}], "removed" => 2}} =
               Answer.checked(object, sources(2))
    end

    test "a sentence that names no source goes, and is counted" do
      object = said([sentence("Thirty days.", [1]), sentence("Everybody knows.", [])])

      assert {:ok, %{"sentences" => [_one], "removed" => 1}} = Answer.checked(object, sources(1))
    end

    test "all invented, or said not to answer, is no answer" do
      assert Answer.checked(said([sentence("Free.", [7])]), sources(2)) == {:none, 1}
      assert Answer.checked(said([]), sources(2)) == {:none, 0}

      assert Answer.checked(
               %{"answered" => false, "sentences" => [sentence("A guess.", [1])]},
               sources(2)
             ) == {:none, 0}
    end

    test "a number written inside a sentence is taken out of its text" do
      for text <- ["Thirty days [7].", "Thirty days [1, 7].", "Thirty days【7】."] do
        assert {:ok, %{"sentences" => sentences}} =
                 Answer.checked(said([sentence(text, [1])]), sources(1))

        assert Answer.text(sentences) == "Thirty days [1]."
      end

      assert Answer.checked(said([sentence(" [1] ", [1])]), sources(1)) == {:none, 0}
    end

    test "another shape is refused with what was wrong" do
      for object <- [
            %{},
            "a text",
            %{"answered" => "maybe", "sentences" => []},
            said("a text"),
            said([%{"text" => "No numbers."}]),
            said([sentence("A text number.", ["1"])])
          ] do
        assert {:error, [sentence | _more]} = Answer.checked(object, sources(1))
        assert sentence =~ ~r/\w/
      end
    end

    property "whatever the model answers, every sentence shown names a source, and only sources" do
      number = one_of([integer(-3..12), integer(), constant("1"), float(), constant(nil)])

      sentence =
        fixed_map(%{
          "text" => one_of([string(:printable), constant("It is [9]."), constant("x [2, 8]")]),
          "sources" => one_of([list_of(integer(-3..12)), list_of(number)])
        })

      object =
        one_of([
          fixed_map(%{
            "answered" => boolean(),
            "sentences" => one_of([list_of(sentence), term()])
          }),
          fixed_map(%{"answered" => constant(true), "sentences" => list_of(sentence)}),
          map_of(string(:alphanumeric), term())
        ])

      check all(object <- object, count <- integer(0..6)) do
        case Answer.checked(object, sources(count)) do
          {:ok, %{"sentences" => sentences, "cited" => cited}} ->
            assert sentences != []
            named = Enum.flat_map(sentences, & &1["sources"])
            assert Enum.all?(sentences, &(&1["sources"] != [] and &1["text"] != ""))
            assert Enum.all?(named, &(&1 in 1..count//1))
            assert Enum.map(cited, & &1["n"]) == named |> Enum.uniq() |> Enum.sort()

            shown =
              for [n] <- Regex.scan(~r/(?<=\[)\d+(?=\])/, Answer.text(sentences)),
                  do: String.to_integer(n)

            assert Enum.all?(shown, &(&1 in 1..count//1))

          {:none, removed} ->
            assert removed >= 0

          {:error, sentences} ->
            assert Enum.all?(sentences, &is_binary/1)
        end
      end
    end
  end

  test "the answer for a message ends with its sources, and names no page of the admin" do
    captured =
      hit("Shipping", "Two days.", %{
        "cite" => %{"version" => 2, "address" => "https://example.com/s"}
      })

    sources = Answer.sources([hit("Refunds", "Thirty days."), captured])
    object = said([sentence("Thirty days.", [1]), sentence("Two days to ship.", [2])])
    {:ok, checked} = Answer.checked(object, sources)

    assert Answer.with_sources(checked) == """
           Thirty days [1]. Two days to ship [2].

           [1] Refunds, version 1
           [2] Shipping, version 2, https://example.com/s\
           """
  end
end
