# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Floor do
  @moduledoc """
  The coding tasks a person sees at a glance on the page Coding agents (#40): `read/1`, for the
  factory floor, the agents that work now and what they ask.

  The floor holds every task that is not over, what ended today (a day of the site), and a task that
  failed in the last #{7} days, since it waits for a person: at most #{400} of them, the newest first,
  with `more?` when there are others. One read of them, one of their machines, one of the
  latest lines of the tasks that move, one of the open requests and, when there are any, one of the
  cards of those the reader may answer (`MishkaAutomation.Coding.Tasks.Ask.cards/2`). A master on
  All sites reads every site's in as many.
  """

  import Ash.Expr

  require Ash.Query

  alias MishkaAutomation.Coding.Tasks.Ask
  alias MishkaAutomation.{CodingLine, CodingMachine, CodingMessage, CodingTask}
  alias MishkaAutomation.Knowledge.Sources, as: Clock

  @most 400
  @failed_days 7
  @lines 4
  @shown_now 4
  @requests 20
  @working [:claimed, :planning, :writing, :checking, :opening]
  @machine [:id, :name, :kind, :agent, :owner_id]
  @fields [
    :id,
    :site_id,
    :repository,
    :number,
    :source,
    :title,
    :branch,
    :agent,
    :state,
    :stage,
    :turn,
    :fix_round,
    :rounds,
    :line_count,
    :pull_request,
    :last_call_at,
    :made_by_id,
    :machine_id,
    :ended_at
  ]

  @typedoc "What the page shows: `now` the tasks that move, the latest call first; `lines` theirs, by task."
  @type t :: %{
          tasks: [CodingTask.t()],
          more?: boolean(),
          now: [CodingTask.t()],
          lines: %{String.t() => [CodingLine.t()]},
          asks: [
            %{
              request: CodingMessage.t(),
              task: CodingTask.t(),
              mine?: boolean(),
              card_id: String.t() | nil
            }
          ],
          connected: non_neg_integer()
        }

  @doc "Past this many the page says that older ones are left out."
  @spec most() :: pos_integer()
  def most, do: @most

  @doc "What `user` sees of the tasks of their site, or of every site for a master on All sites."
  @spec read(map()) :: t()
  def read(user) do
    tasks = tasks(user)
    shown = Enum.take(tasks, @most)
    now = now(shown)

    %{
      tasks: shown,
      more?: length(tasks) > @most,
      now: now,
      lines: lines(now, user),
      asks: asks(user),
      connected: connected(user)
    }
  end

  defp tasks(%{site_id: site_id} = user) do
    today = Clock.day_start(DateTime.utc_now(), MishkaAutomation.Run.List.zone(site_id))
    failed_since = DateTime.add(DateTime.utc_now(), -@failed_days, :day)

    CodingTask
    |> of(user)
    # A try of a case on Evals is nobody's work: it is on the page of its suite and of its machine.
    |> Ash.Query.filter(kind != :eval)
    |> Ash.Query.filter(
      state not in ^CodingTask.ended() or ended_at >= ^today or
        (state == :failed and ended_at >= ^failed_since)
    )
    |> Ash.Query.select(@fields)
    |> Ash.Query.sort(id: :desc)
    |> Ash.Query.limit(@most + 1)
    |> Ash.Query.load(machine: Ash.Query.select(CodingMachine, @machine), site: [:name])
    |> Ash.read!()
  end

  defp now(tasks) do
    tasks
    |> Enum.filter(&(&1.state in @working and &1.line_count > 0))
    |> Enum.sort_by(& &1.last_call_at, {:desc, DateTime})
    |> Enum.take(@shown_now)
  end

  defp lines([], _user), do: %{}

  defp lines(tasks, user) do
    latest =
      Enum.reduce(tasks, expr(false), fn %{id: id, line_count: count}, any ->
        expr(^any or (task_id == ^id and number > ^(count - @lines)))
      end)

    CodingLine
    |> of(user)
    |> Ash.Query.filter(^latest)
    |> Ash.Query.sort(number: :asc)
    |> Ash.read!()
    |> Enum.group_by(& &1.task_id)
  end

  defp asks(user) do
    requests =
      CodingMessage
      |> of(user)
      |> Ash.Query.filter(from == :agent and is_nil(answer))
      |> Ash.Query.sort(id: :asc)
      |> Ash.Query.limit(@requests)
      |> Ash.Query.load(task: Ash.Query.select(CodingTask, @fields))
      |> Ash.read!()

    cards = Ask.cards(requests, user)
    for request <- requests, do: ask(request, cards[request.id])
  end

  defp ask(%{task: task} = request, card),
    do: %{request: request, task: task, mine?: not is_nil(card), card_id: card && card.id}

  # One person with two machines is one developer.
  defp connected(user) do
    CodingMachine
    |> of(user)
    |> Ash.Query.filter(kind == :mcp and state == :connected)
    |> Ash.aggregate!({:people, :count, field: :developer_id, uniq?: true})
    |> Map.fetch!(:people)
  end

  defp of(resource, %{site_id: nil} = master),
    do: Ash.Query.for_read(resource, :master_list, %{}, actor: master)

  defp of(resource, %{site_id: site_id} = user),
    do: Ash.Query.for_read(resource, :read, %{}, actor: user, tenant: site_id)
end
