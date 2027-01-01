# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Job do
  @moduledoc """
  What the page of one coding task (#70) reads beside the task: `read/4`, for the tab that is open.

    * always the last #{12} lines of its log, one read, and while it waits for a person what its
      agent asks, with whether the reader may answer it (`MishkaAutomation.Coding.Tasks.Ask.cards/2`),
      two more; while it is ready, whether the machines that may take it are outside their hours, one more;
    * the Overview: the approved lessons its agent is told, for a reader who may read lessons, one read more for a
      task that has any;
    * the tab `talk`: the log and what people wrote to the agent as one conversation, one read more;
    * the tab `approvals`: every request of its agent, the newest first, one read more.

  A tab shows `most` entries and says whether there are older ones.
  """

  require Ash.Query

  alias MishkaAutomation.Coding.Dispatch.Pushes
  alias MishkaAutomation.Coding.Machines.Open
  alias MishkaAutomation.Coding.Opening
  alias MishkaAutomation.Coding.Tasks.{Ask, Lessons}
  alias MishkaAutomation.{CodingLine, CodingMachine, CodingMessage, CodingTask}

  @lines 12
  @step 30

  @typedoc "One entry of the conversation: a line of the log, or what a person wrote."
  @type said :: CodingLine.t() | CodingMessage.t()

  @typedoc """
  `cards`: the card in Decisions of each request the reader may answer, by the request. `push`: how the
  branch of a task that is `:opening` gets to its code host (`MishkaAutomation.Coding.Opening.command/2`),
  `pusher` who does it (`MishkaAutomation.Coding.Dispatch.Pushes.by/2`).
  `held`: what becomes of a ready task next: what keeps it from every machine, or the runner that takes it by
  itself (`MishkaAutomation.Coding.Machines.Open.next/2`).
  """
  @type t :: %{
          lines: [CodingLine.t()],
          ask: %{request: CodingMessage.t(), mine?: boolean(), card_id: String.t() | nil} | nil,
          talk: [said()],
          requests: [CodingMessage.t()],
          lessons: [map()],
          cards: %{String.t() => String.t()},
          push: {:ok | :error, String.t()} | nil,
          pusher: :agent | :runner | :not_named | :person | nil,
          held: Open.next(),
          more?: boolean()
        }

  @doc "How many entries a tab starts with, and how many \"Show the earlier ones\" adds."
  @spec step() :: pos_integer()
  def step, do: @step

  @doc "What the page loads with the task."
  @spec loads() :: list()
  def loads do
    [
      :actor_role,
      :made_by_text,
      :vouched_by_text,
      :vouched_machine,
      :stopped_by_text,
      :run_stopped?,
      :files,
      :said_count,
      :asked_count,
      site: [:name],
      machine:
        CodingMachine
        |> Ash.Query.select([:id, :name, :kind, :agent, :owner_id, :pushes])
        |> Ash.Query.load([:state, :seen_at])
    ]
  end

  @doc "What `user` sees of `task` on `tab`, at most `most` entries of it."
  @spec read(CodingTask.t(), String.t() | nil, map(), pos_integer()) :: t()
  def read(task, tab, user, most) do
    %{
      lines: [],
      ask: ask(task, user),
      talk: [],
      requests: [],
      lessons: [],
      cards: %{},
      more?: false
    }
    |> Map.merge(pushing(task))
    |> Map.put(:held, held(task, user))
    |> Map.merge(tab(tab, task, user, most))
  end

  defp tab("talk", task, user, most) do
    lines = lines(task, user, most + 1)

    said =
      CodingMessage
      |> Ash.Query.filter(task_id == ^task.id and from != :agent)
      |> newest(most + 1)
      |> Ash.Query.load(:person_text)
      |> of(task, user)

    # The ids are of their time (uuid v7), so they put both in one order.
    talk = Enum.sort_by(lines ++ said, & &1.id, :desc)

    %{
      lines: last(lines),
      talk: talk |> Enum.take(most) |> Enum.reverse(),
      more?: length(talk) > most
    }
  end

  defp tab("approvals", task, user, most) do
    requests =
      CodingMessage
      |> Ash.Query.filter(task_id == ^task.id and from == :agent)
      |> newest(most + 1)
      |> Ash.Query.load(:person_text)
      |> of(task, user)

    shown = Enum.take(requests, most)
    open = Enum.filter(shown, &is_nil(&1.answer))

    %{
      lines: lines(task, user, @lines) |> last(),
      requests: shown,
      cards: open |> Ask.cards(user) |> Map.new(fn {id, card} -> {id, card.id} end),
      more?: length(requests) > most
    }
  end

  defp tab(none, task, user, most) when none in [nil, "overview"],
    do: "log" |> tab(task, user, most) |> Map.put(:lessons, Lessons.shown(task, user))

  defp tab(_another, task, user, _most), do: %{lines: lines(task, user, @lines) |> last()}

  defp lines(task, user, count) do
    CodingLine
    |> Ash.Query.filter(task_id == ^task.id and number > ^(task.line_count - count))
    |> newest(count)
    |> of(task, user)
  end

  defp last(lines), do: lines |> Enum.take(@lines) |> Enum.reverse()

  defp newest(query, count),
    do: query |> Ash.Query.sort(id: :desc) |> Ash.Query.limit(count)

  defp pushing(%{state: :opening} = task) do
    address = Opening.address(task)
    %{push: Opening.command(task, address), pusher: Pushes.by(task, address)}
  end

  defp pushing(_task), do: %{push: nil, pusher: nil}

  defp held(%{state: :ready} = task, user), do: Open.next(task, reader: user)
  defp held(_task, _user), do: nil

  # The oldest request the reader may answer, or else the oldest.
  defp ask(%{state: :waiting} = task, user) do
    requests =
      CodingMessage
      |> Ash.Query.filter(task_id == ^task.id and from == :agent and is_nil(answer))
      |> Ash.Query.sort(id: :asc)
      |> Ash.Query.limit(@step)
      |> of(task, user)

    cards = Ask.cards(requests, user)

    case Enum.find(requests, &Map.has_key?(cards, &1.id)) || List.first(requests) do
      nil -> nil
      request -> ask(request, cards[request.id])
    end
  end

  defp ask(%CodingTask{}, _user), do: nil

  defp ask(request, card),
    do: %{request: request, mine?: not is_nil(card), card_id: card && card.id}

  defp of(query, %{site_id: site_id}, user), do: Ash.read!(query, actor: user, tenant: site_id)
end
