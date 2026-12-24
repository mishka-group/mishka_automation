# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WorkflowSkips do
  @moduledoc """
  A workflow skips its runs while a connection it uses is refused (ADR 0020):

    * `refused_before_skip`, set on its Settings tab: how many times in a row one connection may
      be refused to its runs before its triggers stop starting them; empty for the site's
      "Refused calls before runs are skipped" (`MishkaAutomation.Settings.Defaults.refused_before_skip/1`);
    * `while_refused`, set beside it: `:skip` (the default) skips those starts, `:wait` keeps them
      waiting until the connection is taken again (#357, ADR 0065,
      `MishkaAutomation.WaitReason.Connection`);
    * `skipping_connection_id`, `skipping_name`, `skipping_count` and `skipping_since`: the flag
      a trigger's start reads on the workflow it has already read
      (`MishkaAutomation.Resources.Actions.Fire`), so a start asks nothing more. While it is set,
      each start is kept as a `skipped` run that names the connection, or waits, and the workflow's
      page says so.

  The engine sets the flag (`:skip_runs`) when a connection's refusals in a row reach the
  workflow's number (`MishkaAutomation.Connection.Skips.refused/2`), and clears it
  (`:stop_skipping`) for every workflow of the connection when the connection works again: a
  passed "Test it", a new secret, a change of "Who may use it", a call the other side takes, or
  the trial call it makes every 15 minutes (`MishkaAutomation.Connection.Skips.cleared/1`).
  A run started by hand is never skipped. Both writes are the engine's: a person, a master too,
  is refused them (the workflow's policies), as `skip_runs` takes a connection's id.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  actions do
    update :skip_runs do
      description "The engine: its triggers' starts are skipped while the connection is refused."
      require_atomic? false
      accept []

      argument :connection_id, :uuid, allow_nil?: false
      argument :name, :string, allow_nil?: false, constraints: [max_length: 120]
      argument :count, :integer, allow_nil?: false, constraints: [min: 1]

      change set_attribute(:skipping_connection_id, arg(:connection_id))
      change set_attribute(:skipping_name, arg(:name))
      change set_attribute(:skipping_count, arg(:count))
      change set_attribute(:skipping_since, &DateTime.utc_now/0)
    end

    update :stop_skipping do
      description "The engine: the connection works again, so its triggers start runs again."
      require_atomic? false
      accept []
      change set_attribute(:skipping_connection_id, nil)
      change set_attribute(:skipping_name, nil)
      change set_attribute(:skipping_count, nil)
      change set_attribute(:skipping_since, nil)
      change MishkaAutomation.Resources.Changes.LetWaitingBegin
    end
  end

  calculations do
    calculate :starts_refused,
              :boolean,
              expr(
                not is_nil(skipping_connection_id) and
                  (while_refused == :skip or fragment("? = '{}'", waits_for))
              ) do
      description "Whether a refused connection is what its page tells first: it skips its starts, or none waits for that connection yet. One that waits is told as waiting (ADR 0065)."
    end
  end

  attributes do
    attribute :refused_before_skip, :integer do
      public? true
      constraints min: 1, max: 100

      description "How many times in a row one connection may be refused to its runs before its triggers' starts are skipped; empty for the site's."
    end

    attribute :while_refused, :atom do
      public? true
      allow_nil? false
      default :skip
      constraints one_of: [:skip, :wait]

      description "What its triggers' starts do while a connection it uses is refused: they are skipped, or they wait and go on in order when the connection is taken again."
    end

    attribute :skipping_name, :string do
      public? true
      constraints max_length: 120
      description "That connection's name as it was when the skipping began."
    end

    attribute :skipping_count, :integer do
      public? true
      constraints min: 1
      description "How many times in a row that connection was refused when the skipping began."
    end

    attribute :skipping_since, :utc_datetime_usec do
      public? true
      description "When its triggers' starts began to be skipped."
    end
  end

  relationships do
    belongs_to :skipping_connection, MishkaAutomation.Connection do
      public? true
      attribute_writable? true

      description "The connection whose refusals skip its triggers' starts; nil while they start, and once it is deleted."
    end
  end
end
