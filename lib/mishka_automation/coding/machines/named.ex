# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Named do
  @moduledoc """
  The machine a step names in its settings (#71, "Steps here"): an AI step whose `work` is `mine`, or a
  Coding agent step, by the `machine` of its settings, and an AI step whose `work` is `server`, which is the
  site's server runner. A step that says nothing itself has what its group says
  (`MishkaAutomation.Workflow.RunsOn`).

  Naming a machine reaches no further than giving it one task does
  (`MishkaAutomation.Coding.Tasks.ForMachine`): it has to be paired, and the project of the workflow has to be
  one that may send it work, whoever writes the draft. That is asked three times, since whoever looks after
  the machine may change it in between:

    * when a draft names a machine it did not name before (`refused/4`), and then by the person's own right
      to see the site's machines too;
    * before a publish and in the builder's Audit (`steps/3`), beside a machine that is only off, paused,
      closed or not ready now, which holds no publish;
    * when its task is made and each time the step looks how the task stands (`gone/1`, `takes/2`). Then the
      step goes on at once with what its author set for a machine that is off, and says why.

  An AI step that is moved to the API model keeps the machine it ran on in `machine`, so the machine's page
  can put it back (`moved?/2`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.{CodingMachine, CodingTask, Shapes}
  alias MishkaAutomation.Workflow.RunsOn
  alias MishkaAutomationWeb.Coding.MachineWords

  # `MishkaAutomation.Coding.Step.Session`
  @session "agent.session"

  @typedoc """
  A step whose machine does not take its work now. `holds?` says whether that refuses a publish: no run
  would get past the step.
  """
  @type found :: %{
          id: String.t() | nil,
          name: String.t() | nil,
          message: String.t(),
          detail: String.t(),
          suggestion: String.t(),
          holds?: boolean()
        }

  ## What a step names

  @doc """
  The machine that does `step`, a step as a draft keeps it: its id, `:server`, or nil.

      iex> alias MishkaAutomation.Coding.Machines.Named
      iex> id = "019c5e1c-0000-7000-8000-000000000000"
      iex> Named.of(%{"settings" => %{"work" => "mine", "machine" => id}}) == id
      true
      iex> Named.of(%{"settings" => %{"work" => "api", "machine" => id}})
      nil
      iex> Named.of(%{"settings" => %{"work" => "server"}})
      :server
  """
  @spec of(map()) :: String.t() | :server | nil
  def of(%{"settings" => %{"work" => "server"}}), do: :server
  def of(%{"settings" => %{"work" => "mine"} = settings}), do: written(settings)

  def of(%{"type" => type, "settings" => %{} = settings}),
    do: if(type == @session, do: written(settings))

  def of(_step), do: nil

  @doc "Whether `step` ran on `machine` and was moved to the API model."
  @spec moved?(map(), CodingMachine.t()) :: boolean()
  def moved?(%{"settings" => %{} = settings} = step, %{id: id}),
    do: is_nil(__MODULE__.of(step)) and written(settings) == id

  def moved?(_step, _machine), do: false

  @doc """
  `step` with no machine by name, as a template keeps it: a template is used in projects that may not send
  work to the machine of the workflow it came from.
  """
  @spec without(map()) :: map()
  def without(%{"settings" => %{"work" => _who} = settings} = step),
    do: %{step | "settings" => Map.delete(settings, "machine")}

  def without(%{"type" => @session, "settings" => %{} = settings} = step),
    do: %{step | "settings" => Map.delete(settings, "machine")}

  def without(step), do: step

  @doc "Whether an API model does `step` once its machine does not: an AI step whose author lets it."
  @spec model?(map()) :: boolean()
  def model?(%{"settings" => %{"work" => work} = settings}) when work in ["mine", "server"],
    do: settings["if_off"] != "stop"

  def model?(_step), do: false

  @doc "What a task is made with for the machine `id` its step names."
  @spec work(String.t() | nil) :: map()
  def work(none) when none in [nil, ""], do: %{}
  def work(id), do: %{machine_id: id, only_machine_id: id}

  defp written(settings) do
    case settings["machine"] do
      none when none in [nil, ""] -> nil
      id -> to_string(id)
    end
  end

  ## A run

  @doc """
  Whether the machine that `work` names (`work/1`) takes a task of `work`, with its `project_id` and whether it
  comes from outside; `{:gone, sentence}` when it does not. One query, none when it names none.
  """
  @spec takes(map(), String.t()) :: :ok | {:gone, String.t()}
  def takes(%{only_machine_id: "" <> id} = work, site_id) do
    wanted = %{agent: work[:agent], project_id: work.project_id, outside: work.outside}
    fits(machine(id, site_id), wanted)
  end

  def takes(_names_none, _site_id), do: :ok

  @doc """
  Why the machine the step of the ready `task` named takes it no more, or nil: it was unpaired, its project may
  not send it work now, or its agent gave the task back. One query, none for any other task.
  """
  @spec gone(CodingTask.t()) :: String.t() | nil
  def gone(%{state: :ready, only_machine_id: "" <> id} = task) do
    wanted = Map.update!(task, :outside, &(&1 and task.vouched_machine_id != id))

    with false <- id in task.given_back_by,
         :ok <- id |> machine(task.site_id) |> fits(wanted) do
      nil
    else
      true -> gettext("The agent of its machine gave it back: {$why}", why: task.given_back_why)
      {:gone, why} -> why
    end
  end

  def gone(_any_machine), do: nil

  defp fits(machine, wanted) do
    with {:error, why} <- Tasks.fits(machine, wanted), do: {:gone, at(machine, why)}
  end

  defp machine(id, site_id), do: [id] |> machines(site_id) |> List.first()

  ## A draft

  @doc """
  Why `actor` may not save `draft` over `before` for a workflow of the project `project_id`, or nil: it names a
  machine `before` did not, and that one is not paired, takes no work of the project, or is not theirs to see.
  No query when it names no new one, else one.
  """
  @spec refused(
          map() | nil,
          map() | nil,
          %{site_id: String.t(), project_id: String.t() | nil},
          map()
        ) ::
          String.t() | nil
  def refused(draft, before, %{site_id: site_id, project_id: project_id}, actor) do
    case ids(draft) -- ids(before) do
      [] ->
        nil

      new ->
        seen = seen(new, site_id, actor)
        wanted = %{agent: nil, project_id: project_id, outside: false}
        Enum.find_value(new, &refusal(seen[&1], wanted))
    end
  end

  defp refusal(nil, _wanted),
    do:
      gettext(
        "This machine is not one you can pick: it is not paired on this site, or you may not see its coding agents."
      )

  defp refusal(machine, wanted) do
    case Tasks.fits(machine, wanted) do
      :ok -> nil
      {:error, why} -> at(machine, why)
    end
  end

  defp at(nil, why), do: why

  defp at(machine, why),
    do:
      plain("default", gettext_noop("{$machine}: {$why}"),
        machine: to_string(machine.name),
        why: why
      )

  # Read as the person, by the rules the pickers of machines read it with.
  defp seen(ids, site_id, actor) do
    ids = Enum.filter(ids, &match?({:ok, _id}, Ecto.UUID.cast(&1)))

    CodingMachine
    |> Ash.Query.for_read(:pick, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.filter(id in ^ids and site_id == ^site_id)
    |> Ash.read(page: false)
    |> case do
      {:ok, machines} -> Map.new(machines, &{&1.id, &1})
      {:error, _not_allowed} -> %{}
    end
  end

  @doc "The ids of the machines the steps and groups of `draft` name, each once: not of a step moved to the API model."
  @spec ids(map() | nil) :: [String.t()]
  def ids(nil), do: []

  def ids(draft) do
    data = data(draft)
    of_groups = RunsOn.choices(data) -- [RunsOn.server()]
    of_steps = for step <- steps_of(data), "" <> id <- [__MODULE__.of(step)], do: id
    Enum.uniq(of_steps ++ of_groups)
  end

  @doc """
  The steps of `draft`, of a workflow of the project `project_id`, whose machine does not take their work now, in
  their order. One query, none when no step names one.
  """
  @spec steps(map() | nil, String.t() | nil, String.t() | nil) :: [found()]
  def steps(_draft, nil, _project_id), do: []

  def steps(draft, site_id, project_id) do
    case for(
           step <- draft |> data() |> steps_of(),
           named = __MODULE__.of(step),
           do: {step, named}
         ) do
      [] ->
        []

      named ->
        machines = named |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> by_name(site_id)
        wanted = %{agent: nil, project_id: project_id, outside: false}

        for {step, name} <- named, {kind, why} <- [stands(machines[name], name, wanted)] do
          model? = model?(step) and (kind == :gone or machines[name].when_off != :stop)

          model?
          |> said(kind, why)
          |> Map.merge(%{
            id: step["id"],
            name: step["name"],
            holds?: kind == :gone and not model?
          })
        end
    end
  end

  # Each step with what its group says where it says nothing itself.
  defp steps_of(data), do: data |> RunsOn.steps() |> Enum.filter(&is_map/1)

  defp data(nil), do: %{}

  defp data(draft),
    do: draft |> Map.take(["steps", "groups", :steps, :groups]) |> Shapes.to_data()

  defp stands(nil, :server, _wanted),
    do: {:gone, gettext("No server runner is paired. Pair one on the page Coding agents.")}

  defp stands(machine, _name, wanted) do
    with :ok <- Tasks.fits(machine, wanted),
         why when is_binary(why) <- MachineWords.waits(machine) do
      {:off, why}
    else
      {:error, why} -> {:gone, at(machine, why)}
      nil -> :takes
    end
  end

  defp said(model?, :gone, why) do
    detail =
      case model? do
        true -> gettext("It may be published. An API model does this step in its place.")
        false -> gettext("No run gets this step done as the machine stands now.")
      end

    %{
      message: why,
      detail: detail,
      suggestion:
        gettext(
          "Pick another machine in the step's Setup, or change what this one takes on its own page."
        )
    }
  end

  defp said(model?, :off, why) do
    detail =
      case model? do
        true ->
          gettext(
            "It may be published. A run waits for the machine, then an API model does this step."
          )

        false ->
          gettext(
            "It may be published. A run waits for the machine, then goes on without it or stops."
          )
      end

    %{
      message: why,
      detail: detail,
      suggestion:
        gettext("Its own page says what it takes, when, and how long a step waits for it.")
    }
  end

  defp by_name(names, site_id) do
    ids = Enum.reject(names, &(&1 == :server))

    found =
      CodingMachine
      |> Ash.Query.filter(id in ^uuids(ids) or (^(:server in names) and kind == :server))
      |> read(site_id)

    found
    |> Map.new(&{&1.id, &1})
    |> Map.merge(for %{kind: :server} = machine <- found, into: %{}, do: {:server, machine})
  end

  defp machines(ids, site_id),
    do: CodingMachine |> Ash.Query.filter(id in ^uuids(ids)) |> read(site_id)

  defp read(query, site_id) do
    query
    |> Ash.Query.filter(is_nil(unpaired_at))
    |> Ash.Query.load(MachineWords.waits_loads())
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp uuids(ids), do: Enum.filter(ids, &match?({:ok, _id}, Ecto.UUID.cast(&1)))
end
