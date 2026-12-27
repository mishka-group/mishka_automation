# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Eval.Subject do
  @moduledoc """
  The suite "Coding agents" (`automation.coding`, a `MishkaAutomation.Evals.Subject`, #24): a small task on a
  repository goes to an agent this site starts on a paired machine, and the checks of the site say whether it
  is solved.

  It is the door of every coding task, with nothing of its own beside it: the machine and its sandbox
  (`MishkaAutomation.Coding.Dispatch`), the checks on the server runner (`MishkaAutomation.Coding.Checks`), the
  fix rounds and the limit in dollars. Only the end differs: the branch is pushed nowhere, and nobody is asked
  (`MishkaAutomation.Coding.Tasks.Ask`).

  What is tested is an agent, its version and its model. A run on another one is another version, so its
  numbers are never mixed with those of before.

  An example's input is a `MishkaAutomation.Coding.Eval.Case`. A try takes minutes, so the run doesn't wait in
  a job for it (`waits`): `MishkaAutomation.Coding.Eval.Work` makes the task and finds it again.

  It asks a model only when a person presses "Run it now", and its first cap is five dollars a run.
  """

  use MishkaAutomation.Evals.Subject,
    key: "automation.coding",
    label: "Coding agents",
    summary: "Gives a small task on a repository to an agent and lets the site check its work.",
    part: :coding,
    work: "tasks",
    at_once: 2,
    waits: true,
    by_hand: true,
    readers: [
      "admin:dashboard:automation:agents",
      "admin:api:automation:agents",
      "admin:dashboard:automation:agents:write",
      "admin:api:automation:agents:write"
    ],
    managers: [
      "admin:dashboard:automation:agents:write",
      "admin:api:automation:agents:write"
    ],
    case_form: MishkaAutomation.Coding.Eval.TaskCaseForm

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Coding.Eval.{Case, Machine, Work}
  alias MishkaAutomation.Coding.Machines.Price
  alias MishkaAutomation.EvalCase
  alias MishkaAutomationWeb.Coding.MachineWords
  alias MishkaAutomationWeb.Routes

  @impl true
  def suite,
    do: %{
      name: gettext("Coding agents"),
      proves:
        gettext("An agent solves a small task: its checks pass, and it changes only what it may."),
      runs_on: :hand,
      cap: Decimal.new(5)
    }

  @impl true
  defdelegate unready(site_ids), to: Machine

  @impl true
  def remedy(%{site_id: site_id}) do
    if unready([site_id]) != %{},
      do: %{label: gettext("Open Coding agents"), path: Routes.agents_path()}
  end

  @impl true
  def prepare(suite, _asked) do
    with {:ok, %{machine: machine, ready: ready}} <- picked(suite) do
      program = Enum.find(machine.programs, %{}, &(&1["agent"] == machine.agent))
      agent = MachineWords.agent(machine)

      {:ok,
       %{
         state:
           Map.merge(worst_of(machine), %{
             site_id: suite.site_id,
             reader_id: suite.reader_id,
             machine: machine,
             agent: agent,
             model: ready.model.name
           }),
         version: [machine.agent, program["version"], ready.model.name],
         reader_id: suite.reader_id,
         model: String.slice(ready.model.name, 0, 200),
         about: %{machine: to_string(machine.name), agent: agent}
       }}
    end
  end

  @impl true
  def rehearsed(suite, _asked) do
    with {:ok, %{machine: machine}} <- picked(suite), do: {:ok, worst_of(machine)}
  end

  defp picked(%{id: id, site_id: site_id}) do
    projects =
      EvalCase
      |> Ash.Query.filter(suite_id == ^id and is_nil(wrong_at))
      |> Ash.Query.select([:id, :input])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Enum.map(& &1.input["project_id"])
      |> Enum.uniq()

    Machine.pick(site_id, projects)
  end

  defp worst_of(machine) do
    price = Price.of(machine)
    %{free?: price != nil and Price.free?(price)}
  end

  @impl true
  def worst(_example, %{free?: true}), do: Decimal.new(0)

  def worst(%{input: input}, _state) do
    case Case.of(input) do
      {:ok, kase} -> Decimal.new(kase.dollars)
      {:error, _nothing_starts} -> Decimal.new(0)
    end
  end

  @impl true
  def outcome(example, state) do
    case Case.of(example.input) do
      {:ok, kase} -> Work.outcome(example, kase, state)
      {:error, why} -> {:no_result, why}
    end
  end

  @impl true
  defdelegate dropped(run), to: Work

  @impl true
  def input(input, %{site_id: site_id}), do: Case.kept(input, site_id)

  @impl true
  def asks(input), do: to_string(input["title"])

  @impl true
  def place(input, _context), do: input["repository"]

  @impl true
  def shown(%{"task_id" => id} = data) do
    %{
      fields: [
        {gettext("Checks"), checks(data["checks"])},
        {gettext("Fix rounds"),
         gettext("{$used} of {$most}", used: data["rounds_used"], most: data["rounds"])},
        {gettext("It changed"), files(data["files"])},
        {gettext("Agent"),
         gettext("{$agent} with {$model} on {$machine}",
           agent: data["agent"],
           model: data["model"],
           machine: data["machine"]
         )}
      ],
      link: %{label: gettext("Open its task"), path: Work.path(id)}
    }
  end

  def shown(data), do: %{fields: for({name, value} <- data, do: {name, inspect(value)})}

  defp checks(checks) when checks in [nil, []], do: gettext("nothing was handed in")

  defp checks(checks) do
    passed = Enum.count(checks, &(&1["state"] == "passed"))

    count = gettext("{$passed} of {$all} passed", passed: passed, all: length(checks))

    case for %{"state" => state, "label" => label} <- checks, state != "passed", do: label do
      [] -> count
      others -> count <> ". " <> gettext("Not: {$names}", names: Enum.join(others, ", "))
    end
  end

  defp files(files) when files in [nil, []], do: gettext("nothing")

  defp files(files) do
    Enum.map_join(files, "\n", &"#{&1["path"]} (+#{&1["added"]} −#{&1["removed"]})")
  end
end
