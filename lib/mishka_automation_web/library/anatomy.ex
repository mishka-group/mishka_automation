# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Library.Anatomy do
  @moduledoc """
  "How one step is put together" on the Library (#266): a real AI step of the site and its five
  parts, the model, the tools, the skills, the checks and the guard.

  The step is the one with the most tools and skills in the workflow of the site that was changed last
  and holds an AI step, among those the person may change in the builder: archived ones, the workflows bots
  run as and template tries are left out, and so are the ones of a project they only watch. A step type is one by its `kind`, so an
  extension's counts. With none on the site the five parts say what each would hold.

  `read/1` makes one query for the workflow, and five more for the model of its step (the providers
  with their keys, connections and models, and the jobs) only when there is one.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{PlainWords, Plugins, Shapes, Workflow}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Workflow.Readable
  alias MishkaAutomationWeb.{Pickers, Routes}

  @typedoc "One of the five parts, as `MishkaAutomationWeb.Library.Parts.anatomy/1` draws it."
  @type part :: %{
          key: String.t(),
          label: String.t(),
          value: String.t(),
          note: String.t(),
          icon: String.t(),
          tone: atom()
        }

  @typedoc "The step: its name, its type's key and that in words, the builder open on it (nil when none) and its parts."
  @type t :: %{
          title: String.t(),
          key: String.t() | nil,
          kind: String.t(),
          builder: String.t() | nil,
          parts: [part()]
        }

  @doc "The AI step of `site_id` (nil: of any site) for `actor`, see the moduledoc."
  @spec read(String.t() | nil, map() | nil) :: t()
  def read(site_id, actor) do
    keys =
      for module <- Plugins.all(:step_types),
          Plugins.values(module).kind == :ai,
          do: Plugins.key(module)

    case workflow(site_id, keys, actor) do
      nil -> any()
      workflow -> of(workflow, step(Readable.of(workflow), keys))
    end
  end

  defp workflow(_site_id, [], _actor), do: nil

  defp workflow(site_id, keys, actor) do
    Workflow
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> on_site(site_id)
    |> Pickers.changeable_workflows(actor)
    |> Ash.Query.filter(state != :archived and fragment("? && ?::text[]", step_types, ^keys))
    |> Ash.Query.select([:id, :site_id, :level, :draft, :updated_at])
    |> Ash.Query.unset([:load, :sort])
    |> Ash.Query.sort(updated_at: :desc, id: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(authorize?: false)
  end

  defp on_site(query, nil), do: query
  defp on_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp step(draft, keys) do
    draft
    |> Shapes.to_data()
    |> Map.get("steps")
    |> List.wrap()
    |> Enum.filter(&(&1["type"] in keys))
    |> Enum.max_by(&(length(names(&1, "tools")) + length(names(&1, "skills"))), fn -> nil end)
  end

  defp names(step, key), do: List.wrap((step["settings"] || %{})[key])

  defp of(_workflow, nil), do: any()

  defp of(%{id: id, site_id: site_id, level: level}, step) do
    settings = step["settings"] || %{}
    tools = names(step, "tools")
    skills = names(step, "skills")
    asks = Enum.count(names(step, "ask_before"), &(&1 in tools))
    {model, model_note} = model(site_id, settings)

    %{
      title: step["name"] || step["id"],
      key: step["type"],
      kind: PlainWords.step_type(step["type"]),
      builder: Routes.builder_path(id, step: step["id"]),
      parts:
        parts(%{
          "model" => {model, model_note},
          "tools" => {tools_text(length(tools)), tools_note(length(tools), asks)},
          "skills" => {skills_text(length(skills)), skills_note(skills)},
          "guard" => {guard_text(level, settings["max_cost"]), guard_note(settings)}
        })
    }
  end

  # The step's own words when the site has no AI step: what each part would hold.
  defp any do
    %{
      title: gettext("An AI step"),
      key: nil,
      kind: gettext("no AI step on this site yet"),
      builder: nil,
      parts:
        parts(%{
          "model" => {gettext("A job or a model"), gettext("with its effort and its fallback")},
          "tools" => {gettext("The tools you pick"), gettext("each runs alone or asks first")},
          "skills" =>
            {gettext("The skills you pick"), gettext("loaded when the work calls for them")},
          "guard" => {gettext("The workflow's level"), gettext("with the step's own caps")}
        })
    }
  end

  defp parts(texts) do
    texts =
      Map.put(texts, "checks", {gettext("None yet"), gettext("no check runs on a step yet")})

    for {key, label, icon, tone} <- [
          {"model", gettext("Model"), "spark", :l},
          {"tools", gettext("Tools"), "plug", :b},
          {"skills", gettext("Skills"), "book", :g},
          {"checks", gettext("Checks"), "beaker", :a},
          {"guard", gettext("Guard"), "shield", :r}
        ] do
      {value, note} = Map.fetch!(texts, key)
      %{key: key, label: label, value: value, note: note, icon: icon, tone: tone}
    end
  end

  ## The model

  defp model(_site_id, %{"candidates" => [_one | _more] = candidates}),
    do:
      {gettext(".input {$count :number}\n.match $count\none {{1 model}}\n* {{{$count} models}}",
         count: length(candidates)
       ), gettext("compared, and a judge picks")}

  defp model(site_id, settings) do
    providers = Providers.list(site_id)

    job =
      Enum.find(Providers.jobs(site_id, providers), &(&1.id == (settings["job"] || "default")))

    case settings["model_id"] do
      id when is_binary(id) and id != "" ->
        {named(providers, id) || gettext("a model that is gone"),
         gettext("effort {$effort} · stops if it fails",
           effort: effort(settings["effort"], 2)
         )}

      _job ->
        job_model(job, settings, providers)
    end
  end

  defp job_model(nil, settings, _providers),
    do: {gettext("No model yet"), gettext("the job {$job} is gone", job: settings["job"])}

  defp job_model(%{model: nil, name: name}, _settings, _providers),
    do: {gettext("No model yet"), gettext("the job {$job} has none", job: name)}

  defp job_model(job, settings, providers) do
    effort = effort(settings["effort"], job.effort)

    note =
      case job.fallback != "stop" and named(providers, job.fallback) do
        name when is_binary(name) ->
          gettext("effort {$effort} · falls back to {$model}", effort: effort, model: name)

        _stops ->
          gettext("effort {$effort} · stops if it fails", effort: effort)
      end

    {named(providers, job.model) || gettext("a model that is gone"), note}
  end

  defp named(providers, id),
    do:
      Enum.find_value(providers, fn %{models: models} ->
        Enum.find_value(models, &(&1.key == id && &1.name))
      end)

  defp effort(nil, level), do: Providers.effort(level)

  defp effort(name, _level),
    do: name |> level() |> Providers.effort()

  defp level("low"), do: 1
  defp level("high"), do: 3
  defp level("max"), do: 4
  defp level(_medium), do: 2

  ## The tools, the skills and the guard

  defp tools_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{No tools}}\none {{1 tool}}\n* {{{$count} tools}}",
        count: count
      )

  defp tools_note(0, _asks), do: gettext("it asks its model once")

  defp tools_note(count, asks),
    do: gettext("{$alone} run alone · {$asks} ask first", alone: count - asks, asks: asks)

  defp skills_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{No skills}}\none {{1 skill}}\n* {{{$count} skills}}",
        count: count
      )

  defp skills_note([]), do: gettext("only its own instructions")

  defp skills_note(skills) do
    case Enum.split(skills, 3) do
      {shown, []} ->
        Enum.join(shown, ", ")

      {shown, more} ->
        gettext("{$names} and {$more} more", names: Enum.join(shown, ", "), more: length(more))
    end
  end

  defp guard_text(level, cost) when is_number(cost),
    do: gettext("Level {$level} · ${$cost} a run", level: level, cost: money(cost))

  defp guard_text(level, _none), do: gettext("Level {$level}", level: level)

  defp money(cost), do: :erlang.float_to_binary(cost / 1, decimals: 2)

  defp guard_note(%{"rounds" => rounds, "max_tool_calls" => calls})
       when is_integer(rounds) and is_integer(calls),
       do: gettext("at most {$rounds} rounds, {$calls} tool calls", rounds: rounds, calls: calls)

  defp guard_note(%{"rounds" => rounds}) when is_integer(rounds),
    do: gettext("at most {$rounds} rounds", rounds: rounds)

  defp guard_note(%{"max_tokens" => tokens}) when is_integer(tokens),
    do: gettext("answers of at most {$tokens} tokens", tokens: tokens)

  defp guard_note(_settings), do: gettext("and the budgets of the site")
end
