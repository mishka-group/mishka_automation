# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks do
  @moduledoc """
  The check place of the coding agents (#24, #70, ADR 0059): what an agent hands in is checked on the
  site's own server runner, never on the agent's machine and never in the CMS, since a test suite is
  somebody else's program.

  ## One round

  1. The agent calls `tasks.submit`. It gets the command that sends its commits to an address made
     for this round: long, random, for one use and ten minutes, and for this claim of this task only
     (`hand_in/2`).
  2. What comes is read as text (`arrive/3`, `MishkaAutomation.Coding.Checks.Patch`), kept, and waits
     for the server runner (`MishkaAutomation.Coding.Checks.Runner`).
  3. The runner says what each check answered, and the site alone decides
     (`MishkaAutomation.Coding.Checks.Outcome`): every check passed, or the agent gets the failing
     lines and another fix round, or a person takes over.
  4. The agent calls `tasks.submit` again and hears it, once.

  The checks are the plugins of the kind `:coding_checks` (`MishkaAutomation.Coding.Check`). A task
  names the ones it must pass, or it must pass every one that needs no picking (`wanted/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_coding, :handed_in]` commits arrived;
    * `[:mishka_cms, :automation_coding, :checked]` a round is over, with its `:state`;
    * `[:mishka_cms, :automation_coding, :hearing]` an agent starts to wait for its result.

  Each has the metadata `:site_id`, `:task_id` and `:round`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Ash.Expr

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Checks.{Diff, Outcome, Patch}
  alias MishkaAutomation.Coding.Dispatch
  alias MishkaAutomation.Coding.Dispatch.Tried
  alias MishkaAutomation.Coding.{Repositories, Tasks}
  alias MishkaAutomation.{CodingMachine, CodingSubmit, CodingTask, Plugins, Topics}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomationWeb.Routes

  @minutes 10
  @working [:claimed, :planning, :writing]

  @doc "The telemetry event of the name `name`: `:handed_in`, `:checked` or `:hearing`."
  @spec event(:handed_in | :checked | :hearing) :: [atom()]
  def event(name), do: [:mishka_cms, :automation_coding, name]

  @doc false
  def tell(name, submit, meta \\ %{}) do
    meta =
      Map.merge(%{site_id: submit.site_id, task_id: submit.task_id, round: submit.round}, meta)

    :telemetry.execute(event(name), %{count: 1}, meta)
  end

  ## The checks

  @doc "Every check of this installation, the small ones first."
  @spec all() :: [MishkaAutomation.Coding.Check.t()]
  def all,
    do: :coding_checks |> Plugins.all() |> Enum.map(& &1.info()) |> Enum.sort_by(& &1.order)

  @doc "Every check as a form offers it: its pack and its name, with its key."
  @spec offered() :: [{String.t(), String.t()}]
  def offered,
    do: for(check <- all(), do: {"#{pack_name(check.pack)}: #{check.label}", check.key})

  defp pack_name(key) do
    case Plugins.fetch(:check_packs, key || "") do
      {:ok, pack} -> pack.info().label
      :error -> key || gettext("Other")
    end
  end

  @doc "The checks `task` must pass: the ones it names, or all that need no picking (`picked?`)."
  @spec wanted(%{:checks => [String.t()], optional(atom()) => term()}) :: [
          MishkaAutomation.Coding.Check.t()
        ]
  def wanted(%{checks: []}), do: Enum.reject(all(), & &1.picked?)
  def wanted(%{checks: keys}), do: Enum.filter(all(), &(&1.key in keys))

  @doc "The options `task` gives to `check`, those the check has: they are kept by the pack it is in."
  @spec options(CodingTask.t(), MishkaAutomation.Coding.Check.t()) :: map()
  def options(_task, %{settings: nil}), do: %{}

  def options(%{check_options: options}, %{pack: pack, settings: settings}) do
    names = settings |> struct() |> Map.from_struct() |> Map.keys() |> Enum.map(&to_string/1)
    options |> Map.get(pack, %{}) |> Map.take(names)
  end

  @doc "The pack the check `key` is in, or nil."
  @spec pack(String.t()) :: String.t() | nil
  def pack(key), do: Enum.find_value(all(), &(&1.key == key && &1.pack))

  @doc "The folder of the repository where the check `key` of `task` runs."
  @spec folder(CodingTask.t(), String.t()) :: String.t()
  def folder(task, key) do
    case Plugins.fetch(:coding_checks, key) do
      {:ok, check} -> task |> options(check.info()) |> Map.get("folder", ".")
      :error -> "."
    end
  end

  @doc "The live server runner of `site_id`, or nil. One query."
  @spec place(String.t()) :: CodingMachine.t() | nil
  def place(site_id) do
    CodingMachine
    |> Ash.Query.filter(kind == :server and is_nil(unpaired_at) and not is_nil(key_hash))
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  @doc "What a page and an agent are told while a site has none."
  @spec no_place() :: String.t()
  def no_place, do: gettext("This site has no server runner yet.")

  ## The rounds of a task

  @doc "The last round of `task`, or nil; for a page, as `actor` may read it. One query."
  @spec last(CodingTask.t(), map() | nil) :: CodingSubmit.t() | nil
  def last(task, actor \\ nil) do
    CodingSubmit
    |> Ash.Query.filter(task_id == ^task.id)
    |> Ash.Query.sort(round: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: task.site_id, actor: actor, authorize?: not is_nil(actor))
  end

  ## The agent hands in

  @doc """
  What `tasks.submit` answers for `task`, whose agent says it did `summary`: where to send the
  commits, or why nobody can check them.
  """
  @spec hand_in(CodingTask.t(), String.t()) :: map()
  def hand_in(task, summary) do
    with {:ok, task, place} <- ready(task),
         token = random(),
         wanted = wanted(task),
         {:ok, submit} <- opened(last(task), task, token, summary, place.base, wanted) do
      task |> hands_to(token) |> command(submit)
    else
      {:error, why} -> nobody(task, why)
    end
  end

  @doc """
  The place of `task`, as `MishkaAutomation.Coding.Repositories.place/1` answers it, when its work can
  be checked; else what a person has to change before anything can pass.
  """
  @spec ready(CodingTask.t()) ::
          {:ok, CodingTask.t(), Repositories.place()} | {:error, String.t()}
  def ready(task) do
    with nil <- unready(task), do: Repositories.place(task)
  end

  @doc "What keeps the site from checking `task`, wherever its repository is. One query."
  @spec unready(CodingTask.t()) :: {:error, String.t()} | nil
  def unready(task) do
    cond do
      wanted(task) == [] ->
        {:error, gettext("None of the checks of this task is on this site any more.")}

      is_nil(place(task.site_id)) ->
        {:error, no_place()}

      true ->
        nil
    end
  end

  @doc """
  Ends `task`, whose work nobody can check for the reason `why`: a person takes it over, or starts it
  again once that is changed. Answers what its agent is told.
  """
  @spec nobody(CodingTask.t(), String.t()) :: map()
  def nobody(task, why) do
    _over_or_changed = Tasks.unchecked(task, why)

    %{
      result: "no_result",
      why: why,
      next:
        gettext(
          "Nothing can pass until a person changes that. Leave the work on its branch and do nothing more on this task."
        )
    }
  end

  defp opened(%{state: :open} = submit, %{attempt: attempt}, token, summary, base, _wanted)
       when submit.attempt == attempt and submit.base == base do
    act(submit, :renew, Map.put(token_of(token), :summary, summary))
  end

  defp opened(last, task, token, summary, base, wanted) do
    if last, do: closed(last)

    params =
      token
      |> token_of()
      |> Map.merge(%{
        task_id: task.id,
        machine_id: task.machine_id,
        attempt: task.attempt,
        round: next(last),
        fix_round: task.fix_round,
        summary: summary,
        base: base,
        wanted: Enum.map(wanted, & &1.key)
      })

    create(:open, params, task.site_id)
  end

  defp next(nil), do: 1
  defp next(%{round: round}), do: round + 1

  defp token_of(token),
    do: %{
      token_hash: hash(token),
      token_ends_at: DateTime.add(DateTime.utc_now(), @minutes, :minute)
    }

  defp random, do: 32 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
  defp hash(token), do: :sha256 |> :crypto.hash(token) |> Base.encode16(case: :lower)

  # The box of a runner reaches the site through its door alone.
  defp hands_to(task, token) do
    if task |> Tried.of() |> Tried.this?(task) do
      Dispatch.submits() <> token
    else
      origin = task.site_id |> Facts.origin() |> String.trim_trailing("/")
      origin <> Routes.coding_hand_in_path(token)
    end
  end

  defp command(url, submit) do
    %{
      result: "send",
      command:
        "#{Patch.command(submit.base)} | curl -sS -H 'content-type: application/octet-stream' " <>
          "--data-binary @- '#{url}'",
      ends_in_minutes: @minutes,
      checks: submit.wanted,
      next:
        gettext(
          "Commit your work: the failing test first, the fix after it. Run this command in the repository, once. Then call tasks.submit again to hear what the checks say."
        )
    }
  end

  @doc """
  Takes the commits `bytes` sent to the address of `token`, or answers why not: `:gone` for an address
  that is wrong, used or late, or whose task its machine does not have any more, else a sentence. A
  refused patch does not use the address up.
  """
  @spec arrive(String.t(), String.t(), binary()) ::
          {:ok, CodingSubmit.t()} | {:error, :gone | String.t()}
  def arrive(site_id, token, bytes) do
    with {:ok, %{task: task} = submit} <- waiting(site_id, token),
         {:ok, patch} <- Patch.read(bytes) do
      [CodingSubmit, CodingTask]
      |> Ash.transact(fn -> keep(submit, task, came(bytes, patch)) end)
      |> arrived()
    end
  end

  defp came(bytes, patch) do
    files = Patch.files(patch)

    %{
      patch: bytes,
      bytes: byte_size(bytes),
      sha256: hash(bytes),
      subjects: patch.subjects,
      files: files,
      added: sum(files, "added"),
      removed: sum(files, "removed")
    }
  end

  # Whoever stops or frees the task in between wins: then nothing arrived.
  defp keep(submit, task, came) do
    with {:ok, submit} <- act(submit, :arrive, came),
         {:ok, _task} <- Tasks.act(task, :check, %{text: line(submit)}),
         do: {:ok, submit}
  end

  defp arrived({:ok, {:ok, submit}}) do
    tell(:handed_in, submit)
    {:ok, submit}
  end

  defp arrived(_changed), do: {:error, :gone}

  @doc "Whether an address may still be used, before a byte of what is sent to it is read. One query."
  @spec waiting(String.t(), String.t()) :: {:ok, CodingSubmit.t()} | {:error, :gone}
  def waiting(site_id, token) do
    CodingSubmit
    |> Ash.Query.filter(
      token_hash == ^hash(token) and state == :open and token_ends_at > now() and
        task.state in ^@working and task.attempt == attempt and task.machine_id == machine_id
    )
    |> Ash.Query.load(:task)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      nil -> {:error, :gone}
      submit -> {:ok, submit}
    end
  end

  defp sum(files, key), do: Enum.sum_by(files, &Map.fetch!(&1, key))

  defp line(submit) do
    gettext("It handed in {$commits} commits: {$files} files, +{$added} −{$removed}",
      commits: length(submit.subjects),
      files: length(submit.files),
      added: submit.added,
      removed: submit.removed
    )
  end

  ## The agent hears

  @doc """
  What the checks said of the last thing the agent of `task` handed in, waiting up to `ms` milliseconds
  while they run. `nil` when there is nothing to hear, or when it heard it and works on: then it
  hands in. One query, or none for a task that has no repository.
  """
  @spec heard(CodingTask.t(), non_neg_integer()) :: map() | nil
  def heard(%{repository: nil}, _ms), do: nil

  def heard(%{attempt: attempt} = task, ms) do
    case last(task) do
      %{state: state, attempt: ^attempt} = submit when state in [:queued, :checking] ->
        submit |> wait(ms) |> told(task)

      %{attempt: ^attempt} = submit when task.state not in @working or is_nil(submit.told_at) ->
        told(submit, task)

      _nothing_new ->
        nil
    end
  end

  defp told(%{state: state} = submit, _task) when state in [:queued, :checking] do
    %{
      result: "checking",
      checks: submit.wanted,
      next: gettext("The checks run. Call tasks.submit again to hear what they say.")
    }
  end

  defp told(%{state: state} = submit, task) when state in [:passed, :failed, :no_result] do
    act(submit, :tell, %{})

    Outcome.for_agent(
      submit,
      Ash.get!(CodingTask, task.id, tenant: task.site_id, authorize?: false)
    )
  end

  defp told(_open_or_closed, _task), do: nil

  # In a process of its own, so the messages of the site never reach the caller's.
  defp wait(submit, ms) when ms > 0 do
    fn -> listen(submit, System.monotonic_time(:millisecond) + ms) end
    |> Task.async()
    |> Task.await(:infinity)
  end

  defp wait(submit, _no_time), do: submit

  # It listens before it reads, so a result in between is not missed.
  defp listen(submit, until) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)
    Enum.each(Topics.coding(submit.site_id), &endpoint.subscribe/1)
    tell(:hearing, submit)
    news(again(submit), until)
  end

  defp news(%{state: state, id: id} = submit, until) when state in [:queued, :checking] do
    receive do
      %{event: "submit", payload: %{data: %{id: ^id}}} -> submit |> again() |> news(until)
    after
      max(until - System.monotonic_time(:millisecond), 0) -> submit
    end
  end

  defp news(submit, _until), do: submit

  defp again(submit),
    do: Ash.get!(CodingSubmit, submit.id, tenant: submit.site_id, authorize?: false)

  ## A person

  @doc """
  "Run the checks again" on `task`, as `actor`: the commits of its last round once more, in a round of its
  own, or why not.
  """
  @spec run_again(CodingTask.t(), map()) :: {:ok, CodingSubmit.t()} | {:error, String.t()}
  def run_again(task, actor) do
    with {:ok, last} <- to_run(task, last(task)),
         {:runner, %CodingMachine{}} <- {:runner, place(task.site_id)},
         {:ok, {:ok, submit}} <-
           Ash.transact([CodingSubmit, CodingTask], fn -> rerun(task, last, actor) end) do
      {:ok, submit}
    else
      {:runner, nil} -> {:error, no_place()}
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _changed} -> {:error, gettext("The task changed just now. Try again.")}
    end
  end

  defp to_run(%{state: state}, _last) when state in [:ready, :stopped | @working],
    do: {:error, gettext("There is nothing to check yet. The agent has not submitted.")}

  defp to_run(%{kind: :step, state: state}, _last) when state in [:done, :failed],
    do:
      {:error,
       gettext("Its run went on with what these checks said. Run the workflow again instead.")}

  defp to_run(_task, %{state: state}) when state in [:queued, :checking],
    do: {:error, gettext("The checks are still running.")}

  defp to_run(_task, %{sha256: sha256} = last) when is_binary(sha256), do: {:ok, last}

  defp to_run(_task, _nothing),
    do: {:error, gettext("There is nothing to check yet. The agent has not submitted.")}

  defp rerun(task, last, actor) do
    params =
      last
      |> Map.take([
        :task_id,
        :machine_id,
        :attempt,
        :summary,
        :base,
        :bytes,
        :sha256,
        :subjects,
        :files,
        :added,
        :removed
      ])
      |> Map.merge(%{
        source_id: last.source_id || last.id,
        round: last.round + 1,
        fix_round: task.fix_round,
        wanted: Enum.map(wanted(task), & &1.key)
      })

    with {:ok, _task} <- CodingTask.change(task, :check_again, %{}, actor),
         do: create(:rerun, params, task.site_id)
  end

  @doc "Closes the round of `task` that is not over, since the task was stopped or freed."
  @spec close(CodingTask.t()) :: :ok
  def close(task) do
    if submit = last(task), do: closed(submit)
    :ok
  end

  defp closed(%{state: state} = submit) when state in [:open, :queued, :checking],
    do: act(submit, :finish, %{state: :closed})

  defp closed(_over), do: :ok

  ## What a page shows

  @doc """
  The patch of `submit`, which is the one of its first round when it was checked again, read as `actor`
  may. One query.
  """
  @spec patch(CodingSubmit.t(), map() | nil) :: binary() | nil
  def patch(submit, actor) do
    CodingSubmit
    |> Ash.Query.filter(id == ^(submit.source_id || submit.id))
    |> Ash.Query.select([:id, :patch])
    |> Ash.read_one!(tenant: submit.site_id, actor: actor, authorize?: not is_nil(actor))
    |> then(&(&1 && &1.patch))
  end

  @doc "The change of the file `path` in `submit`, for `actor`, or nil when there is none to see."
  @spec diff(CodingSubmit.t(), String.t(), map()) :: Diff.t() | nil
  def diff(submit, path, actor) do
    if bytes = patch(submit, actor), do: Diff.of(bytes, path)
  end

  @doc "What was handed in with `submit` as a file, for `MishkaCmsCoreWeb.DownloadController`."
  @spec file(CodingSubmit.t()) :: {:ok, map()} | {:error, :none}
  def file(submit) do
    case patch(submit, nil) do
      nil ->
        {:error, :none}

      bytes ->
        {:ok, %{body: bytes, filename: "round-#{submit.round}.patch", content_type: "text/plain"}}
    end
  end

  ## Rows

  @doc false
  def send_out(%{sent: sent} = submit, machine, box) do
    submit
    |> Changeset.for_update(:send_out, %{checker_id: machine.id, box: box},
      tenant: submit.site_id,
      authorize?: false
    )
    |> Changeset.filter(expr(sent == ^sent))
    |> Ash.update()
  end

  @doc false
  def act(submit, action, params) do
    submit
    |> Changeset.for_update(action, params, tenant: submit.site_id, authorize?: false)
    |> Ash.update()
  end

  defp create(action, params, site_id) do
    CodingSubmit
    |> Changeset.for_create(action, params, tenant: site_id, authorize?: false)
    |> Ash.create()
    |> case do
      {:ok, submit} -> {:ok, submit}
      {:error, _changed} -> {:error, gettext("The task changed while you called. Call again.")}
    end
  end
end
