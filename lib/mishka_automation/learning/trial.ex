# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Trial do
  @moduledoc """
  A lesson the night proposed, tried on the examples of its workflow before a person decides (#338).

  `ask/1` asks the workflow's suite one run with the lesson added to every step that reads lessons
  (`"lesson"`, `MishkaAutomation.AI.Evals.Tried`), beside the answers of now. It asks the model with no
  person asking: it costs a run of the suite, and a second one when the answers of now are missing, each
  within the suite's own cap, and happens once a lesson, whatever comes of it:

    * the suite has an example and somebody it acts as, runs by itself, and its workflow is not
      archived;
    * nothing else is asked of the suite: a lesson takes no turn from what a person asked. The next
      hour tries again, for a day (`due/1`);
    * a lesson older than that day is never tried, nor one a person kept from a card by hand, nor one
      from before lessons named their workflow;
    * a workflow with no example has no trial, and its lesson is proposed without a line.

  `of/2` reads what each trial found, in the words every trial has
  (`MishkaAutomation.Evals.Sentences`). It proves nothing by itself: a person approves.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.{EvalRun, Evals, EvalSuite, KnowledgeNote}
  alias MishkaAutomation.Evals.{OnModel, Sentences}
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Hub.Error.Raised

  @why "lesson"
  @days 1

  @typedoc "What a trial found: `line` is nil while it runs, `compared?` whether it compared an example, `cost` when no price is known, `run_id` and `suite_id` open it on Evals."
  @type found :: %{
          line: String.t() | nil,
          compared?: boolean(),
          cost: Decimal.t() | nil,
          run_id: String.t(),
          suite_id: String.t()
        }

  @doc "The reason of a run that tries a lesson."
  @spec why() :: String.t()
  def why, do: @why

  @doc """
  Asks the trial of each lesson proposed since a day before `now` that has none, one a workflow at a
  time. One read when no lesson waits.
  """
  @spec due(DateTime.t()) :: :ok
  def due(now) do
    since = DateTime.add(now, -@days, :day)

    KnowledgeNote
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.filter(
      kind == :lesson and state == :needs_approval and is_nil(from_card_id) and
        not is_nil(about_workflow_id) and inserted_at > ^since and
        exists(share_requests, state == :open)
    )
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.site_id)
    |> Enum.each(fn {site_id, notes} -> untried(notes, site_id) end)
  end

  defp untried(notes, site_id) do
    tried = notes |> Enum.map(& &1.id) |> of(site_id)

    notes
    |> Enum.reject(&is_map_key(tried, &1.id))
    |> Enum.uniq_by(& &1.about_workflow_id)
    |> Enum.each(&ask/1)
  end

  @doc "Asks the suite of the workflow of `note` a run with the lesson in it; `:none` when there is nothing to ask."
  @spec ask(map()) :: :ok | :none
  def ask(note) do
    with %{} = suite <- suite(note),
         {:ok, asked, _changed} <- OnModel.asked(suite, %{"lesson" => told(note)}) do
      Evals.ask_trial(suite, @why, asked)
    else
      nil ->
        :none

      not_asked ->
        Logger.info(
          "[mishka_automation] the lesson #{note.id} was not tried on its examples: #{Raised.kinds(not_asked)}"
        )

        :none
    end
  end

  # What the steps are sent of it, as they would read it once approved.
  defp told(note) do
    %{current_version: version} =
      Ash.load!(note, :current_version, tenant: note.site_id, authorize?: false)

    %{
      "note_id" => note.id,
      "title" => note.title,
      "text" => version.text,
      "from" => note.source,
      "version" => version.number
    }
  end

  defp suite(%{about_workflow_id: id, site_id: site_id}) do
    EvalSuite
    |> Ash.Query.filter(
      workflow_id == ^id and exists(cases, true) and not rests? and runs_on != :hand and
        not is_nil(reader_id) and
        is_nil(asked_at) and not exists(runs, state == :running)
    )
    |> Ash.Query.sort(cases_count: :desc, id: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc "What the newest trial of each lesson of `ids` found, by the lesson's id, on the site `site_id`, or on any for none. One read, none for no lesson."
  @spec of([String.t()], String.t() | nil) :: %{optional(String.t()) => found()}
  def of([], _site_id), do: %{}

  def of(ids, site_id) do
    {runs, opts} = Reads.system(EvalRun, site_id, :everywhere)

    runs
    |> Ash.Query.filter(why == @why and fragment("?->'lesson'->>'note_id'", asked_for) in ^ids)
    |> Ash.Query.select([:id, :suite_id, :state, :report, :asked_for, :left_out, :cost])
    |> Ash.Query.sort(started_at: :asc)
    |> Ash.read!(opts)
    |> Map.new(
      &{&1.asked_for["lesson"]["note_id"],
       %{
         line: line(&1),
         compared?: compared?(&1),
         cost: &1.cost,
         run_id: &1.id,
         suite_id: &1.suite_id
       }}
    )
  end

  defp compared?(%{left_out: left, report: %{"publish" => %{"compared" => of}}}),
    do: of > 0 and left == 0

  defp compared?(_none), do: false

  defp line(%{state: :running}), do: nil

  defp line(%{state: state}) when state in [:failed, :stopped],
    do: gettext("It could not be tried on the examples.")

  defp line(%{left_out: left}) when left > 0,
    do: gettext("Its trial reached the suite's cost cap, so it says nothing yet.")

  defp line(%{report: %{"publish" => %{"compared" => of} = kept}}) when of > 0,
    do: gettext("With it: {$found}", found: Sentences.before_after(kept))

  defp line(_nothing_compared), do: gettext("Its trial compared no example.")
end
