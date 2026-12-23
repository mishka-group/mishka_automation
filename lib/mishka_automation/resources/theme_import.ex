# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ThemeImport do
  @moduledoc """
  One theme brought to a site (`MishkaAutomation.Theme`, #215): the bundle while it is `held`, what
  each item changes, and, once it is `published`, what is needed to take it back. Its id is the one
  id every row of the import shares (`items`).

  | State | What it is |
  |---|---|
  | `held` | checked and kept here; nothing of it is on the site |
  | `published` | written, all of it; the bundle is let go, the items keep each row's id, its version before and a digest of what was stored |
  | `undone` | every row is back as it was |

  What a held import holds never changes: more of the same theme makes a new one, with a new id, in
  its place (`:replaced`). So a person who approved a card publishes what the card said, never what
  was added after it.

  Only the person who imported it reads it, by hand or over their own agent key, and a master on the
  site they work on. A run that acts for a person reads none (`Checks.OwnRow`), so a workflow can't
  publish or take back what somebody holds. `MishkaAutomation.Theme` is the only one that writes it:
  no person's action does.

  A held import is deleted after 7 days, a published or undone one after 90, so a theme can be
  undone for 90 days (the `:sweep` trigger, each hour).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, AshLua.Resource]

  alias AshOban.Checks.AshObanInteraction
  alias MishkaAutomation.Resources.Checks
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas [
    "admin:dashboard:runtime:stylesheet",
    "admin:dashboard:runtime:js_hook",
    "admin:dashboard:runtime:component",
    "admin:dashboard:runtime:layout",
    "admin:dashboard:runtime:error_page",
    "admin:dashboard:runtime:head_code",
    "admin:dashboard:runtime:redirect",
    "admin:dashboard:runtime:translation",
    "admin:dashboard:runtime:page",
    "admin:dashboard:code",
    "admin:api:runtime:stylesheet",
    "admin:api:runtime:js_hook",
    "admin:api:runtime:component",
    "admin:api:runtime:layout",
    "admin:api:runtime:error_page",
    "admin:api:runtime:redirect",
    "admin:api:runtime:translation",
    "admin:api:runtime:page",
    "admin:api:code"
  ]

  @doc """
  The areas a theme writes, of which a person holds one to copy a theme and to read an import. What
  they may do with each row is asked of its own resource.
  """
  @spec areas() :: [String.t()]
  def areas, do: @areas

  postgres do
    table "mishka_automation_theme_imports"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :user, on_delete: :delete
      reference :published_by, on_delete: :nilify
      reference :undone_by, on_delete: :nilify
    end

    custom_indexes do
      index [:site_id, :inserted_at], all_tenants?: true
      index [:user_id], all_tenants?: true
      index [:state, :updated_at], all_tenants?: true
      index [:published_by_id], where: "published_by_id IS NOT NULL", all_tenants?: true
      index [:undone_by_id], where: "undone_by_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :sweep do
        action :sweep
        read_action :engine_read

        where expr(updated_at < ago(90, :day) or (state == :held and updated_at < ago(7, :day)))

        queue(:automation)
        worker_priority(3)
        scheduler_cron("47 * * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.Engine.Workers.SweepThemeImports)
        scheduler_module_name(MishkaAutomation.Engine.Schedulers.SweepThemeImports)
      end
    end
  end

  lua do
    expose? false
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The trigger's read: every site's imports when no tenant is given."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :hold do
      description "Keeps a checked theme for the site; nothing of it is written there."
      accept [:from, :bundle, :items]
      change relate_actor(:user)
    end

    destroy :replaced do
      description "Lets a held import go: one with more in it takes its place."
      change filter(expr(state == :held))
    end

    update :published do
      description "Every item is written: the bundle is let go, the items say how each goes back."
      accept [:items, :published_by_id]
      change set_attribute(:state, :published)
      change set_attribute(:published_at, &DateTime.utc_now/0)
      change set_attribute(:bundle, %{})
    end

    update :undone do
      description "Every item is back as it was."
      accept [:undone_by_id]
      change set_attribute(:state, :undone)
      change set_attribute(:undone_at, &DateTime.utc_now/0)
    end

    destroy :sweep do
      description "Deletes an import nobody published in 7 days, or one older than 90."
    end
  end

  policies do
    bypass [action([:engine_read, :sweep]), AshObanInteraction] do
      authorize_if always()
    end

    policy action(:read) do
      authorize_if {AccessPermissions, permissions: @areas}
    end

    policy action(:read) do
      authorize_if {Checks.OwnRow, by: [:user_id]}
      authorize_if Checks.Master
    end

    policy action([:engine_read, :hold, :replaced, :published, :undone, :sweep]) do
      forbid_if always()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :held
      constraints one_of: [:held, :published, :undone]
    end

    attribute :from, :string do
      public? true
      constraints max_length: 300
      description "The name of the site the theme came from, as its bundle says it."
    end

    attribute :bundle, :map do
      allow_nil? false
      default %{}
      description "The theme while it is held (`MishkaAutomation.Theme.Bundle`)."
    end

    attribute :items, {:array, :map} do
      allow_nil? false
      default []

      description "Each item that changes: its `part`, `name`, `change`, `fields` and `seen`, the digest of what the site has; once published its `row` too, and the `version` or the values (`before`) it goes back to."
    end

    attribute :published_at, :utc_datetime_usec, public?: true
    attribute :undone_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      public? true
    end

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      allow_nil? false
      public? true
    end

    belongs_to :published_by, MishkaCmsCore.Accounts.User, domain: MishkaCmsCore.Accounts
    belongs_to :undone_by, MishkaCmsCore.Accounts.User, domain: MishkaCmsCore.Accounts
  end
end
