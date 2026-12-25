# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks do
  @moduledoc """
  What an agent does with the coding tasks of its site (#40): which ones its machine may take,
  taking one, and every later call about the one it has. The hub's `tasks.*` tools
  (`MishkaAutomation.Coding.Tasks.Agent`) are the door; what a person does is an action of
  `MishkaAutomation.CodingTask`.

  ## Which machine takes which task

  A machine takes a ready task of its projects, for its own agent or for any, and one that names a
  machine only when it is that one (`fits/2`). It takes none while it is
  paused, outside its hours (the site's time zone), or while it holds as many as it may. A task
  with work from outside goes only to a machine that has a strict sandbox, or to the one a person gave it to by
  name (`MishkaAutomation.Coding.Tasks.Vouch`)
  (`MishkaAutomation.Coding.Box`).

  `claim/2` locks the machine and then the task, so two machines that claim one task never both get
  it, and a machine that claims two at once never passes its limit. A machine that gave a task back
  (`give_back/2`) is not offered it again until a person frees it, gives it or starts it again.

  ## Every call

  `mine/3` finds the task of a call and says why it is not the machine's any more. It notes the
  call, at most once a minute, and `unread/1` hands over what people wrote since the last one.

  ## Telemetry

    * `[:mishka_cms, :automation_coding, :claimed]` a machine took a task, with the metadata
      `:site_id`, `:task_id` and `:machine_id`;
    * `[:mishka_cms, :automation_coding, :asking]` an agent waits for a person's answer
      (`MishkaAutomation.Coding.Tasks.Ask`), with `:site_id` and `:task_id`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{Coding, CodingMachine, CodingMessage, CodingTask, Plugins}
  alias MishkaAutomation.Coding.{HandIn, Machines}
  alias MishkaAutomation.Coding.Tasks.Stage
  alias MishkaAutomation.Triggers.Defaults

  @claimed [:mishka_cms, :automation_coding, :claimed]
  @page 20
  @hear_seconds 60
  @working [:claimed, :planning, :writing]

  @doc "The telemetry event of a claimed task."
  @spec claimed_event() :: [atom()]
  def claimed_event, do: @claimed

  @doc "The machine of `site_id` that the hub client `client_id` is, or why it may not work. One read."
  @spec machine(String.t() | nil, String.t() | nil) ::
          {:ok, CodingMachine.t()} | {:error, String.t()}
  def machine(site_id, client_id) when is_binary(site_id) and is_binary(client_id) do
    case Coding.on?(site_id) && Machines.bound(site_id, client_id) do
      %CodingMachine{} = machine ->
        {:ok, machine}

      false ->
        {:error, gettext("Coding agents are switched off on this site.")}

      nil ->
        {:error,
         gettext(
           "You are not a machine of this site yet. Ask a person for a code of the page Coding agents, then call machines.pair."
         )}
    end
  end

  def machine(_site_id, _client_id),
    do: {:error, gettext("Only an agent that is signed in to the hub can take tasks.")}

  @doc """
  What `machine` holds (`yours`), what it may take (`ready`, the oldest first, at most #{@page}, with
  `more` when there are others) and, when it may take nothing now, `why`. Two reads.
  """
  @spec offered(CodingMachine.t(), String.t() | nil) :: map()
  def offered(machine, repository) do
    yours = machine |> holding() |> Ash.read!(tenant: machine.site_id, authorize?: false)

    case room(machine, length(yours)) do
      :ok ->
        ready =
          machine
          |> fitting()
          |> in_repository(repository)
          |> Ash.Query.sort(id: :asc)
          |> Ash.Query.limit(@page + 1)
          |> Ash.read!(tenant: machine.site_id, authorize?: false)

        %{yours: yours, ready: Enum.take(ready, @page), more: length(ready) > @page, why: nil}

      {:error, why} ->
        %{yours: yours, ready: [], more: false, why: why}
    end
  end

  defp in_repository(query, nil), do: query
  defp in_repository(query, name), do: Ash.Query.filter(query, repository == ^name)

  @doc """
  Whether a task waits that `machine` may take. `can` says what its runner has, when that starts the agent:
  whether it has a strict sandbox an agent works in (`strict?`). One query.
  """
  @spec waiting?(CodingMachine.t(), map()) :: boolean()
  def waiting?(machine, can),
    do: machine |> fitting(can) |> Ash.exists?(tenant: machine.site_id, authorize?: false)

  @doc """
  Gives the ready task `id` to `machine`, the oldest it may take for nil, or says why not. `can` as for
  `waiting?/2`; without it the sandboxes of the machine count.
  """
  @spec claim(CodingMachine.t(), String.t() | nil, map() | nil) ::
          {:ok, CodingTask.t()} | {:error, String.t()}
  def claim(%{site_id: site_id} = machine, id, can \\ nil) do
    [CodingMachine, CodingTask]
    |> Ash.transact(fn -> {:claim, take(machine, id, can)} end)
    |> case do
      {:ok, {:claim, {:ok, task}}} ->
        meta = %{site_id: site_id, task_id: task.id, machine_id: machine.id}
        :telemetry.execute(@claimed, %{count: 1}, meta)
        {:ok, task}

      {:ok, {:claim, refused}} ->
        refused

      {:error, _error} ->
        taken()
    end
  end

  defp take(%{site_id: site_id, id: machine_id}, id, can) do
    with %CodingMachine{} = machine <-
           CodingMachine
           |> Ash.Query.filter(id == ^machine_id and is_nil(unpaired_at))
           |> locked(:for_update, site_id),
         count = machine |> holding() |> Ash.count!(tenant: site_id, authorize?: false),
         :ok <- room(machine, count),
         %CodingTask{} = task <- machine |> fitting(can) |> picked(id, site_id) do
      act(task, :claim, %{machine_id: machine.id, machine: to_string(machine.name)})
    else
      nil when is_nil(id) -> none()
      nil -> taken()
      {:error, _sentence} = refused -> refused
    end
  end

  # One that another machine takes at this moment is passed by, not waited for.
  defp picked(query, nil, site_id) do
    query
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.limit(1)
    |> locked("FOR UPDATE SKIP LOCKED", site_id)
  end

  defp picked(query, id, site_id),
    do: query |> Ash.Query.filter(id == ^id) |> locked(:for_update, site_id)

  defp locked(query, lock, site_id) do
    query
    |> Ash.Query.lock(lock)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp taken,
    do: {:error, gettext("This task is not ready for you. Call tasks.list to see what is.")}

  defp none,
    do:
      {:error, gettext("No task is ready for you now. tasks.list says what keeps you from one.")}

  defp holding(machine),
    do: Ash.Query.filter(CodingTask, machine_id == ^machine.id and state in ^CodingTask.held())

  defp fitting(machine, can \\ nil) do
    strict? = if can, do: can.strict?, else: strict?(machine)

    CodingTask
    |> Ash.Query.filter(state == :ready and project_id in ^machine.project_ids)
    |> Ash.Query.filter(
      (is_nil(machine_id) and ^machine.id not in given_back_by) or machine_id == ^machine.id
    )
    |> Ash.Query.filter(is_nil(agent) or agent == ^machine.agent)
    |> Ash.Query.filter(is_nil(runs_on) or runs_on == ^machine.kind)
    |> Ash.Query.filter(not outside or ^strict? or vouched_machine_id == ^machine.id)
  end

  @doc "Whether `machine` has a box that holds work from outside."
  @spec strict?(CodingMachine.t()) :: boolean()
  def strict?(%{boxes: boxes}) do
    :coding_boxes
    |> Plugins.infos()
    |> Enum.any?(&(&1.key in boxes and &1.module.info().strict?))
  end

  @doc "Whether `machine` may ever take a task with `wanted`'s project, agent and `outside`, or why not."
  @spec fits(CodingMachine.t() | nil, map()) :: :ok | {:error, String.t()}
  def fits(machine, wanted) do
    cond do
      is_nil(machine) or not is_nil(machine.unpaired_at) ->
        {:error, gettext("This machine is not paired any more.")}

      wanted.agent not in [nil, machine.agent] ->
        {:error, gettext("This machine has another agent.")}

      Map.get(wanted, :runs_on) not in [nil, machine.kind] ->
        {:error, gettext("This work is for another kind of machine.")}

      wanted.project_id not in machine.project_ids ->
        {:error, gettext("This project may not send work to this machine.")}

      wanted.outside and not strict?(machine) ->
        {:error,
         gettext(
           "Code from outside needs a gVisor or microVM sandbox, and this machine has none."
         )}

      true ->
        :ok
    end
  end

  # Why the machine takes nothing now, whatever is ready.
  defp room(%{paused_at: %DateTime{}}, _count),
    do: {:error, gettext("This machine is paused: it takes no new task.")}

  defp room(%{at_once: most}, count) when count >= most,
    do: {:error, gettext("This machine has as many tasks as it may: {$most}.", most: most)}

  defp room(machine, _count) do
    case open?(machine.hours, hour(machine.site_id)) do
      true -> :ok
      false -> {:error, gettext("This machine takes no task at this hour.")}
    end
  end

  @doc """
  Whether a machine with `hours` may take a task in the hour `hour` of its site.

      iex> alias MishkaAutomation.Coding.Tasks
      iex> {Tasks.open?(:any, 3), Tasks.open?(:day, 18), Tasks.open?(:night, 5), Tasks.open?(:night, 6)}
      {true, false, true, false}
  """
  @spec open?(atom(), 0..23) :: boolean()
  def open?(:any, _hour), do: true
  def open?(:day, hour), do: hour in 8..17
  def open?(:night, hour), do: hour >= 20 or hour < 6

  defp hour(site_id) do
    case DateTime.now(Defaults.get("timezone", site_id)) do
      {:ok, now} -> now.hour
      {:error, _unknown} -> DateTime.utc_now().hour
    end
  end

  ## The task a machine has

  @doc """
  Finds the task `id` of `machine` and notes the call, or answers the sentence its agent is told when the
  task was stopped, freed or is over. `actor` decides how the person who stopped it is named. One
  read, and one write a minute.
  """
  @spec mine(CodingMachine.t(), String.t(), map() | nil) ::
          {:ok, CodingTask.t()} | {:error, String.t()}
  def mine(%{id: machine_id, site_id: site_id}, id, actor) do
    task =
      CodingTask
      |> Ash.Query.filter(id == ^id and machine_id == ^machine_id)
      |> Ash.Query.load(:stopped_by_text)
      |> Ash.read_one!(tenant: site_id, actor: actor, authorize?: false)

    case task do
      gone when is_nil(gone) or gone.state == :ready ->
        {:error,
         gettext(
           "This task is not yours. If your claim ended, call tasks.list and claim it again."
         )}

      %{state: :stopped} ->
        {:error, stopped(task)}

      %{state: :done, repository: repository} when is_binary(repository) ->
        {:error,
         gettext(
           "Every check passed. Do nothing more on it: do not push. If a person says yes to its pull request, tasks.list shows it as yours again, with the state opening."
         )}

      %{state: state} when state in [:done, :failed] ->
        {:error, gettext("This task is over. Call tasks.list for another.")}

      _held ->
        {:ok, heard(task)}
    end
  end

  defp stopped(%{taken_over: true} = task),
    do:
      gettext("Stopped: {$who} goes on with this task by hand. Leave the branch as it is.",
        who: task.stopped_by_text || gettext("a person")
      )

  defp stopped(%{stopped_by_id: nil} = task),
    do: gettext("Stopped: {$why} Do nothing more on this task.", why: task.stopped_why)

  defp stopped(task),
    do:
      gettext("Stopped by {$who}: {$why}. Do nothing more on this task.",
        who: task.stopped_by_text || gettext("a person"),
        why: task.stopped_why
      )

  @doc "Notes a call of the agent of `task`, once a minute."
  @spec heard(CodingTask.t()) :: CodingTask.t()
  def heard(task) do
    with false <- DateTime.diff(DateTime.utc_now(), task.last_call_at, :second) < @hear_seconds,
         {:ok, heard} <- act(task, :hear, %{}) do
      heard
    else
      _fresh -> task
    end
  end

  @doc "What people wrote to the agent of `task` that it did not read yet, the oldest first; read from now on. One statement."
  @spec unread(CodingTask.t()) :: [String.t()]
  def unread(task) do
    CodingMessage
    |> Ash.Query.filter(task_id == ^task.id and from == :person and is_nil(read_at))
    |> Ash.bulk_update!(:told, %{},
      tenant: task.site_id,
      authorize?: false,
      strategy: :atomic,
      return_records?: true,
      notify?: true
    )
    |> Map.fetch!(:records)
    |> Enum.sort_by(& &1.id)
    |> Enum.map(& &1.text)
  end

  @doc """
  Writes `text` to the log of `task`. `doing`, when given, is where its agent is now: `:planning` or
  `:writing`.
  """
  @spec progress(CodingTask.t(), String.t(), atom() | nil) ::
          {:ok, CodingTask.t()} | {:error, String.t()}
  def progress(%{state: state} = task, text, doing) when state in @working do
    stage = stage(doing, task.stage)
    act(task, :progress, %{text: text, stage: stage, state: Stage.state(stage)})
  end

  def progress(task, text, _doing), do: act(task, :progress, %{text: text})

  @doc "Keeps what the agent of `task` handed in, with `line` in the log."
  @spec hand_in(CodingTask.t(), HandIn.t(), String.t()) ::
          {:ok, CodingTask.t()} | {:error, String.t()}
  def hand_in(task, work, line) do
    files = Enum.map(work.files, &Map.take(&1, [:name, :text]))
    act(task, :hand_in, %{answer: work.answer, output: work.output, files: files, text: line})
  end

  @doc """
  Counts a round of `task` whose work did not fit, for the sentences `wrong`. `:again` while it has
  another one; after the last the task has failed.
  """
  @spec wrong(CodingTask.t(), [String.t()]) ::
          {:again | :failed, CodingTask.t()} | {:error, String.t()}
  def wrong(%{fix_round: round, rounds: rounds} = task, wrong) do
    last? = round >= rounds

    text =
      gettext("What it handed in did not fit: {$wrong}", wrong: Enum.join(wrong, " "))
      |> String.slice(0, 1000)

    given = %{
      fix_round: min(round + 1, rounds),
      last: last?,
      text: text,
      stopped_why: if(last?, do: String.slice(text, 0, 300))
    }

    with {:ok, task} <- act(task, :wrong, given), do: {if(last?, do: :failed, else: :again), task}
  end

  @doc "Ends `task`, whose work nobody can check for the reason `why`. It has failed, and spent no fix round."
  @spec unchecked(CodingTask.t(), String.t()) :: {:ok, CodingTask.t()} | {:error, String.t()}
  def unchecked(task, why) do
    act(task, :wrong, %{
      last: true,
      text: gettext("The checks have no result: {$why}", why: why),
      stopped_why: String.slice(why, 0, 300)
    })
  end

  @doc "Ends `task`, whose agent the runner started and that did not finish, for the reason `why`."
  @spec fail(CodingTask.t(), String.t()) :: {:ok, CodingTask.t()} | {:error, String.t()}
  def fail(task, why) do
    act(task, :wrong, %{
      last: true,
      text: gettext("Its agent stopped: {$why}", why: why),
      stopped_why: String.slice(why, 0, 300)
    })
  end

  @doc "The site says on `task` what a person has to change before its work can pass."
  @spec warn(CodingTask.t(), String.t()) :: {:ok, CodingTask.t()} | {:error, String.t()}
  def warn(task, why),
    do: act(task, :warn, %{text: gettext("Nothing can pass here yet: {$why}", why: why)})

  @doc "The machine of `task` gives it back for the reason `why`: it is ready for another one."
  @spec give_back(CodingTask.t(), String.t()) :: {:ok, CodingTask.t()} | {:error, String.t()}
  def give_back(%{state: state} = task, why) when state in [:waiting | @working],
    do: act(task, :give_back, %{why: why})

  def give_back(_handed_in, _why) do
    {:error,
     gettext("Your work is handed in. Call tasks.submit to hear what the checks say of it.")}
  end

  defp stage(:planning, _stage), do: :reproduce
  defp stage(:writing, _stage), do: :fix
  defp stage(nil, stage), do: stage

  @doc """
  Runs `action`, one of the agent's own, on `task`, while the task is still in the state it was read
  in.
  """
  @spec act(CodingTask.t(), atom(), map()) :: {:ok, CodingTask.t()} | {:error, String.t()}
  def act(%{state: state} = task, action, params) do
    task
    |> Changeset.for_update(action, params, tenant: task.site_id, authorize?: false)
    |> Changeset.filter(expr(state == ^state))
    |> Ash.update()
    |> case do
      {:ok, task} -> {:ok, task}
      {:error, _changed} -> {:error, gettext("The task changed while you called. Call again.")}
    end
  end

  @doc "Makes every task `machine` holds, or that waits for it alone, ready for any other, since it is gone."
  @spec release(CodingMachine.t()) :: :ok
  def release(machine) do
    CodingTask
    |> Ash.Query.filter(
      machine_id == ^machine.id and state != :opening and state not in ^CodingTask.ended()
    )
    |> Ash.read!(tenant: machine.site_id, authorize?: false)
    |> Enum.each(&act(&1, :let_go, %{}))
  end
end
