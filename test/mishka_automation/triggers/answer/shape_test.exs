# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Answer.ShapeTest do
  @moduledoc """
  What a CMS event hands the run that answers it, and what each answer does to the event's data
  (`MishkaAutomation.Triggers.Answer.Shape`).
  """
  use ExUnit.Case, async: true

  alias Ash.Changeset
  alias MishkaAutomation.Test.BlogDesk.BlogPost
  alias MishkaAutomation.Triggers.Answer.Shape

  defp changeset(fields \\ %{title: "Blue mugs"}),
    do: Changeset.for_create(BlogPost, :create, fields, tenant: "a-site")

  test "a changeset is read as the record it would be, with the action's name" do
    kept = %BlogPost{id: "p", title: "Old", content: "Kept", status: :draft}
    changed = Changeset.for_update(kept, :update, %{title: "New"}, tenant: "a-site")

    assert %{"title" => "New", "content" => "Kept", "status" => "draft", "action" => "update"} =
             Shape.input(changed)
  end

  test "yes and no are read as a person or a script writes them" do
    for yes <- [true, "true", " Yes ", 1],
        do: assert(Shape.decide(:changeset, %{"allow" => yes}, changeset()) == {:ok, :pass})

    for no <- [false, "false", "NO", 0] do
      said = %{"allow" => no, "reason" => " Not this word. ", "field" => "title"}

      assert Shape.decide(:changeset, said, changeset()) ==
               {:ok, {:refuse, "Not this word.", :title}}
    end

    for unread <- [%{}, %{"allow" => nil}, %{"allow" => "maybe"}, %{"allow" => %{}}],
        do: assert(Shape.decide(:changeset, unread, changeset()) == :error)
  end

  test "a no is one more error, under its field, whatever stands in its sentence" do
    sentence = "Take out %{title} and {$name}, 100% of it."
    refused = Shape.put({:refuse, sentence, :title}, changeset())

    refute refused.valid?
    assert %{field: :title} = error = List.first(refused.errors)
    assert Exception.message(error) =~ "100% of it."

    assert %{valid?: false, errors: [%{message: "" <> _own_words} | _]} =
             Shape.put({:refuse, nil, nil}, changeset())
  end

  test "a field that is not the record's is not named" do
    said = %{"allow" => "no", "field" => "no_such_field"}
    assert {:ok, {:refuse, nil, nil}} = Shape.decide(:changeset, said, changeset())
  end

  test "a value goes under its key, and an extension puts its own in" do
    data = %{price: 10}
    assert {:ok, decision} = Shape.decide({:key, :price}, %{"price" => 7}, data)
    assert Shape.put(decision, data) == %{price: 7}
    assert Shape.decide({:key, :price}, %{"cost" => 7}, data) == :error

    assert {:ok, decision} = Shape.decide({__MODULE__, :half}, %{"half" => "yes"}, data)
    assert Shape.put(decision, data) == %{price: 5.0}
    assert Shape.decide({__MODULE__, :half}, %{}, data) == :error
  end

  test "data an answer does not fit goes back as it came" do
    for decision <- [{:refuse, "No.", nil}, {:put, :price, 7}, :pass],
        data <- [nil, "text", [1]],
        do: assert(Shape.put(decision, data) == data)
  end

  @doc false
  def half(%{price: price} = data, %{"half" => "yes"}), do: {:ok, %{data | price: price / 2}}
  def half(_data, _said), do: :unread
end
