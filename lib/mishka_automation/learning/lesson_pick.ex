# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.LessonPick do
  @moduledoc """
  What the lists of lessons (`MishkaAutomation.Learning.Lessons`) are kept to, and what there is to pick:

  | Of `t:kept/0` | Which lessons |
  |---|---|
  | `q` | each word of it is in the lesson or in where it came from |
  | `workflow` | those of one workflow's answers, by its id |
  | `step` | those of one step's answers, as `step/2` writes it |
  | `check` | those that rest on one check, by its key (`MishkaAutomation.LessonEvidence`) |
  | `kind` | those that rest on one kind of evidence, such as `:check` or `:answer` |
  | `worse` | active ones since which a smaller part was approved (`MishkaAutomation.Learning.Effect`) |
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Learning.{Effect, Lessons}
  alias MishkaAutomation.LessonEvidence
  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Knowledge.Words

  @typedoc "What a list is kept to. A part that is nil or not there keeps it to nothing."
  @type kept :: %{
          optional(:q) => String.t() | nil,
          optional(:workflow) => String.t() | nil,
          optional(:step) => String.t() | nil,
          optional(:check) => String.t() | nil,
          optional(:kind) => atom() | nil,
          optional(:worse) => boolean()
        }

  # The newest active lessons whose effect is counted to find those that got worse, so many a read.
  @compared 200
  @at_once 50
  @offered 500

  @doc "Keeps `query`, the lessons, to what `kept` says, as `actor` may read them."
  @spec keep(Ash.Query.t(), kept(), map()) :: Ash.Query.t()
  def keep(query, kept, actor) do
    query
    |> said(kept[:q])
    |> of_workflow(kept[:workflow])
    |> of_step(kept[:step] && parts(kept.step))
    |> of_check(kept[:check])
    |> of_kind(kept[:kind])
    |> worse(kept[:worse] == true, actor)
  end

  @doc "Whether `kept` leaves any lesson out."
  @spec narrowed?(kept()) :: boolean()
  def narrowed?(kept), do: Enum.any?(kept, fn {_of, value} -> value not in [nil, false] end)

  @doc """
  A step of a workflow as one word of an address.

      iex> MishkaAutomation.Learning.LessonPick.step("w1", "write")
      "w1:write"
  """
  @spec step(String.t(), String.t()) :: String.t()
  def step(workflow_id, step_id), do: workflow_id <> ":" <> step_id

  @doc """
  The workflow and the step that `step/2` wrote, nil for anything else.

      iex> MishkaAutomation.Learning.LessonPick.parts("w1:write")
      {"w1", "write"}
      iex> MishkaAutomation.Learning.LessonPick.parts("write")
      nil
  """
  @spec parts(String.t()) :: {String.t(), String.t()} | nil
  def parts(step) do
    case String.split(step, ":", parts: 2) do
      [workflow_id, step_id] when step_id != "" -> {workflow_id, step_id}
      _none -> nil
    end
  end

  @doc """
  The workflows or the steps the lessons of `tab` come from, or the checks they rest on, `{name, value}` each, as
  `actor` reads them, with the site of each workflow for a master on All sites. Two reads.
  """
  @spec choices(:workflow | :step | :check, Lessons.tab(), map()) :: [{String.t(), String.t()}]
  def choices(:workflow, tab, actor) do
    for %{about_workflow: %{id: id, name: name}, site_id: site_id} <-
          sources([:about_workflow_id], tab, actor),
        do: {at_site(name, site_id, actor), id}
  end

  def choices(:step, tab, actor) do
    for %{about_workflow: %{id: id} = workflow, about_step_id: step_id, site_id: site_id} <-
          sources([:about_workflow_id, :about_step_id], tab, actor),
        is_binary(step_id) do
      name = "#{step_name(workflow, step_id) || step_id} · #{workflow.name}"
      {at_site(name, site_id, actor), step(id, step_id)}
    end
  end

  def choices(:check, tab, actor) do
    checks = Ash.Query.filter(LessonEvidence, not is_nil(check))

    actor
    |> Lessons.read()
    |> Ash.Query.filter(exists(lesson_evidence, not is_nil(check)))
    |> Lessons.on(tab)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.Query.load(
      lesson_evidence: Ash.Query.select(checks, [:id, :note_id, :check, :check_name])
    )
    |> Ash.Query.limit(@offered)
    |> Ash.read!()
    |> Enum.flat_map(& &1.lesson_evidence)
    |> Enum.group_by(& &1.check, &(&1.check_name || &1.check))
    |> Enum.map(fn {check, names} -> {called(names), check} end)
  end

  @doc "What the lessons of the check `check` call it, its key when `actor` reads none. Two reads."
  @spec check_name(String.t(), map()) :: String.t()
  def check_name(check, actor) do
    of = Ash.Query.filter(LessonEvidence, check == ^check)

    actor
    |> Lessons.read()
    |> of_check(check)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.Query.load(lesson_evidence: Ash.Query.select(of, [:id, :note_id, :check_name]))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read!()
    |> Enum.flat_map(& &1.lesson_evidence)
    |> Enum.map(&(&1.check_name || check))
    |> case do
      [] -> check
      names -> called(names)
    end
  end

  # Two steps may call one check by two names.
  defp called(names), do: names |> Enum.uniq() |> Enum.take(3) |> Enum.join(", ")

  @doc "What a lesson can rest on, `{words, value}` each."
  @spec kinds() :: [{String.t(), String.t()}]
  def kinds,
    do: [
      {gettext("A check repaired in a run"), "check"},
      {gettext("A check repaired in a coding task"), "coding"},
      {gettext("An answer a person refused"), "answer"},
      {gettext("A run a person read"), "reading"},
      {gettext("What a check found"), "finding"},
      {gettext("An agent's own word"), "agent"}
    ]

  # Workflows of two sites may have one name.
  defp at_site(name, site_id, %{site_id: nil}),
    do: [name, Words.site_name(site_id)] |> Enum.filter(& &1) |> Enum.join(" · ")

  defp at_site(name, _their_own, _actor), do: name

  @doc "The name of a step in its workflow's draft, nil when it is not there."
  @spec step_name(map() | nil, String.t()) :: String.t() | nil
  def step_name(%{draft: %{"steps" => steps}}, step_id) when is_list(steps),
    do: Enum.find_value(steps, &(&1["id"] == step_id && &1["name"]))

  def step_name(_workflow, _step_id), do: nil

  defp sources(fields, tab, actor) do
    actor
    |> Lessons.read()
    |> Ash.Query.filter(not is_nil(about_workflow_id))
    |> Lessons.on(tab)
    |> Ash.Query.distinct(fields)
    |> Ash.Query.select([:id, :site_id | fields])
    |> Ash.Query.load(about_workflow: Ash.Query.select(Workflow, [:id, :name, :draft]))
    |> Ash.Query.limit(@offered)
    |> Ash.read!()
  end

  defp said(query, nil), do: query

  defp said(query, q) do
    q
    |> String.split()
    |> Enum.reduce(query, fn word, query ->
      like = "%" <> String.replace(word, ["\\", "%", "_"], &("\\" <> &1)) <> "%"
      Ash.Query.filter(query, ilike(current_version.text, ^like) or ilike(source, ^like))
    end)
  end

  defp of_workflow(query, nil), do: query
  defp of_workflow(query, id), do: Ash.Query.filter(query, about_workflow_id == ^id)

  defp of_step(query, nil), do: query

  defp of_step(query, {workflow_id, step_id}),
    do: query |> of_workflow(workflow_id) |> Ash.Query.filter(about_step_id == ^step_id)

  defp of_check(query, nil), do: query

  defp of_check(query, check),
    do: Ash.Query.filter(query, exists(lesson_evidence, check == ^check))

  defp of_kind(query, nil), do: query

  defp of_kind(query, kind),
    do: Ash.Query.filter(query, exists(lesson_evidence, kind == ^kind))

  defp worse(query, false, _actor), do: query

  defp worse(query, true, actor) do
    ids = worse(actor)
    Ash.Query.filter(query, id in ^ids)
  end

  # Whether a lesson got worse is counted from the answers, so it is asked of the active ones first.
  defp worse(%{site_id: site_id} = actor) do
    actor
    |> Lessons.read()
    |> Ash.Query.filter(not is_nil(about_ask_id))
    |> Lessons.on(:active)
    |> Ash.Query.select([:id, :site_id, :about_ask_id, :about_workflow_id, :active_since])
    |> Ash.Query.sort(active_since: :desc_nils_last, id: :desc)
    |> Ash.Query.limit(@compared)
    |> Ash.read!()
    |> Enum.chunk_every(@at_once)
    |> Enum.flat_map(&Effect.of(&1, site_id))
    |> Enum.flat_map(fn {id, effect} ->
      if Effect.verdict(effect) == :less, do: [id], else: []
    end)
  end
end
