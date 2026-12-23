# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowNeeds do
  @moduledoc """
  What a `MishkaAutomation.Workflow` waits for (#348, `MishkaAutomation.Engine.Needs`).

    * `live_needs`: what each start of its live version surely needs, as the version keeps it, read in
      the workflow's own query, so a start asks nothing more.
    * `waits_for`: what its starts, or its runs at a step, began to wait for and its owner was told of.
      `:wait_for` adds to it, one conditional update, so of many starts and two servers one tells;
      `:needs_back` takes away what is there again. A change of a tool finds the workflows to wake by it.
    * `needing_starts`, `oldest_needing_at` and `needing_runs`: how many starts wait for it, since when,
      and how many runs wait at a step, for the pages (`needs_shown/0`), with `needs_text`, what is
      missing now, also before a start came.

  The engine alone may run these actions (the resource's policies).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPostgres.DataLayer]

  alias MishkaAutomation.Resources.Calculations.NeedsText

  @shown [
    :needs_text,
    :needing_starts,
    :oldest_needing_at,
    :needing_runs,
    :waits_for,
    :live_needs
  ]

  @doc "What a page loads to say how much of a workflow waits for something missing."
  @spec needs_shown() :: [atom()]
  def needs_shown, do: @shown

  postgres do
    custom_indexes do
      # the workflows something waits in, of every site: what a change of a tool reads
      index [:id],
        name: "mishka_automation_workflows_waits_for_index",
        where: "waits_for <> '{}'",
        all_tenants?: true
    end
  end

  actions do
    update :wait_for do
      description "The engine: its starts or runs begin to wait for `needs`; refused when they already do."
      require_atomic? false
      accept []
      argument :needs, {:array, :string}, allow_nil?: false
      change filter(expr(not fragment("? @> ?::text[]", waits_for, ^arg(:needs))))

      change atomic_update(
               :waits_for,
               expr(
                 fragment(
                   "ARRAY(SELECT DISTINCT unnest(? || ?::text[]) ORDER BY 1)",
                   waits_for,
                   ^arg(:needs)
                 )
               ),
               cast_atomic?: false
             )
    end

    update :needs_back do
      description "The engine: `needs` are there again."
      require_atomic? false
      accept []
      argument :needs, {:array, :string}, allow_nil?: false

      change atomic_update(
               :waits_for,
               expr(
                 fragment(
                   "ARRAY(SELECT n FROM unnest(?) AS n WHERE NOT n = ANY(?::text[]) ORDER BY 1)",
                   waits_for,
                   ^arg(:needs)
                 )
               ),
               cast_atomic?: false
             )
    end
  end

  attributes do
    attribute :waits_for, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "What its starts or runs wait for since its owner was told, each a reason's key and a name (`tool:blog:blog_post:publish`)."
    end
  end

  calculations do
    calculate :needs_text, :string, {NeedsText, of: :workflow} do
      public? true

      description "What its starts need and its runs wait for that is missing now, as part of a sentence; nil for nothing."
    end

    calculate :live_needs, :map, expr(live_version.needs) do
      description "What each start of its live version surely needs (`MishkaAutomation.Engine.Needs`)."
    end
  end

  aggregates do
    count :needing_starts, :runs do
      public? true
      filter expr(state == :held and held_for == :needs)
      multitenancy :bypass
      authorize? false

      description "How many of its starts wait for something they need, such as a tool that is off."
    end

    min :oldest_needing_at, :runs, :inserted_at do
      public? true
      filter expr(state == :held and held_for == :needs)
      multitenancy :bypass
      authorize? false
      description "When the oldest start that waits for something it needs came."
    end

    count :needing_runs, :runs do
      public? true
      filter expr(state == :waiting and waits_for_need)
      multitenancy :bypass
      authorize? false
      description "How many of its runs wait at a step for something the step needs."
    end
  end
end
