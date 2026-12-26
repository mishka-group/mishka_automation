# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.SayForm do
  @moduledoc """
  What a person writes in the practice chat (`MishkaAutomation.Channels.Practice`): one gervaz form
  over a resource with no table. The page hands it the bot, the room and who writes in `defaults`, and
  the message it answers (`reply_to`) or the action of the form it fills, which a press opened (`fills`);
  saving it says the words there, and the row it answers holds how the site answered, in `answered`, or
  that the platform of the bot does not send such words, in `kept?`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :practice_say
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
        field :room, :hidden
        field :person, :hidden
        field :reply_to, :hidden
        field :fills, :hidden

        field :text, :text do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Write as this person") end
            placeholder fn -> dgettext("mishka_gervaz", "When do you open?") end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Send") end
          loading_label fn -> dgettext("mishka_gervaz", "Sending…") end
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
      description "Says something to a bot of the practice chat, as a person in it (the practice page)."
      accept [:bot, :room, :person, :text, :reply_to, :fills]
      manual MishkaAutomation.Channels.Practice.SayForm.Save
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    uuid_primary_key :id
    attribute :bot, :string, public?: true, allow_nil?: false
    attribute :room, :string, public?: true, allow_nil?: false
    attribute :person, :string, public?: true, allow_nil?: false
    attribute :reply_to, :string, public?: true
    attribute :fills, :string, public?: true
    attribute :text, :string, public?: true, allow_nil?: false, constraints: [max_length: 1_000]
    attribute :answered, :integer
    attribute :kept?, :boolean, default: false
  end
end

defmodule MishkaAutomation.Channels.Practice.SayForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Channels.Practice.SayForm`: `MishkaAutomation.Channels.Practice.World.say/5`
  to a bot the person's own site made.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Channels.Practice.{Cast, World}
  alias MishkaAutomation.Helpers.FormSite

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    said = Map.take(changeset.attributes, [:bot, :room, :person, :text])

    with {:ok, site_id} when is_binary(site_id) <- FormSite.of(changeset.tenant, actor),
         {token, _bot} <- Cast.bot(site_id, said.bot),
         {:ok, room, person} <- Cast.scene(said.room, said.person) do
      status = say(changeset, token, room, person, said.text)
      answered = if status == :told, do: 200, else: is_integer(status) && status

      {:ok,
       struct(
         changeset.resource,
         Map.merge(said, %{
           id: Changeset.get_attribute(changeset, :id),
           answered: answered || nil,
           kept?: status == :kept
         })
       )}
    else
      _not_here -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp say(changeset, token, room, person, text) do
    case Changeset.get_attribute(changeset, :fills) do
      nil -> token |> World.say(room, person, text, reply_to: reply_to(changeset)) |> status()
      _the_action -> token |> World.fill(room, person, text) |> status()
    end
  end

  defp status({_event, status}), do: status
  defp status(:no_form), do: :nowhere

  defp reply_to(changeset), do: Changeset.get_attribute(changeset, :reply_to)
end
