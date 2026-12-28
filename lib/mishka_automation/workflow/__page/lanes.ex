# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.Lanes do
  @moduledoc """
  What the Workflows list (#28) reads beyond a workflow's own fields, for the filters of its
  gervaz table in `MishkaAutomation.Workflow`:

    * `loads/0`, what one row of the list loads with it: the shown state, the newest run and its
      step, the last 20 runs, the share that finished well and what a run costs, how it starts and its steps, its
      project, site and owner, and the reader's role in its project. Aggregates and calculations
      are part of the read; the newest run, the last 20 runs, the project, the site and the owner
      are one read each for the whole page.
    * `search/3`, the search box: every word in the name or the project's name, or naming how it
      starts. The owner's address is not searched: a site's admin without the users area may not
      read it.
    * `counts/2`, the numbers on the state chips, the Board's columns, their "<n> more" and Archived:
      the workflows found under the list's search and its other filters (gervaz leaves out the
      counted filter's own value). The states are one aggregate read, and the archived ones, which
      no list but theirs holds, one of their own.
    * `order/2`, `order_word/1`, `turned/1` and `sort/1`, the orders a person picks the list in:
      their word in the address (`changed`, `changed:asc`) and the fields the table sorts by, each
      ending with the id so that no page repeats or loses a row.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Resources.Fragments.WorkflowNeeds
  alias MishkaAutomation.Workflow
  alias MishkaGervaz.Resource.Info.Table
  alias MishkaGervaz.Table.Web.DataLoader.QueryBuilder

  @states [:healthy, :failing, :waiting, :running, :paused, :draft]
  # Each order's word, the field it sorts by and the direction it starts with.
  @orders [
    created: {:inserted_at, :desc},
    changed: {:updated_at, :desc},
    name: {:name_in_order, :asc},
    needs: {:urgency, :asc}
  ]
  @newest {:created, :desc}

  @doc "The shown states of a workflow that is not archived, as the chips list them."
  @spec states() :: [atom()]
  def states, do: @states

  @doc "What one row of the list loads (see the moduledoc)."
  @spec loads() :: list()
  def loads do
    WorkflowNeeds.needs_shown() ++
      [
        :waiting_starts,
        :oldest_waiting_at,
        :gathering_events,
        :oldest_gathering_at,
        :turned_away_now,
        :turned_away_before,
        :turned_away_today,
        :too_old_today,
        :shown_state,
        :trigger,
        :trigger_kind,
        :start_count,
        :step_count,
        :well_share,
        :run_count,
        :runs_today,
        :actor_role,
        :run_costs,
        :project,
        :site,
        owner: [:email, :name],
        paused_by: [:email, :name],
        archived_by: [:email, :name],
        latest_run: [:current_step_name],
        recent_runs: [:state, :asked, :warned]
      ]
  end

  @doc """
  What one row of one site's list loads: `loads/0` and the names of its owner and of who paused or
  archived it, which name a master too (`MishkaAutomation.People`). A read across every site finds
  a master's account by itself.
  """
  @spec site_loads() :: list()
  def site_loads, do: [:owner_text, :paused_by_text, :archived_by_text | loads()]

  @doc """
  Keeps the workflows each word of `text` finds in the name or the project's name, or that start
  in one of `kinds.(word)`, the trigger kinds whose words hold that word.
  """
  @spec search(Ash.Query.t(), String.t(), (String.t() -> [String.t()])) :: Ash.Query.t()
  def search(query, text, kinds) when is_binary(text) do
    text
    |> String.split()
    |> Enum.take(8)
    |> Enum.reduce(query, fn word, query ->
      like = "%" <> Value.escape_like(word) <> "%"
      started = kinds.(word)

      Ash.Query.filter(
        query,
        ilike(name, ^like) or ilike(project.name, ^like) or trigger_kind in ^started
      )
    end)
  end

  def search(query, _text, _kinds), do: query

  @doc "The choices of the filter by what of a workflow is published."
  @spec version_options() :: [{String.t(), String.t()}]
  def version_options,
    do: [
      {gettext("Changes not published"), "changes"},
      {gettext("Live as it is"), "live"},
      {gettext("Never published"), "never"}
    ]

  @doc "Keeps the workflows of one of `version_options/0`."
  @spec of_version(Ash.Query.t(), String.t()) :: Ash.Query.t()
  def of_version(query, "changes"),
    do: Ash.Query.filter(query, not is_nil(live_version_id) and unpublished)

  def of_version(query, "live"),
    do: Ash.Query.filter(query, not is_nil(live_version_id) and not unpublished)

  def of_version(query, "never"), do: Ash.Query.filter(query, is_nil(live_version_id))
  def of_version(query, _other), do: query

  @typedoc "An order of the list: what it is sorted by, and which way."
  @type order :: {:created | :changed | :name | :needs, :asc | :desc}

  @doc """
  What a list may be sorted by, in the order the page offers it. The archived ones are all of one
  state, so without `states?` there is no `:needs`.
  """
  @spec orders(boolean()) :: [atom()]
  def orders(true), do: Keyword.keys(@orders)
  def orders(false), do: @orders |> Keyword.keys() |> List.delete(:needs)

  @doc """
  The order an address's `sort` names, `<word>` for the direction it starts with or
  `<word>:asc|desc`: the newest first for none, for words that name none and for `needs` where it is
  not offered (`orders/1`).

      iex> MishkaAutomation.Workflow.Page.Lanes.order("changed:asc", true)
      {:changed, :asc}
      iex> MishkaAutomation.Workflow.Page.Lanes.order("level", true)
      {:created, :desc}
  """
  @spec order(term(), boolean()) :: order()
  def order(text, states?) when is_binary(text) do
    states?
    |> orders()
    |> Enum.flat_map(&[start(&1), turned(start(&1))])
    |> Enum.find(@newest, &(text in words(&1)))
  end

  def order(_none, _states?), do: @newest

  @doc """
  The words of `order` in the address, nil for the newest first, which needs none.

      iex> MishkaAutomation.Workflow.Page.Lanes.order_word({:name, :desc})
      "name:desc"
  """
  @spec order_word(order()) :: String.t() | nil
  def order_word(@newest), do: nil
  def order_word(order), do: order |> words() |> hd()

  @doc "`order` the other way round. What needs a person first has one way only."
  @spec turned(order()) :: order()
  def turned({:needs, _asc}), do: {:needs, :asc}
  def turned({by, :asc}), do: {by, :desc}
  def turned({by, :desc}), do: {by, :asc}

  defp start(by), do: {by, elem(@orders[by], 1)}

  defp words({by, direction} = order) do
    full = "#{by}:#{direction}"
    if order == start(by), do: [to_string(by), full], else: [full]
  end

  @doc """
  The fields the table sorts by for `order`, each a `sort_field` of its columns, and
  `sorted_by/1` the order of a table's fields. What needs a person first has the newest first in
  each state.

  `updated_at` is a person's or an agent's change: what the engine writes on a workflow leaves it
  (`MishkaAutomation.Workflow`).

      iex> MishkaAutomation.Workflow.Page.Lanes.sort({:changed, :asc})
      [updated_at: :asc, id: :asc]
  """
  @spec sort(order()) :: [{atom(), :asc | :desc}]
  def sort({:needs, _asc}), do: [urgency: :asc, inserted_at: :desc, id: :desc]
  def sort({by, direction}), do: [{elem(@orders[by], 0), direction}, {:id, direction}]

  @doc "The order `sort/1` made these fields for."
  @spec sorted_by([{atom(), :asc | :desc}]) :: order()
  def sorted_by([{field, direction} | _rest]) do
    {by, _field} = Enum.find(@orders, &match?({_by, {^field, _start}}, &1))
    {by, direction}
  end

  @doc """
  The numbers over the list, by their word: the workflows `query` finds in each shown state, and
  under `"archived"` the archived ones that the same search and filters find. `query` and `context`
  are what gervaz gives a filter's `counts`. The archived view asks for its own number only, as no
  archived workflow has a shown state.
  """
  @spec counts(Ash.Query.t(), map()) :: %{String.t() => non_neg_integer()}
  def counts(query, %{archive_status: :archived}), do: archived_count(query)

  def counts(query, %{master_user?: master?} = context) do
    read = if master?, do: :master_archived, else: :archived

    archived =
      Workflow
      |> Ash.Query.new()
      |> QueryBuilder.Default.apply_filters_to_query(
        context.filter_values,
        Table.filters(Workflow),
        nil
      )
      |> Ash.Query.for_read(read, %{},
        actor: context.current_user,
        tenant: context.current_user.site_id
      )

    Map.merge(state_counts(query), archived_count(archived))
  end

  defp archived_count(query) do
    case Ash.count(query) do
      {:ok, count} -> %{"archived" => count}
      {:error, _error} -> %{}
    end
  end

  @doc "The number of workflows `query` finds in each shown state, by its word."
  @spec state_counts(Ash.Query.t()) :: %{String.t() => non_neg_integer()}
  def state_counts(query) do
    aggregates =
      for state <- @states,
          do: {state, :count, query: Ash.Query.filter(query.resource, shown_state == ^state)}

    query
    |> Ash.Query.unset([:sort, :limit, :offset, :load])
    |> Ash.aggregate(aggregates)
    |> case do
      {:ok, counts} -> Map.new(counts, fn {name, count} -> {to_string(name), count || 0} end)
      {:error, _error} -> %{}
    end
  end
end
