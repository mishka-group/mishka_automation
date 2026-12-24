# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Workspace.HostForm do
  @moduledoc """
  "Add a host the box may reach" (#40, board form `host`): one name and why it is needed, saved with
  `MishkaAutomation.CodingHostChange`'s `:allow` as the person on the page, on their own site or,
  for a master on All sites, on the list every site starts from.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      identity do
        name :coding_host
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :host do
          fields [:host, :why]
        end
      end

      fields do
        field :host, :text do
          required true
          max_length 253

          ui do
            label fn -> dgettext("mishka_gervaz", "Host") end
            placeholder "registry.npmjs.org"
          end
        end

        field :why, :text do
          required true
          max_length 500

          ui do
            label fn -> dgettext("mishka_gervaz", "Why it is needed") end

            placeholder fn ->
              dgettext("mishka_gervaz", "The builder repository installs JavaScript packages")
            end

            description fn -> dgettext("mishka_gervaz", "Kept in the activity log.") end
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
      accept [:host, :why]
      manual MishkaAutomation.Coding.Workspace.HostForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :host, :string, allow_nil?: false, public?: true, constraints: [max_length: 253]
    attribute :why, :string, allow_nil?: false, public?: true, constraints: [max_length: 500]
  end
end

defmodule MishkaAutomation.Coding.Workspace.HostForm.Save do
  @moduledoc "Saves `MishkaAutomation.Coding.Workspace.HostForm` on the list of the person's site."

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.Coding.Workspace

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    {:ok, form} = Ash.Changeset.apply_attributes(changeset)

    with {:ok, change} <- Workspace.allow(form.host, form.why, actor.site_id, actor),
         do: {:ok, %{form | host: change.host}}
  end
end
