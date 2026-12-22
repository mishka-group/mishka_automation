# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.StepAudit do
  @moduledoc """
  What the workflow editor's Audit says about AI steps (#266), added on `builder:audit:checks` by
  `MishkaAutomation.AI.Hooks.Audit`. Each is a warning on its step:

  | Rule | About |
  |---|---|
  | `ai_no_key` | a model the step asks has no provider that answers: its job has no model on the site, the model is gone or off, or its provider has no key or is turned off. A comparison's candidates and its judge are asked too |
  | `ai_judge` | a comparison whose judge would grade its own work (`MishkaAutomation.AI.Judge.apart/2`) |
  | `ai_no_cap` | an agent step with no most cost, held only by the site's budgets |
  | `ai_no_price` | an agent step whose model has no known price: neither its most cost nor a budget can count it, only its rounds and tool calls stop it (said instead of `ai_no_cap`, which a price would not help) |
  | `ai_nobody_answers` | an agent step with a tool that always asks, whose "Who approves its tools" names nobody who is there: accounts that are not of this site, roles nobody of the workflow's project may answer with |

  A tool always asks when the step says so, when a rule of the site does
  (`MishkaAutomation.Hub.Rules.cap/2`), or when the workflow's level makes every call of its kind
  wait (`MishkaAutomation.Trust.Gate.cells/1`). A step that names nobody is answered by the person
  its run acts as, and one that names a permission by whoever holds it, so neither is judged.

  A draft with no AI step reads nothing. One with AI steps reads the site's providers and jobs
  once (five queries) for every step, two more for each comparison, and up to two for the people
  agent steps name (one of accounts, one of the project's members); the tools' rules are read only once nobody is found.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.AI.Builder.{Offers, Shelf}
  alias MishkaAutomation.AI.Judge
  alias MishkaAutomation.{Plugins, ProjectMember}
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomationWeb.AI.StepInspector
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsCore.Accounts.User

  @kinds %{read: "read", change: "undo", outside: "outside", permanent: "permanent"}

  @doc "The findings on the AI steps of the workflow `document` for the editor's `ctx`, see the moduledoc."
  @spec findings(map(), map()) :: [map()]
  def findings(document, ctx) do
    draft = Document.to_draft(document)

    steps =
      for step <- List.wrap(draft["steps"]),
          {:ok, module} <- [Plugins.fetch(:step_types, step["type"])],
          %{kind: :ai} = info <- [Plugins.values(module)],
          do: %{
            id: step["id"],
            settings: step["settings"] || %{},
            agent?: StepInspector.agent?(info.settings)
          }

    steps
    |> found(Document.site_of(ctx), ctx)
    |> Enum.map(&Map.merge(&1, %{level: :warning, editors: [WorkflowKind.key()], priority: 200}))
  end

  defp found([_step | _more] = steps, site_id, ctx) when is_binary(site_id) do
    providers = Providers.list(site_id)
    jobs = Map.new(Providers.jobs(site_id, providers), &{&1.id, &1})
    agents = Enum.filter(steps, & &1.agent?)

    Enum.flat_map(steps, &no_key(&1, providers, jobs)) ++
      Enum.flat_map(steps, &judge(&1, site_id)) ++
      Enum.flat_map(agents, &cap(&1, providers, jobs)) ++
      nobody_answers(agents, site_id, ctx)
  end

  defp found(_no_step, _site_id, _ctx), do: []

  ## A model with no key

  defp no_key(%{id: id, settings: settings}, providers, jobs) do
    settings
    |> asked()
    |> Enum.find_value(&unanswered(&1, providers, jobs))
    |> case do
      nil -> []
      why -> [no_key_finding(id, why)]
    end
  end

  defp asked(%{"candidates" => [_one | _more] = candidates}),
    do: Enum.map(candidates, &named/1) ++ [%{"job" => Judge.job()}]

  defp asked(settings), do: [named(settings)]

  defp named(settings), do: settings |> Offers.named() |> Offers.of()

  defp unanswered(%{"job" => key}, providers, jobs) do
    case jobs[key] do
      nil ->
        gettext("This site has no job \"{$job}\" now.", job: key)

      %{model: nil, name: name} ->
        gettext("The job \"{$job}\" has no model on this site.", job: name)

      %{model: model} ->
        provider_off(model, providers)
    end
  end

  defp unanswered(%{"model_id" => id}, providers, _jobs), do: provider_off(id, providers)

  defp provider_off(model_id, providers) do
    held =
      for provider <- providers,
          model <- provider.models,
          model.key == model_id,
          do: {provider, model}

    case held do
      [] ->
        gettext("The model it names is not on this site any more.")

      [{%{off?: true, name: name}, _model}] ->
        gettext("{$provider} is turned off.", provider: name)

      [{%{on?: false, name: name}, _model}] ->
        gettext("{$provider} has no key.", provider: name)

      [{_provider, %{off?: true, id: id}}] ->
        gettext("The model {$model} is off.", model: id)

      _answers ->
        nil
    end
  end

  defp no_key_finding(id, why),
    do: %{
      key: "ai-no-key-#{id}",
      rule: "ai_no_key",
      group: gettext("Steps"),
      node: id,
      field: "model",
      message: gettext("No model answers it"),
      detail: why,
      suggestion:
        gettext(
          "Give the provider a key, or the job a model, in Settings, Models and providers, or pick another model on the step."
        ),
      fixes: []
    }

  ## A judge that grades its own work

  defp judge(%{id: id, settings: %{"candidates" => [_one | _more] = picked}}, site_id) do
    candidates =
      for candidate <- picked,
          named = named(candidate),
          do: %{job: named["job"], model_id: named["model_id"]}

    case Judge.apart(site_id, candidates) do
      {:refused, sentence} ->
        [
          %{
            key: "ai-judge-#{id}",
            rule: "ai_judge",
            group: gettext("Steps"),
            node: id,
            field: "candidates",
            message: gettext("Its judge would grade its own work"),
            detail: sentence,
            suggestion:
              gettext(
                "Compare other models, or give the judge's job another model in Settings, Models and providers."
              ),
            fixes: []
          }
        ]

      _apart_or_no_judge ->
        []
    end
  end

  defp judge(_step, _site_id), do: []

  ## An agent nothing stops by its cost

  defp cap(step, providers, jobs) do
    case unpriced(named(step.settings), providers, jobs) do
      nil -> no_cap(step)
      model -> [no_price(step.id, model)]
    end
  end

  # The id of the model a step asks when no price is known for it.
  defp unpriced(%{"job" => key}, providers, jobs),
    do: unpriced(%{"model_id" => jobs[key][:model]}, providers, jobs)

  defp unpriced(%{"model_id" => id}, providers, _jobs) do
    Enum.find_value(providers, fn provider ->
      Enum.find_value(
        provider.models,
        &(&1.key == id and not Providers.priced?(provider, &1) and &1.id)
      )
    end)
  end

  defp no_price(id, model),
    do: %{
      key: "ai-no-price-#{id}",
      rule: "ai_no_price",
      group: gettext("Steps"),
      node: id,
      field: "max_cost",
      message: gettext("Its cost cannot be counted"),
      detail:
        gettext(
          "No price is known for {$model}, so neither Most cost nor a budget stops this step, unless its provider reports what a call cost. Most rounds and Most tool calls still stop it.",
          model: model
        ),
      suggestion: gettext("Set the model's price in Settings, Models and providers."),
      fixes: []
    }

  defp no_cap(%{settings: %{"max_cost" => cost}}) when is_number(cost), do: []

  defp no_cap(%{id: id}),
    do: [
      %{
        key: "ai-no-cap-#{id}",
        rule: "ai_no_cap",
        group: gettext("Steps"),
        node: id,
        field: "max_cost",
        message: gettext("Its model has no most cost"),
        detail:
          gettext("Nothing but the site's budgets stops what one run of this step may spend."),
        suggestion: gettext("Set Most cost on its Prompt."),
        fixes: []
      }
    ]

  ## A tool card nobody answers

  defp nobody_answers(agents, site_id, ctx) do
    asking =
      for %{settings: %{"tools" => [_one | _more], "answered_by" => [_name | _names]}} = step <-
            agents,
          do: step

    people = people(asking, site_id)
    roles = roles(asking, site_id, ctx[:id])

    case Enum.reject(asking, &answered?(&1, people, roles)) do
      [] ->
        []

      unanswered ->
        shelf = Map.new(Shelf.read(:tools, site_id, ctx[:actor]), &{&1.name, &1})
        level = level(ctx)

        for step <- unanswered, tool = always_asks(step.settings, shelf, level) do
          nobody_finding(step.id, tool)
        end
    end
  end

  defp answered?(%{settings: %{"answered_by" => names}}, people, roles) do
    Enum.any?(names, fn
      "user:" <> id -> MapSet.member?(people, id)
      "role:" <> role -> MapSet.member?(roles, role)
      _permission -> true
    end)
  end

  # The accounts named that are of this site, or masters.
  defp people(steps, site_id) do
    ids = for "user:" <> id <- names(steps), {:ok, id} <- [Ecto.UUID.cast(id)], do: id

    case ids do
      [] ->
        MapSet.new()

      ids ->
        User
        |> Ash.Query.filter(id in ^ids and (site_id == ^site_id or is_nil(site_id)))
        |> Ash.Query.select([:id])
        |> Ash.read!(authorize?: false, tenant: nil)
        |> MapSet.new(& &1.id)
    end
  end

  # The roles named that a member of the workflow's project answers a card with, asked at once: a
  # role name nobody knows counts as publisher, as a card reads it.
  defp roles(steps, site_id, workflow_id) do
    named = for "role:" <> role <- names(steps), do: role

    case {named, workflow_id} do
      {[], _workflow_id} ->
        MapSet.new()

      {named, id} when is_binary(id) ->
        members =
          ProjectMember
          |> Ash.Query.filter(may_answer == true and exists(project.workflows, id == ^id))
          |> Ash.Query.select([:role])
          |> Ash.read!(tenant: site_id, authorize?: false, page: false)
          |> Enum.map(& &1.role)
          |> Enum.uniq()

        for role <- named,
            answering = ProjectRole.answering(level_of(role), site_id),
            Enum.any?(members, &(&1 in answering)),
            into: MapSet.new(),
            do: role

      # A workflow not saved yet has no project to ask.
      {named, _not_saved} ->
        MapSet.new(named)
    end
  end

  defp level_of(role), do: Enum.find(ProjectRole.roles(), :publisher, &(to_string(&1) == role))

  defp names(steps), do: steps |> Enum.flat_map(& &1.settings["answered_by"]) |> Enum.uniq()

  # The workflow's level, as its session read it.
  defp level(%{token: token}) when is_binary(token) do
    case DocumentSession.fetch(token) do
      {:ok, %{meta: %{level: level}}} when level in 1..4 -> level
      _none -> 2
    end
  end

  defp level(_ctx), do: 2

  # The first tool of the step that waits for a person at every call, or nil.
  defp always_asks(%{"tools" => tools} = settings, shelf, level) do
    ask = List.wrap(settings["ask_before"])

    Enum.find(tools, fn name ->
      entry = shelf[name]

      (name in ask or (entry && entry.held == :ask)) ||
        (entry && Enum.at(Gate.cells(@kinds[entry.risk] || "read"), level - 1) == :wait)
    end)
  end

  defp nobody_finding(id, tool),
    do: %{
      key: "ai-nobody-answers-#{id}",
      rule: "ai_nobody_answers",
      group: gettext("People"),
      node: id,
      field: "answered_by",
      message: gettext("Nobody may approve its tools"),
      detail:
        gettext(
          "{$tool} asks a person at every call, and nobody it names under Who approves its tools is there.",
          tool: tool
        ),
      suggestion:
        gettext(
          "Name someone of this site, or leave it empty so the person the run acts as answers."
        ),
      fixes: []
    }
end
