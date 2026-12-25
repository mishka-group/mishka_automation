# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Steps do
  @moduledoc """
  The steps set to run on one machine (#71, "Steps here"): which they are, in the workflows the person may read,
  "Use the API model" and "Run it here again".

  Both write the workflow's draft as the person, whose own rights decide. The draft goes live at once only when
  it held nothing else, the workflow is live, and the person may publish it; in every other case the change waits
  in the draft, and the answer says why. A run that goes on keeps the version it started with, and a finished
  one is never run again: the next run makes a task and a receipt of its own.

  A step that moved to the API model stays on the list, since its settings keep the machine it ran on
  (`MishkaAutomation.Coding.Machines.Named`). A Coding agent step has no API model to move to, so it is
  changed in the builder.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Coding.Machines.Named
  alias MishkaAutomation.{CodingMachine, Plugins, Scope, Workflow}
  alias MishkaAutomation.Workflow.{Readable, RunsOn, States}

  @per 20

  @typedoc """
  A step of a workflow and this machine. `state` is `:here` when the machine does it now, `:next` when it does
  from the workflow's next publish, `:until` when it does until then, and `:moved` when the API model does it
  in its place; `moves?` says whether the API model may do it.
  """
  @type row :: %{
          id: String.t(),
          workflow_id: String.t(),
          workflow: String.t(),
          project: String.t() | nil,
          site: String.t() | nil,
          step_id: String.t(),
          step: String.t(),
          settings: map(),
          moves?: boolean(),
          state: :here | :next | :until | :moved
        }

  @typedoc "The steps read, how many of them the machine does, and whether more workflows have some."
  @type found :: %{rows: [row()], here: non_neg_integer(), more?: boolean()}

  @typedoc "What came of a press: the version that is live with it, why it waits in the draft, or why not."
  @type done :: {:live, pos_integer()} | {:draft, String.t()} | {:error, String.t()}

  @doc "How many workflows are read at once."
  @spec per() :: pos_integer()
  def per, do: @per

  @doc """
  The steps of the first `shown` workflows that name `machine` in their draft or in what runs now, of those
  `actor` may read, the one changed last first. One query.
  """
  @spec read(CodingMachine.t(), map(), pos_integer()) :: found()
  def read(machine, actor, shown \\ @per) do
    args = %{machine: machine.id, server: machine.kind == :server}

    %{results: workflows, more?: more?} =
      Workflow
      |> Ash.Query.for_read(:holding_machine, args, actor: actor, tenant: machine.site_id)
      |> Ash.Query.select([:id, :name, :draft, :state])
      |> Ash.Query.load([:project_name, :site_name, live_version: [:definition]])
      |> Ash.read!(page: [limit: shown])

    rows = Enum.flat_map(workflows, &rows(&1, machine))
    %{rows: rows, here: Enum.count(rows, &(&1.state != :moved)), more?: more?}
  end

  defp rows(workflow, machine) do
    drafted = workflow |> Readable.of() |> RunsOn.steps()
    draft = %{"steps" => drafted} |> steps() |> by_id()
    live = by_id(steps(workflow.live_version && workflow.live_version.definition))

    for id <- Enum.uniq(ids(%{"steps" => drafted}) ++ Map.keys(live)),
        state = state(draft[id], live[id], machine),
        step = draft[id] || live[id] do
      %{
        id: "#{workflow.id}:#{id}",
        workflow_id: workflow.id,
        workflow: to_string(workflow.name),
        project: workflow.project_name,
        site: workflow.site_name,
        step_id: id,
        step: step["name"] || type(step["type"]),
        settings: step["settings"],
        moves?: is_map(step["settings"]) and Map.has_key?(step["settings"], "work"),
        state: state
      }
    end
  end

  defp by_id(steps), do: Map.new(steps, &{&1["id"], &1})
  defp ids(definition), do: definition |> steps() |> Enum.map(& &1["id"])

  defp steps(%{"steps" => steps}) when is_list(steps), do: Enum.filter(steps, &is_map/1)
  defp steps(_none), do: []

  defp state(draft, live, machine) do
    case {here?(draft, machine), here?(live, machine)} do
      {true, true} -> :here
      {true, false} -> :next
      {false, runs?} -> away(draft, runs?, machine)
    end
  end

  # The draft gives the step to somebody else, or has it no more.
  defp away(draft, runs?, machine) do
    cond do
      is_map(draft) and Named.moved?(draft, machine) -> :moved
      runs? -> :until
      true -> nil
    end
  end

  defp here?(nil, _machine), do: false

  defp here?(step, machine) do
    case Named.of(step) do
      :server -> machine.kind == :server
      id -> id == machine.id
    end
  end

  defp type(key) do
    case Plugins.fetch(:step_types, key) do
      {:ok, module} -> Gettext.gettext(MishkaCmsCore.Gettext, module.info().label)
      :error -> key
    end
  end

  ## The two presses

  @doc "Gives the step to the API model of the site, as `actor`."
  @spec use_model(CodingMachine.t(), row(), map()) :: done()
  def use_model(machine, row, actor) do
    put = fn settings, _group ->
      Map.merge(settings, %{"work" => "api", "machine" => machine.id})
    end

    note =
      plain("default", gettext_noop(~s("{$step}" uses the API model, not "{$machine}".)),
        step: row.step,
        machine: to_string(machine.name)
      )

    change(row, put, note, actor)
  end

  @doc "Gives a step that moved to the API model back to `machine`, as `actor`."
  @spec run_here(CodingMachine.t(), row(), map()) :: done()
  def run_here(machine, row, actor) do
    put = fn settings, group ->
      settings |> Map.drop(["work", "machine"]) |> Map.merge(here(machine, group))
    end

    note =
      plain("default", gettext_noop(~s("{$step}" runs on "{$machine}" again.)),
        step: row.step,
        machine: to_string(machine.name)
      )

    change(row, put, note, actor)
  end

  # A step whose group says this machine follows its group again.
  defp here(%{kind: :server}, {who, _group}) when who == "server", do: %{}
  defp here(%{id: id}, {id, _group}), do: %{}
  defp here(%{kind: :server}, _group), do: %{"work" => "server"}
  defp here(%{id: id}, _group), do: %{"work" => "mine", "machine" => id}

  defp change(%{workflow_id: id, step_id: step_id}, put, note, actor) do
    before = Publishing.read(%{id: id, actor: actor})

    with %{workflow: %Workflow{} = workflow} <- before,
         {:ok, draft} <- changed(workflow.draft, step_id, put),
         given = %{draft: draft, stamp: workflow.draft_revision},
         {:ok, saved} <- Scope.update(workflow, :save_draft, given, actor) do
      case waits(before, saved, actor) do
        nil -> published(saved, note, actor)
        why -> {:draft, why}
      end
    else
      %{workflow: nil} -> {:error, gettext("This workflow could not be read.")}
      {:error, why} when is_binary(why) -> {:error, why}
      {:error, error} -> {:error, States.message(error)}
    end
  end

  defp changed(draft, step_id, put) do
    {before, found} = Enum.split_while(steps(draft), &(&1["id"] != step_id))

    with [step | rest] <- found,
         true <- RunsOn.work?(step["type"]) do
      settings = put.(step["settings"] || %{}, RunsOn.of(draft, step["group"]))
      {:ok, Map.put(draft, "steps", before ++ [Map.put(step, "settings", settings) | rest])}
    else
      _gone_or_other ->
        {:error, gettext("This step changed meanwhile. Open its workflow to see it.")}
    end
  end

  # Only a draft that held nothing else goes live by one press.
  defp waits(%{live: nil}, _saved, _actor), do: gettext("It was never published.")

  defp waits(%{changed?: true}, _saved, _actor),
    do: gettext("Its draft holds other changes that are not live yet.")

  defp waits(_before, saved, actor) do
    case Scope.may?(saved, :go_live, actor) do
      true -> nil
      false -> gettext("A project publisher publishes it.")
    end
  end

  defp published(workflow, note, actor) do
    context = %{id: workflow.id, actor: actor}
    given = %{"note" => note, "tell" => workflow.owner_id != actor.id}

    with {:ok, _said} <- Publishing.publish(%{}, given, context),
         %{live: number} <- Publishing.read(context) do
      {:live, number}
    else
      {:error, why} -> {:draft, why}
    end
  end
end
