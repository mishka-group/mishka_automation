# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.Tiles do
  @moduledoc """
  The numbers at the top of People (#32) and its "Waiting on people" panel, computed in the
  database once for a site and shared by every reader of it, so a thousand people on the page
  cost what one does.

  `compute/1` counts, for a site (nil: every site, a master on All sites), in one pass over the
  people of the roster (`MishkaAutomation.People.Roster.people_expr/1`, one query of sums):
  everyone, the removed, those with access (who open Automation or hold all of it), the full
  admins, the makers, the approvers and the members of each role. The open cards are one count
  more, and the people they wait for besides the full admins (`on`) one more, asked person first
  (`MishkaAutomation.People.Roster.waited_expr/1`). Then the soonest cards to end (`@shown`, one
  query), who each of them waits for by the one rule of `MishkaAutomation.Decisions.Audience`
  (one query: the people found person first, each with the shown cards that wait for them), who
  asked a level card among them (one, only when one is shown) and the four bots that woke the most
  today with their numbers
  (`MishkaAutomation.Bot`).
  A plugin adds its own numbers on `MishkaAutomation.Events.people_tiles/0`.

  ## Shared

  A page computes its first numbers itself when it opens (`compute/1`, off its own process),
  then calls `view/1` once it is connected and follows `MishkaAutomation.Topics.people_tiles/1`.
  This process watches the pages that show a site and follows what may move its numbers (its
  cards, roles, removals, people, projects, workflows, bots and settings, `MishkaAutomation.Topics`).
  On a change it asks one of the site's pages, at most once a second, to compute them again
  (`{:people_tiles_compute, site_id}`; the page runs `run/1` off its own process), and
  broadcasts what that page hands back as `{:people_tiles, site_id, numbers}`: a thousand pages
  of one site cost one computation a change, not a thousand. A page that ends while it computes
  passes the work to another. The process itself reads nothing. A change of a site moves All sites too; a site nobody
  shows is not computed. The numbers travel in the broadcast, so nothing keeps them between
  changes (no table to go stale).

  ## Telemetry

    * `[:mishka_cms, :automation_people, :tiles]` (`event/0`) once the numbers of a site are
      computed, with the metadata `:site_id` (nil for All sites) and `:queries` (how many the
      computation made).
  """

  use GenServer

  require Ash.Query
  import Ash.Expr

  alias MishkaAutomation.{Bot, Events, ProjectMember, Topics, Wait}
  alias MishkaAutomation.Bots.Page, as: BotsPage
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.People.Roster
  alias MishkaAutomation.Settings.Store
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Runtime.States.SiteState

  @event [:mishka_cms, :automation_people, :tiles]
  @counting :mishka_automation_people_tiles_queries
  @window 1_000
  @shown 6
  @bots 4
  @fields [:id, :email, :name, :site_id]

  @typedoc "The numbers of a site, see the moduledoc."
  @type numbers :: %{
          at: integer(),
          all: non_neg_integer(),
          removed: non_neg_integer(),
          access: non_neg_integer(),
          full: non_neg_integer(),
          makers: non_neg_integer(),
          approvers: non_neg_integer(),
          on: non_neg_integer(),
          waiting: non_neg_integer(),
          roles: %{atom() => non_neg_integer()},
          cards: [map()],
          askers: %{String.t() => map()},
          bots: %{count: non_neg_integer(), list: [Bot.t()]},
          extra: [map()]
        }

  @doc "The telemetry event of a site's numbers computed, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Says the calling process shows the numbers of `site_id` (nil: All sites) until it ends: they
  are computed again after each change while it lives.
  """
  @spec view(String.t() | nil) :: :ok
  def view(site_id), do: GenServer.cast(__MODULE__, {:view, site_id, self()})

  @doc """
  Computes the numbers of `site_id` (nil: All sites) as a reader the process asked
  (`{:people_tiles_compute, site_id}`) and hands them back to it, to broadcast to every reader:
  a page runs it off its own process when asked.
  """
  @spec run(String.t() | nil) :: :ok
  def run(site_id) do
    Process.put(@counting, 0)
    numbers = compute(site_id)
    queries = Process.delete(@counting)
    GenServer.cast(__MODULE__, {:computed, site_id, self_reader(), numbers, queries})
  end

  # The reader that was asked: the page itself when a task of it runs this.
  defp self_reader do
    case Process.get(:"$callers") do
      [caller | _rest] -> caller
      _none -> self()
    end
  end

  ## The numbers

  @doc "Computes the numbers of `site_id` (nil: every site): see the moduledoc for its queries."
  @spec compute(String.t() | nil) :: numbers()
  def compute(site_id) do
    at = System.monotonic_time()
    people = Roster.people_expr(site_id)
    counts = counts(site_id, people)
    cards = cards(site_id)
    who = who(site_id, people, cards)

    counts
    |> Map.merge(%{
      at: at,
      cards: Enum.map(cards, &Map.put(&1, :who, Map.get(who, &1.id, []))),
      askers: askers(cards),
      bots: bots(site_id)
    })
    |> then(&Map.put(&1, :extra, extra(site_id, &1)))
  end

  # Every number of the people in one pass over them: each a sum of 1 for a person it holds for.
  defp counts(site_id, people) do
    User
    |> Ash.Query.do_filter(people)
    |> Ash.aggregate(
      [Ash.Query.Aggregate.new!(User, :all, :count) | Enum.map(tiles(site_id), &share/1)],
      authorize?: false,
      tenant: nil
    )
    |> then(fn {:ok, counted} -> counted end)
    |> numbers()
    |> Map.merge(%{waiting: waiting(site_id), on: on(site_id, people)})
  end

  # The people the open cards wait for, a full admin apart, in a filter of its own: there the
  # database matches them person first in one pass (`MishkaAutomation.Decisions.Audience.waited_by/2`),
  # which it does not inside a sum.
  defp on(site_id, people) do
    User
    |> Ash.Query.do_filter(
      expr(^people and not (^Roster.owner_expr()) and ^Roster.waited_expr(site_id))
    )
    |> Ash.count!(authorize?: false, tenant: nil)
  end

  defp share({name, filter}) do
    {:ok, one} =
      Ash.Query.Calculation.new(
        name,
        Ash.Resource.Calculation.Expression,
        [expr: expr(if ^filter, do: 1, else: 0)],
        :integer,
        []
      )

    Ash.Query.Aggregate.new!(User, name, :sum, field: one)
  end

  defp waiting(site_id) do
    Wait
    |> Ash.Query.filter(^in_site(expr(kind == :decision and state == :open), site_id))
    |> Ash.count!(action: :engine_read, authorize?: false, tenant: nil)
  end

  # Each number of the people as a filter of the accounts, beside the roster's own.
  defp tiles(site_id) do
    not_removed = expr(not (^Roster.removed_expr(site_id)))
    owner = Roster.owner_expr()

    [
      all: expr(true),
      removed: Roster.removed_expr(site_id),
      access: expr(^not_removed and (^owner or ^Roster.opens_expr())),
      full: expr(^owner and not is_nil(site_id) and ^not_removed),
      makers: Roster.maker_expr(site_id),
      approvers: Roster.approver_expr(site_id)
    ] ++
      for level <- Roster.roles(),
          do:
            {level,
             in_site(
               expr(exists(ProjectMember, user_id == parent(id) and role == ^level)),
               site_id
             )}
  end

  defp numbers(counted) do
    count = &(counted[&1] || 0)

    %{
      all: count.(:all),
      removed: count.(:removed),
      access: count.(:access),
      full: count.(:full),
      makers: count.(:makers),
      approvers: count.(:approvers),
      roles: Map.new(Roster.roles(), &{&1, count.(&1)})
    }
  end

  defp in_site(filter, nil), do: filter
  defp in_site(filter, site_id), do: expr(^filter and site_id == ^site_id)

  # The soonest cards to end, as the panel shows them.
  defp cards(site_id) do
    Wait
    |> Ash.Query.filter(^in_site(expr(kind == :decision and state == :open), site_id))
    |> Ash.Query.select([
      :id,
      :site_id,
      :title,
      :asked,
      :purpose,
      :until,
      :inserted_at,
      :decision
    ])
    |> Ash.Query.calculate(
      :workflow_name,
      :string,
      expr(if is_nil(run_id), do: workflow.name, else: run.workflow.name)
    )
    |> Ash.Query.sort([{:until, :asc_nils_last}, inserted_at: :asc, id: :asc])
    |> Ash.Query.limit(@shown)
    |> Ash.read!(action: :engine_read, authorize?: false, tenant: nil)
    |> Enum.map(&card/1)
  end

  defp card(card) do
    decision = card.decision || %{}

    %{
      id: card.id,
      site_id: card.site_id,
      title: title(card),
      level?: card.purpose == :level,
      look: MishkaAutomation.Decisions.Card.look_name(card.decision),
      until: card.until,
      inserted_at: card.inserted_at,
      asked_by: decision["asked_by"],
      asked_by_id: decision["asked_by_id"],
      workflow: card.calculations[:workflow_name]
    }
  end

  # Every reader shares the numbers, so an MCP hub card has its title for anyone.
  defp title(%{purpose: :hub, decision: decision}), do: Asked.title_for_anyone(decision)
  defp title(card), do: card.title

  # The people each shown card waits for, those it names first, then the full admins and the
  # masters every card reaches; each `%{id:, email:, name:, site_id:, owner?:}`.
  defp who(_site_id, _people, []), do: %{}

  defp who(site_id, people, cards) do
    sites = if is_nil(site_id), do: :all, else: {:site, site_id}
    ids = Enum.map(cards, & &1.id)
    shown = in_site(expr(id in ^ids), site_id)
    rule = Audience.waits_for(Audience.parent_person(), false, sites)

    User
    |> Ash.Query.filter(^people and ^Audience.waited_by(shown, sites))
    |> Ash.Query.select(@fields)
    |> Ash.Query.calculate(:owner, :boolean, Roster.owner_expr())
    |> Ash.Query.aggregate(:cards, :list, Wait,
      field: :id,
      query: [filter: expr(^shown and ^rule)],
      authorize?: false,
      multitenancy: :bypass
    )
    |> Ash.Query.sort(email: :asc, id: :asc)
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.flat_map(fn user ->
      person = Map.put(Map.take(user, @fields), :owner?, user.calculations[:owner] == true)
      for card_id <- user.aggregates[:cards] || [], do: {card_id, person}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {card_id, who} -> {card_id, Enum.sort_by(who, & &1.owner?)} end)
  end

  defp askers(cards) do
    case for(%{level?: true, asked_by_id: id} <- cards, is_binary(id), uniq: true, do: id) do
      [] ->
        %{}

      ids ->
        User
        |> Ash.Query.filter(id in ^ids)
        |> Ash.Query.select(@fields)
        |> Ash.read!(authorize?: false, tenant: nil)
        |> Map.new(&{&1.id, Map.take(&1, @fields)})
    end
  end

  # The bots that woke the most today, with who answers for each, and how many there are.
  defp bots(site_id) do
    of_site =
      Bot
      |> Ash.Query.for_read(:by_account)
      |> Ash.Query.filter(^in_site(expr(is_nil(archived_at)), site_id))

    list =
      of_site
      |> BotsPage.by_wakes(site_id)
      |> Ash.Query.limit(@bots)
      |> Ash.Query.load([:state, :numbers, :owner_name])
      |> Ash.read!(authorize?: false)

    %{count: bots_count(list, of_site), list: list}
  end

  # A list that is not full holds every one, so only a longer one asks how many there are.
  defp bots_count(list, _of_site) when length(list) < @bots, do: length(list)
  defp bots_count(_full, of_site), do: Ash.count!(of_site, authorize?: false)

  defp extra(site_id, numbers) do
    case MishkaInstaller.Event.Hook.call(Events.people_tiles(), %{
           site_id: site_id,
           numbers: Map.delete(numbers, :extra),
           tiles: []
         }) do
      %{tiles: tiles} when is_list(tiles) -> Enum.filter(tiles, &tile?/1)
      _nothing -> []
    end
  end

  defp tile?(%{key: key, label: label, value: _value}) when is_binary(key) and is_binary(label),
    do: true

  defp tile?(_other), do: false

  ## The process

  @impl true
  def init(_opts) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        repo.config()[:telemetry_prefix] ++ [:query],
        &__MODULE__.counted/4,
        nil
      )

    {:ok,
     %{
       handler: handler,
       viewers: %{},
       topics: %{},
       due: %{},
       running: %{},
       again: MapSet.new(),
       last: %{}
     }}
  end

  @impl true
  def terminate(_reason, state), do: :telemetry.detach(state.handler)

  @doc false
  def counted(_event, _measurements, _metadata, _config) do
    case Process.get(@counting) do
      nil -> :ok
      count -> Process.put(@counting, count + 1)
    end
  end

  @impl true
  def handle_cast({:view, site_id, pid}, state) do
    ref = Process.monitor(pid)

    new_state =
      state
      |> update_in([:viewers, Access.key(site_id, %{})], &Map.put(&1, ref, pid))
      |> follow(site_id)

    {:noreply, new_state}
  end

  def handle_cast({:computed, site_id, pid, numbers, queries}, state) do
    new_state =
      case state.running[site_id] do
        ^pid ->
          Phoenix.PubSub.broadcast(
            MishkaCmsCore.PubSub,
            Topics.people_tiles(site_id),
            {:people_tiles, site_id, numbers}
          )

          :telemetry.execute(@event, %{}, %{site_id: site_id, queries: queries})

          state
          |> update_in([:running], &Map.delete(&1, site_id))
          |> put_in([:last, site_id], System.monotonic_time(:millisecond))
          |> again(site_id)

        _other ->
          state
      end

    {:noreply, new_state}
  end

  @impl true
  def handle_info({:compute, site_id}, state) do
    state = update_in(state, [:due], &Map.delete(&1, site_id))

    new_state =
      case state.viewers |> Map.get(site_id, %{}) |> Map.values() do
        [] ->
          state

        [pid | _others] ->
          send(pid, {:people_tiles_compute, site_id})
          put_in(state, [:running, site_id], pid)
      end

    {:noreply, new_state}
  end

  def handle_info({:DOWN, ref, :process, pid, _reason}, state) do
    viewers =
      for {site_id, pids} <- state.viewers,
          left = Map.delete(pids, ref),
          left != %{},
          into: %{},
          do: {site_id, left}

    lost = for {site_id, ^pid} <- state.running, do: site_id

    new_state =
      Enum.reduce(lost, %{state | viewers: viewers}, fn site_id, acc ->
        acc |> update_in([:running], &Map.delete(&1, site_id)) |> moved(site_id)
      end)

    {:noreply, new_state}
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: topic}, state),
    do: {:noreply, changed(state, Map.get(state.topics, topic, :none))}

  def handle_info({:automation_settings, site_id, _key}, state),
    do: {:noreply, changed(state, site_id)}

  def handle_info(_message, state), do: {:noreply, state}

  # A site followed once: its own topics; All sites follows every active site's, and the settings
  # of every site.
  defp follow(state, nil) do
    SiteState.get_active_sites()
    |> Enum.map(& &1.id)
    |> Enum.reduce(state, &follow(&2, &1))
    |> subscribe(Store.topics(nil), nil)
  end

  defp follow(state, site_id) do
    topics =
      Topics.cards(site_id) ++
        Topics.members(site_id) ++
        Topics.removals(site_id) ++
        Topics.people(site_id) ++
        Topics.projects(site_id) ++
        Topics.workflows(site_id) ++ Topics.bots(site_id)

    state
    |> subscribe(topics, site_id)
    |> subscribe(Store.topics(site_id) -- Store.topics(nil), site_id)
  end

  defp subscribe(state, topics, site_id) do
    Enum.reduce(topics, state, fn topic, acc ->
      case Map.has_key?(acc.topics, topic) do
        true ->
          acc

        false ->
          :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
          put_in(acc, [:topics, topic], site_id)
      end
    end)
  end

  # A change of `site_id` (nil: of every site) moves its numbers and All sites'.
  defp changed(state, :none), do: state

  defp changed(state, nil), do: Enum.reduce(Map.keys(state.viewers), state, &moved(&2, &1))

  defp changed(state, site_id), do: state |> moved(site_id) |> moved(nil)

  defp moved(state, site_id) do
    case Map.get(state.viewers, site_id, %{}) == %{} do
      true -> state
      false -> due(state, site_id)
    end
  end

  # The next computation of `site_id`: at once, or a second after the last one; a change heard
  # while one waits is taken by it, one heard while one runs by one more right after it.
  defp due(state, site_id) do
    cond do
      Map.has_key?(state.due, site_id) ->
        state

      Map.has_key?(state.running, site_id) ->
        update_in(state, [:again], &MapSet.put(&1, site_id))

      true ->
        timer = Process.send_after(self(), {:compute, site_id}, wait(state.last[site_id]))
        put_in(state, [:due, site_id], timer)
    end
  end

  # How long to wait for the next computation: none for a site never computed, else what is left
  # of the second since the last one.
  defp wait(nil), do: 0
  defp wait(last), do: max(last + @window - System.monotonic_time(:millisecond), 0)

  defp again(state, site_id) do
    case MapSet.member?(state.again, site_id) do
      true -> state |> update_in([:again], &MapSet.delete(&1, site_id)) |> due(site_id)
      false -> state
    end
  end
end
