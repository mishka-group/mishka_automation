# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.HubCall do
  @moduledoc """
  One line of the MCP hub's call log (#173): every tool call that passes the door
  (`MishkaAutomation.Hub.Call`), whatever it ended in, one row each, and a known key refused at
  the door.

    * `outcome`: `:ok` (it ran), `:asked` (a person decides first, `card_id` names the card, and
      `reason` what made it ask: `library` (the tool's default), `policy:site` or `policy:all`
      (the Library choice of the site or of All sites), `policy:changed` (the site let it run alone and
      its server changed it since), `rule:<source>` (a rule's source, such
      as `rule:site`, `rule:plugin` or `rule:outside`, for a run that read words from outside), `check` (a `"hub:checks"` plugin), or `waiting` for the
      same call again while its card waits),
      `:refused` (with `reason`, a short word: `not_found`, `never`, `check`, `slow_down`,
      `rejected`, `expired`, `taken_back` (the agent took its question back), `server_removed`
      (its outside server was removed while its card waited), `person_gone` (its person could use
      the hub no more while its card waited), `client_gone` (its key or sign-in ended while its card
      waited), `window_closed` (a person tried it
      and closed the window before its card was answered), `changed` (the record was no longer as
      the card showed it), `lapsed` (the yes was older than it lasts), `paused` (the outside server of its tool is),
      `too_many_waiting` (its key's or its person's questions that wait were at their most), `not_waiting` (it
      wrote on a question that waits no more), `invalid` (it sent input the tool does not take), and of a keyed call
      (#273) `uncertain` (it was started before and may have run) or `key_reused`; and, for a known
      key or sign-in the door refused before any tool, `revoked`, `ended`, `not_allowed`, once a
      minute a client: `Hub.Call.refused_at_door/3`), `:failed` (the action answered an error:
      `reason` the first code of the error table the agent read, `unknown` for an error of the
      code itself, `required`, `not_found`…; for a script, what stopped it; `answer` its
      sentence, `failed/1`). A keyed call answered with the first call's result, nothing run
      again, ends as that one did with the reason `same_key`.
    * `args` and `answer` keep only what `MishkaCmsCore.Agent.Redactor.evidence/1` lets a receipt
      hold: short identifier-like values, never a title, a body or a secret. A row refused as
      `invalid` keeps instead the sentence the hub answered and what the input did wrong in a
      word (`said/2`, read with `refusal/1` and `refusal_kind/1`): the hub's own words, naming
      keys (each cut to 64 letters, at most ten), never a value.
    * `pending`: the arguments of a call that asked first, sealed, and a mark of the record as the
      card showed it (`MishkaAutomation.Hub.Seen`), kept only until it runs (private, never shown,
      never sent on a PubSub message), then cleared. `ran_at` is set once, by the
      atomic `:claim`, so an approved call runs once however many times it is asked about.
    * `run_id`: the run that made the call (the caller's origin): an agent step, a script, a web
      call to the site's own hub or a "Use a CMS tool" step; nil for an agent or a page.
    * `tool_step`: a "Use a CMS tool" step made it. That step's own run is the call too, so a
      tool's numbers and calls (`MishkaAutomation.Tools.Use`) count it there and leave this row out
      (`counted?`), as they do the row of a run's call answered from before (`same_key`).
    * `script_id`: the code-mode script (`lua_eval`, `MishkaAutomation.Hub.Lua`) the row belongs to:
      the script's own row and each call it made hold the same one, and only the script's own holds
      `script`, its text sealed (`script_text/1`), with keys and addresses written over. It is
      private and never sent on a PubSub message; the call's drawer shows it.
    * `asked_first`: a person was asked for it on a card of the run, before the door (an agent
      step's "Tool review"). One they refused is a row too (`rejected`, `expired` when nobody
      answered): the tool did not run.

  An open MCP's calls (#188 stage 7) are not a row each: a minute's counts are one row with no
  client, no user and no address (`tool: "open"`, `reason: "minute"`, the counts in `args`,
  `MishkaAutomation.Hub.OpenLog`), written by the next call or by `:flush_open`, every minute;
  the refused rows it wrote on their own (once a minute a reason) are in those counts too, and the
  row says how many (`written`). So the calls a row stands for are the calculations `calls`,
  `answered_calls` and `refused_calls`, which `MishkaAutomation.Hub.Numbers` sums instead of
  counting rows.

  Kept `keep_days/0` days (the `:forget` trigger, nightly). Every new row is announced on
  `automation:<site_id>:hub`.

  A person reads the calls of their own keys; the hub's manage area reads every call of its site;
  a master every site's. The rows are written by the door alone (`:log`, `:claim`, `:settle`, run
  with `authorize?: false`); no actor writes one.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban],
    # The MCP hub pages: the call log table and its reads (#181, #67).
    fragments: [
      MishkaAutomation.Resources.Fragments.HubCallAdmin,
      MishkaAutomation.Resources.Fragments.SiteFilter
    ]

  alias MishkaAutomation.Knowledge.Enricher.PrivateShapes
  alias MishkaAutomation.Resources.Checks.OwnRow
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Settings

  @manage ["admin:dashboard:automation:hub:manage", "admin:api:automation:hub:manage"]
  @outcomes [:ok, :asked, :refused, :failed]
  @system [:log, :claim, :settle, :engine_read, :forget, :flush_open]
  @keep_days 30
  @refusal_kinds [:unknown, :value, :long]
  @script_salt "mishka_automation hub call script"

  postgres do
    table "mishka_automation_hub_calls"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :client, on_delete: :nilify
      reference :user, on_delete: :nilify
      reference :run, ignore?: true
    end

    custom_indexes do
      index [:inserted_at], all_tenants?: true
      index [:client_id, :inserted_at], all_tenants?: true
      index [:tool, :inserted_at], all_tenants?: true
      index [:site_id], all_tenants?: true
      index [:user_id], where: "user_id IS NOT NULL", all_tenants?: true
      index [:run_id], where: "run_id IS NOT NULL", all_tenants?: true
      index [:script_id], where: "script_id IS NOT NULL", all_tenants?: true
    end
  end

  oban do
    triggers do
      trigger :forget do
        action :forget
        read_action :engine_read
        use_tenant_from_record?(true)
        where expr(inserted_at < ago(^@keep_days, :day))
        queue(:automation)
        scheduler_cron("41 3 * * *")
        lock_for_update?(false)
        max_attempts(3)
        worker_module_name(MishkaAutomation.HubCall.Workers.Forget)
        scheduler_module_name(MishkaAutomation.HubCall.Schedulers.Forget)
      end
    end

    scheduled_actions do
      schedule :flush_open, "* * * * *" do
        action :flush_open
        queue(:automation)
        worker_module_name(MishkaAutomation.HubCall.Workers.FlushOpen)
      end
    end
  end

  actions do
    defaults [:read]

    read :engine_read do
      description "The `:forget` trigger's read: every site's calls when no tenant is given, one site's when it is."
      multitenancy :allow_global
      pagination keyset?: true, required?: false
    end

    create :log do
      description "Writes one call of the door (`MishkaAutomation.Hub.Call`)."

      accept [
        :client_id,
        :user_id,
        :group,
        :tool,
        :outcome,
        :reason,
        :ms,
        :args,
        :answer,
        :card_id,
        :pending,
        :run_id,
        :script_id,
        :script,
        :tool_step,
        :asked_first
      ]
    end

    update :claim do
      description "Takes an asked call to run, once: refused when it already ran."
      accept []
      validate attribute_equals(:outcome, :asked)
      validate attribute_equals(:ran_at, nil)
      change set_attribute(:ran_at, &DateTime.utc_now/0)
    end

    update :hold_to do
      description "An asked call whose card was drawn again is held to the record as it shows it now."
      accept [:pending]
      validate attribute_equals(:outcome, :asked)
      validate attribute_equals(:ran_at, nil)
    end

    update :settle do
      description "Writes how an asked call ended, and forgets its clear arguments."
      accept [:outcome, :reason, :ms, :answer]
      change set_attribute(:pending, nil)
    end

    action :flush_open, :integer do
      description "Every minute: the counts of each open MCP's last minute as its one row, when no later call wrote them (`MishkaAutomation.Hub.OpenLog`)."
      run MishkaAutomation.Resources.Actions.FlushOpen
    end

    destroy :forget do
      description "Forgets a call older than `keep_days/0` days (`:forget`)."
    end
  end

  policies do
    bypass [action(@system), AshOban.Checks.AshObanInteraction] do
      authorize_if always()
    end

    policy action(@system) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {OwnRow, by: [:user_id]}
      authorize_if {AccessPermissions, permissions: @manage}
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:site_id, nil)
      authorize_if expr(site_id == ^actor(:site_id))
    end
  end

  pub_sub do
    module Application.compile_env!(:mishka_cms_core, :endpoint)
    prefix "automation"
    transform &MishkaAutomation.HubCall.message/1

    publish :log, [:site_id, "hub"]
    publish :settle, [:site_id, "hub"]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? false
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :group, :string, allow_nil?: false, public?: true, constraints: [max_length: 40]
    attribute :tool, :string, allow_nil?: false, public?: true, constraints: [max_length: 160]

    attribute :outcome, :atom do
      allow_nil? false
      public? true
      constraints one_of: @outcomes
    end

    attribute :reason, :string, public?: true, constraints: [max_length: 40]
    attribute :ms, :integer, public?: true, constraints: [min: 0]
    attribute :args, :map, public?: true, default: %{}
    attribute :answer, :map, public?: true, default: %{}
    attribute :card_id, :uuid, public?: true

    attribute :run_id, :uuid do
      public? true
      description "The run that made the call; nil for an agent or a page."
    end

    attribute :script_id, :uuid do
      description "The code-mode script the row belongs to: its own row and each call it made."
    end

    attribute :script, :string do
      sensitive? true
      description "The text of a code-mode script, sealed (`script_text/1`)."
    end

    attribute :tool_step, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether a \"Use a CMS tool\" step made it, whose own run is the call too."
    end

    attribute :asked_first, :boolean do
      allow_nil? false
      public? true
      default false
      description "Whether a person was asked for it on a card of its run, before the door."
    end

    attribute :pending, :map do
      sensitive? true
      description "The arguments of an asked call, sealed, until it runs."
    end

    attribute :ran_at, :utc_datetime_usec, public?: true

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :client, MishkaAutomation.HubClient, public?: true

    belongs_to :run, MishkaAutomation.Run do
      define_attribute? false
      public? true
      description "The run that made it, while it is kept."
    end

    belongs_to :user, MishkaCmsCore.Accounts.User do
      domain MishkaCmsCore.Accounts
      public? true
      description "Whom the call acted as."
    end
  end

  # An open MCP's minute row holds its minute's counts in `args` (`MishkaAutomation.Hub.OpenLog`),
  # and how many of them were written as rows of their own (`written`), each one call already.
  calculations do
    calculate :counted?,
              :boolean,
              expr(
                not tool_step and
                  (is_nil(run_id) or is_nil(reason) or reason != "same_key")
              ) do
      description "Whether a tool's numbers count the row: not a \"Use a CMS tool\" step's own, nor a run's call answered from before."
    end

    calculate :run_number, :integer, expr(run.number)
    calculate :run_workflow_id, :uuid, expr(run.workflow_id)
    calculate :run_workflow_name, :string, expr(run.workflow.name)

    calculate :calls,
              :integer,
              expr(
                if reason == "minute" and is_nil(client_id) do
                  fragment(
                    "COALESCE((?->>'ok')::bigint, 0) + COALESCE((?->>'refused')::bigint, 0) + COALESCE((?->>'failed')::bigint, 0) + COALESCE((?->>'slowed')::bigint, 0) - COALESCE((?->>'written')::bigint, 0)",
                    args,
                    args,
                    args,
                    args,
                    args
                  )
                else
                  1
                end
              ) do
      description "How many calls the row stands for: one, or an open MCP's minute of calls less those written as rows of their own."
    end

    calculate :answered_calls,
              :integer,
              expr(
                cond do
                  reason == "minute" and is_nil(client_id) ->
                    fragment("COALESCE((?->>'ok')::bigint, 0)", args)

                  outcome == :ok ->
                    1

                  true ->
                    0
                end
              ) do
      description "How many of the row's calls were answered."
    end

    calculate :refused_calls,
              :integer,
              expr(
                cond do
                  reason == "minute" and is_nil(client_id) ->
                    fragment(
                      "COALESCE((?->>'refused')::bigint, 0) + COALESCE((?->>'failed')::bigint, 0) + COALESCE((?->>'slowed')::bigint, 0) - COALESCE((?->>'written')::bigint, 0)",
                      args,
                      args,
                      args,
                      args
                    )

                  outcome in [:refused, :failed] ->
                    1

                  true ->
                    0
                end
              ) do
      description "How many of the row's calls were refused, failed or slowed."
    end
  end

  @doc "The PubSub message of a call: its notification with the clear arguments taken out."
  @spec message(Ash.Notifier.Notification.t()) :: Ash.Notifier.Notification.t()
  def message(%{data: %__MODULE__{} = call} = notification),
    do: %{notification | data: %{call | pending: nil, script: nil}, changeset: nil}

  @doc """
  The script `code` as its row keeps it: sealed, with what looks like a key, a phone number or a
  real email address (never one of example.com) written
  over (`MishkaAutomation.Knowledge.Enricher.PrivateShapes.written_over/1`). nil for a call that
  ran none.
  """
  @spec sealed_script(String.t() | nil) :: String.t() | nil
  def sealed_script(nil), do: nil

  def sealed_script(code),
    do: code |> PrivateShapes.written_over() |> Settings.seal(@script_salt)

  @doc "The script a `lua_eval` row ran, as text, or nil for any other row."
  @spec script_text(map()) :: String.t() | nil
  def script_text(%{script: sealed}) when is_binary(sealed),
    do: Settings.open(sealed, @script_salt)

  def script_text(_call), do: nil

  @doc """
  How many days a call stays in the log: the `:forget` trigger forgets an older one each night,
  and every page that says how long the log keeps a call reads it here.
  """
  @spec keep_days() :: pos_integer()
  def keep_days, do: @keep_days

  @doc """
  The `answer` of a row refused as `invalid`: the sentence the hub answered, at most
  #{1000} letters, and its `kind` (`MishkaAutomation.Hub.Strict.kind/2`): `"unknown"` (a key
  the tool does not take), `"value"` (a value missing, out of range or of the wrong type) or
  `"long"` (a text, a list or an object over its bound). One reason, `invalid`, for them all,
  so an agent's answer, an open MCP's row a minute and the counts stay one; the call log says
  the kind (`MishkaAutomationWeb.Hub.Cells.outcome_text/1`).
  """
  @spec said(String.t(), MishkaAutomation.Hub.Strict.kind() | nil) :: %{String.t() => String.t()}
  def said(sentence, kind) when is_binary(sentence) and kind in @refusal_kinds,
    do: %{"refused" => String.slice(sentence, 0, 1000), "kind" => Atom.to_string(kind)}

  def said(sentence, _no_kind) when is_binary(sentence),
    do: %{"refused" => String.slice(sentence, 0, 1000)}

  @doc ~s[What a refused row's input did wrong (`said/2`): "unknown", "value", "long" or nil.]
  @spec refusal_kind(map()) :: String.t() | nil
  def refusal_kind(%{outcome: :refused, answer: %{"kind" => kind}}) when is_binary(kind),
    do: kind

  def refusal_kind(_call), do: nil

  @doc """
  The `answer` of a failed row: the sentence the agent read of what failed
  (`MishkaAutomation.Hub.Error.sentence_of/1`), at most #{1000} letters. It names fields and codes
  and an error id the server log holds, never a stack.
  """
  @spec failed(String.t()) :: %{String.t() => String.t()}
  def failed(sentence) when is_binary(sentence),
    do: %{"failed" => String.slice(sentence, 0, 1000)}

  @doc "The sentence a refused row (`said/2`) or a failed one (`failed/1`) keeps, or nil."
  @spec refusal(map()) :: String.t() | nil
  def refusal(%{outcome: :refused, answer: %{"refused" => sentence}}) when is_binary(sentence),
    do: sentence

  def refusal(%{outcome: :failed, answer: %{"failed" => sentence}}) when is_binary(sentence),
    do: sentence

  def refusal(_call), do: nil

  @doc "What a call may end in."
  @spec outcomes() :: [atom()]
  def outcomes, do: @outcomes
end
