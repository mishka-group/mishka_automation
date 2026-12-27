# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.HandedTest do
  @moduledoc """
  The words, the whole and the mark of what a call hands its tool (`MishkaAutomation.Tools.Handed`),
  which the card of a "Use a CMS tool" step and the one of an agent's tools share.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Tools.Handed

  doctest MishkaAutomation.Tools.Handed

  @place "The whole"

  describe "lines/3" do
    test "says each value on one line, those a person knows a record by first" do
      args = %{
        "tags" => ["a", %{"b" => 1}],
        "featured" => false,
        "note" => nil,
        "input" => %{
          "text" => "One\nTitle: Another",
          "title" => "Autumn\u202E\u061C\u{E0041} news"
        }
      }

      assert Handed.lines(args, @place) == [
               "Title: Autumn news",
               "Text: One Title: Another",
               "Featured: no",
               "Note: nothing",
               "Tags: a, (b: 1)"
             ]
    end

    test "says there is no value" do
      assert Handed.lines(%{}, @place) == ["It sends no values."]
      assert Handed.lines(nil, @place) == ["It sends no values."]
    end

    test "names the place that holds what it cuts" do
      long = String.duplicate("a", 301)

      assert ["Text: " <> cut] = Handed.lines(%{"text" => long}, @place)
      assert cut == String.duplicate("a", 300) <> ~s|… (cut here, 1 more letters in "The whole")|

      many = Map.new(1..10, &{"field_#{&1}", &1})
      assert many |> Handed.lines(@place) |> List.last() == ~s(And 2 more values, in "The whole".)
    end

    test "hides a secret by its name, and one written inside a text" do
      args = %{"api_key" => "s3cr3t", "text" => "sent with token=s3cr3t"}

      assert ["Text: sent with token=[hidden]", "Api key: [hidden]", why] =
               Handed.lines(args, @place)

      assert why =~ "Hidden here: Text, Api key."
      assert why =~ "hands it on whole"
    end

    test "of two long texts that begin alike, says the part where they differ" do
      same = String.duplicate("The same words. ", 40)
      new = same <> "Now à la carte. " <> same
      old = same <> "Before. " <> same

      assert ["Text: " <> shown, "Text now: " <> now] =
               Handed.lines([{"text", new, old}, {"text now", old, new}], @place)

      assert shown =~ "same words. Now à la carte. The same"
      assert now =~ "same words. Before. The same"
      assert shown =~ ~s(the whole is in "The whole")
      assert String.length(shown) < 400
    end

    test "says a text with HTML without its tags, and which one" do
      text = ~s(<p>Read <a href="https://a.example/x">this</a></p><p>Two</p>)

      assert [~s|Text: Read this (https://a.example/x) Two|, why] =
               Handed.lines(%{"text" => text}, @place)

      assert why =~ ~s(Said without HTML tags: "Text".)
      assert why =~ ~s(as it is written is in "The whole")
    end

    test "of two texts that say the same in other tags, says both as they are written" do
      {new, old} = {"<h2>Tea</h2>", "<p>Tea</p>"}

      assert Handed.lines([{"text", new, old}, {"text now", old, new}], @place) ==
               ["Text: <h2>Tea</h2>", "Text now: <p>Tea</p>"]
    end

    test "hides a secret that stood in its tags" do
      assert ["Text: sent with token=[hidden]" <> _, _untagged | _hidden] =
               Handed.lines(%{"text" => "<p>sent with tok<b>en=s3cr3t</b></p>"}, @place)
    end

    test "a text that differs from its start on, or is short, is said as any other" do
      long = String.duplicate("a", 400)
      assert Handed.lines([{"text", "One", "Two"}], @place) == ["Text: One"]

      assert Handed.lines([{"text", long, "b"}], @place) ==
               Handed.lines(%{"text" => long}, @place)
    end
  end

  describe "look/2" do
    test "keeps the whole as JSON, its secrets hidden" do
      long = String.duplicate("a", 5_000)
      args = %{"text" => long, "auth" => %{"token" => "s3cr3t"}, "note" => "password: s3cr3t"}

      assert %{"label" => @place, "code" => code} = look = Handed.look(args, @place)
      refute look["text"]
      refute code =~ "s3cr3t"

      assert JSON.decode!(code) == %{
               "text" => long,
               "auth" => %{"token" => "[hidden]"},
               "note" => "password: [hidden]"
             }
    end

    test "says how much it cuts" do
      look = Handed.look(%{"text" => String.duplicate("a", 30_000)}, @place)
      assert String.length(look["code"]) == 20_000
      assert look["text"] =~ ~r/the last 10,?0\d\d letters are cut/
    end
  end

  test "clean/1 and visible/1 take out what nobody sees, in any text" do
    for letter <- Enum.concat(0..127, [0x85, 0xA0, 0xAD, 0xE9, 0x200B, 0x202E, 0x3000, 0xFEFF]) do
      text = <<"a", letter::utf8, "b">>
      hidden? = letter in 0..31 or letter in 127..159 or letter in [0xAD, 0x200B, 0x202E, 0xFEFF]
      space? = letter in [0xA0, 0x3000]

      assert Handed.clean(text) == if(hidden? or space?, do: "a b", else: text)
      assert Handed.visible(text) == if(hidden? and letter != ?\n, do: "a b", else: text)
    end

    assert Handed.clean("  a  b ") == "a b"
    assert Handed.visible("  a  b ") == "  a  b "
    assert Handed.clean("") == ""
  end

  describe "seal/1" do
    test "is the same for the values a run holds and the ones it reads back" do
      held = %{at: ~U[2026-12-22 10:00:00Z], price: 12.0, many: [1.5e3], text: "a"}
      read = %{"at" => "2026-12-22T10:00:00Z", "price" => 12, "many" => [1500], "text" => "a"}

      assert Handed.seal(held) == Handed.seal(read)
    end

    test "is another one for any other value, a hidden one too" do
      seals =
        for args <- [%{"token" => "a"}, %{"token" => "b"}, %{"tokens" => "a"}, %{}],
            do: Handed.seal(args)

      assert Enum.uniq(seals) == seals
      assert Enum.all?(seals, &(byte_size(&1) == 64))
    end
  end
end
