# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CodingHostChange do
  @moduledoc """
  A host put on the list of names a box may reach, or taken off it (#24, #40, "Network it may
  reach"), with who, when and why. The list of a site is read from these rows
  (`MishkaAutomation.Coding.Workspace.hosts/1`): the ones Automation starts with, then All sites'
  changes, then the site's own, the newest of a host on top. So an entry is never rewritten, and
  each is one line of the core's activity log (`MishkaAutomation.Activity.CodingHosts`).

  `:allow` needs a reason, for it gives the box more; `:refuse` needs none. Both take the settings
  area, as the plugin's own settings do. A site's person changes only their own site's list; a
  master any site's, and All sites' with no site.

  ## Notifications

  Each change is told as `"hosts"` on `MishkaAutomation.Topics.coding/1`.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [MishkaAutomation.Hub.AgentRules]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.CodingMachine
  alias MishkaAutomation.Resources.Changes.CodingHostChanged
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @settings ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  postgres do
    table "mishka_automation_coding_host_changes"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
      index [:site_id, :host, :id], all_tenants?: true
      index [:at], all_tenants?: true
    end
  end

  @doc "What a page hears of a change: that the list is another one."
  @spec said(Ash.Notifier.Notification.t()) :: map()
  def said(%{data: change}), do: %{data: Map.take(change, [:id, :site_id])}

  # Where a site's code may send something is a person's choice.
  agent_rules do
    rule :allow, :person, line: gettext_noop("Let the coding agents' box reach a host")
    rule :refuse, :person, line: gettext_noop("Take a host off the coding agents' list")
  end

  actions do
    defaults [:read]

    read :standing do
      description "The newest change of each host, All sites' own and the ones of `site_id`."
      argument :site_id, :uuid

      prepare build(distinct: [:site_id, :host], distinct_sort: [id: :desc], sort: [id: :asc])
      filter expr(is_nil(site_id) or site_id == ^arg(:site_id))
    end

    create :allow do
      description "Puts a host on the list a box may reach, with why."
      accept [:host, :why]
      validate present(:why), message: gettext_noop("Say why the box needs this host.")
      change set_attribute(:allowed, true)
      change relate_actor(:by, allow_nil?: true)
      change CodingHostChanged
    end

    create :refuse do
      description "Takes a host off the list."
      accept [:host]
      change set_attribute(:allowed, false)
      change relate_actor(:by, allow_nil?: true)
      change CodingHostChanged
    end
  end

  policies do
    policy action_type(:create) do
      authorize_if {AccessPermissions, permissions: @settings}
    end

    policy action_type(:read) do
      authorize_if {AccessPermissions, permissions: CodingMachine.readers()}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(is_nil(site_id) or site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    transform &__MODULE__.said/1

    publish_all :create, [[nil, :site_id], "agents"], event: "hosts"
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :host, :string do
      allow_nil? false
      public? true
      constraints max_length: 253
      description "One exact name, `registry.npmjs.org`: it opens no name under it."
    end

    attribute :allowed, :boolean do
      allow_nil? false
      public? true
      description "On the list from here on, or off it."
    end

    attribute :why, :string do
      public? true
      constraints max_length: 500
      description "Why the box needs it, as the person wrote it."
    end

    create_timestamp :at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      public? true
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      sortable? false
    end
  end
end
