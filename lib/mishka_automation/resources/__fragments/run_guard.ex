# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.RunGuard do
  @moduledoc """
  A `MishkaAutomation.Run` that words from outside started over a limit of its door (#392, `MishkaAutomation.Guard.Limits`):
  `held_for: :guard`, with the sentence why (`held_why`), when it may begin by itself (`held_until`, nil: when a person says so) and
  the hash of who wrote the words (`held_writer`), never their name. It keeps the door that started it (`trigger_id`), whose
  money for the day its model calls count in. So does a run it starts with "Run another workflow".

  It begins by itself at `held_until` (`MishkaAutomation.Guard.Held.due/1`), or when a person says so: for all of a door on
  its card, or one on its page (`:let_begin`), which lifts the limit and nothing else. Only a person does, never a run nor an
  agent of the hub. Then it waits its turn as any start. One that waits for a person longer than "A start waits at most" ends.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPostgres.DataLayer]

  alias MishkaAutomation.Resources.Changes.LetBegin
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    update :let_begin do
      description "A person lets a start begin that a limit on words from outside holds. What it may do stays as it is."
      require_atomic? false
      accept []
      validate {TenantContext, require_master: false}
      change LetBegin
    end

    update :master_let_begin do
      description "A person lets a start begin that a limit on words from outside holds, on any site: a master."
      require_atomic? false
      accept []
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change LetBegin
    end

    update :guard_over do
      description "The engine: a start held by a limit on words from outside waits its turn as any other now."
      accept []
      change filter(expr(state == :held and held_for == :guard))
      change set_attribute(:held_for, :per_minute)
      change set_attribute(:held_until, &DateTime.utc_now/0)
    end
  end

  attributes do
    attribute :trigger_id, :uuid do
      public? true

      description "The trigger that started it, or started the run it is a part of; nil for one a person started."
    end

    attribute :held_why, :string do
      public? true
      constraints max_length: 500
      description "Why a limit on words from outside holds it, in one sentence."
    end

    attribute :held_until, :utc_datetime_usec do
      public? true

      description "When a start held by a limit may begin by itself, and since when it may once it does; nil for one that waits for a person."
    end

    attribute :held_writer, :string do
      constraints max_length: 80

      description "The hash of who wrote the words of a held start (`MishkaAutomation.Guard.Limits.writer/2`), never their name."
    end
  end

  postgres do
    custom_indexes do
      index [:trigger_id],
        name: "mishka_automation_runs_guard_index",
        where: "state = 'held' AND held_for = 'guard'",
        all_tenants?: true
    end
  end
end
