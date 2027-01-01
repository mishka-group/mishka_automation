# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.Entry do
  @moduledoc """
  One template as the Templates page (#34) reads it, whatever it came from
  (`MishkaAutomation.Template`): what its card shows, its questions, what it needs, and the steps
  of the draft it makes with its default answers.

    * `steps`: `%{id:, name:, type:, kind:, effect:, tool:}` in the draft's order, `kind` the step
      type's (`MishkaAutomation.StepType`), `:auto` for a type no plugin brings, and `tool` the tool a
      "Use a CMS tool" step calls, nil for any other;
    * `needs`: what its template lists, or the connections a saved draft names, then what the types of
      its steps need set up, such as a model key (`c:MishkaAutomation.StepType.need/0`), with those
      steps (`:steps`);
    * `trigger`: how the draft starts (`"manual"`, `"schedule"`, …);
    * `mix`: one entry per bar of the card, the trigger first (`:trigger`), then `:ai`, `:human`
      or `:other` per step;
    * `shape`: the words under the bars, such as "schedule · check · approval";
    * `questions`: the guarded_struct of its questions, or nil; `keys_from`, the module whose
      `setup_keys/1` names the form's keys, or nil when the keys come from the struct itself;
      `asks`, the names of the questions it asks when it asks only some of them (a saved
      template's choice), or nil for every one;
    * `usual_cost`: the short text its developer wrote about what a run usually costs, or nil (a
      saved template has none);
    * `origin`: `{:module, module}`, `{:saved, row}` or `{:step_type, module}`;
    * `project_id`: the project a saved template was saved for, where its draft is made unless the
      person picks another; nil for one of the whole site or of code;
    * `featured_at`: when it was featured on the site it was read for
      (`MishkaAutomation.TemplateFeature`), or nil;
    * `refused`: why nobody may use it here, a sentence: an extension it needs is not installed;
      nil when it may be used. Its card says it and is not pressed, and the pickers leave it out;
    * `manage?`: whether the person it was read for may rename, update and remove it (a saved
      template only); `source_workflow`: `:ready` when the workflow it was saved from is there and
      the person may read it, `:gone` when it was removed, `:hidden` when they may not read it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  alias MishkaAutomation.Plugins

  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Questions
  alias MishkaAutomation.Tools.Use

  @enforce_keys [:key, :name, :origin]
  defstruct [
    :key,
    :name,
    :description,
    :group,
    :source,
    :icon,
    :tint,
    :questions,
    :keys_from,
    :asks,
    :trigger,
    :shape,
    :usual_cost,
    :origin,
    :project_id,
    :featured_at,
    :refused,
    needs: [],
    sample_input: %{},
    steps: [],
    mix: [],
    saved?: false,
    manage?: false,
    source_workflow: :gone
  ]

  @type t :: %__MODULE__{}

  @doc "The entry of a template module (`MishkaAutomation.Template`)."
  @spec of_module(module()) :: t()
  def of_module(module) do
    info = module.info()

    %__MODULE__{
      key: info.key,
      name: info.label,
      description: info.summary,
      group: info.group,
      source: info.source,
      icon: info.icon,
      tint: info.tint,
      needs: Enum.map(info.needs, &Map.from_struct/1),
      questions: info.settings,
      keys_from: if(function_exported?(module, :setup_keys, 1), do: module),
      sample_input: sample_input(module, info.settings),
      usual_cost: info.usual_cost,
      refused: refused(info.needs),
      origin: {:module, module}
    }
    |> with_steps(module.draft(defaults(info.settings)))
  end

  defp refused(needs) do
    Enum.find_value(needs, fn
      %{kind: :extension, app: app, name: name} ->
        if not Template.installed?(app),
          do: gettext("It needs {$name}, which is not installed.", name: name)

      _connection ->
        nil
    end)
  end

  defp sample_input(module, questions) do
    cond do
      function_exported?(module, :sample_input, 1) -> module.sample_input(defaults(questions))
      function_exported?(module, :sample_input, 0) -> module.sample_input()
      true -> %{}
    end
  end

  @doc """
  The entry of a template a person saved (`MishkaAutomation.SavedTemplate`), its source "Saved by
  you" for `actor`'s own, else the person's name, in the group, icon and tint chosen when it was
  saved (the group translated for the reader, `MishkaAutomation.Template.group_label/1`; "Saved
  here" when no group was). It asks the questions its row `asks`
  (`MishkaAutomation.Template.Questions.Saved`), none when it asks nothing. `opts` are `:manage?`
  and `:source_workflow`, as the struct says.
  """
  @spec of_saved(MishkaAutomation.SavedTemplate.t(), map() | nil, keyword()) :: t()
  def of_saved(row, actor, opts \\ []) do
    asks = Questions.asked(row.asks, row.draft)
    questions = if asks != [], do: Questions.Saved

    %__MODULE__{
      key: "saved." <> row.id,
      name: row.name,
      description: row.description,
      group: Template.group_label(row.group),
      source: saved_by(row, actor),
      icon: row.icon,
      tint: row.tint,
      needs: Questions.connections(row.draft),
      questions: questions,
      keys_from: questions && Questions,
      asks: questions && asks,
      sample_input: row.sample_input || %{},
      saved?: true,
      manage?: Keyword.get(opts, :manage?, false),
      source_workflow: Keyword.get(opts, :source_workflow, :gone),
      project_id: row.project_id,
      origin: {:saved, row}
    }
    |> with_steps(row.draft)
  end

  defp saved_by(%{saved_by_id: id}, %{id: id}) when not is_nil(id), do: gettext("Saved by you")

  defp saved_by(%{saved_by_text: name}, _actor) when is_binary(name), do: name

  defp saved_by(_row, _actor), do: gettext("Saved here")

  @doc "The entry that makes a draft with one step of the step type `module`."
  @spec of_step_type(module()) :: t()
  def of_step_type(module) do
    %__MODULE__{
      key: Template.step_key(Plugins.values(module).key),
      name: module.info().label,
      description: module.info().summary,
      source: gettext("Step type"),
      icon: "plus",
      tint: :lavender,
      origin: {:step_type, module}
    }
    |> with_steps(one_step(module))
  end

  @doc "A draft started by hand, with one step of the step type `module` in one group."
  @spec one_step(module()) :: map()
  def one_step(module) do
    %{key: key} = Plugins.values(module)
    label = module.info().label

    %{
      "meta" => %{"name" => label, "description" => module.info().summary},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => label}],
      "steps" => [
        %{
          "id" => step_id(key),
          "group" => "main",
          "type" => key,
          "name" => label,
          "settings" => %{}
        }
      ]
    }
  end

  defp step_id(key) do
    id = key |> String.downcase() |> String.replace(~r/[^a-z0-9_]+/, "_") |> String.slice(0, 40)
    if id =~ ~r/^[a-z]/, do: id, else: "step"
  end

  defp defaults(nil), do: nil

  defp defaults(questions) do
    case questions.builder(%{}) do
      {:ok, built} -> built
      {:error, _errors} -> nil
    end
  end

  @doc "The entry with the steps, trigger, bars and shape line of `draft`."
  @spec with_steps(t(), map()) :: t()
  def with_steps(entry, draft) do
    steps = draft |> get("steps") |> List.wrap() |> Enum.map(&step/1)
    trigger = draft |> get("triggers") |> List.wrap() |> List.first() |> get("type") || "manual"

    needs = needs(draft)
    checks = Enum.map(needs, & &1.check)

    group_modes =
      draft |> get("groups") |> List.wrap() |> Map.new(&{get(&1, "key"), get(&1, "mode")})

    %{
      entry
      | steps: steps,
        trigger: trigger,
        needs: Enum.reject(entry.needs, &(&1[:check] in checks)) ++ needs,
        mix: [:trigger | Enum.map(steps, &bar/1)],
        shape: shape(trigger, steps, group_modes)
    }
  end

  # What the types of its steps need set up (`c:MishkaAutomation.StepType.need/0`), each once, with
  # the steps that need it (`MishkaAutomation.Template.Need`).
  defp needs(draft) do
    needing =
      for step <- draft |> get("steps") |> List.wrap(),
          {:ok, module} <- [Plugins.fetch(:step_types, get(step, "type"))],
          function_exported?(module, :need, 0),
          do: {module.need(), Map.new(~w(id type settings), &{&1, get(step, &1)})}

    for need <- needing |> Enum.map(&elem(&1, 0)) |> Enum.uniq(),
        do: Map.put(need, :steps, for({^need, step} <- needing, do: step))
  end

  defp step(step) do
    type = get(step, "type")
    %{kind: kind, effect: effect} = info(type)

    %{
      id: get(step, "id"),
      name: get(step, "name") || type,
      type: type,
      group: get(step, "group"),
      kind: kind,
      effect: effect,
      tool:
        Use.tool_of(%{
          "type" => type,
          "settings" => %{"tool" => step |> get("settings") |> get("tool")}
        })
    }
  end

  defp info(type) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module)
      :error -> %{kind: :auto, effect: :none}
    end
  end

  defp bar(%{kind: :ai}), do: :ai
  defp bar(%{kind: :agent}), do: :ai
  defp bar(%{kind: :human}), do: :human
  defp bar(_step), do: :other

  defp shape(trigger, steps, modes) do
    words =
      steps
      |> Enum.map(&word(&1, modes[&1.group]))
      |> Enum.dedup()

    Enum.join([trigger_word(trigger) | words], ", ")
  end

  defp trigger_word("schedule"), do: gettext("Starts on a schedule")
  defp trigger_word("webhook"), do: gettext("Starts by a webhook")
  defp trigger_word("event"), do: gettext("Starts by an event of the CMS")
  defp trigger_word("signal"), do: gettext("Starts by a signal")
  defp trigger_word("chat"), do: gettext("Starts by a chat message")
  defp trigger_word(_manual), do: gettext("Started by hand")

  defp word(step, "for_each"), do: gettext("for each one: {$what}", what: word(step, nil))
  defp word(%{kind: :check}, _mode), do: gettext("checks")
  defp word(%{kind: :human, type: "approval"}, _mode), do: gettext("asks for approval")
  defp word(%{kind: :human}, _mode), do: gettext("asks a person")
  defp word(%{kind: :tool}, _mode), do: gettext("uses a tool")
  defp word(%{kind: :branch}, _mode), do: gettext("picks a way")
  defp word(%{kind: kind}, _mode) when kind in [:ai, :agent], do: gettext("asks the AI")
  defp word(_step, _mode), do: gettext("does a step")

  defp get(%{} = map, key), do: Map.get(map, key) || Map.get(map, String.to_existing_atom(key))
  defp get(_other, _key), do: nil
end
