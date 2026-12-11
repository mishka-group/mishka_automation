# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BlockRule do
  @moduledoc """
  One rule of a site's blocklist (#37, #121, "Blocked at run time, at every level"): a kind of step
  no workflow of the site may run, whatever its level, a person's approval or a prompt says.

  `pattern` names the step type it blocks by its key (`http`, `shop.refund`), or a Library tool
  a "Use a CMS tool" step calls (`installer:library:uninstall`), or many at once with `*` for any
  part (`deploy.*`, `*.delete`, `blog:*:destroy`); `why` is the sentence a person reads where it
  was refused (`blocks_step?/2`). Before each step the engine reads the site's rules once per job
  (`MishkaAutomation.Engine.Walk`), and a step of a blocked type never runs: its step run is
  failed with `level_gate: :blocked` and the rule's pattern in `blocked_by`, and the run stops
  with why. A sandbox run is never refused: nothing in it reaches the world.

  Trust and budgets reads the rules, counts their refusals this month and shows the last ones
  (`MishkaAutomationWeb.Trust.Rules`); a site admin of Automation (`admin:dashboard:automation:*`)
  adds and removes the site's own rules there, and a master any site's: the gervaz form runs
  `:master_create` with the site the master picks, `:create` for anyone else.

  ## Telemetry

  A refusal is the engine's `[:mishka_cms, :automation_level_gate, :checked]` with `way:
  :blocked` (`MishkaAutomation.Engine.Walk`).
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Runtime.Resources.Changes.TenantFromSite
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @read ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @write ["admin:dashboard:automation:*", "admin:api:automation:*"]
  @pattern ~r/^[a-z*][a-z0-9_*]*([.:][a-z0-9_*]+)*$/

  postgres do
    table "mishka_automation_block_rules"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :by, on_delete: :nilify
    end

    custom_indexes do
      index [:by_id], where: "by_id IS NOT NULL", all_tenants?: true
    end
  end

  mishka_gervaz do
    form do
      identity do
        name :block_rule
      end

      source do
        actions do
          create {:master_create, :create}
          read {:master_get, :read}
        end

        access :update, false
      end

      groups do
        group :rule do
          fields [:site_id, :pattern, :why]
        end
      end

      fields do
        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          restricted true
          show_on :create

          ui do
            label &SiteField.label/0
          end
        end

        field :pattern, :text do
          required true
          max_length 120

          ui do
            label fn -> dgettext("mishka_gervaz", "Step type or tool it blocks") end
            placeholder fn -> dgettext("mishka_gervaz", "deploy.*") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its key or a tool's name, as the Library names them. A * stands for any part: deploy.* blocks every step type of deploy, blog:*:destroy every blog tool that destroys."
              )
            end
          end
        end

        field :why, :textarea do
          required true
          max_length 300

          ui do
            label fn -> dgettext("mishka_gervaz", "Why it is blocked") end

            placeholder fn ->
              dgettext("mishka_gervaz", "A deploy to the live server is done by a person.")
            end

            description fn ->
              dgettext("mishka_gervaz", "People read this where the engine refused a step.")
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

    read :list do
      description "The site's rules, the oldest first: the Trust page."
      prepare build(sort: [inserted_at: :asc, id: :asc])
    end

    read :master_list do
      description "Every site's rules at once, with their sites: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      prepare build(sort: [inserted_at: :asc, id: :asc], load: [:site])
    end

    read :master_get do
      description "Reads one rule of any site by id: a master's form."
      get? true
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end

    create :create do
      description "Blocks a kind of step on the person's own site, with why."
      primary? true
      accept [:pattern, :why]
      validate {TenantContext, require_master: false}
      change relate_actor(:by, allow_nil?: true)
    end

    create :master_create do
      description "Blocks a kind of step on the site a master picks in the form, with why."
      accept [:pattern, :why, :site_id]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      change TenantFromSite
      change relate_actor(:by, allow_nil?: true)
    end

    destroy :destroy do
      description "Lifts a rule of the person's own site."
      primary? true
      validate {TenantContext, require_master: false}
    end

    destroy :master_destroy do
      description "Lifts a rule of any site: a master."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
    end
  end

  policies do
    bypass [action_type(:read), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @read}
    end

    policy action_type([:create, :destroy]) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if {AccessPermissions, permissions: @write}
    end

    policy always() do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation:block_rule"

    publish_all :create, [[nil, :site_id], "changed"]
    publish_all :destroy, [[nil, :site_id], "changed"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :pattern, :string do
      allow_nil? false
      public? true

      constraints max_length: 120,
                  match: @pattern

      description "The step type key or the tool it blocks; `*` stands for any part (`deploy.*`)."
    end

    attribute :why, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 300
      description "Why it is blocked, the sentence a person reads where a step was refused."
    end

    create_timestamp :inserted_at, public?: true
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      allow_nil? false
      public? true
    end

    belongs_to :by, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      read_action :related
      description "Who added it."
    end
  end

  identities do
    identity :one_per_pattern, [:site_id, :pattern] do
      field_names [:pattern]
      message "This is already blocked."
    end
  end

  @doc """
  Whether `pattern` blocks the draft step `step`: its type's key, or the tool it calls when it is
  a "Use a CMS tool" step (`MishkaAutomation.Tools.Use.tool_of/1`).
  """
  @spec blocks_step?(String.t(), map()) :: boolean()
  def blocks_step?(pattern, %{"type" => type} = step),
    do: blocks?(pattern, type) or blocks?(pattern, MishkaAutomation.Tools.Use.tool_of(step))

  def blocks_step?(_pattern, _step), do: false

  @doc "Whether `key`, a step type's key or a tool's name, is one `pattern` blocks (`*` stands for any part)."
  @spec blocks?(String.t(), String.t()) :: boolean()
  def blocks?(pattern, key) when is_binary(pattern) and is_binary(key) do
    regex =
      pattern
      |> String.split("*")
      |> Enum.map_join("[a-z0-9_.:]*", &Regex.escape/1)

    Regex.match?(~r/\A#{regex}\z/, key)
  end

  def blocks?(_pattern, _key), do: false
end
