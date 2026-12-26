# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Template do
  @moduledoc """
  What a new bot or a new team starts from (`MishkaAutomation.Bots.Templates`), as a plugin hands it over on
  `"automation:bots:templates"` (`MishkaAutomation.Events.bot_templates/0`).

  A `:bot` fills the form "New bot"; a person changes what they like before it is made. A `:team` names its `lead` and
  its `members` by the keys of such bots, and the `rules` its team keeps from the first day.

      %{
        key: "shop_answers",
        kind: :bot,
        label: gettext("Order questions"),
        summary: gettext("Answers where an order is."),
        name: gettext("Order helper"),
        job: gettext("Answers where an order is, from the shop's own record."),
        tools: ["shop.my_orders"]
      }
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :key, String.t(), enforce: true, derives: "validate(regex='^[a-z][a-z0-9_]{0,39}$')"
    field :kind, atom(), default: :bot, derives: "validate(enum=Atom[bot::team])"

    field :label, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=60)",
      doc: "Its name on the card to start from."

    field :summary, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=160)",
      doc: "One sentence on that card."

    field :name, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=40)",
      doc: "What the bot or the team is called until a person says another."

    field :job, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=160)"
    field :words, String.t(), derives: "validate(optional=[string, max_len=4000])"
    field :persona, String.t(), derives: "validate(optional=[string, max_len=120])"

    field :tools, list(String.t()),
      default: [],
      derives: "validate(list)",
      doc:
        "The hub's tools it may call; one that the person who makes it may not use is left out."

    field :schedule, String.t(),
      derives: "validate(optional=[string, max_len=100])",
      doc: "Its own schedule, a cron line."

    field :lead, String.t(),
      derives: "validate(optional=[string])",
      doc: "The key of a team's lead."

    field :members, list(String.t()), default: [], derives: "validate(list)"
    field :rules, list(String.t()), default: [], derives: "validate(list)"
  end
end
