# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.SecretForm do
  @moduledoc """
  The "Replace the secret" window of a connection's page: one gervaz form over a resource with no
  table, holding the new secret and why it is replaced, both needed (the page fills why in for a
  secret that ended or ends soon), when the new one ends, and "Test it after saving", on by default: "Seal it and test"
  seals the new secret and then runs the connection's own test (`check`,
  `MishkaAutomation.Resources.Changes.TestConnection`); the row the form answers carries how it
  went in `test`, for the page to say. A failed test keeps the new secret. The reason is kept in the connection's history
  (`MishkaAutomation.ConnectionChange`). Its hidden `connection_id` names the
  connection; the save reads it for the actor and replaces its secret through the connection's own
  update (`MishkaAutomationWeb.Settings.Connections.change/3`, a master's on All sites), so the
  name, the kind and the rest stay as they are. "It ends" is the new secret's own (never, or in 30,
  90 or 365 days): the page starts it on "As it is now" only while the old end is still more than a
  week away. A connection the actor may not reach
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

        field :ends_in, :select do
          default "never"
          options &MishkaAutomationWeb.Settings.ConnectionCells.ends_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "It ends") end

            description fn ->
              dgettext("mishka_gervaz", "We warn the owner 7 days before.")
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

        field :check, :toggle do
          default true

          ui do
            label fn -> dgettext("mishka_gervaz", "Test it after saving") end

            note fn ->
              dgettext("mishka_gervaz", "One harmless call. A refusal shows at once.")
            end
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
      accept [:connection_id, :secret, :ends_in, :reason, :check]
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

    attribute :ends_in, :string do
      public? true
      allow_nil? false
      default "never"

      constraints match: ~r/\A(keep|never|30|90|365)\z/

      description ~s(When the new secret ends: "keep", "never", or "30", "90", "365" days from now.)
    end

    attribute :reason, :string do
      public? true
      allow_nil? false
      constraints max_length: 500, trim?: true, allow_empty?: false
    end

    attribute :check, :boolean do
      public? true
      allow_nil? false
      default true
      description "Test the new secret once it is sealed (\"Seal it and test\")."
    end

    attribute :test, :map do
      public? true

      description "How the test after saving went (`%{outcome:, status:, ms:, message:}`); nil when none ran."
    end
  end
end

defmodule MishkaAutomation.Settings.SecretForm.Save do
  @moduledoc """
  Replaces the secret of the connection `MishkaAutomation.Settings.SecretForm` names, for the
  actor, with why, tested after it when `check` is on; answers the form's row without the secret,
  with how the test went.
  """
  use Ash.Resource.ManualCreate

  alias MishkaAutomationWeb.Settings.Connections

  @impl true
  def create(changeset, _opts, %{actor: actor}) when is_map(actor) do
    id = Ash.Changeset.get_attribute(changeset, :connection_id)
    secret = Ash.Changeset.get_attribute(changeset, :secret)
    reason = Ash.Changeset.get_attribute(changeset, :reason)
    check = Ash.Changeset.get_attribute(changeset, :check) != false
    ends_in = Ash.Changeset.get_attribute(changeset, :ends_in)
    params = %{secret: secret, ends_in: ends_in, reason: reason, check: check}

    with {:ok, connection} <- Connections.fetch(actor, id),
         {:ok, sealed} <- Connections.change(actor, connection, params) do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         connection_id: id,
         check: check,
         test: sealed.__metadata__[:test]
       })}
    else
      {:error, %Ash.Error.Invalid{} = invalid} -> {:error, invalid}
      {:error, _refused} -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}
end
