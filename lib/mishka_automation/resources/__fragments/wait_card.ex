# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.WaitCard do
  @moduledoc """
  A decision wait as the card of the Decisions page (#30, ADR 0007): no second table, the wait the
  engine locks, wakes on and expires is the card. What the deck filters, sorts and counts on is a
  column of its own; the rest is the `decision` map (`MishkaAutomation.Decisions.Card`).

    * `card_class`: the kind of card, a key of `MishkaAutomation.CardClasses` (`pub`, `out`,
      `risk`, `ask`, or an extension's);
    * `title`: the card's title;
    * `asked`: who may answer, as the step named them (`user:<id>`, `role:<role>`,
      `permission:<name>`);
    * `answer_kind` (`approved`, `changes`, `rejected`, `answered`), `reason_kind` (`wrong`,
      `not_now`, `should_not`, `other`), `answered_where` (`admin`), `waited_seconds` and
      `then_text`: how it was answered;
    * `remind_at` and `reminders_sent`: the next reminder and how many went.

  `MishkaAutomation.Resources.Changes.PutCard` fills them when the wait opens.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  changes do
    change MishkaAutomation.Resources.Changes.PutCard, on: [:create]
  end

  attributes do
    attribute :card_class, :string do
      public? true
      constraints max_length: 80
      description "The kind of card, a key of `MishkaAutomation.CardClasses`."
    end

    attribute :title, :string do
      public? true
      constraints max_length: 160
    end

    attribute :asked, {:array, :string} do
      public? true
      allow_nil? false
      default []

      description "Who may answer, as the step named them: `user:<id>`, `role:<role>`, `permission:<name>`."
    end

    attribute :answer_kind, :atom do
      public? true
      constraints one_of: [:approved, :changes, :rejected, :answered]
    end

    attribute :reason_kind, :atom do
      public? true
      constraints one_of: [:wrong, :not_now, :should_not, :other]
    end

    attribute :answered_where, :atom do
      public? true
      constraints one_of: [:admin]
    end

    attribute :waited_seconds, :integer, public?: true, constraints: [min: 0]

    attribute :then_text, :string do
      public? true
      constraints max_length: 300
      description "What the run did next, in one sentence."
    end

    attribute :remind_at, :utc_datetime_usec, public?: true

    attribute :reminders_sent, :integer do
      public? true
      allow_nil? false
      default 0
      constraints min: 0
    end
  end
end
