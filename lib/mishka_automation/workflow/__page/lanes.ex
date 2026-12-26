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
    * `state_counts/1` and `scope_counts/1`, the counts on the state chips, the Board's columns and
      their "<n> more", and on Archived: the workflows the read finds under its search and its
      other filters (gervaz leaves out the counted filter's own value), all of them one aggregate
      read.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Resources.Fragments.WorkflowNeeds

  @states [:healthy, :failing, :waiting, :running, :paused, :draft]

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

  @doc """
  The number of workflows `query` finds in each shown state, by its word: under its search and
  filters, of the workflows that are not archived.
  """
  @spec state_counts(Ash.Query.t()) :: %{String.t() => non_neg_integer()}
  def state_counts(query) do
    aggregates =
      for state <- @states,
          do: {state, :count, query: Ash.Query.filter(query.resource, shown_state == ^state)}

    query
    |> base()
    |> Ash.Query.filter(state != :archived)
    |> aggregate(aggregates)
  end

  @doc "The number of active and of archived workflows `query` finds under its search and filters."
  @spec scope_counts(Ash.Query.t()) :: %{String.t() => non_neg_integer()}
  def scope_counts(query) do
    aggregates = [
      {:active, :count, query: Ash.Query.filter(query.resource, state != :archived)},
      {:archived, :count, query: Ash.Query.filter(query.resource, state == :archived)}
    ]

    query
    |> base()
    |> aggregate(aggregates)
  end

  defp base(query), do: Ash.Query.unset(query, [:sort, :limit, :offset, :load])

  defp aggregate(query, aggregates) do
    case Ash.aggregate(query, aggregates) do
      {:ok, counts} -> Map.new(counts, fn {name, count} -> {to_string(name), count || 0} end)
      {:error, _error} -> %{}
    end
  end
end
