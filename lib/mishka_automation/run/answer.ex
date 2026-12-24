# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.Answer do
  @moduledoc """
  What a run answers whoever started it (#146): a webhook's caller
  (`MishkaAutomationWeb.Triggers.WebhookController`), an extension
  (`MishkaAutomation.API.run_answer/4`) or an agent (`runs.answer`,
  `MishkaAutomation.RunAnswer`). The caller has already been checked by each.

  ## What it says

  `%{result:, answer:, run_id:, number:}` (`t:t/0`), and nothing else of the run. `answer` is what the run's
  first finished "Answer the caller" step handed out (`MishkaAutomation.StepType.Answer`), nil until
  one did. `result` is one word:

  | Word | When |
  |---|---|
  | `:answered` | an Answer step is done; the run may still go on |
  | `:running` | it works, or waits for its turn |
  | `:waiting` | it waits for a person, a time or another run |
  | `:ended` | it ended well, and no Answer step was on its way |
  | `:failed` | it failed; why is on the run's page, never told here |
  | `:stopped` | a person stopped it, or its start was skipped |

  ## The wait

  `wait/3` answers as soon as there is something to say, at the latest after the milliseconds the
  caller gives, never more than `most/0`. A run that waits for a person is told at once: nobody
  answers a card within a request. The caller asks again later: a webhook's with the signed address
  `address/3` (good for `config :mishka_automation, MishkaAutomation.Run.Answer, kept: 604_800`
  seconds, on the run's own site only), the others by the run's id.

  A waiting caller holds a process and nothing else. It reads the run when it starts to wait, then
  sleeps on the run's own messages (`MishkaAutomation.Topics.run/1`) and reads again only when a
  message says that the word may have changed, and once more at the end of the wait: no polling, no
  transaction, no database connection between two reads. At most `at_once` callers of a site (200) wait on a node at one time; one more
  is told where the run stands at once, with the address to ask.

      config :mishka_automation, MishkaAutomation.Run.Answer,
        wait: 10_000,     # a webhook's caller that names no wait
        most: 30_000,     # the longest wait, whatever the caller asks
        at_once: 200,
        kept: 604_800

  ## Telemetry

  `[:mishka_cms, :automation_answer, :given]` (`given_event/0`) each time a caller is told, with
  `:site_id`, `:run_id` and `:result`; measurement `:waited_ms`.
  `[:mishka_cms, :automation_answer, :waiting]` (`waiting_event/0`) when one starts to wait.
  """

  require Ash.Query

  alias MishkaAutomation.{Run, StepRun, Topics, Wait}
  alias MishkaCmsCore.Helpers

  @step "flow.answer"
  @given [:mishka_cms, :automation_answer, :given]
  @waiting [:mishka_cms, :automation_answer, :waiting]
  @salt "mishka automation answer "
  @path "/webhooks/automation/answers/"

  @typedoc "What a caller is told, see the moduledoc."
  @type t :: %{
          result: :answered | :running | :waiting | :ended | :failed | :stopped,
          answer: map() | nil,
          run_id: String.t(),
          number: pos_integer() | nil
        }

  @doc "The key of the step that answers."
  @spec step_type() :: String.t()
  def step_type, do: @step

  @doc "The event each told caller emits."
  @spec given_event() :: [atom()]
  def given_event, do: @given

  @doc "The event of a caller that starts to wait."
  @spec waiting_event() :: [atom()]
  def waiting_event, do: @waiting

  @doc "The registry of the callers that wait now, by site."
  @spec registry() :: module()
  def registry, do: __MODULE__.Waiting

  @doc "The supervisor of the processes that wait."
  @spec tasks() :: module()
  def tasks, do: __MODULE__.Tasks

  @doc "How long a webhook's caller that names no wait is kept, in milliseconds."
  @spec usual() :: non_neg_integer()
  def usual, do: min(config(:wait, 10_000), most())

  @doc "The longest wait, in milliseconds, whatever the caller asks."
  @spec most() :: non_neg_integer()
  def most, do: config(:most, 30_000)

  @doc "What the run `run_id` of `site_id` answers now; `:error` when the site has no such run. Two queries, one more for a run that waits."
  @spec now(String.t(), String.t()) :: {:ok, t()} | :error
  def now(site_id, run_id), do: site_id |> read(run_id, :told) |> told(site_id, 0)

  @doc """
  What the run `run_id` answers `actor` within `ms` milliseconds: read as `actor`, so `:error` for a
  run they may not read as for one that is not on the site.
  """
  @spec for_actor(String.t() | nil, map() | nil, String.t(), non_neg_integer()) ::
          {:ok, t()} | :error
  def for_actor(site_id, actor, run_id, ms) when is_binary(site_id) do
    Run
    |> Ash.Query.filter(id == ^run_id)
    |> Ash.exists(tenant: site_id, actor: actor)
    |> case do
      {:ok, true} -> wait(site_id, run_id, ms)
      _not_theirs -> :error
    end
  end

  def for_actor(_no_site, _actor, _run_id, _ms), do: :error

  @doc """
  What it answers within `ms` milliseconds, see the moduledoc. With `:ended` it waits past an Answer
  step for the end of the run, for a person it waits for, for a step that failed and is run again
  later or for a time further away than the longest wait, and hands out no `answer`.
  """
  @spec wait(String.t(), String.t(), non_neg_integer(), :told | :ended) :: {:ok, t()} | :error
  def wait(site_id, run_id, ms, until \\ :told)

  def wait(site_id, run_id, ms, until) when is_integer(ms) and ms <= 0,
    do: site_id |> read(run_id, until) |> told(site_id, 0)

  # In a process of its own, so the run's messages never reach the caller's.
  def wait(site_id, run_id, ms, until) when is_integer(ms) do
    tasks()
    |> Task.Supervisor.async(fn -> kept_waiting(site_id, run_id, min(ms, most()), until) end)
    |> Task.await(:infinity)
  end

  defp kept_waiting(site_id, run_id, ms, until) do
    started = System.monotonic_time(:millisecond)

    said =
      if place?(site_id),
        do: listen(site_id, {run_id, until}, started + ms),
        else: read(site_id, run_id, until)

    told(said, site_id, System.monotonic_time(:millisecond) - started)
  end

  # The place is given back when this process ends.
  defp place?(site_id) do
    {:ok, _owner} = Registry.register(registry(), site_id, nil)
    Registry.count_match(registry(), site_id, :_) <= config(:at_once, 200)
  end

  # It listens before it reads, so what changes in between is heard.
  defp listen(site_id, {run_id, until} = run, late_at) do
    Enum.each(Topics.run(run_id), &endpoint().subscribe(&1))
    said = read(site_id, run_id, until)
    :telemetry.execute(@waiting, %{}, %{site_id: site_id, run_id: run_id})
    until_told(said, site_id, run, late_at)
  end

  defp until_told({:ok, %{later?: true}}, site_id, {run_id, until} = run, late_at) do
    heard = news(late_at)
    said = read(site_id, run_id, until)
    if heard == :news, do: until_told(said, site_id, run, late_at), else: said
  end

  defp until_told(said, _site_id, _run, _late_at), do: said

  # `:news` when a message says that the word may have changed, `:late` once the wait is over.
  defp news(late_at) do
    receive do
      %Phoenix.Socket.Broadcast{payload: %Ash.Notifier.Notification{data: data}} ->
        if news?(data), do: :news, else: news(late_at)

      _another_message ->
        news(late_at)
    after
      max(late_at - System.monotonic_time(:millisecond), 0) -> :late
    end
  end

  defp news?(%StepRun{type: @step}), do: true
  defp news?(%Run{state: state}), do: state not in [:held, :queued, :running]
  defp news?(_other), do: false

  ## The run

  defp read(site_id, run_id, until) do
    Run
    |> Ash.Query.filter(id == ^run_id)
    |> Ash.Query.select([:id, :number, :state])
    |> Ash.Query.load(answers(until))
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %Run{} = run} -> {:ok, said(run, site_id, until)}
      _none -> :error
    end
  end

  defp answers(:ended), do: []

  defp answers(:told) do
    answers =
      StepRun
      |> Ash.Query.filter(type == @step and state == :succeeded)
      |> Ash.Query.sort(finished_at: :asc, id: :asc)
      |> Ash.Query.select([:id, :run_id, :output])
      |> Ash.Query.limit(1)

    [step_runs: answers]
  end

  defp said(%{step_runs: [%{output: %{"answer" => answer}} | _]} = run, _site_id, _until),
    do: said(run, :answered, answer, false)

  defp said(%{state: state} = run, _site_id, _until) when state in [:held, :queued, :running],
    do: said(run, :running, nil, true)

  defp said(%{state: :waiting} = run, site_id, until),
    do: said(run, :waiting, nil, not held_up?(run.id, site_id, until))

  defp said(%{state: :succeeded} = run, _site_id, _until), do: said(run, :ended, nil, false)
  defp said(%{state: :failed} = run, _site_id, _until), do: said(run, :failed, nil, false)
  defp said(run, _site_id, _until), do: said(run, :stopped, nil, false)

  defp said(run, result, answer, later?),
    do: %{result: result, answer: answer, run_id: run.id, number: run.number, later?: later?}

  # What no caller's wait lasts for.
  defp held_up?(run_id, site_id, until) do
    Wait
    |> Ash.Query.filter(run_id == ^run_id and state == :open)
    |> holding(until)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  defp holding(waits, :told), do: Ash.Query.filter(waits, kind == :decision)

  defp holding(waits, :ended) do
    late = DateTime.add(DateTime.utc_now(), most(), :millisecond)

    Ash.Query.filter(
      waits,
      kind == :decision or purpose == :retry or (kind == :timer and until > ^late)
    )
  end

  defp told(:error, _site_id, _waited), do: :error

  defp told({:ok, said}, site_id, waited) do
    :telemetry.execute(@given, %{waited_ms: waited}, %{
      site_id: site_id,
      run_id: said.run_id,
      result: said.result
    })

    {:ok, Map.delete(said, :later?)}
  end

  ## The address to ask later

  @doc "The address on `host` that tells what the run `run_id` of `site_id` answers, for whoever holds it."
  @spec address(String.t(), String.t(), String.t()) :: String.t()
  def address(host, site_id, run_id),
    do: Helpers.site_url(host, @path <> Phoenix.Token.sign(endpoint(), @salt <> site_id, run_id))

  @doc "The run a token of `address/3` names on `site_id`; `:error` for a forged or old one, or another site's."
  @spec run_of(term(), term()) :: {:ok, String.t()} | :error
  def run_of(token, site_id) when is_binary(token) and is_binary(site_id) do
    case Phoenix.Token.verify(endpoint(), @salt <> site_id, token,
           max_age: config(:kept, 604_800)
         ) do
      {:ok, run_id} when is_binary(run_id) -> {:ok, run_id}
      _unreadable -> :error
    end
  end

  def run_of(_token, _site_id), do: :error

  defp config(key, default),
    do: :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(key, default)

  defp endpoint, do: Application.fetch_env!(:mishka_cms_core, :endpoint)
end
