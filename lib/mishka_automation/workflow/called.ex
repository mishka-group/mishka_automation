# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Called do
  @moduledoc """
  The workflows other workflows run, by their "Run another workflow" steps
  (`MishkaAutomation.StepType.Subflow`), and what happens while such a called workflow starts nothing: it is
  archived, paused, was never published, or is not on the site any more.

    * `stopped/2` reads how each called workflow stands, one query. A live workflow that runs one waits for it
      (`MishkaAutomation.WaitReason.Workflow`).
    * `steps/3` names the steps of a draft no run gets past, for the builder's Audit
      (`MishkaAutomationWeb.Builder.Audit`, `called_stopped`) and for a publish, which is refused with
      the same words (`MishkaAutomation.Resources.Changes.Publish`). A paused one refuses none: it was
      paused to come back, and what starts meanwhile waits for it.
    * `names/3` names them on the cards of the canvas (`MishkaAutomationWeb.Builder.Nodes`).
    * `run_by/3` says which live workflows run one, for the question before it is paused, archived or
      deleted.

  A workflow that runs itself is left out everywhere: whoever publishes it makes it live.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Workflow

  @step "flow.subflow"
  @named 3
  @fields [
    :id,
    :site_id,
    :name,
    :state,
    :project_id,
    :paused_at,
    :paused_by_id,
    :paused_reason,
    :archived_at,
    :archived_by_id,
    :archived_reason
  ]

  @typedoc "A called workflow that starts nothing: its row, or `:gone` when the site does not have it."
  @type stopped :: Workflow.t() | :gone

  @typedoc "One step whose called workflow starts nothing; `holds?` says whether that refuses a publish."
  @type found :: %{
          id: String.t() | nil,
          name: String.t() | nil,
          message: String.t(),
          suggestion: String.t(),
          holds?: boolean()
        }

  @doc "The id of the workflow a step runs, or nil for any other step. `step` is data, as a draft or a run keeps it."
  @spec of_step(map()) :: String.t() | nil
  def of_step(%{"type" => @step, "settings" => %{"workflow_id" => id}}) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  def of_step(_step), do: nil

  @doc "The id of the workflow a node of the builder's canvas runs, or nil."
  @spec of_node(map()) :: String.t() | nil
  def of_node(%{type: type, data: %{"settings" => settings}}),
    do: of_step(%{"type" => type, "settings" => settings})

  def of_node(_node), do: nil

  @doc "Of the workflows `ids`, those that start nothing on `site_id`, each with how it stands. One query, none for none."
  @spec stopped([String.t()], String.t()) :: %{String.t() => stopped()}
  def stopped([], _site_id), do: %{}

  def stopped(ids, site_id) do
    here =
      Workflow
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.select(@fields)
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{&1.id, &1})

    for id <- ids,
        called = Map.get(here, id, :gone),
        stopped?(called),
        into: %{},
        do: {id, called}
  end

  defp stopped?(:gone), do: true
  defp stopped?(%{state: state}), do: state != :active

  @doc "The names of the workflows `ids` of `site_id` that `viewer` may see, by id. One query, none for none."
  @spec names([String.t()], String.t() | nil, map() | nil) :: %{String.t() => String.t()}
  def names(ids, site_id, _viewer) when ids == [] or is_nil(site_id), do: %{}

  def names(ids, site_id, viewer) do
    Workflow
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.select([:id, :name])
    |> Ash.read(tenant: site_id, actor: viewer)
    |> case do
      {:ok, seen} -> Map.new(seen, &{&1.id, &1.name})
      {:error, _not_allowed} -> %{}
    end
  end

  @doc "The steps of `draft`, of the workflow `workflow_id`, whose called workflow starts nothing on `site_id`, in their order."
  @spec steps(map() | nil, String.t(), String.t() | nil) :: [found()]
  def steps(%{"steps" => steps}, site_id, workflow_id) when is_list(steps) do
    calls = for step <- steps, id = of_step(step), id != workflow_id, do: {step, id}
    stopped = calls |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> stopped(site_id)

    for {step, id} <- calls, called = stopped[id] do
      {message, suggestion} = said(called)

      %{
        id: step["id"],
        name: step["name"],
        message: message,
        suggestion: suggestion,
        holds?: not match?(%{state: :paused}, called)
      }
    end
  end

  def steps(_draft, _site_id, _workflow_id), do: []

  defp said(:gone),
    do:
      {gettext("The workflow it runs is not on this site"),
       gettext("Pick another workflow in the step's Setup, or take the step out.")}

  defp said(%{state: :archived, name: name}),
    do:
      {plain("default", gettext_noop("The workflow \"{$name}\" it runs is archived"), name: name),
       gettext(
         "Restore it and turn it on, or pick another workflow in the step's Setup, or take the step out."
       )}

  defp said(%{state: :paused, name: name}),
    do:
      {plain("default", gettext_noop("The workflow \"{$name}\" it runs is paused"), name: name),
       gettext("Turn it on again. Until then what starts waits for it.")}

  defp said(%{name: name}),
    do:
      {plain("default", gettext_noop("The workflow \"{$name}\" it runs was never published"),
         name: name
       ), gettext("Publish it first, or pick another workflow in the step's Setup.")}

  @doc """
  One sentence that names the live workflows that run one of the workflows `ids` of `site_id`, or nil
  when none does. `viewer` reads the names of those they may see; the others are only counted.
  """
  @spec run_by([String.t()], String.t(), map() | nil) :: String.t() | nil
  def run_by([], _site_id, _viewer), do: nil

  def run_by(ids, site_id, viewer) do
    callers =
      Workflow
      |> Ash.Query.filter(state == :active and id not in ^ids)
      |> Ash.Query.filter(
        fragment(
          "EXISTS (SELECT 1 FROM jsonb_path_query(?, '$.steps[*]') AS s WHERE s->>'type' = ? AND s->'settings'->>'workflow_id' = ANY(?::text[]))",
          live_version.definition,
          @step,
          ^ids
        )
      )

    case Ash.count!(callers, tenant: site_id, authorize?: false) do
      0 -> nil
      count -> callers |> caller_names(site_id, viewer) |> who(count) |> run_by_said(count, ids)
    end
  end

  defp caller_names(callers, site_id, viewer) do
    callers
    |> Ash.Query.select([:id, :name])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.limit(@named)
    |> Ash.read(tenant: site_id, actor: viewer)
    |> case do
      {:ok, seen} -> Enum.map(seen, &~s("#{&1.name}"))
      {:error, _not_allowed} -> []
    end
  end

  defp who([], _count), do: gettext("you may not see which")
  defp who(names, count) when length(names) == count, do: Enum.join(names, ", ")

  defp who(names, count),
    do:
      gettext("{$names} and {$more} more",
        names: Enum.join(names, ", "),
        more: count - length(names)
      )

  defp run_by_said(who, count, [_one]),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 live workflow runs it, and then waits at that step: {$names}.}}\n* {{{$count} live workflows run it, and then wait at that step: {$names}.}}",
        count: count,
        names: who
      )

  defp run_by_said(who, count, _several),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 live workflow runs one of them, and then waits at that step: {$names}.}}\n* {{{$count} live workflows run one of them, and then wait at that step: {$names}.}}",
        count: count,
        names: who
      )
end
