# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.WaysTest do
  @moduledoc "Which steps a run will surely reach, read from drafts as a person draws them (#318)."
  use ExUnit.Case, async: true

  alias MishkaAutomation.Workflow.{Definition, Draft, Ways}

  @rule %{"kind" => "condition", "condition" => %{"value" => "input.go", "is" => "not_empty"}}

  # Each group holds one step of its own name; a pipe is `{from, to}` or `{from, to, more}`.
  defp surely(groups, pipes) do
    draft = %{
      "meta" => %{"name" => "Ways"},
      "triggers" => [%{"type" => "manual"}],
      "groups" =>
        for({key, _steps, more} <- groups, do: Map.merge(%{"key" => key, "name" => key}, more)),
      "steps" => Enum.flat_map(groups, fn {key, steps, _more} -> steps(key, steps) end),
      "pipes" => Enum.map(pipes, &pipe/1)
    }

    {:ok, definition} = Draft.definition(draft)
    definition |> Ways.surely(nil) |> Enum.reject(&(&1 =~ "__")) |> Enum.sort()
  end

  defp pipe({from, to}), do: %{"from" => from, "to" => to}
  defp pipe({from, to, more}), do: Map.merge(pipe({from, to}), more)

  defp steps(group, steps) when is_list(steps),
    do: Enum.map(steps, fn {id, kind} -> step(id, group, kind) end)

  defp steps(key, kind), do: [step(key, key, kind)]

  defp step(id, group, kind) do
    {type, settings} = type(kind)
    %{"id" => id, "group" => group, "type" => type, "name" => id, "settings" => settings}
  end

  defp type(:log), do: {"flow.log", %{"message" => "m"}}
  defp type(:call), do: {"http", %{"url" => "https://example.com"}}

  defp type(:ask),
    do: {"approval", %{"prompt" => "Go?", "answered_by" => ["role:editor"]}}

  defp type(:model), do: {"ai.generate", %{"prompt" => "Say it."}}

  defp group(key, kind, more \\ %{}), do: {key, kind, more}

  test "steps in a row are sure, one after an approval too" do
    groups = [group("a", :call), group("ask", :ask), group("b", :call)]

    assert surely(groups, [{"a", "ask"}, {"ask", "b", %{"on" => "approved"}}]) == ~w(a ask b)
  end

  test "a condition's two ways are not sure; what stands on both, and after them, is" do
    groups = for key <- ~w(a yes no b), do: group(key, :call)
    ways = [{"a", "yes", @rule}, {"a", "no"}]

    assert surely(groups -- [group("b", :call)], ways) == ~w(a)

    assert surely(groups, ways ++ [{"yes", "b"}, {"no", "b"}]) == ~w(a b)
  end

  test "each step of a together group is sure, and none of one that runs for each item" do
    steps = [{"x", :call}, {"y", :call}]
    pipes = [{"a", "g"}, {"g", "b"}]

    of = fn more ->
      surely([group("a", :call), group("g", steps, more), group("b", :call)], pipes)
    end

    assert of.(%{"mode" => "together"}) == ~w(a b x y)
    assert of.(%{"mode" => "for_each", "rules" => %{"items" => "input.items"}}) == ~w(a b)
  end

  test "a way that only writes a line is a way, unless the other one asks a model" do
    pipes = [{"a", "b", @rule}, {"a", "none"}, {"b", "c"}]

    of = fn kind ->
      surely([group("a", :call), group("b", kind), group("none", :log), group("c", :call)], pipes)
    end

    assert of.(:call) == ~w(a)
    assert of.(:model) == ~w(a b c)
  end

  test "a start nobody has reaches nothing" do
    {:ok, definition} =
      Draft.definition(%{
        "meta" => %{"name" => "Ways"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "a", "name" => "a"}],
        "steps" => steps("a", :call)
      })

    assert Ways.surely(definition, "gone") == []
    assert Definition.start(definition, "gone") == nil
  end
end
