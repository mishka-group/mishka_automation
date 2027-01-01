# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.AskedAbout do
  @moduledoc """
  What the card of a person's step asks about, when none of its own words names a value of the run
  (`MishkaAutomation.StepType.Human.shows_run?/1`): nobody should say yes to what they did not see.

  It takes the first of these that holds something, and says which one it is:

  1. the nearest step before it, inside a branch only the branch's own steps;
  2. the item of its branch;
  3. the nearest step before the branch;
  4. what the run started with.

  What a step shows is its type's to say (`c:MishkaAutomation.StepType.card_values/1`). A group's end
  (`join`) shows a value for each of its branches, as the branch's last step would show it. A value that is
  a secret is hidden (`MishkaAutomation.Tools.Handed`). The id of a record said by its title or name stands
  behind "Show all" only. The content of a picture or a file is said by its name, or by its size.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]
  import MishkaCmsCore.Runtime.RuntimePreview, only: [format_bytes: 1]

  alias MishkaAutomation.Engine.Data
  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.StepType.Human
  alias MishkaAutomation.Tools.Handed
  alias MishkaAutomation.Workflow.Definition

  @long 256
  @doc """
  The card's `look`, shown on the card itself, or nil when its words show a value already or nothing is
  there. `run` holds its branch's steps beside its own, and `branch` is nil outside one.
  """
  @spec look(Human.t(), Definition.t(), String.t(), map(), map() | nil) :: map() | nil
  def look(settings, definition, step_id, run, branch \\ nil) do
    with false <- Human.shows_run?(settings),
         {title, [_one | _more] = found} <- found(definition, step_id, run, branch) do
      values = said_files(found)

      values
      |> Handed.listed(gettext("Show all"))
      |> Map.update!("rows", &id_aside(&1, values))
      |> Map.merge(%{"title" => String.slice(title, 0, 160), "on_card" => true})
    else
      _shown_or_nothing -> nil
    end
  end

  # A record called by its title or name needs no id beside it: that one is in the whole.
  defp id_aside(rows, values) do
    id = Handed.said_name("id")

    case Enum.any?(values, &names?/1) do
      true -> Enum.map(rows, &if(&1["name"] == id, do: Map.put(&1, "aside", true), else: &1))
      false -> rows
    end
  end

  defp names?({name, value}), do: name in ["title", "name"] and is_binary(value)

  # A picture or a file that came as its content (base64) is letters nobody can read: the name that
  # stands beside it says it, or its size.
  defp said_files(values) do
    name = Enum.find_value(values, &file_name/1)
    Enum.map(values, fn {key, value} -> {key, said_file(value, name)} end)
  end

  defp said_file(value, name) when is_binary(value) and byte_size(value) >= @long do
    case content?(value) do
      true -> name || plain("default", gettext_noop("a file, {$size}"), size: size(value))
      false -> value
    end
  end

  defp said_file(%{} = value, _name) when not is_struct(value),
    do: value |> Map.to_list() |> said_files() |> Map.new()

  defp said_file([_one | _more] = value, name), do: Enum.map(value, &said_file(&1, name))
  defp said_file(value, _name), do: value

  defp file_name({key, value}) when is_binary(value) and byte_size(value) in 1..255 do
    if key in ["filename", "file_name", "name", "title"], do: value
  end

  defp file_name(_other), do: nil

  defp content?("data:" <> _rest = value),
    do: value |> binary_part(0, 200) |> String.contains?(";base64,")

  defp content?(value), do: String.match?(value, ~r/\A[A-Za-z0-9+\/\r\n]+={0,2}\s*\z/)

  defp size(value), do: value |> byte_size() |> Kernel.*(3) |> div(4) |> format_bytes()

  defp found(definition, step_id, run, branch) do
    done = get_in(run.data || %{}, ["steps"]) || %{}
    before = Definition.before(definition, step_id)
    {inside, outside} = Enum.split_with(before, &is_map_key(own(branch), &1))
    nearest = fn ids -> Enum.find_value(ids, &from_step(definition, &1, done, run.site_id)) end

    nearest.(inside) || from_item(branch) || nearest.(outside) || started_with(run)
  end

  defp own(%{data: %{"steps" => %{} = steps}}), do: steps
  defp own(_no_branch), do: %{}

  defp from_step(definition, id, done, site_id) do
    with %{type: type, name: name} <- Enum.find(definition.steps, &(&1.id == id)),
         %{"output" => _handed} = step <- done[id],
         {:ok, module} <- Plugins.fetch(:step_types, type),
         [_one | _more] = values <- values(type, module, step, {definition, id, site_id}) do
      {plain("default", gettext_noop("From the step \"{$step}\""), step: name), values}
    else
      _nothing -> nil
    end
  end

  # The run keeps a mark of the group's branches, which one read turns into their answers.
  defp values("join", _module, step, {definition, id, site_id}) do
    last = definition |> Definition.before(id) |> List.first()

    case Data.resolve(%{id => step}, tenant: site_id, authorize?: false) do
      %{^id => %{"output" => branches}} when is_list(branches) ->
        branches |> Enum.map(&branch(&1, definition, last)) |> StepType.filled()

      _no_branches ->
        []
    end
  end

  defp values(_type, module, step, _place), do: StepType.card_values(module, step["output"])

  # Branches that ran together are named by their step, the ones of a list by their place in it.
  defp branch(%{"key" => key} = branch, definition, last) do
    own = Enum.find(definition.steps, &(&1.id == key))
    step = own || Enum.find(definition.steps, &(&1.id == last))
    {(own && own.name) || place(key), branch["error"] || shown(step, branch["output"])}
  end

  defp place(key) do
    case Integer.parse(key) do
      {index, ""} -> Integer.to_string(index + 1)
      _a_name -> key
    end
  end

  defp shown(%{type: type}, output) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> module |> StepType.card_values(output) |> Map.new()
      :error -> nil
    end
  end

  defp shown(nil, _output), do: nil

  defp from_item(%{item: %{"value" => value}}) when value not in [nil, "", [], %{}] do
    values = if(is_map(value), do: Handed.ordered(value), else: [{gettext("Item"), value}])
    {gettext("The item it is about"), values}
  end

  defp from_item(_branch), do: nil

  defp started_with(%{input: %{} = input}) do
    values = input |> Map.delete("card") |> Handed.ordered() |> StepType.filled()
    {gettext("What the run started with"), values}
  end

  defp started_with(_run), do: nil
end
