# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.RulesForm do
  @moduledoc """
  "Reminders and end times" on the Decisions page (#30): one gervaz form over a resource with no
  table, the site's defaults for every card (`MishkaAutomation.Decisions.Settings`).

  The page opens it with the site's values (`MishkaAutomation.Decisions.Settings.get/1`) in its
  `defaults`. Saving writes each one that changed as the person (`MishkaCmsCore.Settings.put_as/4`), for their
  own site, or for every site when a master saves; a form that names no place to send cards to is
  refused under that field and nothing is saved. Each field says whether its value is the site's own,
  every site's or built in (`source_text/2`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Decisions.RulesForm
  alias MishkaAutomation.Meanwhile

  mishka_gervaz do
    form do
      identity do
        name :card_rules
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :rules do
          fields [
            :opened,
            :remind_after,
            :remind_most,
            :ends_after,
            :on_end,
            :channels,
            :quiet_hours
          ]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened, :hidden

        field :remind_after, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "15 minutes"), "15"},
              {dgettext("mishka_gervaz", "30 minutes"), "30"},
              {dgettext("mishka_gervaz", "2 hours"), "120"},
              {dgettext("mishka_gervaz", "Never"), "0"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Remind the people after") end
            description &RulesForm.source_text(&1, :remind_after)
          end
        end

        field :remind_most, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "Once"), "1"},
              {dgettext("mishka_gervaz", "3 times"), "3"},
              {dgettext("mishka_gervaz", "5 times"), "5"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Remind at most") end

            description fn state ->
              RulesForm.source_text(state, :remind_most) <>
                " " <>
                dgettext(
                  "mishka_gervaz",
                  "Each reminder comes later than the one before. One person gets one reminder in this time, however many cards wait. After the last one a card is quiet until it ends."
                )
            end
          end
        end

        field :ends_after, :select do
          options fn ->
            [
              {dgettext("mishka_gervaz", "1 hour"), "1"},
              {dgettext("mishka_gervaz", "4 hours"), "4"},
              {dgettext("mishka_gervaz", "24 hours"), "24"},
              {dgettext("mishka_gervaz", "3 days"), "72"}
            ]
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "A card ends after") end
            description &RulesForm.source_text(&1, :ends_after)
          end
        end

        field :on_end, :select do
          options fn ->
            [
              {dgettext(
                 "mishka_gervaz",
                 "End it. The step does what it is set to do for no answer"
               ), "stop"},
              {dgettext("mishka_gervaz", "Ask the next person in the list"), "next"},
              {dgettext("mishka_gervaz", "Ask the owner of the workflow"), "owner"}
            ]
          end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "When it ends") end
            description &RulesForm.source_text(&1, :on_end)
          end
        end

        field :channels, :multi_select do
          required true

          options fn ->
            [
              {dgettext("mishka_gervaz", "The admin"), "admin"},
              {dgettext("mishka_gervaz", "Chat"), "chat"},
              {dgettext("mishka_gervaz", "Email"), "email"}
            ]
          end

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Send cards to") end

            description fn state ->
              dgettext(
                "mishka_gervaz",
                "A card can be answered from a chat by a person who linked their account. A risky one is answered in the admin only."
              ) <> " " <> RulesForm.source_text(state, :channels)
            end
          end
        end

        field :quiet_hours, :toggle do
          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Quiet hours") end
            description &RulesForm.source_text(&1, :quiet_hours)

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Between 22:00 and 07:00 no reminder is sent. The end time keeps counting."
              )
            end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Saves the site's defaults for every decision card: when a reminder goes and how many times at most, when a card ends and what then, where cards are sent and the quiet hours. Without `remind_most` the number of times stays as it is."
      accept [:opened, :remind_after, :remind_most, :ends_after, :on_end, :channels, :quiet_hours]
      manual MishkaAutomation.Decisions.RulesForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id

    attribute :opened, :string do
      public? true
      constraints trim?: false, max_length: 5_000
      description "What was kept when the form opened (`MishkaAutomation.Meanwhile`)."
    end

    attribute :remind_after, :integer, public?: true
    attribute :remind_most, :integer, public?: true, constraints: [min: 1]
    attribute :ends_after, :integer, public?: true
    attribute :on_end, :string, public?: true
    attribute :channels, {:array, :string}, public?: true
    attribute :quiet_hours, :boolean, public?: true
  end

  @doc "What the form opens with: `rules` (`MishkaAutomation.Decisions.Settings.get/1`) as it draws them."
  @spec defaults(MishkaAutomation.Decisions.Settings.t()) :: map()
  def defaults(rules) do
    kept = kept(rules)
    Map.put(kept, :opened, Meanwhile.opened(kept))
  end

  @doc """
  What stands under the field `name`: whether its value is the site's own, every site's or built in, as
  the form's `defaults` say it under `:sources` (`MishkaAutomation.Decisions.Settings.sources/1`).
  """
  @spec source_text(map(), atom()) :: String.t()
  def source_text(state, name) do
    case state.defaults[:sources][name] do
      :site -> gettext("Set for this site.")
      :every_site -> gettext("Set for every site.")
      _built_in -> gettext("Built in, nobody changed it.")
    end
  end

  @doc "The site's `rules` by the fields of the form."
  @spec kept(MishkaAutomation.Decisions.Settings.t()) :: map()
  def kept(rules) do
    %{
      remind_after: to_string(rules.remind_after),
      remind_most: to_string(rules.remind_most),
      ends_after: to_string(rules.ends_after),
      on_end: rules.on_end,
      channels: rules.channels,
      quiet_hours: rules.quiet_hours
    }
  end
end

defmodule MishkaAutomation.Decisions.RulesForm.Save do
  @moduledoc """
  Writes the values of `MishkaAutomation.Decisions.RulesForm` that changed, each as the person, for its site
  (`MishkaAutomation.Helpers.FormSite`: their own, every site for a master on All sites); with no channel it writes nothing and says so under Send cards
  to. A switch left off is not posted, so Quiet hours is saved as off when the form does not name
  it.
  """
  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Decisions.{RulesForm, Settings}
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Meanwhile

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    values = %{
      remind_after: Ash.Changeset.get_attribute(changeset, :remind_after),
      remind_most: Ash.Changeset.get_attribute(changeset, :remind_most),
      ends_after: Ash.Changeset.get_attribute(changeset, :ends_after),
      on_end: Ash.Changeset.get_attribute(changeset, :on_end),
      channels: Ash.Changeset.get_attribute(changeset, :channels) || [],
      quiet_hours: Ash.Changeset.get_attribute(changeset, :quiet_hours) == true
    }

    with :ok <- some_channel(values.channels),
         {:ok, site_id} <- site(changeset.tenant, actor),
         now = site_id |> Settings.get() |> RulesForm.kept(),
         {:ok, mine} <-
           Meanwhile.mine(Ash.Changeset.get_attribute(changeset, :opened), values, now),
         :ok <- save(actor, site_id, Meanwhile.changed(mine, now)) do
      {:ok, struct(RulesForm, Map.put(values, :id, Ash.UUID.generate()))}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp some_channel([_ | _]), do: :ok

  defp some_channel(_none),
    do:
      {:error,
       Ash.Error.Changes.InvalidAttribute.exception(
         field: :channels,
         message: gettext("Choose at least one place to send cards to.")
       )}

  defp site(tenant, actor) do
    case FormSite.of(tenant, actor) do
      {:ok, site_id} -> {:ok, site_id}
      :error -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  defp save(actor, site_id, values) do
    keys = Settings.keys()

    values
    |> Enum.reject(&(&1 == {:remind_most, nil}))
    |> Enum.reduce_while(:ok, fn {name, value}, :ok ->
      case MishkaCmsCore.Settings.put_as(actor, keys[name], value, site_id: site_id) do
        {:ok, _saved} -> {:cont, :ok}
        {:error, _error} -> {:halt, {:error, not_saved()}}
      end
    end)
  end

  defp not_saved,
    do:
      Ash.Error.Changes.InvalidChanges.exception(
        message: gettext("The reminders and end times could not be saved.")
      )
end
