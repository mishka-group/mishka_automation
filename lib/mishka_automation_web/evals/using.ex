# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Evals.Using do
  @moduledoc """
  The words of putting a tried model to use (`MishkaAutomation.Evals.UseModel`): what the question says will
  happen to each part before a person presses, and what came of it, for one suite's page and for a trial's
  result on Evals.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.UseModel
  alias MishkaAutomationWeb.Routes
  alias MishkaGervaz.Toast

  @doc "What pressing \"Use it\" does to `part`, in one or two sentences."
  @spec does(UseModel.part()) :: String.t()
  def does(%{mine?: false, does: {:workflow, _workflow}}),
    do:
      gettext(
        "This workflow is somebody else's, so its owner is asked in Decisions. Nothing changes before their yes."
      )

  def does(%{mine?: false}),
    do:
      gettext(
        "The model of a job is changed in the settings, so who holds them is asked in Decisions. Nothing changes before their yes."
      )

  def does(%{does: {:workflow, _workflow}}),
    do:
      gettext(
        "It goes on the steps of the workflow. It is live at once when it passed and the draft holds nothing else; if not, it waits in the draft for its publish."
      )

  def does(%{does: {:jobs, jobs}, suite: %{site_id: site_id}}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{Every step with the job {$jobs} answers on it from its next run, in 1 published workflow.}}\n* {{Every step with the job {$jobs} answers on it from its next run, in {$count} published workflows.}}",
        jobs: UseModel.job_names(jobs),
        count: UseModel.followers(jobs, site_id)
      )

  @doc "The button of its question."
  @spec label(UseModel.part()) :: String.t()
  def label(%{mine?: false}), do: gettext("Ask the owner")
  def label(_mine), do: gettext("Use it")

  @doc "Does `part` as `actor`, or asks who may."
  @spec press(UseModel.part(), map()) :: UseModel.done()
  def press(%{mine?: true} = part, actor), do: UseModel.put(part, actor)
  def press(part, actor), do: UseModel.ask(part, actor)

  @doc "What came of one suite's press, as a toast on `socket`."
  @spec told(Phoenix.LiveView.Socket.t(), UseModel.part(), String.t(), UseModel.done()) ::
          Phoenix.LiveView.Socket.t()
  def told(socket, %{name: name}, model, {:live, number}),
    do:
      Toast.push(
        socket,
        :ok,
        gettext("\"{$name}\" uses {$model} now. It is live as v{$n}.",
          name: name,
          model: model,
          n: number
        )
      )

  def told(socket, %{does: {:workflow, workflow}}, model, {:draft, why}),
    do:
      Toast.push(
        socket,
        :warn,
        gettext("The draft uses {$model} now. {$why}", model: model, why: why),
        navigate: Routes.workflow_path(workflow.id),
        link_label: gettext("Publish it")
      )

  def told(socket, _part, model, {:jobs, jobs}),
    do:
      Toast.push(
        socket,
        :ok,
        gettext("{$jobs} uses {$model} now.", jobs: UseModel.job_names(jobs), model: model)
      )

  def told(socket, _part, _model, :asked),
    do:
      Toast.push(socket, :info, gettext("Its owner was asked. Nothing changes before their yes."),
        navigate: Routes.decisions_path(),
        link_label: gettext("Open Decisions")
      )

  def told(socket, _part, _model, {:kept, why}), do: Toast.push(socket, :warn, why)

  ## Where it passes

  @doc "What \"Use it where it passes\" does to `parts`, in the sentences of its question."
  @spec where_text([UseModel.part()], String.t()) :: String.t()
  def where_text(parts, model) do
    {takes, keeps} = Enum.split_with(parts, &is_nil(UseModel.kept(&1)))
    {mine, theirs} = Enum.split_with(takes, & &1.mine?)
    {jobs, workflows} = Enum.split_with(mine, &match?({:jobs, _jobs}, &1.does))

    [
      workflows != [] &&
        gettext(
          "{$model} goes on the steps of {$suites}: live at once where the draft holds nothing else, in the draft where it does.",
          model: model,
          suites: names(workflows)
        ),
      Enum.map(jobs, &(names([&1]) <> ": " <> does(&1))),
      theirs != [] &&
        gettext("The owner of {$suites} is asked in Decisions.", suites: names(theirs)),
      kept_text(keeps)
    ]
    |> List.flatten()
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  @doc "The parts that keep their model, each reason once, then those that have none to change; nil for none."
  @spec kept_text([UseModel.part()]) :: String.t() | nil
  def kept_text([]), do: nil

  def kept_text(parts) do
    {none, keeps} = Enum.split_with(parts, &is_nil(&1.does))

    [keeps |> Enum.map(&{&1, UseModel.kept(&1)}) |> stay(), nothing_to_change(none)]
    |> Enum.filter(& &1)
    |> Enum.join(" ")
  end

  # Safety's cases judge a model and are no part that one is given to.
  defp nothing_to_change([]), do: nil

  defp nothing_to_change(parts),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$suites} has no model to change.}}\n* {{{$suites} have no model to change.}}",
        count: length(parts),
        suites: names(parts)
      )

  @doc "What came of `done`, each part with its answer, as a toast on `socket`."
  @spec told_all(Phoenix.LiveView.Socket.t(), [{UseModel.part(), UseModel.done()}], String.t()) ::
          Phoenix.LiveView.Socket.t()
  def told_all(socket, done, model) do
    by = Enum.group_by(done, &kind(elem(&1, 1)), &elem(&1, 0))

    text =
      [
        by[:now] && gettext("{$suites} uses {$model} now.", suites: names(by.now), model: model),
        by[:draft] &&
          gettext("In the draft of {$suites}, for its publish.", suites: names(by.draft)),
        by[:asked] && gettext("The owner of {$suites} was asked.", suites: names(by.asked)),
        stay(for {part, {:kept, why}} <- done, do: {part, why})
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(" ")

    Toast.push(socket, if(by[:kept], do: :warn, else: :ok), text)
  end

  defp kind({:live, _number}), do: :now
  defp kind({:jobs, _jobs}), do: :now
  defp kind({:draft, _why}), do: :draft
  defp kind(:asked), do: :asked
  defp kind({:kept, _why}), do: :kept

  defp stay([]), do: nil

  defp stay(kept) do
    kept
    |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
    |> Enum.map_join(" ", fn {why, parts} ->
      gettext(
        ".input {$count :number}\n.match $count\none {{{$suites} keeps its model. {$why}}}\n* {{{$suites} keep their model. {$why}}}",
        count: length(parts),
        suites: names(parts),
        why: why
      )
    end)
  end

  defp names(parts), do: Enum.map_join(parts, ", ", &"\"#{&1.name}\"")
end
