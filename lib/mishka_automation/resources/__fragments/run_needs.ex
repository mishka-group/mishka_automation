# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunNeeds do
  @moduledoc """
  What a held `MishkaAutomation.Run` cannot do without (#348, `MishkaAutomation.Engine.Needs`): `needs`,
  written when it is made `held` for any reason, from its version. While one of them is missing the
  start is `held_for: :needs`, whatever held it before (`:needs_missing`), and once none is it waits as
  any other start: a trigger's for its minute, a person's for a free slot (`:needs_met`). The release
  passes over the ones held for a need (`MishkaAutomation.Resources.Actions.ReleaseHeld`).

  `needs_text` says what is missing now, for a held start and for a run that waits at a step
  (`needs_at_step`), in every list and page (`MishkaAutomation.Resources.Calculations.NeedsText`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  alias MishkaAutomation.Resources.Calculations.NeedsText

  actions do
    update :needs_missing do
      description "The engine: something a start that waits its turn needs is missing now."
      accept []

      argument :also, {:array, :string},
        allow_nil?: false,
        default: [],
        description: "What it did not need when it came: a connection refused since."

      change filter(expr(state == :held and held_for not in [:needs, :guard]))
      change set_attribute(:held_for, :needs)

      change atomic_update(
               :needs,
               expr(fragment("? || ?::text[]", needs, ^arg(:also))),
               cast_atomic?: false
             )
    end

    update :needs_met do
      description "The engine: nothing the start needs is missing any more; it waits its turn."
      accept []
      change filter(expr(state == :held and held_for == :needs))

      change atomic_update(
               :held_for,
               expr(
                 if started_by_kind in [:person, :workflow] do
                   :workflow
                 else
                   :per_minute
                 end
               )
             )
    end
  end

  attributes do
    attribute :needs, {:array, :string} do
      allow_nil? false
      public? true
      default []

      description "Of a start that waits: what its steps surely need, each a reason's key and a name (`tool:blog:blog_post:publish`)."
    end
  end

  calculations do
    calculate :needs_at_step,
              {:array, :string},
              expr(
                fragment(
                  "(SELECT w.needs FROM mishka_automation_waits AS w WHERE w.run_id = ? AND w.state = 'open' AND w.purpose = 'needs' ORDER BY w.id LIMIT 1)",
                  id
                )
              ) do
      public? true

      description "What it waits for at a step, as `needs` says it; nil when it waits for nothing."
    end

    calculate :needs_text, :string, {NeedsText, of: :run} do
      public? true
      description "What it waits for that is missing now, as part of a sentence; nil for nothing."
    end
  end

  aggregates do
    exists :waits_for_need, :waits do
      public? true
      filter expr(purpose == :needs and state == :open)
      multitenancy :bypass
      authorize? false

      description "Whether it waits at a step for something the step cannot run without, such as a tool that is off."
    end
  end
end
