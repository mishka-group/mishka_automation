# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.SecretForm do
  @moduledoc """
  The "Replace the secret" window of a connection's page: one gervaz form over a resource with no
  table, holding the new secret and why it is replaced, both needed (the page fills why in for a
  secret that ended or ends soon). The reason is kept in the connection's history
  (`MishkaAutomation.ConnectionChange`). Its hidden `connection_id` names the
  connection; the save reads it for the actor and replaces its secret through the connection's own
  update (`MishkaAutomationWeb.Settings.Connections.change/3`, a master's on All sites), so the
  name, the kind, the end date and the rest stay as they are. A connection the actor may not reach
  is refused, and nothing is saved.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :connection_secret
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :connection_id, :hidden

        field :secret, :password do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "New secret") end
            placeholder fn -> dgettext("mishka_gervaz", "paste it here") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The key, token, signing secret or password. It is sealed when it is saved and is never shown again."
              )
            end
          end
        end

        field :reason, :textarea do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Why (kept in the history)") end
            placeholder fn -> dgettext("mishka_gervaz", "Rotated after the audit") end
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

    create :save do
      accept [:connection_id, :secret, :reason]
      manual MishkaAutomation.Settings.SecretForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :connection_id, :uuid, public?: true, allow_nil?: false

    attribute :secret, :string do
      public? true
      allow_nil? false
      sensitive? true
      constraints trim?: true, allow_empty?: false
    end

    attribute :reason, :string do
      public? true
      allow_nil? false
      constraints max_length: 500, trim?: true, allow_empty?: false
    end
  end
end

defmodule MishkaAutomation.Settings.SecretForm.Save do
  @moduledoc """
  Replaces the secret of the connection `MishkaAutomation.Settings.SecretForm` names, for the
  actor, with why; answers the form's row without the secret.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomationWeb.Settings.Connections

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    id = Ash.Changeset.get_attribute(changeset, :connection_id)
    secret = Ash.Changeset.get_attribute(changeset, :secret)
    reason = Ash.Changeset.get_attribute(changeset, :reason)

    with {:ok, connection} <- Connections.fetch(actor, id),
         {:ok, _sealed} <-
           Connections.change(actor, connection, %{secret: secret, reason: reason}) do
      {:ok, struct(changeset.resource, %{id: Ash.UUID.generate(), connection_id: id})}
    else
      {:error, %Ash.Error.Invalid{} = invalid} -> {:error, invalid}
      {:error, _refused} -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
