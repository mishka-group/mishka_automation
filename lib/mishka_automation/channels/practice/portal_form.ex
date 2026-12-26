# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.PortalForm do
  @moduledoc """
  What a person pastes in the settings of a chat platform, on the practice page that plays it
  (`MishkaAutomation.Channels.Practice`): the manifest of a new app in Slack
  (`MishkaAutomation.Channels.Practice.Slack.make_app/2`), or, with the number of an application of
  Discord's in `bot`, the address it calls
  (`MishkaAutomation.Channels.Practice.Discord.save_address/2`). One gervaz form over a resource with no
  table; the row it answers holds the number of the bot in `bot`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :practice_portal
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :bot, :hidden

        field :pasted, :textarea do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "What you copied from the connect page") end
            rows 4
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Save it there") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving it…") end
        end

        cancel label: "Cancel", visible: false
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      description "Makes an app of the practice chat that plays Slack from its manifest, or gives one that plays Discord its address (the practice page)."
      accept [:pasted, :bot]
      manual MishkaAutomation.Channels.Practice.PortalForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id

    attribute :pasted, :string,
      public?: true,
      allow_nil?: false,
      constraints: [max_length: 20_000]

    attribute :bot, :string, public?: true, constraints: [max_length: 40]
  end
end

defmodule MishkaAutomation.Channels.Practice.PortalForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Channels.Practice.PortalForm` on the practice page of the person's own site.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Channels.Practice.{Cast, Discord, Slack, World}
  alias MishkaAutomation.Helpers.FormSite

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    with pid when is_pid(pid) <- Process.whereis(World),
         {:ok, site_id} when is_binary(site_id) <- FormSite.of(changeset.tenant, actor),
         {:ok, token} <-
           pasted(
             Changeset.get_attribute(changeset, :bot),
             Changeset.get_attribute(changeset, :pasted),
             site_id
           ),
         {:ok, bot} <- World.bot(token) do
      {:ok,
       struct(changeset.resource, %{id: Changeset.get_attribute(changeset, :id), bot: bot.id})}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, InvalidAttribute.exception(field: :pasted, message: sentence)}

      _not_here ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp pasted(nil, manifest, site_id), do: Slack.make_app(manifest, site_id)

  defp pasted(number, address, site_id) do
    with {token, %{plays: Discord}} <- Cast.bot(site_id, number),
         :ok <- Discord.save_address(token, address),
         do: {:ok, token}
  end
end
