# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.CardSettings do
  @moduledoc """
  Registers the site's defaults for decision cards (#30, "Reminders and end times") with the
  Settings page through the `settings:register` mishka_installer hook, under the **Automation**
  tab, group **Decisions**, each a value for every site that a site may change for itself
  (`scope: :both`). The keys and how they are read are `MishkaAutomation.Decisions.Settings`'s; the
  Decisions page edits the same keys in its own form.

  Next to them, a person's own switch under Preferences: whether the cards they are asked also arrive in
  their chat (`MishkaAutomation.Decisions.Settings.chat_pref/0`).

  Gated by the decision area: whoever may answer cards on a site may set when they are reminded.
  """

  use MishkaInstaller.Event.Hook, event: "settings:register", initial: %{priority: 46}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Decisions.Settings, as: Cards
  alias MishkaCmsCore.{Notify, Settings}

  @permission ["admin:dashboard:automation:decision", "admin:dashboard:automation:settings"]

  @impl true
  def call(%{definitions: definitions} = data),
    do: {:reply, %{data | definitions: definitions ++ definitions()}}

  def call(data), do: {:reply, data}

  @doc "The card settings' definitions."
  @spec definitions() :: [map()]
  def definitions do
    keys = Cards.keys()
    defaults = Cards.defaults()

    common = [
      category: "automation",
      group: gettext_noop("Decisions"),
      scope: :both,
      source: :plugin,
      permission: @permission
    ]

    [
      Settings.define(
        keys.remind_after,
        :select,
        common ++
          [
            default: defaults.remind_after,
            options: [
              {gettext_noop("15 minutes"), 15},
              {gettext_noop("30 minutes"), 30},
              {gettext_noop("2 hours"), 120},
              {gettext_noop("Never"), 0}
            ],
            label: gettext_noop("Remind the people after"),
            description:
              gettext_noop(
                "When a card waits this long, the people who may answer it are reminded. Each reminder comes later than the one before, and one person gets one reminder in this time, however many cards wait."
              )
          ]
      ),
      Settings.define(
        keys.remind_most,
        :select,
        common ++
          [
            default: defaults.remind_most,
            options: [
              {gettext_noop("Once"), 1},
              {gettext_noop("3 times"), 3},
              {gettext_noop("5 times"), 5}
            ],
            label: gettext_noop("Remind at most"),
            description: gettext_noop("After the last reminder a card is quiet until it ends.")
          ]
      ),
      Settings.define(
        keys.ends_after,
        :select,
        common ++
          [
            default: defaults.ends_after,
            options: [
              {gettext_noop("1 hour"), 1},
              {gettext_noop("4 hours"), 4},
              {gettext_noop("24 hours"), 24},
              {gettext_noop("3 days"), 72}
            ],
            label: gettext_noop("A card ends after"),
            description:
              gettext_noop(
                "A workflow or a step may set its own. Then the step does what it is set to do when nobody answers."
              )
          ]
      ),
      Settings.define(
        keys.yes_lasts,
        :select,
        common ++
          [
            default: defaults.yes_lasts,
            options: [
              {gettext_noop("1 hour"), 1},
              {gettext_noop("4 hours"), 4},
              {gettext_noop("24 hours"), 24},
              {gettext_noop("3 days"), 72}
            ],
            label: gettext_noop("A yes to an agent lasts"),
            description:
              gettext_noop(
                "An agent runs what a person approved within this time, and only while the record is as the card showed it. Later it asks again."
              )
          ]
      ),
      Settings.define(
        keys.on_end,
        :select,
        common ++
          [
            default: defaults.on_end,
            options: [
              {gettext_noop("End it. The step does what it is set to do for no answer"), "stop"},
              {gettext_noop("Ask the next person in the list"), "next"},
              {gettext_noop("Ask the owner of the workflow"), "owner"}
            ],
            label: gettext_noop("When it ends")
          ]
      ),
      Settings.define(
        keys.channels,
        :list,
        common ++
          [
            default: defaults.channels,
            validate: &channels?/1,
            label: gettext_noop("Send cards to"),
            description:
              gettext_noop(
                "admin, chat, email: where cards and their reminders go. At least one. A chat gets the cards of who linked their account."
              )
          ]
      ),
      Settings.define(
        keys.quiet_hours,
        :boolean,
        common ++
          [
            default: defaults.quiet_hours,
            label: gettext_noop("Quiet hours"),
            description:
              gettext_noop(
                "Between 22:00 and 07:00 no reminder is sent. The end time keeps counting."
              )
          ]
      ),
      Notify.user_pref_definition(
        Cards.chat_pref(),
        gettext_noop("Decision cards for me in my own chat"),
        gettext_noop(
          "Only once you linked a chat account. Off, they wait for you in the admin alone."
        )
      )
    ]
  end

  @doc "Whether `channels` names at least one place a card can go, and only those."
  @spec channels?(term()) :: boolean()
  def channels?([_ | _] = channels),
    do: Enum.all?(channels, &(&1 in Cards.choices().channels))

  def channels?(_channels), do: false
end
