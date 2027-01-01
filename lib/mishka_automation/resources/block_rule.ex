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
  was refused. A rule holds at two places, both asked at the moment itself from one list in memory
  (`MishkaAutomation.Hub.Rules.Kept.never/1`, no query once kept, forgotten on every node when a
  rule is added or lifted):

    * **a step** (`blocks_step?/2`, `MishkaAutomation.Engine.Walk`): a step of a blocked type, or
      one that calls a blocked tool, never runs. Its step run is failed with `level_gate: :blocked`
      and the rule's pattern in `blocked_by`, and the run stops with why. A chunk of a for-each
      asks again before each of its steps. A sandbox run writes such a step down as any other, and
      refuses the one its author picked "Run it for real" for;
    * **a tool call of a run** (`MishkaAutomation.Hub.Rules`, the MCP hub's one door, #300): a call
      an agent step, a script or a tool step makes is refused, in the sandbox too, whatever level
      the run is at, whoever it acts for and whatever a card said; the run goes on without it.

  When the rules cannot be read, no step and no tool call of a run goes on. A rule holds for every
  name of the act it names (`MishkaAutomation.Hub.Rules.Names`): one on `runs.start` stops
  `automation:run:start` and the step type `flow.subflow` too, and its form and drawer say so
  (`beside/1`). Another tool or step type with the same effect, such as an email sent by a tool and
  one sent by a step, needs its own.
  An agent outside a run is no workflow; the MCP hub's rules are for it.

  The Trust page's Never allowed tab (#168) is its gervaz table `:trust_rules`: `:rows` (a site)
  and `:master_rows` (a master on All sites) read a page of rules at a time, each with its
  refusals this month (`refused_since`, a count inside the rules' own query), and follow
  `automation:block_rule:changed` live. Pressing a rule opens its drawer, which reads its last
  refusals then (`MishkaAutomationWeb.Trust.Rules.last_hits/1`). A site admin of Automation
  (`admin:dashboard:automation:*`) adds and lifts the site's own rules there, and a master any
  site's: the gervaz form runs `:master_create` with the site the master picks, `:create` for
  anyone else. Its pattern is picked from the installed step types and tools
  (`MishkaAutomationWeb.Trust.Rules.block_options/0`), or typed as a pattern.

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
    extensions: [MishkaGervaz.Resource, GuardedStruct.AshResource],
    fragments: [MishkaAutomation.Resources.Fragments.SiteFilter]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Hub.Rules.Names
  alias MishkaAutomation.Resources.Checks.Master
  alias MishkaAutomationWeb.Trust.Cells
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
          required true
          show_on :create

          ui do
            label &SiteField.label/0
          end
        end

        field :pattern, :combobox do
          required true
          max_length 120
          options &MishkaAutomationWeb.Trust.Rules.block_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Step type or tool it blocks") end
            placeholder fn -> dgettext("mishka_gervaz", "Pick one, or type a pattern") end

            description &Cells.pattern_text/1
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

    table do
      identity do
        name :trust_rules
        route "/admin/dashboard/automation/trust"
        stream_name :trust_rules
      end

      source do
        actions do
          read {:master_rows, :rows}
          get {:master_rows, :rows}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :pattern do
          static true
          requires [:id, :pattern, :why]
          label fn -> dgettext("mishka_gervaz", "Never allowed") end
          render &Cells.rule_pattern/1

          ui do
            width "minmax(240px,2fr)"
          end
        end

        column :site do
          source {:site, :name}
          label fn -> dgettext("mishka_gervaz", "Site") end

          ui do
            type :site
          end
        end

        column :refused_since do
          static true
          requires [:id, :refused_since]
          label fn -> dgettext("mishka_gervaz", "This month") end
          render &Cells.rule_refused/1

          ui do
            width "minmax(150px,1fr)"
          end
        end

        column :inserted_at do
          static true
          requires [:id, :site_id, :inserted_at]
          label fn -> dgettext("mishka_gervaz", "Added") end
          render &Cells.rule_added/1

          ui do
            width "130px"
          end
        end
      end

      row do
        event "rule_open"
        payload fn record -> %{id: record.id} end
      end

      hooks do
        on_realtime &MishkaAutomationWeb.Live.on_realtime/2
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:block_rule"
        events ["changed"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      url_sync do
        enabled false
      end

      empty_state message: dgettext_noop("mishka_gervaz", "Nothing is blocked"),
                  icon: "shield"

      error_state message: dgettext_noop("mishka_gervaz", "The rules could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.TrustRuleRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  guardedstruct do
    auto_wire true

    field :pattern, :string, derives: "validate(string, not_empty, max_len=120)"

    field :why, :string,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=300)"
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

    read :rows do
      description "The site's rules, the oldest first, a page at a time, each with its refusals this month: the Trust page's Never allowed."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare MishkaAutomation.Resources.Preparations.BlockRuleRows
    end

    read :master_rows do
      description "Every site's rules, the oldest first, a page at a time, each with its refusals this month: a master on All sites."
      multitenancy :bypass
      validate {TenantContext, require_master: true}
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      prepare MishkaAutomation.Resources.Preparations.BlockRuleRows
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
      authorize_if Master
      authorize_if {AccessPermissions, permissions: @read}
    end

    policy action_type([:create, :destroy]) do
      authorize_if Master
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

  changes do
    change MishkaAutomation.Resources.Changes.BlockRuleChanged, on: [:create, :destroy]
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
      read_action :read_any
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

  calculations do
    calculate :refused_since,
              :integer,
              expr(
                fragment(
                  "(SELECT count(*) FROM mishka_automation_step_runs AS s WHERE s.site_id = ? AND s.level_gate = 'blocked' AND s.blocked_by = ? AND s.inserted_at >= ?)",
                  site_id,
                  pattern,
                  ^arg(:since)
                )
              ) do
      argument :since, :utc_datetime_usec, allow_nil?: false

      description "How many steps this rule refused from `since` on, counted in the rules' own query."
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

  @doc """
  Whether `key`, a step type's key or a tool's name, is one `pattern` blocks (`*` stands for any
  part), by that name or by another one of the same act (`MishkaAutomation.Hub.Rules.Names`).
  """
  @spec blocks?(String.t(), String.t()) :: boolean()
  def blocks?(pattern, key) when is_binary(pattern) and is_binary(key),
    do: key |> Names.of() |> Enum.any?(&names?(pattern, &1))

  def blocks?(_pattern, _key), do: false

  @doc """
  The other names `pattern` blocks, each a second name of an act it names: what the rule's form and
  drawer say.
  """
  @spec beside(String.t()) :: [String.t()]
  def beside(pattern) when is_binary(pattern), do: Names.beside(&names?(pattern, &1))

  defp names?(pattern, key),
    do: pattern == key or (String.contains?(pattern, "*") and matches?(pattern, key))

  defp matches?(pattern, key) do
    regex =
      pattern
      |> String.split("*")
      |> Enum.map_join(".*", &Regex.escape/1)

    Regex.match?(~r/\A#{regex}\z/, key)
  end
end
