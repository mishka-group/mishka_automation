# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Needs.Waiters do
  @moduledoc """
  Who cannot run without one thing on a site, and what waits for it now, for the page of that thing: a
  tool's page asks it for `"tool:blog:blog_post:publish"` (`MishkaAutomation.Engine.Needs`, #348).

  One query while nothing waits; three more once something does. The site's own workflows only.
  """

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Engine.Needs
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

  @doc "Nobody needs it and nothing waits: what a page shows before it read, and on All sites."
  @spec none() :: t()
  def none, do: %{live: 0, waiting: 0, starts: 0, runs: 0, workflows: []}

  @doc "Who on `site_id` needs `need`, and what waits for it, see the moduledoc; `none/0` with no site."
  @spec of(Needs.need(), String.t() | nil) :: t()
  def of(_need, nil), do: none()

  def of(need, site_id) do
    opts = [tenant: site_id, authorize?: false]

    counts =
      Ash.aggregate!(
        Workflow,
        [{:live, :count, query: live(need)}, {:waiting, :count, query: waiting(need)}],
        opts
      )

    none() |> Map.merge(counts) |> with_waiting(need, opts)
  end

  @doc "Whether a workflow of `site_id`, an archived one too, waits for `need` now. One read."
  @spec any?(Needs.need(), String.t()) :: boolean()
  def any?(need, site_id) do
    Workflow
    |> Ash.Query.filter(fragment("? @> ARRAY[?::text]", waits_for, ^need))
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  defp with_waiting(%{waiting: 0} = found, _need, _opts), do: found

  defp with_waiting(found, need, opts) do
    starts = Ash.Query.filter(Run, workflow.state != :archived and ^held(need))
    runs = Ash.Query.filter(Run, workflow.state != :archived and ^stopped(need))

    %{
      found
      | starts: Ash.count!(starts, opts),
        runs: Ash.count!(runs, opts),
        workflows: need |> waiting() |> first(need, opts)
    }
  end

  defp first(query, need, opts) do
    query
    |> Ash.Query.select([:id, :name])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.limit(@shown)
    |> Ash.Query.aggregate(:starts, :count, :runs, query: [filter: held(need)])
    |> Ash.Query.aggregate(:waits, :count, :runs, query: [filter: stopped(need)])
    |> Ash.read!(opts)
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
  defp waiting(need) do
    Ash.Query.filter(
      Workflow,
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
