# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ScriptSitesChange do
  @moduledoc """
  A master's change of the sites that may write a script language that is not on by default
  (#127, `MishkaAutomation.ScriptLanguages.sites_key/1`), with who, when, and the list before and
  after: how many sites it named (`from`, `to`) and the sites put on and taken off (`added`,
  `removed`). One row is one line of the core's activity log
  (`MishkaAutomation.Activity.ScriptSitesChanges`).

  `:record` saves the list for every site as the actor and keeps the row
  (`MishkaAutomation.Resources.Changes.ScriptSitesChanged`); Settings, Script languages saves
  through it (`MishkaAutomation.Settings.SitesForm`). The list is one for every site, so the row
  has no site and only a master writes or reads it.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @settings ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  postgres do
    table "mishka_automation_script_sites_changes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL"
      index [:at]
    end
  end

  actions do
    defaults [:read]

    create :record do
      description "Saves the sites that may write a script language, for every site, and keeps the change (a master)."
      accept [:language]

      argument :site_ids, {:array, :uuid} do
        allow_nil? false
        default []
        description "Every site that may, an empty list for none."
      end

      change relate_actor(:by, allow_nil?: true)
      change MishkaAutomation.Resources.Changes.ScriptSitesChanged
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: @settings}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
    end
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :language, :string do
      allow_nil? false
      public? true
      constraints max_length: 100
      description "The script language's key (`elixir`)."
    end

    attribute :from, :integer do
      public? true
      constraints min: 0
      description "How many sites the list named before."
    end

    attribute :to, :integer do
      public? true
      constraints min: 0
      description "How many sites it names now."
    end

    attribute :added, {:array, :uuid} do
      public? true
      description "The sites put on the list."
    end

    attribute :removed, {:array, :uuid} do
      public? true
      description "The sites taken off the list."
    end

    create_timestamp :at, public?: true
  end

  relationships do
    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end
  end
end
