# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Step.Job do
  @moduledoc """
  The coding task of a step that an agent does (`MishkaAutomation.Coding.Step.Session`): one for a step
  of a run, or of one branch of it, whatever runs the step a second time. A later round of a loop is the
  same task, ready again on the same branch.

  A task with a repository is made only when its run may use the connection
  (`MishkaAutomation.sign_connection/4`) and the site has a server runner to check it: without one, its
  agent would work for nothing.

  A task that is over is told to its step by the trigger `:tell_step`, in a job right after and in
  the sweep of every minute until the step read it: an agent may be done before the run wrote down
  that it waits.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr, only: [expr: 1]
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Changeset

  alias MishkaAutomation.{
    Coding,
    CodingMachine,
    CodingTask,
    Connection,
    Run,
    Skills,
    Spend,
    StepRun,
    Workflow
  }

  alias MishkaAutomation.Coding.{Checks, Clean, Repositories, Tasks}
  alias MishkaAutomation.Coding.Checks.Found
  alias MishkaAutomation.Coding.Machines.{Named, Open}
  alias MishkaAutomation.Engine.{Lines, Origin}
  alias MishkaAutomation.Guard.Floor
  alias MishkaAutomation.Spend.GroupCap
  alias MishkaAutomationWeb.Coding.MachineWords
  alias MishkaAutomationWeb.Routes

  # The longest an agent may take for one task.
  @most_hours 72

  # The letters of a change that go on to the next step.
  @diff 100_000

  # The runs whose words are the site's own people's.
  @inside [:person, :schedule, :bot]
  @kinds %{
    "text" => "text",
    "number" => "float",
    "whole_number" => "integer",
    "yes_no" => "boolean",
    "date" => "date"
  }

  @doc """
  The task of the step that runs with `context`: the one it made before, ready again when this is a
  later round, else a new one with `work` (`title`, `body`, `input`, `output_shape`, `agent`,
  `rounds`, the names of its `skills`, whether it reads `lessons`, and with a `repository` its `connection` by name and its `checks`).

  `{:gone, sentence}` when `work` names a machine that takes no work of this step any more
  (`MishkaAutomation.Coding.Machines.Named`); no task is made then.

  A task that was made or asked anew says in its metadata (`lessons`) which lessons were read for it and which the
  limit left out (`MishkaAutomation.Coding.Tasks.Lessons.for_step/2`).

    * `trusted`: whether any machine may have the task of a run somebody outside started;
    * `outside`: whether its words come from outside whoever started the run. They do too when the step
      read such words nobody vouched for (`MishkaAutomation.Guard.Floor.of_origin/1`);
    * `part`: which of its tasks it is, for a step that makes a second one in the same round.
  """
  @spec open(map(), map(), keyword()) ::
          {:ok, CodingTask.t()} | {:gone, String.t()} | {:error, map()}
  def open(work, %{site_id: site_id, visit: visit} = context, opts \\ []) do
    key = Enum.join([context.scope, context.step_id | List.wrap(opts[:part])], ":")

    with true <- Coding.on?(site_id), nil <- made(site_id, key) do
      make(key, work, context, opts)
    else
      false -> {:error, final(gettext("Coding agents are switched off on this site."))}
      %{visit: ^visit} = task -> {:ok, task}
      task -> next_round(task, work, context)
    end
  end

  defp made(site_id, key) do
    CodingTask
    |> Ash.Query.filter(step_key == ^key)
    |> Ash.Query.load(:machine)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp make(key, work, context, opts) do
    with %{project_id: project_id, name: name} when is_binary(project_id) <- workflow(context),
         outside =
           opts[:trusted] != true and
             (opts[:outside] == true or read_outside?(context) or from_outside?(context)),
         work = Map.merge(work, %{project_id: project_id, outside: outside}),
         :ok <- Named.takes(work, context.site_id),
         {:ok, work} <- skilled(work, context),
         {:ok, work} <- placed(work, context) do
      {work, lessons} = learned(work, work, context)

      work
      |> Map.merge(%{
        source: name,
        run_id: context.run_id,
        step_id: context.step_id,
        step_key: key,
        groups: GroupCap.keys(context[:group_budgets]),
        visit: context.visit,
        made_by_id: context[:actor] && context.actor.id,
        level: context[:level] || 1
      })
      |> then(&Changeset.for_create(CodingTask, :for_step, &1, opts(context)))
      |> Ash.create()
      |> said(lessons)
    else
      {stopped, _why} = refused when stopped in [:error, :gone] ->
        refused

      _none ->
        {:error,
         final(gettext("Its workflow is in no project, so no machine may take its work."))}
    end
  end

  # The version that was live when the run started, as an AI step of the run reads it.
  defp skilled(work, %{site_id: site_id, run_id: run_id} = context) do
    case Skills.of_run(site_id, work[:skills] || [], run_id, is_binary(context[:trial])) do
      {:ok, skills} -> {:ok, Map.put(work, :skills, Tasks.Skills.rows(skills))}
      {:error, sentence} -> {:error, final(sentence)}
    end
  end

  # Last of all, so nothing is kept as read for a task that is not made.
  defp learned(%{lessons: true} = work, task, context) do
    found = Tasks.Lessons.for_step(Map.merge(%{repository_key: nil}, task), context)
    {Map.put(work, :lessons, Tasks.Lessons.rows((found && found.read) || [])), found}
  end

  defp learned(work, _task, _context), do: {Map.put(work, :lessons, []), nil}

  defp placed(%{repository: key, connection: name} = work, %{site_id: site_id, run_id: run_id})
       when key not in [nil, ""] do
    with {:ok, %{connection: connection}} <-
           MishkaAutomation.sign_connection(run_id, name, nil, authorize?: false),
         {:ok, host} <- Repositories.host_of(connection),
         {:runner, %CodingMachine{}} <- {:runner, Checks.place(site_id)},
         whole = whole(connection),
         {:ok, base} <- base(work[:from], host, whole, key) do
      {:ok,
       work
       |> Map.drop([:connection, :from])
       |> Map.merge(%{
         connection_id: connection.id,
         repository_key: Repositories.key(host, whole, key),
         base: base
       })}
    else
      {:runner, nil} -> {:error, final(Checks.no_place())}
      {:error, %Ash.Error.Invalid{errors: [%{message: why} | _]}} -> {:error, final(why)}
      {:error, why} when is_binary(why) -> {:error, final(why)}
    end
  end

  defp placed(work, _context),
    do: {:ok, Map.drop(work, [:repository, :connection, :checks, :check_options, :from])}

  defp whole(%{id: id, site_id: site_id}),
    do: Ash.get!(Connection, id, tenant: site_id, authorize?: false)

  # The last commit of the branch it starts from. Without one it is found when its agent asks for it.
  defp base(none, _host, _connection, _repository) when none in [nil, ""], do: {:ok, nil}

  defp base(branch, host, connection, repository) do
    with {:ok, %{sha: sha}} <- host.commit(connection, repository, branch), do: {:ok, sha}
  end

  defp read_outside?(context), do: Floor.of_origin(context[:origin]) != []

  defp from_outside?(context),
    do: not inside?(context[:started_by_kind], context.run_id, context.site_id)

  # A run another workflow started is as its parent was.
  defp inside?(:workflow, run_id, site_id) do
    Run
    |> Ash.Query.filter(exists(child_runs, id == ^run_id))
    |> Ash.Query.select([:id, :started_by_kind])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      nil -> false
      parent -> inside?(parent.started_by_kind, parent.id, site_id)
    end
  end

  defp inside?(kind, _run_id, _site_id), do: kind in @inside

  defp workflow(%{site_id: site_id, origin: origin}) do
    %{workflow_id: id} = Origin.from(origin)

    Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:project_id, :name])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp next_round(task, work, context) do
    {work, lessons} = learned(work, task, context)

    given =
      work
      |> Map.drop([
        :repository,
        :repository_key,
        :connection,
        :from,
        :checks,
        :check_options,
        :machine_id,
        :only_machine_id,
        :budget,
        :skills
      ])
      |> Map.merge(%{visit: context.visit, hint: hint(context[:sent_back])})

    task
    |> Changeset.for_update(:next_round, given, opts(context))
    |> Ash.update()
    |> said(lessons)
  end

  @doc "The title of a task whose text is `body`: its first line with words, at most 80 letters of it."
  @spec title(String.t()) :: String.t()
  def title(body) do
    body
    |> String.split("\n", trim: true)
    |> Enum.find_value(gettext("A task of a workflow"), fn line ->
      case String.trim(line) do
        "" -> nil
        words -> short(words)
      end
    end)
  end

  @most_title 80

  # Cut after a whole word.
  defp short(words) do
    case String.length(words) <= @most_title do
      true -> words
      false -> (words |> String.slice(0, @most_title) |> String.replace(~r/\s+\S*$/u, "")) <> "…"
    end
  end

  @doc """
  The shape of the answer a step asks for with its `fields`, as a task keeps it
  (`MishkaAutomation.Schema`); nil for none.

      iex> shape([%{name: "total_sold", kind: "number", needed: true, help: "In euros"}])
      %{
        "fields" => [
          %{
            "name" => "total_sold",
            "type" => "float",
            "label" => "Total sold",
            "help" => "In euros",
            "required" => true
          }
        ]
      }
      iex> shape([])
      nil
  """
  @spec shape([map()] | nil) :: map() | nil
  def shape(none) when none in [nil, []], do: nil

  def shape(fields) do
    %{
      "fields" =>
        for field <- fields do
          %{
            "name" => field.name,
            "type" => Map.fetch!(@kinds, field.kind),
            "label" => field.name |> String.replace("_", " ") |> String.capitalize(),
            "help" => field.help,
            "required" => field.needed
          }
        end
    }
  end

  # A check's findings or a person's note, as the step that sent the work back said it.
  defp hint(%{said: said, name: name}) when said not in [nil, "", %{}] do
    case told(said) do
      "" -> gettext("\"{$step}\" sent it back and did not say why.", step: name)
      words -> gettext("\"{$step}\" sent it back: {$said}", step: name, said: words)
    end
    |> String.slice(0, 2000)
  end

  defp hint(_nobody), do: nil

  @doc """
  The step run the task works for, with the id of its workflow (`calculations.workflow_id`): of the last try
  of its step in this round the one that asked for it, not the one that went on once it was over. nil
  for a task of no step. One query.
  """
  @spec step_run(CodingTask.t()) :: StepRun.t() | nil
  def step_run(%{run_id: run_id, step_key: key, visit: visit} = task)
      when is_binary(run_id) and is_binary(key) do
    # The key of a second task of the same round ends in its number (`open/3`).
    keys = for key <- [key, String.replace(key, ~r/:\d+\z/, "")], do: "#{key}:#{visit}"

    StepRun
    |> Ash.Query.filter(run_id == ^run_id and step_id == ^task.step_id and key in ^keys)
    |> Ash.Query.sort(attempt: :desc, inserted_at: :asc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id])
    |> Ash.Query.calculate(:workflow_id, :uuid, expr(run.workflow_id))
    |> Ash.Query.calculate(:trigger_id, :uuid, expr(run.trigger_id))
    |> Ash.read_one!(tenant: task.site_id, authorize?: false)
  end

  def step_run(_task), do: nil

  @doc """
  What the output `said` of a step tells a coding agent, no secret among it: its `note` or the
  findings of its checks, also inside the `result` of a script or the `output` of an agent, else its
  values by name:

      iex> told(%{"result" => %{"verdict" => "wrong", "note" => "Too long."}, "log" => []})
      "Too long."
      iex> told(%{"found" => ["Too long.", "No title."]})
      "Too long. No title."
      iex> told(%{"result" => %{"verdict" => "wrong", "lines" => [3, 7]}, "log" => []})
      "lines: 3, 7; verdict: wrong"
      iex> told(%{"result" => "Say it shorter.", "log" => []})
      "Say it shorter."
      iex> told(%{"result" => nil, "log" => []})
      ""
  """
  @spec told(term()) :: String.t()
  def told(said) do
    shown = Lines.received(said)
    Lines.received_text(noted(shown) || values(shown))
  end

  @wraps ~w(result output)

  defp noted(%{"note" => note}) when is_binary(note) and note != "", do: note
  defp noted(%{"found" => [_one | _more] = found}), do: Enum.map_join(found, " ", &values/1)
  defp noted(%{} = said), do: Enum.find_value(@wraps, &noted(said[&1]))
  defp noted(_none), do: nil

  # A script's result is its answer; its log is for people.
  defp values(%{"result" => result, "log" => _log}), do: values(result)

  defp values(%{} = said) do
    for {name, value} <- Enum.sort(said), text = values(value), text != "" do
      if is_map(value), do: "#{name} (#{text})", else: "#{name}: #{text}"
    end
    |> Enum.join("; ")
  end

  defp values(said) when is_list(said),
    do: said |> Enum.map(&values/1) |> Enum.reject(&(&1 == "")) |> Enum.join(", ")

  defp values(said), do: to_string(said)

  defp said({:ok, task}, lessons) do
    {:ok,
     task
     |> Ash.load!(:machine, authorize?: false)
     |> Ash.Resource.put_metadata(:lessons, lessons)}
  end

  defp said({:error, error}, _lessons), do: {:error, final(Exception.message(error))}

  defp final(sentence), do: %{message: sentence, retryable: false}

  defp opts(%{site_id: site_id}), do: [tenant: site_id, authorize?: false]

  @doc """
  How the task stands for its step: over, with the step's outcome, or the wait outside the run the step
  asks for. It waits for a machine for `hours`, or as long as the machines that may take it say
  (`MishkaAutomation.Coding.Machines.Open.ends/3`), and for the one its step named only while that one may take
  it (`MishkaAutomation.Coding.Machines.Named.gone/1`). While an agent works on it the step waits on, for
  three days at most.
  """
  @spec stand(CodingTask.t(), pos_integer() | nil) ::
          {:over, CodingTask.t(), String.t()} | {:waits, map()}
  def stand(%{state: :done} = task, _hours), do: {:over, task, "ok"}
  def stand(%{state: :failed} = task, _hours), do: {:over, task, "failed"}
  # Nobody stopped it but its own step, when its time was up.
  def stand(%{state: :stopped, stopped_by_id: nil} = task, _hours), do: {:over, task, "late"}
  def stand(%{state: :stopped} = task, _hours), do: {:over, task, "stopped"}

  def stand(task, hours) do
    now = DateTime.utc_now()

    ends =
      case works?(task) do
        true -> DateTime.add(task.asked_at, @most_hours, :hour)
        false -> Open.ends(task, hours, now)
      end

    cond do
      why = Named.gone(task) -> late(task, hours, why)
      DateTime.before?(now, ends) -> {:waits, wait(task, ends)}
      true -> late(task, hours, not_in_time(task))
    end
  end

  defp not_in_time(task) do
    case works?(task) do
      true -> gettext("Its agent did not end it in time.")
      false -> task |> Open.paused() |> not_taken()
    end
  end

  defp works?(%{state: state}), do: state in CodingTask.held()

  defp wait(task, until),
    do: %{key: task.id, for: plain("default", gettext_noop("a coding agent"), []), until: until}

  # An agent may take the task, or end it, in the moment its time ends.
  defp late(task, hours, why) do
    case Tasks.act(task, :drop, %{why: why}) do
      {:ok, late} -> {:over, %{late | machine: task.machine}, "late"}
      {:error, _changed} -> task.site_id |> made(task.step_key) |> stand(hours)
    end
  end

  defp not_taken([]), do: gettext("No agent took it in time.")

  defp not_taken(paused),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{No agent took it in time: the machine {$names} is paused.}}\n* {{No agent took it in time: the machines that may take it are paused: {$names}.}}",
        count: length(paused),
        names: Enum.join(paused, ", ")
      )

  @doc """
  Who has each of the tasks `ids`, or why no machine takes it, for the page of the run that waits for them
  (`c:MishkaAutomation.StepType.outside_told/2`). Two queries, and one more when a project has no machine.
  """
  @spec told([String.t()], String.t()) :: %{
          String.t() => %{
            text: String.t(),
            title: String.t(),
            path: String.t(),
            fix: map() | nil
          }
        }
  def told(ids, site_id) do
    tasks =
      CodingTask
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.select([
        :id,
        :site_id,
        :project_id,
        :title,
        :state,
        :agent,
        :runs_on,
        :machine_id,
        :outside,
        :vouched_machine_id,
        :given_back_by
      ])
      |> Ash.Query.load(machine: MachineWords.waits_loads())
      |> Ash.read!(tenant: site_id, authorize?: false)

    held = tasks |> Enum.filter(&(&1.state == :ready)) |> Open.held()

    Map.new(tasks, fn %{id: id} = task ->
      {id,
       %{
         text: MachineWords.held(held[id], site_id) || who(task),
         title: task.title,
         path: Routes.coding_job_path(id),
         fix: MachineWords.fix(held[id])
       }}
    end)
  end

  defp who(%{state: :ready, machine: nil, outside: true}),
    do:
      gettext(
        "Its work comes from outside, so it waits for a machine with a strict sandbox, or for a person who gives it to one machine."
      )

  defp who(%{state: :ready, machine: nil}), do: gettext("Any machine may take it.")

  defp who(%{state: :ready, machine: %{name: name} = machine}),
    do:
      MachineWords.waits(machine) ||
        gettext("It waits for the machine {$name}.", name: to_string(name))

  defp who(%{machine: %{name: name}}),
    do: gettext("The machine {$name} has it.", name: to_string(name))

  defp who(_over), do: gettext("Its agent is done with it.")

  @doc "Stops the task `id` because its run goes on without it, or ended."
  @spec drop(String.t(), String.t()) :: :ok
  def drop(id, site_id) do
    CodingTask
    |> Ash.Query.filter(id == ^id and state not in ^CodingTask.ended())
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      nil -> :ok
      task -> dropped(task)
    end
  end

  defp dropped(task) do
    case Tasks.act(task, :drop, %{why: gettext("Its run was stopped.")}) do
      {:ok, stopped} -> read(stopped)
      {:error, _changed} -> drop(task.id, task.site_id)
    end
  end

  # Noted once its step knows how it ended, or needs to know no more.
  defp read(task) do
    task
    |> Changeset.for_update(:given, %{}, tenant: task.site_id, authorize?: false)
    |> Ash.update!()

    :ok
  end

  @doc """
  What the step hands on of a task that is over. It notes that the task was read, and counts the step
  as one the agent of the machine's owner did (`MishkaAutomation.Usage`). A machine with no owner is
  the site's, so its step is no person's.
  """
  @spec given(CodingTask.t()) :: map()
  def given(task) do
    %{files: files} = Ash.load!(task, [:files], authorize?: false)
    :ok = counted(task)
    :ok = read(task)

    %{
      "task_id" => task.id,
      "answer" => task.answer || "",
      "output" => task.output || %{},
      "files" =>
        files |> Enum.sort_by(& &1.name) |> Enum.map(&%{"name" => &1.name, "text" => &1.text}),
      "rounds" => task.fix_round,
      "agent" => task.machine && task.machine.agent,
      "machine" => task.machine && to_string(task.machine.name),
      "why" => task.stopped_why
    }
    |> Map.merge(checked(task))
    |> Map.reject(fn {_name, value} -> is_nil(value) end)
  end

  # What the site's own checks say of its commits. The tree goes on only when all of them passed.
  defp checked(%{repository: nil}), do: %{}

  defp checked(%{branch: branch} = task) do
    case Checks.last(task) do
      nil ->
        %{"branch" => branch}

      submit ->
        %{
          "branch" => branch,
          "tree" => if(task.state == :done and submit.state == :passed, do: submit.tree),
          "diff" => submit |> Checks.patch(nil) |> text(),
          "changes" => Enum.map(submit.files, &Map.take(&1, ["path", "added", "removed"])),
          "evidence" => evidence(submit, task)
        }
    end
  end

  defp evidence(submit, task) do
    labels = Map.new(Checks.all(), &{&1.key, &1.label})
    first? = submit.evidence["first"] == true

    checks =
      for %{"at" => "head", "key" => key} = one <- submit.results do
        one
        |> Map.take(["key", "state", "seconds", "why"])
        |> Map.merge(%{"name" => Map.get(labels, key, key), "found" => found(one, task)})
      end

    %{"first" => first?, "checks" => checks, "text" => said_of(first?, checks)}
  end

  defp found(%{"key" => key} = one, task) do
    for one <- Found.in_result(one, Checks.folder(task, key)),
        do: Map.new(one, fn {name, value} -> {to_string(name), value} end)
  end

  defp said_of(first?, checks) do
    first =
      case first? do
        true -> gettext("The tests failed on the first commit and pass now.")
        false -> gettext("No failing test came first.")
      end

    lines = for %{"name" => name, "state" => state} <- checks, do: "- #{name}: #{state(state)}"
    Enum.join([first | lines], "\n")
  end

  defp state("passed"), do: gettext("passed")
  defp state("failed"), do: gettext("failed")
  defp state(_none), do: gettext("no result")

  # A stranger's program may have written it, so it goes on as text, without what reads like a key.
  defp text(nil), do: nil

  defp text(patch) do
    patch
    |> binary_part(0, min(byte_size(patch), 4 * @diff))
    |> String.replace_invalid()
    |> Clean.text()
    |> String.slice(0, @diff)
  end

  # What a person's own agent costs is not the site's to know, so its row holds none.
  defp counted(%{state: :done, machine: %{kind: :mcp} = machine} = task) do
    {:ok, _row} =
      Spend.record(%{
        site_id: task.site_id,
        key: "coding:#{task.id}:#{task.visit}",
        kind: :agent,
        run_id: task.run_id,
        project_id: task.project_id,
        groups: task.groups,
        person_id: machine.owner_id,
        own_agent: is_binary(machine.owner_id),
        cost: 0
      })

    :ok
  end

  defp counted(_task), do: :ok
end
