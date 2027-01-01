# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ChangedAnswers do
  @moduledoc """
  A spell in which an outside service answers another way than the good answers a step remembered
  (#345, ADR 0070): one card for the whole spell, and nothing that needs the answer runs meanwhile.

  The check `MishkaAutomation.Evals.Check.AnswerShape` finds the change and asks here:

    * `held/3`: its fail holds a run. The first one opens the spell (`MishkaAutomation.AnswerChange`) and its
      card asks a person. A run beside it that finds the same goes back to its step and waits there, if the
      step only reads.
    * `answered/3`: that card was answered. A yes ends the spell and lets **this** change through for the
      runs of **this** workflow that were made before it: what they find is compared with what the card
      showed (`mark/1`), so another change opens a card of its own, and so does a start made later.
      A no leaves the spell open for a step that only reads and asks nobody again. For any other step it
      ends the spell, so the next run asks.
    * `let_through?/3`: whether a run may go on with a change, asked only when one was found.

  While a spell is open, the workflow's starts and its other runs wait for it as they wait for a tool that
  is off (`MishkaAutomation.WaitReason.Answer`, `MishkaAutomation.Engine.Needs`): in order, counted by the
  workflow's "Starts that may wait", for as long as a start may wait, and ended with an archive.

  `try_again/1` asks the service anew every 15 minutes, as the step would with the data its run had, and
  only for a step that reads (a GET, a tool that only reads). An answer like the good ones ends the spell. No answer
  says nothing. `published/2` forgets a workflow's spells: its new version may know the answer.
  """

  require Ash.Query

  alias MishkaAutomation.{AnswerChange, Plugins, Run, StepType, WaitReason}
  alias MishkaAutomation.Engine.{Actor, Data, Origin, Step}
  alias MishkaAutomation.Evals.AnswerShape
  alias MishkaAutomation.Evals.Check.AnswerShape, as: Rule
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Trust.Gate

  @engine %{private: %{ash_oban?: true}}
  @try_seconds 60
  @going [:queued, :running, :waiting]

  @doc """
  What `step` (as a run keeps it) of the workflow waits for by name while its service answers another way,
  or nil for a step with no remembered answer. A newly remembered answer is another name.
  """
  @spec name(String.t(), map()) :: String.t() | nil
  def name(workflow_id, %{"id" => id} = step) do
    with %{} = shape <- shape(step), do: name(workflow_id, id, shape)
  end

  defp name(workflow_id, id, shape),
    do: Enum.join([workflow_id, id, key(shape["paths"])], ":")

  @doc "The shape of the good answers that holds `step`, or nil."
  @spec shape(map()) :: map() | nil
  def shape(%{"checks" => checks}) when is_list(checks) do
    own = Plugins.key(Rule)

    Enum.find_value(checks, fn
      %{"check" => ^own, "when_fails" => "note"} -> nil
      %{"check" => ^own, "options" => %{"shape" => shape}} -> AnswerShape.any?(shape) && shape
      _other -> nil
    end)
  end

  def shape(_step), do: nil

  @doc "Which change `differences` are, whatever the values and however often: the fields and what each is now."
  @spec mark([AnswerShape.difference()]) :: String.t()
  def mark(differences),
    do: differences |> Enum.map(&[&1.path, to_string(&1.what), Enum.sort(&1.now)]) |> key()

  defp key(data) do
    :sha256
    |> :crypto.hash(JSON.encode!(data))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
  end

  @doc """
  Asks a person once for a run of `context` that finds the change `mark` at `step`. `:ask` opens the spell
  with this run's card, `:wait` when another run's card asks already and the step may be run again.
  """
  @spec held(map(), String.t(), map()) :: :ask | :wait
  def held(step, mark, %{workflow_id: workflow_id, run_id: run_id, site_id: site_id}) do
    reads? = reads?(step, site_id)

    began = %{
      workflow_id: workflow_id,
      run_id: run_id,
      name: name(workflow_id, step),
      step_name: step["name"],
      step: Map.take(step, ["id", "type", "settings", "checks"]),
      mark: mark,
      reads: reads?
    }

    :ok = gone(began.name, site_id)
    row = AnswerChange |> Ash.Changeset.for_create(:began, began, opts(site_id)) |> Ash.create!()
    if row.run_id != run_id and reads?, do: :wait, else: :ask
  end

  # The run that asked was stopped, so nobody is asked any more: this one opens the spell anew.
  defp gone(name, site_id) do
    name
    |> of(site_id)
    |> Ash.Query.filter(open and not said_no and run.state not in ^@going)
    |> ended(:back, site_id)
  end

  # A GET says so by its repeat, a tool that reads by its effect.
  defp reads?(step, site_id),
    do: StepType.repeat(step, site_id) == :harmless or Gate.of(step, site_id).effect == :none

  @doc "The card of the run of `context` at `step` was answered: `:let_through` or `:stopped`."
  @spec answered(map(), :let_through | :stopped, map()) :: :ok
  def answered(step, :let_through, %{run_id: run_id, site_id: site_id} = context) do
    context.workflow_id
    |> name(step)
    |> of(site_id)
    |> Ash.Query.filter(run_id == ^run_id)
    |> ended(:let_through, site_id)
  end

  def answered(step, :stopped, %{run_id: run_id, site_id: site_id} = context) do
    how = if reads?(step, site_id), do: :said_no, else: :back

    context.workflow_id
    |> name(step)
    |> of(site_id)
    |> Ash.Query.filter(run_id == ^run_id)
    |> ended(how, site_id)
  end

  @doc """
  Whether the run of `context` was made before a person let the change `mark` from the good answers of
  `shape` through. False outside a run, where nobody was asked.
  """
  @spec let_through?(map(), String.t(), map()) :: boolean()
  def let_through?(shape, mark, %{run_id: "" <> run_id, workflow_id: "" <> workflow_id} = context) do
    site_id = context.site_id

    with %{let_at: %DateTime{} = let_at} <-
           workflow_id
           |> name(context.step, shape)
           |> of(site_id)
           |> Ash.Query.filter(let_mark == ^mark)
           |> one(site_id),
         %{inserted_at: made_at} <-
           Run
           |> Ash.Query.filter(id == ^run_id)
           |> Ash.Query.select([:id, :inserted_at])
           |> one(site_id) do
      DateTime.before?(made_at, let_at)
    else
      _never -> false
    end
  end

  def let_through?(_shape, _mark, _outside_a_run), do: false

  @doc "Of `names`, the spells that are open now, each with its row. One query."
  @spec open([String.t()], String.t()) :: %{String.t() => AnswerChange.t()}
  def open(names, site_id) do
    AnswerChange
    |> Ash.Query.filter(name in ^names and open and (said_no or run.state in ^@going))
    |> Ash.Query.select([:id, :site_id, :name, :step_name, :run_id, :reads, :said_no, :since])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{&1.name, &1})
  end

  @doc "A version of the workflow was published: its spells are forgotten, and what waited goes on."
  @spec published(String.t(), String.t()) :: :ok
  def published(workflow_id, site_id) do
    %{records: records} =
      AnswerChange
      |> Ash.Query.filter(workflow_id == ^workflow_id)
      |> Ash.bulk_destroy!(
        :destroy,
        %{},
        bulk(site_id) ++ [return_records?: true, select: [:id, :open]]
      )

    if Enum.any?(records || [], & &1.open), do: WaitReason.changed(), else: :ok
  end

  @doc "Asks the service of an open spell again, see the moduledoc."
  @spec try_again(AnswerChange.t()) :: :ok
  def try_again(%{open: true, reads: true, step: step, site_id: site_id} = row) do
    with {:ok, output} <- asked_again(row),
         %{differences: []} <- AnswerShape.differences(shape(step), AnswerShape.answer(output)) do
      row.name |> of(site_id) |> ended(:back, site_id)
    else
      _other_or_no_answer -> :ok
    end
  end

  def try_again(_ended), do: :ok

  # In a process of its own with a limit, as a piece of a run is, so a service that hangs or a step
  # that breaks costs one try.
  defp asked_again(%{step: %{"type" => type} = step, site_id: site_id} = row) do
    run = Ash.get!(Run, row.run_id, tenant: site_id, authorize?: false)

    with {:ok, person} <- person(run),
         {:ok, module} <- Plugins.fetch(:step_types, type),
         {:ok, settings} <- Plugins.values(module).settings.builder(step["settings"] || %{}) do
      input = %{
        "steps" => Data.resolve(run.data["steps"] || %{}, tenant: site_id, authorize?: false),
        "input" => run.input,
        "run" => Data.run(run)
      }

      read = Words.read_by(step, Words.given(input, run.data))

      context =
        Step.given(
          %{
            site_id: site_id,
            step_id: step["id"],
            visit: 1,
            attempt: 1,
            key: "answer_change:#{row.id}",
            origin: run |> Origin.of_run() |> Origin.marked(read)
          },
          person
        )

      MishkaAutomation.Engine.Steps
      |> Task.Supervisor.async_nolink(fn ->
        module.run(%{settings: settings, input: input}, context)
      end)
      |> answer()
    end
  end

  # The run's own person as its steps know them, a master too (`Engine.Actor.lookup/1`): the tool is
  # asked as they would ask it, and not at all once they are gone.
  defp person(%{started_by_id: nil}), do: {:ok, nil}
  defp person(%{started_by_id: id}), do: Actor.lookup(%{"id" => id})

  defp answer(task) do
    case Task.yield(task, @try_seconds * 1_000) || Task.shutdown(task, :brutal_kill) do
      {:ok, {:ok, %{outcome: "ok", output: output}}} -> {:ok, output}
      _asks_failed_or_late -> :no_answer
    end
  end

  defp of(name, site_id),
    do: AnswerChange |> Ash.Query.filter(name == ^name) |> Ash.Query.set_tenant(site_id)

  defp one(query, site_id), do: Ash.read_one!(query, tenant: site_id, authorize?: false)

  defp ended(query, how, site_id) do
    %{records: records} =
      Ash.bulk_update!(query, how, %{}, bulk(site_id) ++ [return_records?: true, select: [:id]])

    if records in [nil, []], do: :ok, else: WaitReason.changed()
  end

  defp bulk(site_id),
    do: opts(site_id) ++ [authorize?: false, strategy: [:atomic, :stream], return_errors?: true]

  defp opts(site_id), do: [tenant: site_id, context: @engine]
end
