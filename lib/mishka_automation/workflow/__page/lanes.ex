# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Page.Lanes do
  @moduledoc """
  What the Workflows list (#28) reads beyond a workflow's own fields, for the filters of its
  gervaz table in `MishkaAutomation.Workflow`:

    * `loads/0`, what one row of the list loads with it: the shown state, the newest run and its
      step, the last 20 runs, the share that finished well, how it starts and its steps, its
      project, site and owner, and the reader's role in its project. Aggregates and calculations
      are part of the read; the newest run, the last 20 runs, the project, the site and the owner
      are one read each for the whole page.
    * `search/3`, the search box: every word in the name or the project's name, or naming how it
      starts. The owner's address is not searched: a site's admin without the users area may not
      read it.
    * `state_counts/1` and `scope_counts/1`, the counts on the state chips and on Archived: the
      counters of the sites the reader sees, whatever the other filters are, each one count of one
      aggregate read.
    * `totals/1`, what the Automation dashboard says: how many workflows the reader sees and how
      many of them are drafts, in one aggregate read.
  """

  require Ash.Query

  @states [:healthy, :failing, :waiting, :running, :paused, :draft]

  @doc "The shown states of a workflow that is not archived, as the chips list them."
  @spec states() :: [atom()]
  def states, do: @states

  @doc "What one row of the list loads (see the moduledoc)."
  @spec loads() :: list()
  def loads do
    [
      :shown_state,
      :trigger,
      :trigger_kind,
      :start_count,
      :step_count,
      :well_share,
      :run_count,
      :runs_today,
      :actor_role,
      :project,
      :site,
      owner: [:email],
      paused_by: [:email],
      archived_by: [:email],
      latest_run: [:current_step_name],
      recent_runs: [:state, :asked],
      live_version: [:definition]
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
      like = "%" <> escape(word) <> "%"
      started = kinds.(word)

      Ash.Query.filter(
        query,
        ilike(name, ^like) or ilike(project.name, ^like) or trigger_kind in ^started
      )
    end)
  end

  def search(query, _text, _kinds), do: query

  defp escape(word), do: String.replace(word, ~r/([\\%_])/, "\\\\\\1")

  @doc "The number of workflows in each shown state, by its word, for the reader of `query`."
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

  @doc "The number of active and of archived workflows, for the reader of `query`."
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

  @doc """
  How many workflows `user` reads, and how many of them are drafts (never published): one site's
  for a site user or a master with one site picked, every site's for a master on All sites
  (`MishkaAutomation.Run.List.read/2`). One aggregate read.
  """
  @spec totals(map()) ::
          {:ok, %{workflows: non_neg_integer(), drafts: non_neg_integer()}}
          | {:error, term()}
  def totals(user) do
    opts = [actor: user, tenant: user.site_id]

    aggregates = [
      {:workflows, :count, query: Ash.Query.new(MishkaAutomation.Workflow)},
      {:drafts, :count, query: Ash.Query.filter(MishkaAutomation.Workflow, state == :draft)}
    ]

    with {:ok, counts} <-
           MishkaAutomation.Workflow
           |> Ash.Query.for_read(MishkaAutomation.Run.List.read(user, :lanes), %{}, opts)
           |> Ash.Query.unset([:load])
           |> Ash.aggregate(aggregates, opts) do
      {:ok, %{workflows: counts[:workflows] || 0, drafts: counts[:drafts] || 0}}
    end
  end

  defp base(query), do: Ash.Query.unset(query, [:filter, :sort, :limit, :offset, :load])

  defp aggregate(query, aggregates) do
    case Ash.aggregate(query, aggregates) do
      {:ok, counts} -> Map.new(counts, fn {name, count} -> {to_string(name), count || 0} end)
      {:error, _error} -> %{}
    end
  end
end
