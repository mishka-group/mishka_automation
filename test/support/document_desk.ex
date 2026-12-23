# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.DocumentDesk do
  @moduledoc """
  A stand-in of the documentation extension for the template "Translate new docs pages" (#34),
  since Automation does not depend on Mishka Document: `install!/0` loads an OTP application
  named `mishka_document` for the test and declares the tool `document:section_draft:create` on a
  resource that needs what the documentation's needs. Its drafts are kept in ETS.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.DocumentDesk.SectionDraft
    resource MishkaDocument.Section
  end

  @app {:application, :mishka_document,
        [description: ~c"the docs, in a test", vsn: ~c"0.0.0", modules: [], applications: []]}

  @doc "Installs the stand-in for the calling test, which is `async: false`."
  @spec install!() :: :ok
  def install! do
    :ok = :application.load(@app)
    ExUnit.Callbacks.on_exit(fn -> Application.unload(:mishka_document) end)
    MishkaCmsCore.Test.Installer.register!(__MODULE__.Actions, "agent:actions")
    MishkaAutomation.Test.BlogDesk.fires!(__MODULE__.Events)
  end

  @doc "The page drafts of `site_id`, whoever may read them."
  @spec drafts(String.t()) :: [struct()]
  def drafts(site_id),
    do:
      Ash.read!(MishkaAutomation.Test.DocumentDesk.SectionDraft,
        tenant: site_id,
        authorize?: false
      )
end

defmodule MishkaAutomation.Test.DocumentDesk.SectionDraft do
  @moduledoc "A page draft of the stand-in documentation, see `MishkaAutomation.Test.DocumentDesk`."
  use Ash.Resource,
    domain: MishkaAutomation.Test.DocumentDesk,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true

      accept [
        :workspace_version_id,
        :language_group_id,
        :title,
        :slug,
        :content,
        :language,
        :change_version,
        :version_increment_type
      ]
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: ["admin:dashboard:document:section"]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :workspace_version_id, :uuid, allow_nil?: false, public?: true
    attribute :language_group_id, :uuid, public?: true
    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 500]
    attribute :slug, :string, allow_nil?: false, public?: true, constraints: [max_length: 255]
    attribute :content, :string, public?: true
    attribute :language, :string, allow_nil?: false, public?: true, constraints: [max_length: 10]
    attribute :change_version, :string, allow_nil?: false, public?: true

    attribute :version_increment_type, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:major, :minor, :patch, :prerelease, :none]]

    attribute :site_id, :uuid, allow_nil?: false, public?: true
  end
end

defmodule MishkaDocument.Section do
  @moduledoc """
  A page of the stand-in documentation, see `MishkaAutomation.Test.DocumentDesk`. It has the
  documentation's own name, since the core's notifier names a resource's events after it.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.DocumentDesk,
    data_layer: Ash.DataLayer.Ets,
    notifiers: [MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook]

  actions do
    defaults [:read]

    create :create do
      accept [:title, :content, :language]
    end
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :workspace_version_id, :uuid, public?: true
    attribute :language_group_id, :uuid, public?: true
    attribute :title, :string, public?: true
    attribute :slug, :string, public?: true
    attribute :content, :string, public?: true
    attribute :language, :string, public?: true
    attribute :change_version, :string, public?: true
  end
end

defmodule MishkaAutomation.Test.DocumentDesk.Events do
  @moduledoc "The event of the documentation a template starts on."
  use MishkaInstaller.Event.Hook, event: "mishka_installer:event:discovery"

  @impl true
  def call(entries) do
    {:reply,
     entries ++
       [
         %{
           event: "document:section:after_create",
           app: :mishka_document,
           module: MishkaDocument.Section
         }
       ]}
  end
end

defmodule MishkaAutomation.Test.DocumentDesk.Actions do
  @moduledoc "The stand-in documentation's actions, as the documentation declares them."
  use MishkaCmsCore.Agent.Actions,
    domains: [MishkaAutomation.Test.DocumentDesk],
    skip: [{MishkaDocument.Section, :all, "only its event is used"}],
    prefix: "document",
    group: "content"
end
