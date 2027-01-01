# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Needs.Waiters do
  @moduledoc """
  Who cannot run without one thing on a site, and what waits for it now, for the page of that thing: a
  tool's page asks it for `"tool:blog:blog_post:publish"` (`MishkaAutomation.Engine.Needs`, #348).

  One query while nothing waits; three more once something does. It looks where its *scope* says
  (`MishkaAutomation.Hub.Numbers.scope/2`): at one site's own workflows, or for a master on All sites at
  every site's.
  """

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.{Run, Workflow}

  @shown 5

  @typedoc "One workflow that waits: how many of its starts wait for the thing, and how many of its runs at a step."
  @type waiter :: %{
          id: String.t(),
          name: String.t(),
          starts: non_neg_integer(),
          runs: non_neg_integer()
        }

  @typedoc """
  `live`: how many live workflows cannot start without it; `waiting`: how many workflows wait for it,
  the first few by name in `workflows`; `starts` and `runs`: how many of all of them wait.
  """
  @type t :: %{
          live: non_neg_integer(),
          waiting: non_neg_integer(),
          starts: non_neg_integer(),
          runs: non_neg_integer(),
          workflows: [waiter()]
        }

  @doc "Nobody needs it and nothing waits: what a page shows before it read."
  @spec none() :: t()
  def none, do: %{live: 0, waiting: 0, starts: 0, runs: 0, workflows: []}

  @doc "Who in `scope` needs `need`, and what waits for it, see the moduledoc; `none/0` with no scope."
  @spec of(Needs.need(), Numbers.scope()) :: t()
  def of(_need, nil), do: none()

  def of(need, scope) do
    counts =
      Workflow
      |> every(:master_list, scope)
      |> Ash.aggregate!(
        [{:live, :count, query: live(need)}, {:waiting, :count, query: waiting(need)}],
        opts(scope)
      )

    none() |> Map.merge(counts) |> with_waiting(need, scope)
  end

  # A site's rows on its tenant; a master's every site's, through `master_read`.
  defp every(resource, _master_read, site_id) when is_binary(site_id), do: Ash.Query.new(resource)

  defp every(resource, master_read, master) do
    resource
    |> Ash.Query.for_read(master_read, %{}, opts(master))
    |> Ash.Query.unset([:load, :sort])
  end

  defp opts(site_id) when is_binary(site_id), do: [tenant: site_id, authorize?: false]
  defp opts(master), do: [actor: master, authorize?: false]

  @doc "Whether a workflow of `site_id`, an archived one too, waits for `need` now. One read."
  @spec any?(Needs.need(), String.t()) :: boolean()
  def any?(need, site_id) do
    Workflow
    |> Ash.Query.filter(fragment("? @> ARRAY[?::text]", waits_for, ^need))
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  defp with_waiting(%{waiting: 0} = found, _need, _scope), do: found

  defp with_waiting(found, need, scope) do
    of_runs = Run |> every(:engine_read, scope) |> Ash.Query.filter(workflow.state != :archived)
    starts = Ash.Query.filter(of_runs, ^held(need))
    runs = Ash.Query.filter(of_runs, ^stopped(need))

    %{
      found
      | starts: Ash.count!(starts, opts(scope)),
        runs: Ash.count!(runs, opts(scope)),
        workflows: first(need, scope)
    }
  end

  defp first(need, scope) do
    Workflow
    |> every(:master_list, scope)
    |> waiting(need)
    |> Ash.Query.select([:id, :name])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.limit(@shown)
    |> Ash.Query.aggregate(:starts, :count, :runs,
      query: [filter: held(need)],
      multitenancy: :bypass
    )
    |> Ash.Query.aggregate(:waits, :count, :runs,
      query: [filter: stopped(need)],
      multitenancy: :bypass
    )
    |> Ash.read!(opts(scope))
    |> Enum.map(
      &%{id: &1.id, name: &1.name, starts: &1.aggregates.starts, runs: &1.aggregates.waits}
    )
  end

  defp live(need) do
    Ash.Query.filter(
      Workflow,
      state == :active and
        fragment(
          "EXISTS (SELECT 1 FROM jsonb_each(?->'starts') AS s WHERE s.value @> to_jsonb(?::text))",
          live_version.needs,
          ^need
        )
    )
  end

  # An archived workflow keeps what it waited for, and runs nothing.
  defp waiting(query \\ Workflow, need) do
    Ash.Query.filter(
      query,
      state != :archived and fragment("? @> ARRAY[?::text]", waits_for, ^need)
    )
  end

  defp held(need) do
    Ash.Expr.expr(
      state == :held and held_for == :needs and fragment("? @> ARRAY[?::text]", needs, ^need)
    )
  end

  # A run whose branches wait for the same thing is one run.
  defp stopped(need) do
    Ash.Expr.expr(
      exists(
        waits,
        state == :open and purpose == :needs and fragment("? @> ARRAY[?::text]", needs, ^need)
      )
    )
  end
end
