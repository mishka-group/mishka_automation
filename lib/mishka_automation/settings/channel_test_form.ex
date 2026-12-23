# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.ChannelTestForm do
  @moduledoc """
  "Test it" in the window of a channel a site admin made (#191): one gervaz form over a resource
  with no table, holding whom the message is for, its subject and its text. Its save sends that one
  message through the saved channel (`MishkaAutomation.Channel.Trial`), for a person who may change
  the channel, and the row it answers carries how it went in `test`. A channel the person may not
  change is refused, and nothing is sent.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :channel_test
      end

      source do
        actions do
          create :send
          read :read
        end

        access :update, false
      end

      groups do
        group :message do
          fields [:channel_id, :to, :subject, :text]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :channel_id, :hidden

        field :to, :text do
          max_length 320

          ui do
            label fn -> dgettext("mishka_gervaz", "To") end
            placeholder fn -> dgettext("mishka_gervaz", "ops") end
          end
        end

        field :subject, :text do
          max_length 200

          ui do
            label fn -> dgettext("mishka_gervaz", "Subject") end
          end
        end

        field :text, :textarea do
          required true
          max_length 2_000

          ui do
            span 2
            rows 2
            label fn -> dgettext("mishka_gervaz", "Text") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :send do
      accept [:channel_id, :to, :subject, :text]
      manual MishkaAutomation.Settings.ChannelTestForm.Send
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :channel_id, :uuid, public?: true, allow_nil?: false
    attribute :to, :string, public?: true, constraints: [max_length: 320]
    attribute :subject, :string, public?: true, constraints: [max_length: 200]

    attribute :text, :string do
      public? true
      allow_nil? false
      constraints max_length: 2_000, trim?: true, allow_empty?: false
    end

    attribute :test, :map do
      public? true
      description "How the send went (`MishkaAutomation.Channel.Trial.send_one/3`)."
    end
  end
end

defmodule MishkaAutomation.Settings.ChannelTestForm.Send do
  @moduledoc "Sends the message of `MishkaAutomation.Settings.ChannelTestForm` for its person."
  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Channel.Trial
  alias MishkaAutomation.Scope
  alias MishkaAutomationWeb.Settings.Channels

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    values =
      Map.new([:to, :subject, :text], fn name ->
        {Atom.to_string(name), Changeset.get_attribute(changeset, name) || ""}
      end)

    with {:ok, channel} <- Channels.fetch(actor, Changeset.get_attribute(changeset, :channel_id)),
         true <- Scope.may?(channel, :update, actor),
         {:ok, test} <- Trial.send_one(channel, values, actor) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         channel_id: channel.id,
         text: values["text"],
         test: test
       })}
    else
      {:error, sentence} when is_binary(sentence) ->
        {:error, Ash.Error.Changes.InvalidAttribute.exception(field: :text, message: sentence)}

      _not_allowed ->
        {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
