# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Finds do
  @moduledoc """
  What a filter of a draft finds on the site now, said as soon as an agent has written it
  (`MishkaAutomation.Builder.Agent :apply`): a filter that matches nothing ends a run well and tells
  nobody, and a sandbox run writes a read down and hands on no records, so neither would show it.

  A filter is a step whose type says so (`c:MishkaAutomation.StepType.filters/1`, as "Change the data"
  does). `of/3` follows its path back to the read it goes through ("Use a CMS tool" with a tool that
  only reads), over the filters between them, and calls that read once as the person, with the step's
  own bounds: the site's rules for the tool and the person's rights hold, and a tool that asks first
  is not called. A filter whose records come from anywhere else, or whose read takes a value of the
  run, is left out: nothing is guessed.

  It answers counts and never a record or a value of one, since a model reads them. For a filter
  that keeps nothing, `fields` says of each field it looks at in how many records it is empty.

  Queries: the read of each filter's step and its count, for the filters `changed` touched only.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType.{Condition, Helpers, ToolCall}
  alias MishkaAutomation.Tools

  @typedoc "One filter: the step, how many of the records it keeps, and a sentence that says so."
  @type t :: %{
          required(:step) => String.t(),
          required(:keeps) => non_neg_integer(),
          required(:of) => non_neg_integer(),
          required(:said) => String.t(),
          optional(:fields) => %{
            String.t() => %{empty: non_neg_integer(), filled: non_neg_integer()}
          }
        }

  @doc """
  What the filters among `steps` find that `changed` (ids of steps) touched: the filter itself, or a
  step its records come from. A step is a map with text keys, as a draft holds it. `call` has the
  `:actor` and the `:site_id`; nothing is read for a master who named no site.
  """
  @spec of([map()], [String.t()], %{actor: map(), site_id: String.t() | nil}) :: [t()]
  def of(_steps, _changed, %{site_id: nil}), do: []

  def of(steps, changed, call) do
    by_id = Map.new(steps, &{&1["id"], &1})

    for step <- steps,
        {_name, path, where} <- filters(step),
        {:ok, way} <- [way(path, by_id, [step["id"]])],
        Enum.any?(way, &(&1 in changed)),
        {:ok, list} <- [records(path, by_id, call)],
        do: found(step, list, where)
  end

  defp filters(%{"type" => type, "settings" => %{} = settings}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        if function_exported?(module, :filters, 1), do: module.filters(settings), else: []

      :error ->
        []
    end
  end

  defp filters(_step), do: []

  # The ids of the steps between a filter and the read its records come from, itself first; no way
  # through a step that is neither, or in a circle.
  defp way(path, by_id, passed) do
    with ["steps", id, "output", name | _rest] <- String.split(path, "."),
         false <- id in passed,
         %{} = step <- by_id[id] do
      case {reads?(step), List.keyfind(filters(step), name, 0)} do
        {true, _none} -> {:ok, [id | passed]}
        {false, {_name, before, _where}} -> way(before, by_id, [id | passed])
        {false, nil} -> :error
      end
    else
      _elsewhere -> :error
    end
  end

  defp reads?(%{"type" => "cms.tool_call", "settings" => %{"tool" => name} = settings})
       when is_binary(name) do
    %{risk: risk} = tool = Tools.of(name)

    risk == :read and Tools.records_hold(tool) != [] and
      not Enum.any?(settings["args"] || %{}, fn {_name, value} -> Helpers.from_run?(value) end)
  end

  defp reads?(_step), do: false

  defp records(path, by_id, call) do
    ["steps", id, "output", name | _rest] = String.split(path, ".")
    step = by_id[id]

    case reads?(step) do
      true ->
        called(step["settings"], path, id, call)

      false ->
        {_name, before, where} = List.keyfind(filters(step), name, 0)

        with {:ok, list} <- records(before, by_id, call),
             do: {:ok, Enum.filter(list, &Helpers.holds?(&1, where))}
    end
  end

  # As a run would call it, but that nothing waits for a person.
  defp called(settings, path, id, call) do
    with {:ok, settings} <- ToolCall.info().settings.builder(settings),
         {:ok, %{outcome: "ok", output: output}} <-
           ToolCall.run(%{settings: settings, input: %{}}, %{
             site_id: call.site_id,
             actor: call.actor,
             sandbox: true,
             trial: "draft"
           }),
         data = %{"steps" => %{id => %{"output" => output}}},
         list when is_list(list) <- Condition.read(data, path) do
      {:ok, list}
    else
      _refused -> :error
    end
  end

  defp found(step, list, where) do
    keeps = Enum.count(list, &Helpers.holds?(&1, where))

    found = %{
      step: step["id"],
      keeps: keeps,
      of: length(list),
      said: said(step, keeps, length(list))
    }

    if keeps == 0 and list != [], do: Map.put(found, :fields, fields(list, where)), else: found
  end

  defp fields(list, where) do
    Map.new(where, fn {field, _want} ->
      empty = Enum.count(list, &Helpers.holds?(&1, %{field => ""}))
      {field, %{empty: empty, filled: length(list) - empty}}
    end)
  end

  defp said(step, _keeps, 0),
    do:
      plain("default", gettext_noop(~s("{$step}" has no records to look through now.)),
        step: step["name"] || step["id"]
      )

  defp said(step, 0, count),
    do:
      plain(
        "default",
        gettext_noop(~s("{$step}" keeps none of the {$count} records it reads now.)),
        step: step["name"] || step["id"],
        count: count
      )

  defp said(step, keeps, count),
    do:
      plain(
        "default",
        gettext_noop(~s("{$step}" keeps {$keeps} of the {$count} records it reads now.)),
        step: step["name"] || step["id"],
        keeps: keeps,
        count: count
      )
end
