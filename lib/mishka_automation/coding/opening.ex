# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Opening do
  @moduledoc """
  What lies between a coding task whose checks passed and its pull request (#40): a person says yes,
  the machine that did the work pushes the branch, and the site opens the pull request.

  The step that opens it (`MishkaAutomation.Coding.Hosts.GitHub.PullRequest`) names the task with its
  setting `task`. The site can't push, so after the yes the task is `:opening` and the step waits
  outside its run until the branch holds the tree the checks ran on:

    * the agent sees the task in `tasks.list`, gets the command from `tasks.context` and calls
      `tasks.submit` once it pushed (`pushed/1`). A person can push it too, with the command of the job's
      page: work from outside is pushed by a person only;
    * the runner of a machine is ordered to push it (`MishkaAutomation.Coding.Dispatch.Pushes`);
    * the step looks at the branch by itself as well, after two minutes and then ever more seldom.

  Any other tree opens nothing: who pushed is told, and may push the right one until the hours are up.
  A person who refuses the pull request stops the task, and nothing is pushed.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{Coding, CodingTask, Run}
  alias MishkaAutomation.Coding.{Checks, Repositories, Tasks}
  alias MishkaAutomation.Engine.Outside
  alias MishkaAutomation.StepType.Helpers

  @first_look 2 * 60
  @last_look 60 * 60

  @typedoc "What a step that opens a pull request found in its settings."
  @type asked :: %{
          required(:task) => String.t(),
          required(:repository) => String.t(),
          required(:branch) => String.t(),
          required(:tree) => String.t(),
          optional(atom()) => term()
        }

  @doc """
  The coding task a step of the run `run_id` opens a pull request for, or why it is none: it is a task
  of another run, or the branch and the tree of the step are not the ones its checks passed on.
  """
  @spec task(asked(), String.t() | nil, String.t()) ::
          {:ok, CodingTask.t()} | {:error, String.t()}
  def task(%{task: id} = asked, run_id, site_id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %CodingTask{} = task <- of_run(id, run_id, site_id) do
      theirs(task, asked)
    else
      _none ->
        {:error, gettext("This run has no such coding task. Take it from the step that made it.")}
    end
  end

  defp of_run(_id, nil, _site_id), do: nil

  defp of_run(id, run_id, site_id) do
    CodingTask
    |> Ash.Query.filter(id == ^id and run_id == ^run_id and not is_nil(repository))
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp theirs(%{state: state} = task, _asked) when state in [:stopped, :failed], do: {:ok, task}

  defp theirs(%{state: state} = task, asked) when state in [:done, :opening] do
    same? =
      {String.downcase(task.repository), task.branch, tree(task)} ==
        {String.downcase(asked.repository), asked.branch, asked.tree}

    case same? do
      true ->
        {:ok, task}

      false ->
        {:error,
         gettext("The repository, the branch and the tree are not those the checks passed on.")}
    end
  end

  defp theirs(_works, _asked),
    do: {:error, gettext("This coding task is not over yet, so nothing of it can be opened.")}

  @doc "The hash of the tree every check of `task` passed on, or nil. One query."
  @spec tree(CodingTask.t()) :: String.t() | nil
  def tree(task) do
    case Checks.last(task) do
      %{state: :passed, tree: tree} -> tree
      _none -> nil
    end
  end

  @doc """
  The wait of the step for the push of `task`, which is `:opening` from the first one on, or
  `:late` when the branch is not there after `hours` (the site's own number when nil).
  """
  @spec wait(CodingTask.t(), pos_integer() | nil) ::
          {:waits, map()} | :late | {:error, String.t()}
  def wait(%{state: :done} = task, hours) do
    with {:ok, task} <- Tasks.act(task, :open, %{}), do: wait(task, hours)
  end

  def wait(%{state: :opening} = task, hours) do
    now = DateTime.utc_now()
    hours = hours || max(Coding.settings(task.site_id).wait, 1)
    ends = DateTime.add(task.asked_at, hours, :hour)
    look = now |> DateTime.diff(task.asked_at) |> max(@first_look) |> min(@last_look)

    case DateTime.before?(now, ends) do
      true ->
        {:waits,
         %{
           key: task.id,
           for: plain("default", gettext_noop("the push of its branch"), []),
           until: Enum.min([DateTime.add(now, look), ends], DateTime)
         }}

      false ->
        :late
    end
  end

  @doc "Ends `task` with its pull request at `url`."
  @spec opened(CodingTask.t(), String.t()) :: :ok
  def opened(task, url), do: ended(task, :opened, %{pull_request: url})

  @doc "Ends `task` without a pull request, for `why`."
  @spec failed(CodingTask.t(), String.t()) :: :ok
  def failed(task, why), do: ended(task, :not_opened, %{stopped_why: String.slice(why, 0, 300)})

  # A person may have stopped it in the same moment: what they said stays.
  defp ended(task, action, params) do
    _stopped_or_done = Tasks.act(task, action, params)
    :ok
  end

  ## The push

  @doc "Where the branch of `task` is pushed to, or why nobody knows. One query."
  @spec address(CodingTask.t()) :: {:ok, String.t()} | {:error, String.t()}
  def address(task) do
    with {:ok, host, connection} <- Repositories.host(task),
         do: host.address(connection, task.repository)
  end

  @doc """
  How the branch of `task` gets to its code host at `address` (`address/1`): the command for the machine
  that holds the commits, or why there is none.
  """
  @spec command(CodingTask.t(), {:ok, String.t()} | {:error, String.t()}) ::
          {:ok, String.t()} | {:error, String.t()}
  def command(%{branch: branch}, address) do
    with {:ok, url} <- address, do: {:ok, "git push #{url} #{branch}:refs/heads/#{branch}"}
  end

  @doc "What `tasks.context` tells the agent of a task that is `:opening`."
  @spec for_agent(CodingTask.t()) :: map()
  def for_agent(%{outside: true}) do
    %{
      next:
        gettext(
          "A person said yes to the pull request and pushes the branch, since the work came from outside. Do not push. You are done."
        )
    }
  end

  def for_agent(task) do
    case command(task, address(task)) do
      {:ok, command} ->
        %{
          command: command,
          next:
            gettext(
              "A person said yes to the pull request. Run the command as it is, with the commits you handed in and nothing else, then call tasks.submit. The site opens the pull request."
            )
        }

      {:error, why} ->
        %{next: why}
    end
  end

  @doc """
  What `tasks.submit` answers for a task that is `:opening`: the site looks at the branch, and its step
  goes on when it holds the tree the checks ran on.
  """
  @spec pushed(CodingTask.t()) :: map()
  def pushed(task) do
    with {:ok, host, connection} <- Repositories.host(task),
         {:ok, %{tree: pushed}} <- host.commit(connection, task.repository, task.branch) do
      there(task, String.downcase(pushed) == tree(task))
    else
      {:error, why} -> task |> for_agent() |> Map.merge(%{result: "not_pushed", why: why})
    end
  end

  defp there(task, true) do
    case Outside.done(task.site_id, task.id) do
      :ok ->
        %{
          result: "pushed",
          next: gettext("The site opens the pull request. Nothing more to do on this task.")
        }

      _soon ->
        %{result: "pushed", next: gettext("The site looks at the branch. You are done.")}
    end
  end

  defp there(task, false) do
    task
    |> for_agent()
    |> Map.merge(%{
      result: "wrong",
      why: gettext("The branch holds something else than the commits the checks ran on.")
    })
  end

  ## The refusal

  @doc """
  Stops the task of a pull request that a person refused on the card `card` of its step. `:none` for any
  other card. Three reads, and only for a card that asks before a step.
  """
  @spec refused(map(), map() | nil) :: :ok | :none
  def refused(%{answer_kind: :rejected, purpose: purpose, run_id: run_id} = card, actor)
      when purpose in [:level_gate, :review] and is_binary(run_id) do
    with %{} = run <- run(card),
         named when is_binary(named) <- names(run, card.step_id),
         data = %{"input" => run.input, "steps" => run.data["steps"] || %{}},
         {:ok, id} <- named |> Helpers.written(data) |> String.trim() |> Ecto.UUID.cast(),
         %CodingTask{} = task <- of_run(id, run_id, card.site_id),
         {:ok, _stopped} <- stop(task, actor) do
      :ok
    else
      _another_card -> :none
    end
  end

  def refused(_card, _actor), do: :none

  defp stop(task, actor) do
    task
    |> Ash.Changeset.for_update(
      :refuse,
      %{why: gettext("A person refused its pull request")},
      tenant: task.site_id,
      actor: actor,
      authorize?: false
    )
    |> Ash.update()
  end

  defp run(%{run_id: id, site_id: site_id}) do
    Run
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :site_id, :input, :data, :version_id])
    |> Ash.Query.load(version: [:definition])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  # The setting `task` of the step a card was about, when the step has one.
  defp names(%{version: %{definition: %{"steps" => steps}}}, step_id) do
    Enum.find_value(steps, fn
      %{"id" => ^step_id, "settings" => %{"task" => named}} -> named
      _other -> nil
    end)
  end

  defp names(_no_version, _step_id), do: nil
end
