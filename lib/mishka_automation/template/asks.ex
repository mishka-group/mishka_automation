# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Asks do
  @moduledoc """
  The answers templates share, as guarded_struct fragments, so a template's questions name only
  what is its own. Their keys are `MishkaAutomation.Template.Questions`':

    * `MishkaAutomation.Template.Asks.Approver`: who answers its cards (`approver_key/1`);
    * `MishkaAutomation.Template.Asks.Card`: the card's text, how long it waits and what an
      approval does when nobody answers (`card_keys/0`);
    * `MishkaAutomation.Template.Asks.Schedule`: the cron line, the time zone and what a missed
      time does (`schedule_keys/0`). The template keeps `how_often` itself, since its default is
      the template's, and checks them together with `Questions.check_schedule/1`.

      use GuardedStruct,
        fragments: [MishkaAutomation.Template.Asks.Approver, MishkaAutomation.Template.Asks.Card]
  """
end

defmodule MishkaAutomation.Template.Asks.Approver do
  @moduledoc "Who answers a template's cards, see `MishkaAutomation.Template.Asks`."
  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct authorized_fields: true do
    field :approver, String.t(),
      default: "role:editor",
      derives:
        "sanitize(trim) validate(string, not_empty, max_len=160, regex=^(user|role|permission):[A-Za-z0-9_:*.-]{1,120}$)"
  end
end

defmodule MishkaAutomation.Template.Asks.Card do
  @moduledoc "How a template's card waits, see `MishkaAutomation.Template.Asks`."
  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct authorized_fields: true do
    field :prompt, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=2000])"

    field :timeout_hours, integer(),
      derives: "validate(optional=[integer, min_len=1, max_len=720])"

    field :on_timeout, String.t(),
      default: "reject",
      derives: "sanitize(trim) validate(enum=String[reject::approve::fail])"
  end
end

defmodule MishkaAutomation.Template.Asks.Schedule do
  @moduledoc "When a scheduled template starts, see `MishkaAutomation.Template.Asks`."
  use Spark.Dsl.Fragment, of: GuardedStruct
  import GuardedStruct, only: [guardedstruct: 2]

  guardedstruct authorized_fields: true do
    field :cron, String.t(),
      derives: "sanitize(trim, squish) validate(optional=[string, max_len=120])"

    field :timezone, String.t(),
      default: "Etc/UTC",
      derives: "sanitize(trim) validate(string, not_empty, max_len=64)"

    field :missed, String.t(),
      default: "once",
      derives: "sanitize(trim) validate(enum=String[once::skip::each])"
  end
end
