# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Call do
  @moduledoc """
  The MCP hub's door (#173): every tool call, from any protocol, a page's "Try it" or a script,
  passes `run/3`, and every one leaves one row in the call log (`MishkaAutomation.HubCall`).

      Hub.Call.run(caller, "blog:blog_post:publish", %{"id" => post.id})
      #=> {:ok, %{"id" => "…", "title" => "…", "made" => […]}}  it ran as the caller's person
      #=> {:asked, %{call: "…", card: "…", site: "…", status: "waiting"}}  a person decides first
      #=> {:refused, :not_found}                               not a tool this caller may use
      #=> {:refused, {:person, "Only a person …"}}              a rule keeps it for a person
      #=> {:refused, {:never, "A rule of this site says …"}}    a rule says Never
      #=> {:refused, {:invalid, "status was sent beside …", table}}  it sent what the tool does not take
      #=> {:refused, :site}                                    a site user named a site
      #=> {:failed, "name: is required"}                       the action answered an error

  In order, each step refusing ends the call:

    1. **Calls a minute.** At most the caller's `calls_a_minute`, never more than the site's
       "Hub calls each minute, per caller" (`MishkaAutomation.Settings.SiteLimits.hub_calls/1`),
       counted per client in the core's `MishkaCmsCore.Runtime.States.RateLimitState`. Over it,
       `{:refused, {:slow_down, ms}}`, logged once a minute, not once a call.
    2. **The catalogue and the rules.** The tool is among those the caller may find in its group
       (`MishkaAutomation.Hub.Catalog.verdict_of/3`), and the hub's rules leave it open
       (`MishkaAutomation.Hub.Rules`, #193, ADR 0023): a forged name, a tool of another group, a
       tool turned off, a change for a caller who is not staff, or one the person lacks the
       permission of is `{:refused, :not_found}`, the same answer for each, so a caller learns
       nothing of the tools it may not reach. A tool the caller has whose outside server is paused
       answers `{:refused, {:paused, sentence}}`: which server, and who turns it on
       (`MishkaAutomation.Hub.Catalog.paused/3`). A tool it could reach that a rule says Never for
       (of the site, All sites, the MCP, the key, the Library choice…) answers
       `{:refused, {:never, sentence}}` naming whose rule it is and its reason (`never/3`), so
       the agent does not take it for a tool that is not there; the row's reason names the rule's
       source (`rule:site`, never its line). A call that comes from a run (`Caller`'s `origin`) of
       a tool the site's "Never allowed, at any level" names (`MishkaAutomation.BlockRule`) is
       `{:refused, {:blocked, sentence}}`, whoever the run acts for, in the sandbox too, whatever a
       card's answer said, and all of a run's calls are while those rules cannot be read; its row's
       reason is `rule:blocked` and it keeps the sentence, which names the rule. A tool the caller could use
       but a rule keeps for a person answers `{:refused, {:person, sentence}}` with the rule's
       line, so the agent can prepare the work and ask (owner, 2026-12-13). The catalogue is a
       convenience, never the wall: the action's own policies still decide, and an action that
       declares its rule (`MishkaAutomation.Hub.AgentRules`) forbids it again there.
       What a call may send is asked next: a CMS tool's keys (`MishkaAutomation.Hub.Tool.arranged/2`),
       and of an outside server's tool every argument, by the schema the server gave
       (`MishkaAutomation.Hub.Servers.Arguments`). What is missing or not taken is
       `{:refused, {:invalid, sentence, table}}` before anything else, so no person is asked about a
       call that could only fail.
    3. **The site.** A call acts on the address's site, unless a master sends the option `site`
       (ADR 0027): a site's lower-case id or its host (written in Unicode or ACE, read as its ACE form), which
       must name a site of this CMS (the core's site state, no query), else `{:refused, {:invalid, sentence, table}}` (`not_found` on `site`). The tool is then
       judged on that site too and the stricter verdict holds. A call that runs is logged on
       that site, where it acted, so its numbers and call log show it; one that asks first has its
       row and its card there too, so the site that would change reads the question in its own
       Decisions, by its own hours for a card and for a yes. The agent looks again on the address
       it asked on (`status/2` finds a master's call on any site), and its key's and its person's
       questions are counted over every site. A master twin's update or removal by `id` that names a site reads the
       record first (one read, only for such a call) and is refused with a sentence when the
       record is of another site (`not_found` on `id`, #201); an id that is no id at all is left to the action, which
       answers it as it answers a site user (`invalid_input` on `id`). Anyone else who sends `site` is `{:refused, :site}`, with one warning in
       the log and a `refused` row (reason `site`), and runs nothing. A call from inside a run
       stays on the run's site: `site` names no other, and a twin's record by `id` is read first
       as above. A master runs the tool's
       `master_action` twin (`MishkaAutomation.Hub.Tool.for_caller/2`) with no tenant; a tool
       with no twin, or whose twin could not read its record with no tenant
       (`MishkaAutomation.Hub.Tool.action_for/2`), runs as the master acting in that site
       (`MishkaCmsCore.Accounts.AdminSite.acting/2`), so an action that reads `actor.site_id`
       works there. A site user's actor is never changed.
    4. **The verdict.** The rules' verdict says whether it runs alone or asks first (the site's
       choice in the Library, ADR 0016, is its base; a derived tool's own `rule` holds over a
       looser choice). A rule about some input (a derived tool's `rule_when`, #201) is added
       now, when the call's own input matches it (`MishkaAutomation.Hub.Rules.with_input/6`,
       values compared as text) or, for a derived tool's, when the record it changes has the value
       now (one read, `MishkaAutomation.Hub.Rules.OnRecord`): a Blog post's update that publishes
       asks first and so does any change of a published one, one that fixes a typo in a draft
       runs alone. It only makes the verdict stricter, and one that keeps the tool for a
       person or says Never refuses as step 2 does. While nothing but the tool's own default asks,
       its `alone_when` lets some calls of an agent outside a run go alone
       (`MishkaAutomation.Hub.AloneWhen`): a note in the person's own notebook. A dry run names the
       rule that holds (`"rule"`, `rule_shown/1`).
    5. **The checks** (`"hub:checks"`): each plugin is handed `%{caller:, tool:, args:, rule:,
       ask:, refused: nil}`, `rule` the verdict so far and `ask` whether it asks first, and may set
       `refused` to a sentence (`{:refused, {:check, sentence}}`) or `ask` to `true`. A check adds,
       never removes: the door keeps the verdict's Ask first whatever `ask` comes back. (The plugins
       are one chain, so a later plugin could still clear what an earlier one set: both are
       installed code, as with `"hub:rules"`.) A check that raises, or checks that cannot run,
       refuse the call with a sentence that names the plugin, even one that would have asked: a
       failing check never lets a call through (`MishkaAutomation.Helpers.Chain.run/2`). A change
       or removal by `id` on the call's own site (every one but a master twin's) that asks first
       is refused now,
       `{:refused, {:check, sentence}}`, when its record is certainly not on
       that site: no record of that id there (one read, `Ash.exists?/2`, only on this path),
       or an id that is no id. A call that asks first is then put to its action's
       own prechecks (`MishkaCmsCore.Agent.Prechecks`, `"agent:prechecks"`): one the action
       certainly refuses, such as a settings save that sets a secret or a download from a
       private address, is `{:refused, {:check, sentence}}` with the action's sentence, and no
       card opens. Last, its arguments are put to the action itself
       (`MishkaAutomation.Hub.DryRun.check/3`): a value the action does not take (a name over its
       longest) is an invalid call with the action's sentence, so nobody approves a call that
       cannot work. It reads the record of a change or a removal. A call that runs alone is left to
       the action. `askable/3` is this check for a caller that asks a person itself.
    6. **Ask first.** A decision card opens in Decisions for the caller's person (ADR 0007, `Wait
       :open_hub`) and the call answers at once with `{:asked, …}`. A person who cannot open
       Decisions (a site user, or staff without its area, `deciders/0`) cannot answer there, so
       the card also asks the site's people who hold that area, and any of them decides. The card
       keeps the person the call acts as (`acts_as`): someone else answers it only when they reach
       that person's site and hold at least their permissions, so a master's card is a master's
       alone (the Wait's `hub_lock`, `MishkaAutomation.Decisions.Audience.hub_lock/1`). The card
       names the agent (`agent`, its key's or sign-in's name, with the app it said it is) and the
       record the call names (`about`, with its title and its editor's address), says every value
       the call writes, beside what the record holds now (`MishkaAutomation.Hub.DryRun.writes/4`,
       `MishkaAutomation.Tools.Handed`: the first in words, the whole behind "What it hands the tool", a
       secret in neither), and opens with a
       plain sentence (`MishkaAutomation.Hub.Asked`), so an editor open on that record shows it to
       be answered there (`MishkaAutomation.Wait :document_cards`). `status/2` (the
       `decision_status` tool) reads it; approved, the call runs then, once, after the catalogue,
       Never and the checks are asked again as they stand then. Its clear arguments wait sealed
       in the row (`MishkaCmsCore.Settings.seal/2`), so a copy of the database holds none of them.
       The same call again (the same key, person, tool and arguments) while that card is open
       answers the first call's id and card and opens no other: its row is `asked` with the
       reason `waiting` and nothing to run, so a key in a loop of 60 calls a minute leaves one
       card, not 60. It costs one read of the caller's newest asked calls of the tool, and one of
       the card when their arguments match; another input, another key or a card answered or
       ended opens a new one.
    7. **The action** runs as the Ash AI tool `describe_tool` described
       (`MishkaAutomation.Hub.Tool.ash_tool/1`, `AshAi.Tools.execute/4`), so a call takes exactly
       the arguments its schema names: the inputs under `"input"`, a record to change by its
       `"id"`, a read's `"filter"`, `"sort"`, `"limit"`, `"offset"`, `"result_type"` and
       `"fields"` (the fields to answer beside the id, #196, `MishkaAutomation.Hub.Tool.ash_tool/2`). A client
       may also send the tool's own arguments at the top level (`MishkaAutomation.Hub.Tool.arranged/2`
       puts them under `"input"` before the checks see them, and keeps a tool's own argument named
       `input`); a key the tool does not take fails with a sentence that names the keys sent and
       the shape `describe_tool` shows, a key beside a proper `"input"` that is no option is
       refused with "… was sent beside input", and an option of the wrong type or out of range
       (`limit`, `offset`, `filter`…, `MishkaAutomation.Hub.Tool.Options`) with what it takes:
       each is `{:refused, {:invalid, sentence, table}}`, the table naming the code and the key
       (`MishkaAutomation.Hub.Error.invalid/3`: `unknown_key`, `unknown_field`, `out_of_range`,
       `too_long`…), runs nothing, is logged once as a warning and
       leaves a `refused` row (reason `invalid`) that keeps the sentence and what it did wrong in
       a word, an unknown key, a wrong value or one too long (`MishkaAutomation.Hub.Strict.kind/2`,
       `MishkaAutomation.HubCall.said/2`; `refused_input/4` writes the same row for a fixed tool's
       own input). It runs
       with the caller's person as `actor`, the site as `tenant` (authorized, the domains'
       default) and `context: %{shared: %{hub: %{client_id, client_name, client_app, group,
       read_only, approved, key}}}` (`client_app` the app the agent said it is,
       `MishkaAutomation.Hub.ClientApp`), so the CMS's events tell a hub call apart, the builder's History names the
       agent by its key's name ("Agent" for none), and an action's own rule
       (`MishkaAutomation.Hub.Checks.Agent`) knows whether a person approved this very call
       (`approved`: after a card's yes, or for a workflow's step that already asked). A tool of an outside server runs
       `MishkaAutomation.HubServer`'s `:call_tool` the same way, as the caller, which calls the
       server behind its breaker and limits (`MishkaAutomation.Hub.Servers.call/4`) and answers
       what it said as data. A read hands on at most its page size
       (`MishkaAutomation.Hub.Tool.page_size/1`, the action's `max_page_size` unless a developer
       sets less) and says whether there are `"more"`; an answer too big for an agent is cut to its
       first records and says so in `"note"`, with how to ask for less
       (`MishkaAutomation.Hub.AnswerSize`); a failure answers Ash AI's short sentence (`AshAi.Tool.Errors`), and an
       error of the code itself only an id the server log names.
    8. **The sinks** (`"hub:call_sinks"`): each plugin is handed `%{call: %HubCall{}}` after the
       row is written; what it answers is not read.

  ## Nobody (an open MCP)

  A caller with nobody (`MishkaAutomation.Hub.Caller`'s `open`, #188 stage 7, ADR 0024) passes the
  same steps, with these differences:

    * step 1 counts nothing here: the HTTP door counted the request against the open MCP's five
      counters before it was read (`MishkaAutomation.Hub.OpenLimits`);
    * step 2 finds only the tools open to anyone that run alone (`MishkaAutomation.Hub.Catalog`);
      any other name, a change, a staff tool, an Ask first tool, `decision_status`, `lua_docs` and
      `lua_eval` included, is `{:refused, :not_found}`;
    * step 5: a check that asks (`ask: true`) is a refusal, `{:refused, {:check, …}}`: nobody can
      answer a card for a stranger;
    * step 6 cannot happen;
    * step 7 runs the read with `actor: nil` through `MishkaAutomation.Hub.Open.run/3`: the
      arguments cut to what the tool opened (`MishkaAutomation.Hub.Open.arguments/2`), a time
      limit, each record cut to its open fields;
    * the log is counts, not a row a call (`MishkaAutomation.Hub.OpenLog`), and the sinks are not
      handed them.

  ## A dry run

  `dry_run/3` (One tool's "Dry run", #182) passes steps 1 to 5 as a call does, so a dry run is
  refused where the call would be, then answers what the tool would do
  (`MishkaAutomation.Hub.DryRun`) instead of running it. Ask first does not ask: nothing runs, so
  there is nothing for a person to approve, and the real call still asks. It writes no row of the
  call log (it is not a call; only a caller over its calls a minute is logged, once a minute, as
  for a call) and hands nothing to the sinks.

  ## A key

  `run(caller, name, args, key: key)` gives the call a name of the caller's own (#273, ADR 0044),
  so a call sent again after its answer was lost, as an agent step does when the node stopped
  between the tool and its turn's save, never runs its tool twice. Every step above still runs
  first, so a caller who lost the tool is refused as before. Then, for a tool that changes
  something (a read runs again; an open MCP's caller has no key), the door claims the key on the
  caller's site (`MishkaAutomation.Hub.Claims`), runs the tool and keeps its answer. A second call
  under the key:

    * after the first one ended, well or failed: the first one's answer; nothing runs, and its
      row's reason is `same_key`;
    * while the first one runs, or after it stopped with no end written: `{:refused, {:uncertain,
      sentence}}`; nothing runs, since the tool may have (row reason `uncertain`);
    * while a person decides about the first one: that call's card again; once they said yes, it
      runs now, as `status/2` would run it; once they said no, or nobody answered, that refusal;
    * with another person, tool or input: `{:refused, {:invalid, sentence, table}}` with the code
      `key_reused`, saying nothing of the first call.

  An outside agent names its call with `call_tool`'s `key`, `hub.call`'s third argument in a
  script, or `_meta` on a tool listed by its own name (`MishkaAutomation.Hub.Protocol.Full`).

  The tool so runs at most once under one key. The action reads the key in
  `context.shared.hub.key`, to hand on to a provider that takes one (a mail, a payment); an outside
  MCP server is not sent it, since MCP names no field for it. A keyed change costs two writes more,
  a call with no key and a read none.

  ## A receipt

  Where the CMS keeps agent receipts ("Keep agent receipts"), a change of a tool an extension
  declares on `agent:operations` leaves one (#341, `MishkaAutomation.Receipts.ToolReceipt`): what the
  CMS found when it looked for itself, whatever the tool answered. The answer then holds `"receipt"`,
  `%{"id", "status"}` and, when it is not verified, `"stopped_at"`, the stage that stopped it, so an
  agent sees that a call that answered well did not do what it says; a caller whose person may not
  read the receipt is told nothing of it. The row keeps the receipt's id. A second call under the
  same key answers the first one's receipt, and a read or a refused call leaves none.

  ## Refused at the door

  A key or an agent's sign-in the door knows by its token but refuses (revoked, ended, its person
  no longer allowed) never reaches `run/3`; `refused_at_door/3` writes its row instead
  ("refused: key revoked" in the log), once a minute a client.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :call]` (`event/0`), a span: `:start` and `:stop` with the
      metadata `:site_id`, `:client_id`, `:user_id`, `:group`, `:tool`, and on `:stop` the
      `:outcome` (`:ok`, `:asked`, `:refused`, `:failed`), the `:rule_source` (the source of
      the verdict that held, `:policy` or `:default` when no rule capped it; nil when the tool was
      not found) and `:repeat` (what the call's key said: `:same_key`, `:uncertain` or
      `:key_reused`, else `:none`).
    * `[:mishka_cms, :automation_hub, :rule, :capped]` (`capped_event/0`) when a rule refused a
      call or sent it to a card, with the metadata `:site_id`, `:client_id`, `:user_id`, `:tool`,
      `:cap` and `:source`.
    * `[:mishka_cms, :automation_hub, :dry_run]` (`dry_run_event/0`), a span of `dry_run/3` with
      the same metadata, its `:outcome` `:ok`, `:invalid` or `:refused`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Error.Query.Required
  alias Ash.Resource.Info
  alias AshAi.Tool.Errors
  alias MishkaAutomation.Builder.AskedDocument
  alias MishkaAutomation.Decisions.Settings, as: Cards
  alias MishkaAutomation.Events
  alias MishkaAutomation.Helpers.Chain
  alias MishkaAutomation.Knowledge.{AgentWords, OwnCall}
  alias MishkaAutomation.Receipts.ToolReceipt
  alias MishkaAutomation.Run.Export
  alias MishkaAutomation.Tools.{AsksWhen, Handed}
  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.{
    AnswerData,
    AnswerSize,
    Asked,
    Caller,
    Catalog,
    Claims,
    DoorInput,
    DryRun,
    Error,
    Include,
    Limits,
    Open,
    OpenLog,
    Rules,
    Seen,
    Servers,
    Strict,
    Tool
  }

  alias MishkaAutomation.Hub.Servers.Arguments
  alias MishkaAutomation.{HubCall, HubClient, HubServer}
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Settings.{SiteLimits, StandIns}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Agent.{Prechecks, Redactor}
  alias MishkaCmsCore.Runtime.Idna
  alias MishkaCmsCore.Runtime.States.{RateLimitState, SiteState}
  alias MishkaCmsCore.Settings
  alias MishkaInstaller.Event.Hook

  @event [:mishka_cms, :automation_hub, :call]
  @capped [:mishka_cms, :automation_hub, :rule, :capped]
  @own_sources [:policy, :default]
  @one_persons MishkaAutomation.Hub.Rules.one_persons()
  @dry_run [:mishka_cms, :automation_hub, :dry_run]
  @window :timer.minutes(1)
  @limit 100
  @source_key {__MODULE__, :rule_source}
  @repeat_key {__MODULE__, :repeat}
  @pending_salt "mishka_automation hub pending call"
  @not_let %{
    "rejected" => :rejected,
    "expired" => :expired,
    "taken_back" => :taken_back,
    "server_removed" => :server_removed,
    "person_gone" => :person_gone,
    "client_gone" => :client_gone
  }
  @deciders ["admin:dashboard:automation:decision", "admin:dashboard:automation:workflow"]

  @type refusal ::
          :not_found
          | {:person, String.t()}
          | {:never, String.t()}
          | {:blocked, String.t()}
          | :rejected
          | {:rejected, String.t()}
          | :expired
          | :taken_back
          | :server_removed
          | :person_gone
          | :client_gone
          | :window_closed
          | {:lapsed, String.t()}
          | {:paused, String.t()}
          | {:too_many_waiting, String.t()}
          | {:changed, String.t()}
          | {:not_waiting, String.t()}
          | :call_not_found
          | {:check, String.t()}
          | {:invalid, String.t(), Error.t()}
          | {:uncertain, String.t()}
          | :site
          | {:slow_down, pos_integer()}
  @type answer ::
          {:ok, map()}
          | {:asked, %{call: String.t(), card: String.t(), site: String.t(), status: String.t()}}
          | {:refused, refusal()}
          | {:failed, String.t()}

  @doc "The telemetry span of every call, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "The telemetry event of a call a rule refused or sent to a card, see the moduledoc."
  @spec capped_event() :: [atom()]
  def capped_event, do: @capped

  @doc """
  Calls the tool `name` with `args` as `caller`, see the moduledoc. `opts`: `asked: true` when a
  person already approved this very call elsewhere (a workflow's tool step asked first, ADR
  0016), so step 5 does not ask again; every other step still runs. `key: "…"`, the caller's own
  name for this very call, so a call sent again under it runs once (see "A key" in the moduledoc).
  `tool_step: true` and `asked_first: true` are kept on its row (`MishkaAutomation.HubCall`).
  `most: bytes`, the biggest answer the caller hands on, in place of the hub's own cap.
  `tried_on: :hub` or `:tool`, the page whose Try it sent it: the card of a call that asks first
  keeps it, and lives as long as that page waits (`MishkaAutomation.Hub.TriedCard`).
  """
  @spec run(Caller.t(), String.t(), map(), keyword()) :: answer()
  def run(%Caller{} = caller, name, args, opts \\ []) when is_binary(name) and is_map(args) do
    meta = meta(caller, name)

    :telemetry.span(@event, meta, fn ->
      # A tool may call another one (`MishkaAutomation.Theme.Source`): what the outer call keeps for
      # its own telemetry is put back.
      outer = Process.get(@source_key)
      answer = door(caller, name, args, Map.new(opts))
      source = Process.delete(@source_key)
      repeat = Process.delete(@repeat_key) || :none
      if outer, do: Process.put(@source_key, outer)
      {answer, Map.merge(meta, %{outcome: elem(answer, 0), rule_source: source, repeat: repeat})}
    end)
  end

  @doc "The telemetry span of every dry run, see the moduledoc."
  @spec dry_run_event() :: [atom()]
  def dry_run_event, do: @dry_run

  @doc """
  What calling the tool `name` with `args` as `caller` would do, without running it: refused as
  the call would be, else `MishkaAutomation.Hub.DryRun.preview/3`'s answer. See "A dry run" in
  the moduledoc.
  """
  @spec dry_run(Caller.t(), String.t(), map()) :: DryRun.answer() | {:refused, refusal()}
  def dry_run(%Caller{} = caller, name, args) when is_binary(name) and is_map(args) do
    meta = meta(caller, name)

    :telemetry.span(@dry_run, meta, fn ->
      answer =
        with :ok <- room(caller, name),
             {:ok, tool, verdict} <- found(caller, name),
             {:ok, args} <- arranged(caller, tool, args),
             {:ok, site_id, verdict} <- sited(caller, tool, args, verdict),
             {:ok, verdict} <- matched(caller, tool, args, site_id, verdict),
             {:ok, _ask?} <- checked(caller, tool, args, site_id, verdict) do
          {tenant, args} = Tool.on_site(tool, site_id, Map.delete(args, "site"))

          tool
          |> DryRun.preview(args,
            actor: actor(caller, tenant),
            tenant: tenant,
            context: %{shared: shared(caller, %{})}
          )
          |> ruled_by(verdict)
        else
          {:refused, {:invalid, _kind, table}} -> {:invalid, Error.sentence_of(table)}
          {:refused, reason, _verdict} -> {:refused, reason}
          refused -> refused
        end

      {answer, Map.put(meta, :outcome, elem(answer, 0))}
    end)
  end

  @doc """
  What the door would do with a call of the tool `name` with `args` as `caller`, without running
  it and without asking anyone (a refusal ends the call, so it leaves the row `run/4` would write): `{:alone, tool}` when it would run now, `{:ask, tool}` when a
  person must approve it first (a rule, the Library or a check asks), or `{:refused, reason}` as
  `run/4` would refuse it. Steps 2 to 6 of the moduledoc run (the calls a minute are counted by
  `run/4` alone), so a caller that asks a person itself (an agent step's own card,
  `MishkaAutomation.AI.StepType.Agent`) then calls `run/4` with `asked: true` once approved, or
  `run/4` plainly when alone.
  """
  @spec verdict(Caller.t(), String.t(), map(), keyword()) ::
          {:alone, Tool.t()} | {:ask, Tool.t()} | {:refused, refusal()}
  def verdict(%Caller{} = caller, name, args, opts \\ [])
      when is_binary(name) and is_map(args) do
    started = System.monotonic_time()

    with {:ok, tool, verdict} <- found(caller, name),
         {:ok, args} <- arranged(caller, tool, args),
         :ok <- taken_there(caller, tool, args, opts),
         {:ok, site_id, verdict} <- sited(caller, tool, args, verdict),
         {:ok, verdict} <- matched(caller, tool, args, site_id, verdict),
         {:ok, ask?} <- checked(caller, tool, args, site_id, verdict) do
      Process.delete(@source_key)
      if ask?, do: {:ask, tool}, else: {:alone, tool}
    else
      refused ->
        Process.delete(@source_key)
        refused(caller, name, args, {started, marks(opts)}, refused)
    end
  end

  @doc """
  The checks of a call that asks first (step 5 of the moduledoc), for a caller that asks a person
  about a call the door would run alone (an agent step whose level or own list asks): `:ok`, or
  the refusal `verdict/3` answers. `tool` is `verdict/3`'s, and the call acts on `caller`'s site.
  """
  @spec askable(Caller.t(), Tool.t(), map()) :: :ok | {:refused, refusal()}
  def askable(%Caller{} = caller, %Tool{} = tool, args) when is_map(args) do
    started = System.monotonic_time()

    with {:ok, args} <- arranged(caller, tool, args),
         {:ok, {:ask, _built}} <- prechecked(caller, tool, args, caller.site_id) do
      :ok
    else
      refused -> refused(caller, tool.name, args, {started, %{}}, refused)
    end
  end

  @doc """
  How the asked call `call_id` of `caller` stands: `{:asked, …}` while its card waits; once it is
  approved, the call runs now (once, whoever asks) and this is its answer; `{:refused, {:rejected,
  sentence}}` with the reason a person gave for a no, `{:refused, :rejected}` or `{:refused, :expired}`
  when they gave none or the card ended, `{:refused, :taken_back}`
  when the agent took its question back, `{:refused, {:changed, sentence}}` when the record is no
  longer as the card showed it, `{:refused, {:lapsed, sentence}}` when the yes is older than it lasts
  (`automation.cards.yes_lasts`, a day), and `{:refused, :server_removed}` when the outside server
  of its tool was removed or `{:refused, :person_gone}` when its person could use the hub no more
  or `{:refused, :client_gone}` when its key had ended (`MishkaAutomation.Hub.AskedCard`);
  `{:refused, :call_not_found}` for a call of another client or none. A call that already ran
  answers `{:done, outcome}`.
  """
  @spec status(Caller.t(), String.t()) :: answer() | {:done, atom()}
  def status(%Caller{} = caller, call_id) when is_binary(call_id) do
    with {:ok, %HubCall{} = call} <- own(caller, call_id),
         {:ok, card} <-
           Ash.get(MishkaAutomation.Wait, call.card_id, authorize?: false, tenant: call.site_id) do
      settled(caller, call, card)
    else
      _none -> {:refused, :call_not_found}
    end
  end

  @doc """
  How the asked call of `caller` whose card is `card_id` stands, as `status/2`: what the page a
  person tried a tool on asks when the card changes.
  """
  @spec card_status(Caller.t(), String.t()) :: answer() | {:done, atom()}
  def card_status(%Caller{} = caller, card_id) when is_binary(card_id) do
    caller
    |> its_calls()
    |> Ash.Query.filter(card_id == ^card_id)
    |> Ash.Query.select([:id])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(authorize?: false)
    |> case do
      nil -> {:refused, :call_not_found}
      %{id: id} -> status(caller, id)
    end
  end

  defp door(caller, name, args, opts) do
    started = System.monotonic_time()
    asked? = opts[:asked] == true

    with :ok <- room(caller, name),
         {:ok, tool, verdict} <- found(caller, name),
         {:ok, args} <- arranged(caller, tool, args),
         :ok <- taken_there(caller, tool, args, opts),
         {:ok, site_id, verdict} <- sited(caller, tool, args, verdict),
         {:ok, verdict} <- matched(caller, tool, args, site_id, verdict),
         {:ok, ask?} <- checked(caller, tool, args, site_id, verdict) do
      case {ask?, asked?} do
        {{:ask, built}, false} -> ask_once(caller, tool, args, {verdict, site_id, built}, opts)
        _alone_or_asked -> ran(caller, tool, args, site_id, started, opts)
      end
    else
      refused -> refused(caller, name, args, {started, marks(opts)}, refused)
    end
  end

  @doc """
  Writes the row of a call of `caller` its run did not let through to the door, so nothing ran:
  `reason` is `"rejected"` (a person said no on the run's card), `"expired"` (nobody answered it),
  `"server_removed"` (its outside server was removed while the card waited) or `"check"` (a plugin
  of the run's step refused it).
  """
  @spec not_let(Caller.t(), String.t(), map(), String.t()) :: :ok
  def not_let(%Caller{} = caller, name, args, reason)
      when reason in ["rejected", "expired", "server_removed", "check"] do
    log(caller, name, :refused, %{reason: reason, args: args, asked_first: reason != "check"})
    :ok
  end

  # What the row of a run's call says of it (`MishkaAutomation.HubCall`), from `run/4`'s options.
  defp marks(opts),
    do: %{tool_step: opts[:tool_step] == true, asked_first: opts[:asked_first] == true}

  # What the caller is answered for a refusal of the steps before the tool runs, its row written
  # (a caller over its calls a minute has its own, once a minute).
  defp refused(_caller, _name, _args, _noted, {:refused, {:slow_down, _ms}} = refused),
    do: refused

  defp refused(caller, name, _args, noted, {:refused, {:invalid, kind, table}}) do
    sentence = Error.sentence_of(table)
    log(caller, name, :refused, facts(noted, %{reason: "invalid", said: sentence, kind: kind}))
    {:refused, {:invalid, sentence, table}}
  end

  defp refused(caller, name, args, noted, {:refused, {:blocked, sentence} = reason, _verdict}) do
    log(
      caller,
      name,
      :refused,
      facts(noted, %{reason: reason(reason), said: sentence, args: args})
    )

    {:refused, reason}
  end

  defp refused(caller, name, args, noted, {:refused, reason, verdict}) do
    log(caller, name, :refused, facts(noted, %{reason: ruled(verdict, reason), args: args}))
    {:refused, reason}
  end

  defp refused(caller, name, args, noted, {:refused, reason} = refused) do
    log(caller, name, :refused, facts(noted, %{reason: reason(reason), args: args}))
    refused
  end

  defp facts({started, marks}, facts), do: marks |> Map.put(:started, started) |> Map.merge(facts)

  @doc """
  Counts one call of `caller` against its calls a minute (step 1 of the moduledoc): `:ok`, or
  `{:refused, {:slow_down, ms}}` once over, logged once a minute. `run/3` asks it first; a
  code-mode script (`MishkaAutomation.Hub.Lua`) asks it for the script itself, and each tool the
  script calls passes `run/3`, so a script of 200 calls counts 201.
  """
  @spec room(Caller.t(), String.t()) :: :ok | {:refused, {:slow_down, pos_integer()}}
  def room(%Caller{open: true}, _name), do: :ok

  def room(%Caller{} = caller, name) do
    key = "hub:calls:#{caller.client_id || caller.user.id}"
    limit = min(caller.calls_a_minute, SiteLimits.hub_calls(caller.site_id))

    case RateLimitState.hit(key, @window, limit) do
      {:allow, _count} ->
        :ok

      {:deny, ms} ->
        once_a_minute(caller, name, key)
        {:refused, {:slow_down, max(ms, 1)}}
    end
  end

  @doc """
  Counts `count` messages of the signed-in `caller` against the messages a minute its site takes
  from one key or sign-in (`MishkaAutomation.Settings.SiteLimits.hub_messages/1`), whatever they
  ask: `:ok`, or `{:refused, {:slow_down, ms}}` once over, logged once a minute as `name`. The door
  asks it before it reads the message, so a list of tools asked for in a loop is held too, beside
  `room/2` that counts the calls.
  """
  @spec message_room(Caller.t(), String.t(), pos_integer()) ::
          :ok | {:refused, {:slow_down, pos_integer()}}
  def message_room(%Caller{} = caller, name, count) do
    key = "hub:messages:#{caller.client_id || caller.user.id}"

    case RateLimitState.hit(key, @window, SiteLimits.hub_messages(caller.site_id), count) do
      {:allow, _count} ->
        :ok

      {:deny, ms} ->
        once_a_minute(caller, name, key)
        {:refused, {:slow_down, max(ms, 1)}}
    end
  end

  defp once_a_minute(caller, name, key) do
    case RateLimitState.hit(key <> ":logged", @window, 1) do
      {:allow, _count} -> log(caller, name, :refused, %{reason: "slow_down", args: %{}})
      {:deny, _ms} -> :ok
    end
  end

  # The tool and its verdict, or why not: a rule's refusal carries the verdict, so the row names
  # its source and the `:capped` event is told.
  defp found(caller, name) do
    case Catalog.verdict_of(caller, caller.group, name) do
      {:ok, %Tool{} = tool, verdict} ->
        Process.put(@source_key, verdict.source)
        {:ok, tool, verdict}

      {:person, tool, verdict} ->
        capped(caller, tool.name, verdict)
        {:refused, {:person, person_line(verdict, tool)}, verdict}

      {:hidden, tool, verdict} ->
        capped(caller, name, verdict)
        {:refused, never(caller, tool, verdict), verdict}

      {:error, :not_found} ->
        caller |> Catalog.paused(caller.group, name) |> not_there()
    end
  end

  defp not_there(nil), do: {:refused, :not_found}

  defp not_there(server) do
    {:refused,
     {:paused,
      plain(
        "default",
        gettext_noop(
          "The server {$name} is paused, so its tools wait and the call was not run. A person who manages the MCP hub of this site turns it on again on the server's page: tell them you need it."
        ),
        name: server
      )}}
  end

  defp capped(caller, name, %{source: source} = verdict) do
    Process.put(@source_key, source)

    if not own?(verdict),
      do:
        :telemetry.execute(@capped, %{count: 1}, %{
          site_id: caller.site_id,
          client_id: caller.client_id,
          user_id: Caller.user_id(caller),
          tool: name,
          cap: verdict.cap,
          source: source
        })

    :ok
  end

  # A rule of a person (an admin, a site) is their own words; one in code is a msgid.
  # What only a person does, in words: the rule's line, else what the tool does, else its name.
  defp person_line(%{line: line, source: source}, _tool)
       when is_binary(line) and source in [:ash, :hub, :plugin],
       do: said(plain("default", line, []))

  defp person_line(%{line: line}, _tool) when is_binary(line), do: said(line)

  defp person_line(_verdict, %{summary: summary}) when is_binary(summary) and summary != "",
    do: said(summary |> plain_text() |> String.trim_trailing("."))

  defp person_line(_verdict, %{name: name}), do: said(name)

  @doc """
  What the door answers for `tool`, which the rule `verdict` hides from `caller` with Never
  (`MishkaAutomation.Hub.Catalog.verdict_of/4`'s `:hidden`): `{:never, sentence}`, naming whose
  rule it is (this site, All sites, this MCP, this access key, the Library choice, the tool's
  default, its action or an installed extension) and the rule's own reason when it has one, so an
  agent knows the tool is there and is not run here. The hub's own rule (a caller who is not staff
  only reads), a key or an MCP that only reads, and every call of nobody on an open MCP stay
  `:not_found`, as a tool beyond the caller's reach does. A rule of the site's "Never allowed" is
  `{:blocked, sentence}` (`blocked_text/2`). No query.

      Call.never(caller, tool, %Rule{cap: :never, source: :site, line: "Posts stay"})
      #=> {:never, "A rule of this site says Never for blog:blog_post:destroy, … Its reason: Posts stay."}
  """
  @spec never(Caller.t(), Tool.t(), MishkaAutomation.Hub.Rule.t()) ::
          :not_found | {:never, String.t()} | {:blocked, String.t()}
  def never(%Caller{open: true}, _tool, _verdict), do: :not_found
  def never(_caller, tool, %{source: :blocked} = rule), do: {:blocked, blocked_text(tool, rule)}
  def never(_caller, _tool, %{source: :hub}), do: :not_found

  def never(_caller, _tool, %{source: source, id: nil}) when source in [:key, :mcp],
    do: :not_found

  def never(_caller, tool, verdict) do
    said =
      plain(
        "default",
        gettext_noop(
          "{$who} says Never for {$tool}, so the hub does not run it. Ask a person if it must be done."
        ),
        who: whose(verdict.source),
        tool: tool.name
      )

    {:never, with_why(said, verdict)}
  end

  @doc """
  The sentence for a call of `tool` that the site's "Never allowed, at any level" refused: its
  `rule` (`MishkaAutomation.Hub.Rules`' source `:blocked`), with its why, or that the rules could
  not be read. The model of an agent step, a tool step, the turns and the logs all say it.
  """
  @spec blocked_text(map(), MishkaAutomation.Hub.Rule.t()) :: String.t()
  def blocked_text(tool, %{source: :blocked, line: nil}),
    do:
      plain(
        "default",
        gettext_noop(
          "What this site never allows could not be read, so {$tool} was not run. Go on without it."
        ),
        tool: tool.name
      )

  def blocked_text(%{resource: resource} = tool, %{source: :blocked, line: why})
      when resource in @one_persons,
      do:
        plain("default", gettext_noop("No workflow uses {$tool}. {$why}"),
          tool: tool.name,
          why: why
        )

  def blocked_text(tool, %{source: :blocked, tool: pattern, line: why}),
    do:
      plain(
        "default",
        gettext_noop(
          "This site never allows a workflow to use {$tool}, at any level, and no approval changes it (its rule {$rule}). Its reason: {$why}"
        ),
        tool: tool.name,
        rule: pattern,
        why: why
      )

  defp whose(:site), do: plain("default", gettext_noop("A rule of this site"), [])
  defp whose(:master), do: plain("default", gettext_noop("A rule of All sites"), [])
  defp whose(:mcp), do: plain("default", gettext_noop("A rule of this MCP"), [])
  defp whose(:key), do: plain("default", gettext_noop("A rule of this access key"), [])
  defp whose(:policy), do: plain("default", gettext_noop("The Library choice"), [])
  defp whose(:default), do: plain("default", gettext_noop("The tool's own default"), [])
  defp whose(:outside), do: plain("default", gettext_noop("What the run read"), [])
  defp whose(:ash), do: plain("default", gettext_noop("The tool's own action"), [])
  defp whose(_plugin), do: plain("default", gettext_noop("A rule of an installed extension"), [])

  defp with_why(said, %{line: line, source: source}) when is_binary(line) and line != "" do
    why = if source in [:ash, :plugin], do: plain("default", line, []), else: line
    said <> " " <> plain("default", gettext_noop("Its reason: {$why}"), why: why)
  end

  defp with_why(said, _verdict), do: said

  defp plain_text(summary), do: Gettext.dgettext(MishkaCmsCore.Gettext, "default", summary)

  defp said(what),
    do:
      plain(
        "default",
        gettext_noop("Only a person may do this: {$what}. Prepare it and ask them."),
        what: what
      )

  defp checked(caller, tool, args, site_id, verdict) do
    ask? = verdict.cap == :ask

    data = %{caller: caller, tool: tool, args: args, rule: verdict, ask: ask?, refused: nil}

    case Chain.run(Events.hub_checks(), data) do
      %{refused: sentence} when is_binary(sentence) -> {:refused, {:check, sentence}}
      {:raised, plugin} -> {:refused, {:check, check_failed(plugin)}}
      :cannot_run -> {:refused, {:check, checks_cannot_run()}}
      %{ask: true} when caller.open -> {:refused, {:check, nobody_asks()}}
      %{ask: true} -> prechecked(caller, tool, args, site_id)
      _passed when ask? -> prechecked(caller, tool, args, site_id)
      _passed -> {:ok, false}
    end
  end

  # A call that asks first is put to the action's own prechecks (`"agent:prechecks"`) before its
  # card opens: a call the action certainly refuses is refused now, with the action's sentence,
  # and nobody is asked about it. A call that runs alone is left to the action itself. An outside
  # MCP's tool has no action to ask. A call that may ask answers `{:ask, built}`, what its action
  # built of it (`MishkaAutomation.Hub.DryRun.check/3`), which its card says in words.
  defp prechecked(_caller, %Tool{server_id: server_id}, _args, _site_id)
       when is_binary(server_id),
       do: {:ok, {:ask, nil}}

  # `site_id` is the site the call acts on: the address's, or the one a master's `site` names.
  defp prechecked(caller, tool, args, site_id) do
    with :ok <- on_own_site(tool, args, site_id),
         :ok <- own_prechecks(caller, tool, args, site_id),
         {:ok, built} <- taken(caller, tool, args, site_id),
         do: {:ok, {:ask, built}}
  end

  defp own_prechecks(caller, tool, args, site_id) do
    %{
      resource: tool.resource,
      action: tool.action,
      input: args["input"],
      site_id: site_id,
      actor: caller.user
    }
    |> Prechecks.check()
    |> case do
      :ok -> :ok
      {:refused, sentence} -> {:refused, {:check, sentence}}
    end
  end

  # Whether the action takes the call's arguments, as it will run once approved. An edit of the site's
  # assistant is tried on the page of the person who asked it.
  defp taken(caller, tool, args, site_id) do
    {tenant, args} = Tool.on_site(tool, site_id, Map.delete(args, "site"))

    opts = [
      actor: actor(caller, tenant),
      tenant: tenant,
      context: %{shared: shared(caller, %{approved: true})}
    ]

    case AskedDocument.checked(tool, args, Map.new(opts)) do
      :none -> by_its_action(tool, args, opts)
      :ok -> {:ok, nil}
      {:error, sentence} -> {:refused, {:check, sentence}}
    end
  end

  defp by_its_action(tool, args, opts) do
    case DryRun.check(tool, args, opts) do
      {:ok, built} ->
        {:ok, built}

      {:invalid, said} ->
        {:refused, {:invalid, :value, Error.invalid("invalid_input", said, [])}}

      {:refused, :forbidden} ->
        {:refused, {:check, DryRun.forbidden(tool, args, opts) || Error.not_yours()}}
    end
  end

  defp check_failed(plugin),
    do:
      plain("default", gettext_noop("Refused: a plugin failed: {$plugin}."),
        plugin: inspect(plugin)
      )

  defp checks_cannot_run,
    do: plain("default", gettext_noop("Refused: the hub's checks cannot run now."), [])

  defp nobody_asks,
    do:
      plain(
        "default",
        gettext_noop("This tool asks a person first, which an MCP open to anyone cannot do."),
        []
      )

  # Asks a person once under the call's key: a second call under it is told how the first one
  # stands, whatever became of its card.
  defp ask_once(caller, tool, args, asks, opts) do
    case keyed(tool, opts[:key]) do
      nil ->
        ask(caller, tool, args, asks, opts)

      key ->
        caller
        |> Claims.start(tool, args, key, :asked)
        |> asked_once(caller, tool, args, fn -> ask(caller, tool, args, asks, opts) end)
    end
  end

  defp asked_once({:ok, claim}, _caller, _tool, _args, ask) do
    case ask.() do
      {:asked, %{call: call_id}} = asked ->
        :ok = Claims.wait(claim, call_id)
        asked

      not_asked ->
        :ok = Claims.finish(claim, {:refused, :not_asked})
        not_asked
    end
  end

  defp asked_once(repeat, caller, tool, args, _ask) do
    {{outcome, answer, kept}, said} = again(repeat, caller)
    log(caller, tool.name, outcome, Map.merge(%{args: args, answer: kept}, said))
    answer
  end

  defp ask(caller, tool, args, {verdict, _site_id, _built} = asks, opts) do
    if verdict.cap == :ask, do: capped(caller, tool.name, verdict)

    case waiting(caller, tool.name, args) do
      %HubCall{} = call -> asked_again(caller, tool, args, call)
      nil -> asked_anew(caller, tool, args, asks, opts)
    end
  end

  # The same call of the same key and person while its card still waits: that card's call, so an
  # agent that asks again in a loop opens no other card. One read, by the mark of the call.
  defp waiting(caller, name, args) do
    mark = marked(name, args)

    caller
    |> asked_by()
    |> of_client(caller.client_id)
    |> Ash.Query.filter(tool == ^name and fragment("?->>'mark' = ?", pending, ^mark))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(authorize?: false)
  end

  defp marked(name, args), do: Handed.seal([name, args])

  # The calls the caller may look at again: a master's on every site, since a call that names a site
  # is kept there; anyone else's on their own.
  defp its_calls(caller) do
    site_id = if Caller.master?(caller), do: nil, else: caller.site_id
    Ash.Query.for_read(HubCall, :engine_read, %{}, tenant: site_id, authorize?: false)
  end

  # The calls of the caller's person whose card still waits.
  defp asked_by(caller) do
    caller
    |> its_calls()
    |> Ash.Query.filter(
      outcome == :asked and is_nil(ran_at) and not is_nil(card_id) and
        user_id == ^Caller.user_id(caller) and
        exists(MishkaAutomation.Wait, id == parent(card_id) and state == :open)
    )
  end

  # How many cards may wait for one key and for one person at once. One more is refused in words, so
  # an older one never makes room by itself.
  defp room_for_card(caller, name) do
    %{key: most_key, person: most_person} = SiteLimits.hub_waiting(caller.site_id)

    counts =
      caller
      |> asked_by()
      |> Ash.aggregate!(
        [{:person, :count}, {:key, :count, query: of_client(HubCall, caller.client_id)}],
        authorize?: false
      )

    cond do
      counts.key >= most_key -> too_many(caller, name, counts.key)
      counts.person >= most_person -> too_many(caller, name, counts.person)
      true -> :ok
    end
  end

  defp too_many(caller, name, count) do
    log(caller, name, :refused, %{reason: "too_many_waiting", args: %{}})

    {:refused,
     {:too_many_waiting,
      plain(
        "default",
        gettext_noop(
          "{$count} questions wait for a person already, the most there may be here, so this one was not asked. Wait for an answer, or end one that is no longer needed with decision_take_back."
        ),
        count: Integer.to_string(count)
      )}}
  end

  defp of_client(query, nil), do: Ash.Query.filter(query, is_nil(client_id))
  defp of_client(query, client_id), do: Ash.Query.filter(query, client_id == ^client_id)

  # Logged as asked, with no card of its own and no arguments to run, so only the first call's
  # id ever runs.
  defp asked_again(caller, tool, args, call) do
    caller
    |> on_site(call.site_id)
    |> log(tool.name, :asked, %{args: args, reason: "waiting"})

    waits(call)
  end

  defp waits(%HubCall{id: id, card_id: card_id, site_id: site_id}),
    do: {:asked, %{call: id, card: card_id, site: site_id, status: "waiting"}}

  defp asked_anew(caller, tool, args, {verdict, site_id, built}, opts) do
    asking = asking(caller, tool, verdict)
    writes = DryRun.writes(tool, args, built, actor: actor(caller, site_id), tenant: site_id)
    there = on_site(caller, site_id)
    own = OwnCall.mark(tool, built, there.user, there.site_id)

    pending = %{
      args: args,
      seen: seen(tool, args, built),
      mark: marked(tool.name, args),
      asked_on: caller.site_id
    }

    with :ok <- somebody(there, tool, own, verdict),
         :ok <- room_for_card(caller, tool.name),
         {:ok, said} <- card_said(caller, tool, args, {site_id, writes}),
         {:ok, card} <-
           card(there, tool, args, {writes, said, own}, {why(asking, verdict), opts[:tried_on]}),
         {:ok, call} <-
           log(there, tool.name, :asked, %{
             args: args,
             card_id: card.id,
             pending: pending,
             reason: asking
           }) do
      waits(call)
    else
      {:refused, {:check, _why}} = refused ->
        refused(caller, tool.name, args, {System.monotonic_time(), %{}}, refused)

      {:refused, _too_many} = refused ->
        refused

      _failed ->
        {:failed, gettext("The decision card could not be opened.")}
    end
  end

  # Only its person may say yes to a call about what they alone read (`OwnCall`). When they cannot
  # open Decisions, nobody can: no card is opened, no bell leads to a page they may not see, and
  # the agent is told what an admin can change.
  defp somebody(caller, tool, %{"own" => true}, verdict) do
    case opens_decisions?(caller.user) do
      true -> :ok
      false -> {:refused, {:check, nobody_says_yes(tool, verdict)}}
    end
  end

  defp somebody(_caller, _tool, _others_may, _verdict), do: :ok

  defp nobody_says_yes(tool, verdict),
    do:
      plain(
        "default",
        gettext_noop(
          "{$who} asks first for {$tool}. This call is about what only your person reads, so only they may say yes, and they cannot open Decisions: nobody was asked and nothing ran. Tell them an admin can let them open Decisions, or change what asks first for this tool."
        ),
        who: who_asks(verdict),
        tool: tool.name
      )

  defp who_asks(%{cap: :ask, source: source}), do: whose(source)
  defp who_asks(_a_check), do: plain("default", gettext_noop("A check of the hub"), [])

  # What a yes to the call holds to (`MishkaAutomation.Hub.Seen`): the record as its action read it
  # for the card, or the outside server and the tool as it described it.
  defp seen(%Tool{server_id: server_id} = tool, _args, _built) when is_binary(server_id),
    do: %{"tool" => Asked.mark(tool)}

  defp seen(tool, args, {_action, _subject, record}), do: Seen.of(record, sent(tool, args))
  defp seen(_tool, _args, nil), do: nil

  defp sent(tool, args) do
    case Tool.args(tool, args) do
      %{"input" => %{} = input} -> Map.keys(input)
      _none -> []
    end
  end

  @doc """
  The permissions that open Decisions, where a card is answered: the decisions area or the
  workflow area (`MishkaAutomationWeb.SidebarMenu`'s Decisions entry). A master opens it too.
  """
  @spec deciders() :: [String.t()]
  def deciders, do: @deciders

  # Whom an Ask-first card asks: the caller's person, and when they cannot open Decisions, the
  # site's people who can (`permission:<name>`, read and answered as `Wait`'s `MayAnswer` says).
  defp asked(%{id: id} = user) do
    case opens_decisions?(user) do
      true -> ["user:" <> id]
      false -> ["user:" <> id | Enum.map(@deciders, &("permission:" <> &1))]
    end
  end

  defp opens_decisions?(%{site_id: nil}), do: true

  defp opens_decisions?(user),
    do: AccessPermissions.match?(user, %{}, permissions: @deciders)

  # What made a call ask first, as its row names it: a hub check (`"hub:checks"`) when the verdict
  # alone runs, the tool's Library default, the Library choice of this site or of All sites, or a
  # rule's source.
  defp asking(_caller, _tool, %{cap: cap}) when cap != :ask, do: "check"
  defp asking(_caller, _tool, %{source: :default}), do: "library"

  defp asking(caller, tool, %{source: :policy}) do
    case StandIns.own_tool_policy(caller.site_id, tool.name) do
      nil -> "policy:all"
      :alone -> "policy:changed"
      _own -> "policy:site"
    end
  end

  defp asking(_caller, _tool, %{source: source}), do: "rule:#{source}"

  # The card's "Why it asks", from the same source as the row's reason, and what a yes does.
  defp why("rule:plugin", %{on: %{} = there}), do: AsksWhen.why(there)
  defp why("rule:plugin", %{when: %{} = wanted}), do: AsksWhen.why(wanted)
  defp why(asking, _verdict), do: plain("default", why_line(asking), [])

  defp then_said(why, tried_on), do: plain("default", then_line(tried_on), why: why)

  defp then_line(nil),
    do: gettext_noop("{$why} Approved, it runs once, when the agent looks again.")

  defp then_line(_page),
    do:
      gettext_noop(
        "{$why} Approved, it runs once in the window that asked. Once that window is closed, this question ends and nothing runs."
      )

  defp why_line("library"),
    do:
      gettext_noop(
        "This tool asks first by its default in the Library, and no choice or rule of this site changes it."
      )

  defp why_line("policy:site"), do: gettext_noop("This site sets this tool to Ask first.")

  defp why_line("policy:changed"),
    do: gettext_noop("This tool has changed since this site let it run alone.")

  defp why_line("policy:all"), do: gettext_noop("All sites set this tool to Ask first.")
  defp why_line("rule:site"), do: gettext_noop("A rule of this site asks first for this tool.")
  defp why_line("rule:master"), do: gettext_noop("A rule of All sites asks first for this tool.")
  defp why_line("rule:key"), do: gettext_noop("This agent's key asks first for this tool.")
  defp why_line("rule:mcp"), do: gettext_noop("This MCP asks first for this tool.")

  defp why_line("rule:outside"),
    do:
      gettext_noop(
        "The run read words that came from outside the site, so a person looks at each call that reaches outside or cannot be taken back."
      )

  defp why_line("check"), do: gettext_noop("A check of the hub asks first for this call.")
  defp why_line(_rule), do: gettext_noop("The extension of this tool asks first for it.")

  # The most letters of a call's values its card keeps for its drawer, `MishkaAutomation.Tools.Handed`.
  @most_shown 200_000

  defp on_its_site(%{site_id: site_id} = caller),
    do: [actor: actor(caller, site_id), tenant: site_id]

  # What the card says the call does: a plugin's words (`"hub:card"`), such as each change an
  # import makes, else every value it writes. A plugin that fails refuses the call: nobody approves
  # what they were not told.
  defp card_said(caller, tool, args, {site_id, writes}) do
    data = %{
      tool: tool.name,
      args: args,
      site_id: site_id || caller.site_id,
      user: caller.user,
      body: nil
    }

    case Chain.run(Events.hub_card(), data) do
      %{body: body} when is_binary(body) ->
        {:ok, body}

      {:raised, plugin} ->
        {:refused, {:check, check_failed(plugin)}}

      :cannot_run ->
        {:refused, {:check, checks_cannot_run()}}

      _none ->
        {:ok, writes |> DryRun.on_card() |> Handed.lines(handed()) |> Enum.join("\n")}
    end
  end

  defp handed, do: gettext("What it hands the tool")

  defp card(caller, tool, args, {writes, said, own}, {why, tried_on}) do
    now = DateTime.utc_now()
    defaults = Cards.get(caller.site_id)
    until = DateTime.add(now, defaults.ends_after * 3600, :second)
    people = asked(caller.user)

    asked = %{
      "tool" => tool.name,
      "about" => Asked.about(args, on_its_site(caller), writes.record),
      "what" => Asked.what(args),
      "agent" => caller.client_name,
      "app" => caller.client_app,
      "via" => caller.client_kind && Atom.to_string(caller.client_kind)
    }

    decision =
      %{
        "kind" => "approval",
        "prompt" =>
          plain("default", gettext_noop("May an agent use the tool {$name} as you?"),
            name: tool.name
          ),
        "title" => Asked.title(tool.name, asked),
        "subject" => Asked.does(tool),
        "chips" => [gettext("MCP hub"), caller.group],
        "next" => [],
        "back_to" => [],
        "may_send_back" => false,
        "why" => then_said(why, tried_on),
        "tried_on" => tried_on && Atom.to_string(tried_on),
        "card_class" => "hub",
        "acts_as" => caller.user.id,
        "client_id" => caller.client_id,
        "answered_by" => people,
        "expires_at" => until
      }
      |> Map.merge(shown(writes, said))
      |> Map.merge(asked)
      |> Map.merge(own)

    MishkaAutomation.Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{
        decision: decision,
        title: decision["title"],
        asked: people,
        until: until,
        remind_at: Helpers.remind_at(now, defaults),
        acts_with: held(caller.user)
      },
      tenant: caller.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  # The permissions the card is held to: those its person has as they ask.
  defp held(%{permissions: permissions}) when is_list(permissions),
    do: Enum.map(permissions, &to_string(&1.name))

  defp held(user),
    do: user |> Ash.load!([permissions: [:name]], authorize?: false, tenant: nil) |> held()

  # The words and the drawer of a card.
  defp shown(%{values: values}, said),
    do: %{"body" => said, "look" => Handed.listed(values, handed(), @most_shown)}

  @doc """
  Whether the asked `call` of `caller` would still write on the record its card shows:
  `:as_shown`, or `{:changed, told, shown, seen}` with what changed in words, the words and the
  drawer of what the call writes now, the record under its name of now, and the marks to hold it to. A call its tool or its checks
  refuse by now is `:as_shown`: a yes to it runs nothing, and its agent reads why.

  A call that shows no record of its own, such as the publish of an imported theme, is put to its
  action's prechecks again: one that would be refused by now is `{:refused, sentence}`, so a person
  reads why before they approve it.
  """
  @spec look_again(Caller.t(), HubCall.t()) ::
          :as_shown | {:changed, String.t(), map(), map()} | {:refused, String.t()}
  def look_again(
        %Caller{} = caller,
        %HubCall{tool: "outside:" <> _tool, pending: %{} = pending} = call
      ) do
    seen = pending["seen"]["tool"]

    with {:ok, args} <- opened(pending),
         {:ok, %Tool{} = tool, _verdict} <- Catalog.verdict_of(caller, call.group, call.tool),
         true <- seen not in [nil, Asked.mark(tool)],
         writes = DryRun.writes(tool, args, nil, on_its_site(caller)),
         {:ok, said} <- card_said(caller, tool, args, {nil, writes}) do
      shown = writes |> shown(said) |> Map.put("subject", Asked.does(tool))
      {:changed, Handed.tool_changed(), shown, seen(tool, args, nil)}
    else
      {:error, :not_found} -> unlisted(call)
      _as_shown_or_refused -> :as_shown
    end
  end

  def look_again(%Caller{} = caller, %HubCall{pending: %{"seen" => %{} = seen} = pending} = call) do
    with {:ok, args} <- opened(pending),
         {:ok, %Tool{server_id: nil} = tool, verdict} <-
           Catalog.verdict_of(caller, call.group, call.tool),
         {:ok, site_id, _verdict} <- sited(caller, tool, args, verdict),
         {:ok, {:ask, {_action, _subject, record} = built}} <-
           prechecked(caller, tool, args, site_id),
         [_name | _more] = names <- Seen.changed(seen, record),
         opts = [actor: actor(caller, site_id), tenant: site_id],
         writes = DryRun.writes(tool, args, built, opts),
         {:ok, said} <- card_said(caller, tool, args, {site_id, writes}) do
      about = Asked.about(args, opts, writes.record)
      shown = writes |> shown(said) |> Map.put("about", about)
      {:changed, Seen.told(names, tool.resource), shown, seen(tool, args, built)}
    else
      _as_shown_or_refused -> :as_shown
    end
  end

  def look_again(%Caller{} = caller, %HubCall{pending: %{} = pending} = call) do
    with {:ok, args} <- opened(pending),
         {:ok, %Tool{server_id: nil} = tool, verdict} <-
           Catalog.verdict_of(caller, call.group, call.tool),
         {:ok, site_id, _verdict} <- sited(caller, tool, args, verdict),
         {:refused, {:check, sentence}} <- own_prechecks(caller, tool, args, site_id) do
      {:refused, sentence}
    else
      _as_asked -> :as_shown
    end
  end

  def look_again(_caller, _call), do: :as_shown

  # A tool its server lists no more; a paused server lists its tools still, and one out of the
  # person's reach is no word of the server's.
  defp unlisted(%HubCall{site_id: site_id, tool: name}) do
    case Servers.prefix(name) in Servers.prefixes(site_id) and
           is_nil(Servers.library_tool(site_id, name)) do
      true -> {:refused, gettext("The outside server does not offer this tool any more.")}
      false -> :as_shown
    end
  end

  defp ran(%Caller{open: true} = caller, tool, args, _site_id, started, _opts) do
    cut = Open.arguments(tool, args)
    {outcome, answer, kept} = Open.run(caller, tool, cut)
    log(caller, tool.name, outcome, %{args: cut, answer: kept, started: started})
    answer
  end

  defp ran(caller, tool, args, site_id, started, opts) do
    how =
      Map.merge(sized(opts, caller.site_id), %{
        approved: opts[:asked] == true,
        key: keyed(tool, opts[:key]),
        tool_step: opts[:tool_step] == true
      })

    {{outcome, answer, kept}, said} = once(caller, tool, args, site_id, how)
    {reason, failed} = failure(answer)

    facts =
      {started, marks(opts)}
      |> facts(%{args: args, answer: kept, reason: reason, failed: failed})
      |> Map.merge(said)

    caller
    |> on_site(site_id)
    |> log(tool.name, outcome, facts)

    answer
  end

  # The biggest answer: what the caller itself hands on (`most`), a tool step's whole page, or what
  # the site lets one hold, with whether a cut text keeps its end too.
  defp sized(%{most: most}, _site_id) when is_integer(most), do: %{bytes: most}
  defp sized(%{tool_step: true}, _site_id), do: %{bytes: :infinity}
  defp sized(_opts, site_id), do: Map.new(AnswerSize.of(site_id))

  # A read changes nothing, so it runs again under the same key and writes no claim.
  defp keyed(%{risk: :read}, _key), do: nil
  defp keyed(_tool, key), do: key

  # Runs the tool, once under its key (`MishkaAutomation.Hub.Claims`): what it answered, and what
  # the call's row says instead of the tool's own when nothing ran.
  defp once(caller, tool, args, site_id, %{key: nil} = how),
    do: {executed(caller, tool, args, site_id, how), %{}}

  defp once(caller, tool, args, site_id, %{key: key} = how) do
    case Claims.start(caller, tool, args, key) do
      {:ok, claim} ->
        {_outcome, answer, _kept} = ran = executed(caller, tool, args, site_id, how)
        :ok = Claims.finish(claim, answer)
        {ran, %{}}

      repeat ->
        again(repeat, caller)
    end
  end

  # What a second call under a key is answered, its tool not run by it: `once/5`'s answer.
  defp again({:done, {outcome, _answered} = answer}, _caller) do
    repeat(:same_key)
    {{outcome, answer, answered_before(answer)}, %{reason: "same_key"}}
  end

  defp again({:asked, call_id}, caller) do
    case still(caller, call_id) do
      {:done, _outcome} ->
        again(:uncertain, caller)

      {outcome, _said} = answer ->
        repeat(:same_key)
        {{outcome, answer, answered_before(answer)}, %{reason: again_reason(answer)}}
    end
  end

  defp again(:uncertain, _caller) do
    repeat(:uncertain)
    sentence = uncertain()
    {{:refused, {:refused, {:uncertain, sentence}}, %{}}, not_run("uncertain", sentence)}
  end

  defp again(:key_reused, _caller) do
    repeat(:key_reused)
    table = Error.invalid("key_reused", key_reused(), [])
    sentence = Error.sentence_of(table)
    {{:refused, {:refused, {:invalid, sentence, table}}, %{}}, not_run("key_reused", sentence)}
  end

  defp again(:error, _caller),
    do: {{:failed, {:failed, gettext("The tool could not run.")}, %{}}, %{}}

  defp again_reason({:asked, _waits}), do: "waiting"
  defp again_reason({:refused, reason}), do: reason(reason)
  defp again_reason(_ran), do: "same_key"

  # How the asked call a key stands for is now. One a person did not let through answers why each
  # time, where `status/2` says it once.
  defp still(caller, call_id) do
    case own(caller, call_id) do
      {:ok, %{outcome: :refused, reason: reason} = call} when is_map_key(@not_let, reason) ->
        case HubCall.refusal(call) do
          nil -> {:refused, Map.fetch!(@not_let, reason)}
          said -> {:refused, {:rejected, said}}
        end

      _other ->
        status(caller, call_id)
    end
  end

  defp repeat(repeat), do: Process.put(@repeat_key, repeat)
  defp not_run(reason, sentence), do: %{reason: reason, said: sentence}

  defp answered_before({:ok, %{} = answer}) do
    %{id: Redactor.id(answer["id"]), receipt: ToolReceipt.told(answer)}
    |> Map.reject(fn {_name, id} -> is_nil(id) end)
  end

  defp answered_before(_answer), do: %{}

  defp uncertain,
    do:
      plain(
        "default",
        gettext_noop(
          "This call was started before and its end is not known: it may have run. Check what is there before you do it again."
        ),
        []
      )

  defp key_reused,
    do:
      plain(
        "default",
        gettext_noop("This key was used for another call: send a new call under a new key."),
        []
      )

  # What a failed call's row keeps of why: the first code of the error table the agent read
  # (`MishkaAutomation.Hub.Error.of/1`) and its sentences, never a stack or a value it did not see.
  defp failure({:failed, _text} = failed) do
    %{"errors" => [%{"code" => code} | _more]} = table = Error.of(failed)
    {code, Error.sentence_of(table)}
  end

  defp failure(_answer), do: {nil, nil}

  # The caller on the site a call acts on, where its row and its card are. An outside server's tool
  # has no site of its own, so its call stays on the address's.
  defp on_site(caller, site_id) when is_binary(site_id), do: %{caller | site_id: site_id}
  defp on_site(caller, _site_id), do: caller

  # The site a call acts on (ADR 0027): the caller's own, or the one a master names with `site`,
  # by its id or its host, read from the sites in memory (no query). A site user who sends it is
  # refused by name with one warning. On another site the tool is judged there too, as it stands
  # on that site (installed, turned off, its rules), and the stricter verdict holds.
  defp sited(_caller, %Tool{server_id: server_id}, _args, verdict) when is_binary(server_id),
    do: {:ok, nil, verdict}

  defp sited(caller, tool, args, verdict) do
    case {Map.get(args, "site"), Caller.master?(caller)} do
      {nil, _master?} ->
        with :ok <- run_record(caller, tool, args), do: {:ok, caller.site_id, verdict}

      {_site, false} ->
        site_refused(caller, tool)

      {site, true} ->
        with {:ok, site_id} <- site_of(site),
             :ok <- run_site(caller, site_id),
             {:ok, verdict} <- there(caller, tool, site_id, verdict),
             :ok <- record_there(caller, tool, args, site_id, not_there()),
             do: {:ok, site_id, verdict}
    end
  end

  # A call from inside a run stays on the run's site, whoever the run acts for (ADR 0027 point 6):
  # a master's twin changes no record of another site by its id, and `site` names no other.
  defp run_record(caller, tool, args) do
    case run_of(caller.origin) do
      nil -> :ok
      _run_id -> record_there(caller, tool, args, caller.site_id, Error.not_there())
    end
  end

  defp run_site(%Caller{site_id: site_id}, site_id), do: :ok

  defp run_site(caller, _another) do
    case run_of(caller.origin) do
      nil ->
        :ok

      _run_id ->
        said =
          plain("default", gettext_noop("A run acts on its own site only. Leave site out."), [])

        {:refused, {:invalid, :value, Error.invalid("site", said, ["site"])}}
    end
  end

  # A master's twin update or removal by id reads its record with the twin's read on any site
  # (ADR 0027 point 3). When the call names a site or comes from a run, the record must be of that
  # site: one read of the record, only for this kind of call, else it is refused with `sentence`
  # before anything runs.
  # An id that is no id at all is left to the action, which answers it as it answers a site user.
  defp record_there(caller, tool, args, site_id, sentence) do
    with read when not is_nil(read) <- Tool.read_action(tool),
         attribute when not is_nil(attribute) <-
           Info.multitenancy_attribute(tool.resource),
         id when is_binary(id) <- args["id"],
         {:ok, _key, _id} <- record_id(tool.resource, id) do
      case Ash.get(tool.resource, id,
             action: read,
             actor: caller.user,
             context: %{shared: shared(caller, %{})}
           ) do
        {:ok, %{^attribute => ^site_id}} ->
          :ok

        _elsewhere ->
          {:refused, {:invalid, :value, Error.invalid("not_found", sentence, ["id"])}}
      end
    else
      _not_by_id -> :ok
    end
  end

  # The record's primary key and `id` cast to its type, or `:error` for an id that is no id.
  defp record_id(resource, id) do
    with [key] <- Info.primary_key(resource),
         %{type: type, constraints: constraints} <- Info.attribute(resource, key),
         {:ok, cast} <- Ash.Type.cast_input(type, id, constraints) do
      {:ok, key, cast}
    else
      _no_id -> :error
    end
  end

  # A change or removal by id on the call's site that would ask first, of a record that is
  # certainly not on that site: no record of that id there (one read, with the system's reach, only
  # on this path), or an id that is no id. The action would refuse it whoever approved it, so nobody
  # is asked. A master's twin finds its record on any site, so it is left to `record_there/5`.
  defp on_own_site(tool, args, site_id) do
    with false <- Tool.twin?(tool),
         %{type: type} when type in [:update, :destroy] <-
           Info.action(tool.resource, tool.action),
         attribute when not is_nil(attribute) <-
           Info.multitenancy_attribute(tool.resource),
         id when is_binary(id) <- args["id"] do
      own_record(site_id, tool.resource, attribute, id)
    else
      _not_by_id -> :ok
    end
  end

  defp own_record(site_id, resource, attribute, id) do
    case record_id(resource, id) do
      {:ok, key, cast} ->
        resource
        |> Ash.Query.do_filter([{key, cast}, {attribute, site_id}])
        |> Ash.exists?(tenant: site_id, authorize?: false)
        |> own_or_refused(Error.not_there())

      :error ->
        {:refused, {:check, Error.no_id("id")}}
    end
  end

  defp own_or_refused(true, _sentence), do: :ok
  defp own_or_refused(false, sentence), do: {:refused, {:check, sentence}}

  defp not_there,
    do:
      plain(
        "default",
        gettext_noop("No record with this {$id} is on the site that {$site} names."),
        id: ~s("id"),
        site: ~s("site")
      )

  defp site_refused(caller, tool) do
    Logger.warning(
      "[MishkaAutomation.Hub] a caller who is not a master sent site to #{tool.name} (site #{caller.site_id}, group #{caller.group}); refused"
    )

    {:refused, :site}
  end

  defp site_of(site) do
    found =
      case Ecto.UUID.cast(site) do
        {:ok, ^site} ->
          if SiteState.exists?(site), do: {:ok, site}

        _host ->
          with {:ok, ace} <- Idna.host(site),
               {:ok, %{id: id}} <- SiteState.get_by_host(ace),
               do: {:ok, id}
      end

    case found do
      {:ok, site_id} -> {:ok, site_id}
      _unknown -> {:refused, {:invalid, :value, Error.invalid("not_found", no_site(), ["site"])}}
    end
  end

  defp no_site,
    do: plain("default", gettext_noop("{$key} names no site of this CMS."), key: "site")

  defp there(%Caller{site_id: site_id}, _tool, site_id, verdict), do: {:ok, verdict}

  defp there(caller, tool, site_id, verdict) do
    case Catalog.verdict_of(%{caller | site_id: site_id}, caller.group, tool.name, []) do
      {:ok, _tool, there} -> {:ok, stricter(verdict, there)}
      {:person, _tool, there} -> {:refused, {:person, person_line(there, tool)}, there}
      {:hidden, _tool, there} -> {:refused, never(caller, tool, there), there}
      {:error, :not_found} -> {:refused, :not_found}
    end
  end

  defp stricter(verdict, there),
    do: if(Rules.looser?(verdict.cap, there), do: there, else: verdict)

  # The rules about some input (`MishkaAutomation.Hub.Rules.called/6`, a derived tool's
  # `rule_when` and `rule_on`) the call's own input matches, on the address's site and on the one it names, or the
  # record it changes, found as the action finds it: only ever stricter. A rule that keeps it for a
  # person, or Never, refuses it as step 2 does.
  defp matched(_caller, %Tool{server_id: server_id}, _args, _site_id, verdict)
       when is_binary(server_id),
       do: {:ok, verdict}

  defp matched(caller, tool, args, site_id, verdict) do
    {tenant, _sent} = Tool.on_site(tool, site_id, args)

    record =
      {args["id"],
       actor: actor(caller, tenant), tenant: tenant, context: %{shared: shared(caller, %{})}}

    case Rules.called(verdict, tool, args["input"], caller, [caller.site_id, site_id], record) do
      ^verdict ->
        {:ok, alone_when(verdict, caller, tool, args, site_id)}

      %{cap: cap} = rule when cap in [:alone, :ask] ->
        {:ok, rule}

      %{cap: :person} = rule ->
        capped_refusal(caller, tool, {:person, person_line(rule, tool)}, rule)

      rule ->
        capped_refusal(caller, tool, never(caller, tool, rule), rule)
    end
  end

  # While nothing but the tool's own default asks, its `alone_when` says which calls run alone
  # (`MishkaAutomation.Hub.AloneWhen`). A run keeps what its level says, and nobody has nothing of
  # their own.
  defp alone_when(
         %{cap: :ask, source: :default} = verdict,
         %Caller{origin: nil, open: false} = caller,
         %Tool{alone_when: module},
         args,
         site_id
       )
       when is_atom(module) and not is_nil(module) and is_binary(site_id) do
    case module.alone?(args["input"] || %{}, actor(caller, site_id), site_id) do
      true -> %{verdict | cap: :alone}
      false -> verdict
    end
  end

  defp alone_when(verdict, _caller, _tool, _args, _site_id), do: verdict

  defp capped_refusal(caller, tool, reason, rule) do
    capped(caller, tool.name, rule)
    {:refused, reason, rule}
  end

  # The dry run names the rule that holds, so a person sees why the call would ask or run alone.
  defp ruled_by({:ok, preview}, verdict), do: {:ok, Map.put(preview, "rule", rule_shown(verdict))}
  defp ruled_by(answer, _verdict), do: answer

  @doc """
  The rule that decided a call, as a dry run shows it: its `"cap"` (`alone`, `ask`), its
  `"source"`, its `"line"`, for a rule about some input the input it matched (`"when"`), and for
  one about the record what the record is (`"on"`).
  """
  @spec rule_shown(MishkaAutomation.Hub.Rule.t()) :: map()
  def rule_shown(verdict),
    do: %{
      "cap" => Atom.to_string(verdict.cap),
      "source" => Atom.to_string(verdict.source),
      "line" => verdict.line,
      "when" => verdict.when,
      "on" => verdict.on
    }

  # `how`: whether a person approved this very call (`approved`), its key (`key`) and whether a
  # workflow's "Use a CMS tool" step made it (`tool_step`), handed to the action (`shared/2`).
  defp executed(caller, %Tool{server_id: server_id} = tool, args, _site_id, how)
       when is_binary(server_id) do
    HubServer
    |> Ash.ActionInput.for_action(
      :call_tool,
      %{server_id: server_id, tool: tool.remote, arguments: args},
      actor: caller.user,
      tenant: caller.site_id,
      context: %{shared: shared(caller, how)}
    )
    |> Ash.run_action()
    |> outside(tool)
  end

  defp executed(caller, tool, args, site_id, how) do
    case Tool.action_for(tool, caller) do
      nil -> {:refused, {:refused, {:check, master_only()}}, %{}}
      name -> run_action(caller, %{tool | action: name}, args, site_id, how)
    end
  end

  defp run_action(caller, tool, args, site_id, how) do
    {tenant, sited} =
      Tool.on_site(
        tool,
        site_id,
        tool
        |> Tool.args(args)
        |> Map.drop(["site", "fields", "include", "field_inputs", "text_from"])
      )

    context = %{
      actor: actor(caller, tenant),
      tenant: tenant,
      context: %{shared: shared(caller, how)}
    }

    action = Info.action(tool.resource, tool.action)
    paths = Tool.included(tool, args["include"])
    asked = limit(tool, args["limit"])
    page = AnswerSize.page(asked, tool.resource, paths)
    args = Map.put(args, "limit", page)

    fields = Tool.own_fields(tool, args["fields"])
    inputs = Tool.own_inputs(tool, args["field_inputs"])

    {ran, receipt} =
      tool
      |> Tool.ash_tool(fields, inputs)
      |> with_receipt(tool, action, bounded(action, page, sited), context, site_id, how)

    {answered, first_only} =
      ran
      |> decoded()
      |> Include.into(
        tool.resource,
        paths,
        Map.merge(context, %{
          site_id: site_id,
          fields: Tool.related_fields(tool, args),
          own: Tool.afterwards(tool, fields, inputs),
          on: own_side(tool, site_id, context)
        })
      )

    {answered, words?} =
      answered
      |> explained(tool, Map.take(sited, ["id", "input"]), context)
      |> unsecreted(answered(action, tool.resource))
      |> note_words(answered(action, tool.resource), paths)

    answered
    |> read_on(args["text_from"])
    |> shaped(action, tool, args)
    |> fitted(ran, %{
      bytes: how[:bytes],
      ends: how[:ends] == true,
      named: args["fields"] not in [nil, []],
      text_from: args["text_from"],
      paths: Enum.map(paths, &Atom.to_string(hd(&1))),
      page: if(page < asked, do: page),
      first_only: first_only
    })
    |> as_data(words?)
    |> told_receipt(receipt, caller)
  end

  # Ash AI says only "forbidden" of a policy's refusal: the sentence says what is missing and what to
  # do about it, when the policy or the person's permissions tell.
  defp explained({:error, text} = failed, tool, args, context) when is_binary(text) do
    with true <- "forbidden" in String.split(text, "\n"),
         why when is_binary(why) <- DryRun.forbidden(tool, args, Map.to_list(context)) do
      {:error, Error.because(why)}
    else
      _not_said -> failed
    end
  end

  defp explained(answered, _tool, _args, _context), do: answered

  # A note's words on their way to an agent (`MishkaAutomation.Knowledge.AgentWords`).
  defp note_words({:ok, answer, raw}, resource, paths) do
    {shown, words?} = AgentWords.shown(answer, resource, paths != [])
    {{:ok, shown, raw}, words?}
  end

  defp note_words(failed, _resource, _paths), do: {failed, false}

  defp as_data({:ok, {:ok, %{"made" => made} = answer}, kept}, true),
    do: {:ok, {:ok, %{answer | "made" => made ++ [AgentWords.data_note()]}}, kept}

  defp as_data({:ok, {:ok, answer}, kept}, true) do
    said = [answer["note"], AgentWords.data_note()] |> Enum.reject(&is_nil/1) |> Enum.join(" ")
    {:ok, {:ok, Map.put(answer, "note", said)}, kept}
  end

  defp as_data(answered, _no_words), do: answered

  defp read_on({:ok, answer, raw}, from), do: {:ok, AnswerSize.from(answer, from), raw}
  defp read_on(failed, _from), do: failed

  # A read has nothing to prove. A change of a tool an extension declares as an operation leaves a
  # receipt where the CMS keeps them (`MishkaAutomation.Receipts.ToolReceipt`).
  defp with_receipt(ash_tool, tool, %{type: :read} = action, args, context, _site_id, _how) do
    case missing(tool.resource, action, args["input"] || %{}) do
      [] -> {execute(ash_tool, args, context, nil), nil}
      missing -> {{:error, Errors.format(missing)}, nil}
    end
  end

  defp with_receipt(ash_tool, tool, _change, args, %{context: given} = context, site_id, how) do
    ToolReceipt.track(
      tool.name,
      [
        resource: tool.resource,
        action: tool.action,
        actor: context.actor,
        site_id: site_id,
        subject_id: args["id"],
        source: if(how[:tool_step] == true, do: :system, else: :agent),
        context: given
      ],
      fn receipt ->
        context = %{context | context: %{given | shared: Map.merge(given.shared, receipt)}}
        execute(ash_tool, args, context, how[:seen])
      end,
      &evidence/1
    )
  end

  # The arguments a read can't do without that the call leaves out, as Ash names them. Ash would name
  # them only after the read's own preparations built their query with no value.
  defp missing(resource, action, %{} = input) do
    for %{allow_nil?: false, default: nil, name: name} <- action.arguments,
        is_nil(input[Atom.to_string(name)]),
        do: Required.exception(resource: resource, field: name, type: :argument)
  end

  defp missing(_resource, _action, _no_map), do: []

  # Ash AI's answer, made JSON here (`MishkaAutomation.Hub.AnswerData`): its own encoder fails on a
  # value no JSON has.
  # A call of the site's assistant goes through the page of the person who asked it.
  defp execute(ash_tool, args, context, seen) do
    with :none <- AskedDocument.run(ash_tool, args, context),
         {:ok, args} <- AskedDocument.pictured(ash_tool, args, context),
         {:ok, data, raw} <- Seen.run(ash_tool, args, context, seen) do
      {:ok, AnswerData.json(data), raw}
    end
  end

  # What the core's receipt reads of an Ash AI answer: the record, or only that it was refused,
  # since the sentence may name a value.
  defp evidence({:ok, _json, raw}), do: {:ok, raw}
  defp evidence({:error, _sentence}), do: {:error, :refused}

  # The caller is told the receipt beside the tool's own answer, so an agent sees that a call that
  # answered well was not verified; the call's row keeps its id either way.
  defp told_receipt(answered, nil, _caller), do: answered

  defp told_receipt({:ok, {:ok, %{} = answer}, kept}, receipt, caller) do
    answer =
      case ToolReceipt.summary(receipt, caller.user) do
        nil -> answer
        summary -> Map.put_new(answer, "receipt", summary)
      end

    {:ok, {:ok, answer}, Map.put(kept, :receipt, receipt)}
  end

  defp told_receipt({outcome, answer, kept}, receipt, _caller),
    do: {outcome, answer, Map.put(kept, :receipt, receipt)}

  # Where `Tool.afterwards/3`'s fields are loaded: a master's twin that reads one site's resource on
  # the call's site, any other as the read ran.
  defp own_side(tool, site_id, context) do
    case Tool.site_twin?(tool) do
      true -> %{context | tenant: site_id}
      false -> context
    end
  end

  # The answer kept under its biggest size, saying what was cut (`MishkaAutomation.Hub.AnswerSize`).
  # With no related records its size is that of the JSON Ash AI answered, so nothing is measured
  # again.
  defp fitted({:ok, {:ok, answer}, kept}, {:ok, json, raw}, %{paths: paths} = how) do
    bytes = if paths == [] and byte_size(json) <= how.bytes, do: :infinity, else: how.bytes

    case answer do
      %{"records" => records} ->
        {shown, cut} =
          AnswerSize.fitted(
            records,
            bytes,
            paths,
            Map.take(how, [:named, :text_from, :ends]) |> Map.to_list()
          )

        answer = shortened(answer, shown, cut, raw)
        kept = %{kept | count: length(shown), more: answer["more"]}
        page = if answer["more"], do: how.page

        {:ok, {:ok, noted(answer, Map.merge(cut, %{page: page, first_only: how.first_only}))},
         kept}

      %{"record" => record} ->
        {[record], cut} =
          AnswerSize.fitted(
            [record],
            bytes,
            paths,
            Map.take(how, [:text_from, :ends]) |> Map.to_list()
          )

        cut = Map.put(cut, :first_only, how.first_only)
        {:ok, {:ok, noted(%{answer | "record" => record}, cut)}, kept}

      %{"made" => made} when paths != [] ->
        {[answer], cut} = AnswerSize.fitted([answer], bytes, paths, ends: how.ends)
        said = cut |> Map.put(:first_only, how.first_only) |> AnswerSize.note() |> List.wrap()
        {:ok, {:ok, %{answer | "made" => made ++ said}}, kept}

      _value ->
        {:ok, {:ok, answer}, kept}
    end
  end

  defp fitted(answered, _ran, _how), do: answered

  # A page cut to its first records ends at the last one shown, so the next call reads on from it.
  defp shortened(answer, shown, %{kept: {count, _all}}, raw) do
    cursors =
      for {key, value} <- cursors(raw, count),
          Map.has_key?(answer, key),
          into: %{},
          do: {key, value}

    answer |> Map.merge(%{"records" => shown, "more" => true}) |> Map.merge(cursors)
  end

  defp shortened(answer, shown, _cut, _raw), do: %{answer | "records" => shown}

  defp cursors(%{results: results} = page, count) do
    last = Enum.at(results, count - 1)

    %{
      "has_more" => true,
      "end_keyset" => last && last.__metadata__[:keyset],
      "next_offset" => (Map.get(page, :offset) || 0) + count
    }
  end

  defp cursors(_records, _count), do: %{}

  defp noted(answer, cut) do
    case AnswerSize.note(cut) do
      nil -> answer
      note -> Map.put(answer, "note", note)
    end
  end

  # A master's tenant action runs as the master acting in that site (`AdminSite.acting/2`, as an
  # admin page of one site hands them over), so an extension that reads `actor.site_id` works in
  # the site the call is on. A twin runs with no tenant and the master as they are; a site user's
  # actor is never changed.
  defp actor(caller, tenant) when is_binary(tenant) do
    if Caller.master?(caller), do: AdminSite.acting(caller.user, tenant), else: caller.user
  end

  defp actor(caller, nil), do: caller.user

  defp master_only,
    do: plain("default", gettext_noop("Only a master runs this tool."), [])

  # Nobody sends only what the open schema names (`MishkaAutomation.Hub.Open.arranged/2`).
  defp arranged(%Caller{open: true} = caller, tool, args),
    do:
      tool
      |> Open.arranged(args)
      |> arranged_or_said(tool, Open.schema(tool))
      |> warned(caller, tool)

  defp arranged(caller, tool, args),
    do: tool |> Tool.arranged(args) |> arranged_or_said(tool, nil) |> warned(caller, tool)

  # An outside server's tool has no action to ask, so its own schema says what a call may send.
  defp taken_there(caller, tool, args, opts) do
    case Arguments.refusal(tool, args, loose: opts[:tool_step] == true) do
      nil -> :ok
      invalid -> warned({:refused, invalid}, caller, tool)
    end
  end

  defp warned({:refused, {:invalid, _kind, table}} = refused, caller, tool) do
    Strict.warn(tool.name, Error.sentence_of(table), %{
      site_id: caller.site_id,
      group: caller.group
    })

    refused
  end

  defp warned(arranged, _caller, _tool), do: arranged

  defp arranged_or_said(arranged, tool, schema) do
    case arranged do
      {:ok, arranged} ->
        {:ok, Tool.listed(tool, arranged)}

      {:beside, keys} ->
        {:refused,
         {:invalid, :unknown, Error.invalid("unknown_key", DoorInput.beside(keys), named(keys))}}

      {:invalid, kind, table} ->
        {:refused, {:invalid, kind, table}}

      {:unknown, unknown, sent} ->
        schema = schema || Tool.schema(tool)
        own = schema |> get_in(["properties", "input"]) |> required_first()
        options = schema["properties"] |> Map.delete("input") |> keys() |> Enum.sort()
        sentence = unknown(tool.name, unknown, sent, own, options)
        fields = unknown |> Enum.map(&as_sent(&1, sent)) |> named()
        {:refused, {:invalid, :unknown, Error.invalid("unknown_key", sentence, fields)}}
    end
  end

  # A key the door refused as the call sent it (`input.<key>` inside the wrapper), and at most
  # as many keys as a sentence names, each as it may be said and logged.
  defp as_sent(key, sent), do: if(key in sent, do: key, else: "input." <> key)

  defp named(keys), do: keys |> Enum.take(10) |> Enum.map(&Strict.name/1)

  # The options a call sent under `"input"` and nothing else it did not take: said as such.
  defp under_input(unknown, sent, options) do
    misplaced = for "input." <> key <- sent, key in options, key in unknown, do: key

    case unknown -- misplaced do
      [] when misplaced != [] -> {:options, Enum.sort(misplaced)}
      _other -> :unknown
    end
  end

  @doc """
  The sentence for a call of `tool` that sent `unknown`, keys neither its own arguments (`own`,
  said in its order: the door names the required ones first, then the rest by name) nor its
  options (`options`); `sent` names every key the call sent. Each list is at most #{10}
  names of #{64} letters (`MishkaAutomation.Hub.Strict.names/1`), and the sentence fits what
  the tool takes: its own arguments and its options, only one of them, or nothing. A call that
  sent only options under `"input"` (`{"input": {"id": …}}` to a read by id) is told they go at
  the top level, with an example.

      Call.unknown("blog:blog_post:read", ["x"], ["x"], [], ["limit"])
      #=> "blog:blog_post:read does not take x; the call sent x. It takes no arguments of its own, only its options (limit)."
  """
  @spec unknown(String.t(), [String.t()], [String.t()], [String.t()], [String.t()]) :: String.t()
  def unknown(tool, unknown, sent, own, options),
    do: unknown(under_input(unknown, sent, options), tool, unknown, sent, own, options)

  defp unknown({:options, keys}, tool, _unknown, _sent, _own, _options),
    do:
      plain(
        "default",
        gettext_noop(
          "{$tool} takes {$keys} at the top level, not under \"input\": send {$example}."
        ),
        tool: tool,
        keys: Strict.names(keys),
        example: "{" <> Enum.map_join(keys, ", ", &~s("#{&1}": "…")) <> "}"
      )

  defp unknown(:unknown, tool, unknown, sent, own, options),
    do:
      plain("default", unknown_line(own, options),
        tool: tool,
        unknown: Strict.names(Enum.sort(unknown)),
        sent: Strict.names(Enum.sort(sent)),
        own: Strict.names(own),
        options: Strict.names(options)
      )

  defp unknown_line([_ | _], [_ | _]),
    do:
      gettext_noop(
        "{$tool} does not take {$unknown}; the call sent {$sent}. Send its own arguments ({$own}) under \"input\" as describe_tool shows them, or all at the top level, beside its options ({$options})."
      )

  defp unknown_line([_ | _], []),
    do:
      gettext_noop(
        "{$tool} does not take {$unknown}; the call sent {$sent}. Send its own arguments ({$own}) under \"input\" as describe_tool shows them, or all at the top level."
      )

  defp unknown_line([], [_ | _]),
    do:
      gettext_noop(
        "{$tool} does not take {$unknown}; the call sent {$sent}. It takes no arguments of its own, only its options ({$options})."
      )

  defp unknown_line([], []),
    do:
      gettext_noop(
        "{$tool} does not take {$unknown}; the call sent {$sent}. It takes no arguments."
      )

  defp keys(%{} = properties), do: Map.keys(properties)

  # A tool's own arguments as a hint names them: the required ones first, in the schema's order,
  # then the rest by name.
  defp required_first(%{"properties" => %{} = properties} = input) do
    required = Enum.filter(input["required"] || [], &Map.has_key?(properties, &1))
    required ++ (properties |> Map.keys() |> Kernel.--(required) |> Enum.sort())
  end

  defp required_first(_none), do: []

  defp shared(caller, how) do
    hub = %{
      client_id: caller.client_id,
      client_name: caller.client_name || gettext("Agent"),
      client_app: caller.client_app,
      coding_task: caller.coding_task,
      group: caller.group,
      read_only: caller.read_only,
      approved: how[:approved] == true,
      key: how[:key],
      tool_step: how[:tool_step] == true,
      caller: caller
    }

    case caller.origin do
      nil -> %{hub: hub}
      origin -> %{hub: hub, automation_origin: origin}
    end
  end

  defp decoded({:ok, json, raw}) when is_binary(json), do: {:ok, JSON.decode!(json), raw}
  defp decoded(other), do: other

  # The answer as data, with no sensitive field in it at any depth, however the action answered
  # it and whatever it included.
  defp unsecreted({:ok, answer, raw}, resource), do: {:ok, unsecret(answer, resource), raw}
  defp unsecreted(other, _resource), do: other

  # The resource an action's answer holds records of: a generic action's own return type when it
  # is a resource, else the tool's.
  defp answered(%{type: :action, returns: returns}, resource) do
    case returns do
      {:array, type} -> answered_type(type, resource)
      type -> answered_type(type, resource)
    end
  end

  defp answered(_action, resource), do: resource

  defp answered_type(type, resource) when is_atom(type) and not is_nil(type) do
    case Ash.Resource.Info.resource?(type) do
      true -> type
      false -> resource
    end
  end

  defp answered_type(_type, resource), do: resource

  @doc """
  `answer`, the decoded answer of an action of `resource` (one record, a list of them or a page
  under `"results"`), with no sensitive field at any depth: each record loses its resource's
  sensitive attributes, calculations and aggregates, and each related record (an `include`) or
  embedded one loses its own resource's, as `MishkaAutomation.Hub.Limits.secrets/1` reads them.
  A value that is not a record stays as it is. What a run holds (its input, its steps' answers,
  its log) hides a value under a name that reads like a secret, as the run's page does
  (`MishkaAutomation.Run.Export.shown/1`). No query.

      Call.unsecret(%{"title" => "A", "secret" => "s", "entries" => [%{"secret" => "t"}]}, Book)
      #=> %{"title" => "A", "entries" => [%{}]}
  """
  @spec unsecret(term(), module()) :: term()
  def unsecret(%{"results" => results} = page, resource) when is_list(results),
    do: %{page | "results" => unsecret_each(results, resource)}

  def unsecret(answers, resource) when is_list(answers), do: unsecret_each(answers, resource)

  def unsecret(%{} = record, resource),
    do: record |> unsecret_one(Limits.secrets(resource)) |> of_run(resource)

  def unsecret(value, _resource), do: value

  defp unsecret_each(records, resource) do
    secrets = Limits.secrets(resource)
    Enum.map(records, &(&1 |> unsecret_one(secrets) |> of_run(resource)))
  end

  defp unsecret_one(%{} = record, {secret, nested}),
    do:
      record
      |> Map.drop(secret)
      |> Map.new(fn {key, value} ->
        case nested do
          %{^key => inner} -> {key, unsecret_nested(value, inner)}
          _plain -> {key, value}
        end
      end)

  defp unsecret_one(value, _secrets), do: value

  # The resources whose rows hold what a run was given and what its steps answered.
  @of_run [
    MishkaAutomation.AgentTurn,
    MishkaAutomation.Branch,
    MishkaAutomation.Effect,
    MishkaAutomation.GatheredItem,
    MishkaAutomation.MemoryFailure,
    MishkaAutomation.Run,
    MishkaAutomation.RunEvent,
    MishkaAutomation.Signal,
    MishkaAutomation.StepRun,
    MishkaAutomation.Wait
  ]

  defp of_run(record, resource) when resource in @of_run, do: Export.shown(record)
  defp of_run(record, _resource), do: record

  defp unsecret_nested(values, resource) when is_list(values), do: unsecret_each(values, resource)
  defp unsecret_nested(%{} = record, resource), do: unsecret(record, resource)
  defp unsecret_nested(value, _resource), do: value

  defp bounded(%{type: :read, pagination: false}, page, args),
    do: Map.put(args, "limit", page + 1)

  defp bounded(%{type: :read}, page, args), do: Map.put(args, "limit", page)
  defp bounded(_action, _page, args), do: args

  defp limit(tool, asked) when is_integer(asked) and asked >= 0,
    do: min(asked, Tool.page_size(tool))

  defp limit(tool, _asked), do: Tool.page_default(tool)

  @doc """
  The most records a tool that reads hands an agent in one call when its action names no page
  size of its own: `config :mishka_automation, :hub_page_size`, #{@limit} when it is not set. A
  read's own is `MishkaAutomation.Hub.Tool.page_size/1`; a bigger `limit` is refused, and the
  answer says whether there are more.
  """
  @spec limit() :: pos_integer()
  def limit, do: Application.get_env(:mishka_automation, :hub_page_size) || @limit

  defp shaped({:ok, %{} = record, _raw}, %{type: :read}, %Tool{get_by: [_ | _]}, _args),
    do: {:ok, {:ok, %{"record" => record}}, %{count: 1}}

  defp shaped({:ok, records, _raw}, %{type: :read}, tool, args) when is_list(records) do
    shown = Enum.take(records, limit(tool, args["limit"]))
    more = length(records) > length(shown)
    answer = %{"records" => shown, "more" => more}
    {:ok, {:ok, answer}, %{count: length(shown), more: more}}
  end

  defp shaped({:ok, %{"results" => records} = page, _raw}, %{type: :read}, _tool, _args) do
    answer =
      page
      |> Map.delete("results")
      |> Map.merge(%{"records" => records, "more" => page["has_more"] == true})

    {:ok, {:ok, answer}, %{count: length(records), more: answer["more"]}}
  end

  defp shaped({:ok, value, _raw}, %{type: :read}, _tool, _args),
    do: {:ok, {:ok, %{"result" => value}}, %{}}

  defp shaped({:ok, %{"id" => id} = record, _raw}, _action, tool, _args),
    do: {:ok, {:ok, made(record, tool, id)}, %{id: Redactor.id(id)}}

  defp shaped({:ok, value, _raw}, _action, tool, _args) when is_map(value),
    do: {:ok, {:ok, made(value, tool, nil)}, %{}}

  defp shaped({:ok, value, _raw}, _action, tool, _args),
    do: {:ok, {:ok, made(%{"result" => value}, tool, nil)}, %{}}

  defp shaped({:error, text}, _action, tool, args) do
    said =
      text
      |> by_input(tool)
      |> sentence()
      |> with_fields_taken(text, tool)
      |> with_operators_taken(tool, args)

    {:failed, {:failed, said}, %{}}
  end

  defp outside({:ok, %{"failed" => sentence}}, _tool), do: {:failed, {:failed, sentence}, %{}}
  defp outside({:ok, answer}, tool), do: {:ok, {:ok, made(answer, tool, nil)}, %{}}

  defp outside({:error, %Ash.Error.Forbidden{}}, _tool),
    do: {:refused, {:refused, :not_found}, %{reason: "forbidden"}}

  defp outside({:error, _error}, _tool),
    do: {:failed, {:failed, gettext("The tool could not run.")}, %{}}

  defp made(answer, tool, id) do
    line =
      case id do
        nil ->
          plain("default", gettext_noop("The tool {$name} ran"), name: tool.name)

        id ->
          plain("default", gettext_noop("The tool {$name} ran, record {$id}"),
            name: tool.name,
            id: id
          )
      end

    Map.put(answer, "made", [line])
  end

  # Ash names a record that is missing by its relation ("project: is required"); the call sends its
  # id, so the line names that input.
  defp by_input(text, %{resource: resource}) when is_binary(text) and not is_nil(resource) do
    Regex.replace(~r/^([a-z0-9_]+)(?=: is required$)/m, text, fn name, _group ->
      case Info.relationship(resource, name) do
        %{type: :belongs_to, source_attribute: id} -> Atom.to_string(id)
        _no_relation -> name
      end
    end)
  end

  defp by_input(text, _tool), do: text

  # A filter or a sort that names a field the read does not take is told the ones it does.
  defp with_fields_taken(sentence, text, tool) do
    with [_line, option] <- Regex.run(~r/^(filter|sort)\.[^:\n]*: no such field/m, text),
         taken when is_binary(taken) <- Tool.takes(tool, option) do
      joined(sentence, taken)
    else
      _other -> sentence
    end
  end

  # A failed read whose filter uses an operator its field does not take is told the ones it does.
  defp with_operators_taken(sentence, tool, %{"filter" => filter}) do
    case Tool.takes_operators(tool, filter) do
      nil -> sentence
      taken -> joined(sentence, taken)
    end
  end

  defp with_operators_taken(sentence, _tool, _args), do: sentence

  # Ash AI ends its line with no full stop, and the sentence after it is one of its own.
  defp joined(line, sentence), do: String.trim_trailing(line, ".") <> ". " <> sentence

  defp sentence(text) when is_binary(text) and text != "", do: String.slice(text, 0, 500)
  defp sentence(_error), do: gettext("The tool could not run.")

  @doc """
  The asked call `call_id` when it is `caller`'s own: made by the same key or sign-in of the same
  person, with a card, on this site or, for a master, on the site it named. `:error` for any other,
  one of another agent too.
  """
  @spec own(Caller.t(), String.t()) :: {:ok, HubCall.t()} | :error
  def own(%Caller{} = caller, call_id) do
    with {:ok, _id} <- Ecto.UUID.cast(call_id),
         {:ok, %HubCall{} = call} <-
           caller
           |> its_calls()
           |> Ash.Query.filter(id == ^call_id and not is_nil(card_id))
           |> Ash.read_one(authorize?: false) do
      mine(call, caller)
    else
      _none -> :error
    end
  end

  defp mine(%{client_id: client_id, user_id: user_id} = call, caller)
       when client_id == caller.client_id and user_id == caller.user.id and not caller.open,
       do: {:ok, call}

  defp mine(_call, _caller), do: :error

  # Ended when its person, its key or its server went (`AskedCard`): the agent reads why each time.
  defp settled(_caller, %HubCall{reason: "person_gone"}, %{state: :cancelled}),
    do: {:refused, :person_gone}

  defp settled(_caller, %HubCall{reason: "client_gone"}, %{state: :cancelled}),
    do: {:refused, :client_gone}

  defp settled(_caller, _call, %{state: :cancelled}), do: {:refused, :server_removed}

  defp settled(_caller, %HubCall{ran_at: %DateTime{}, outcome: outcome}, _card),
    do: {:done, outcome}

  defp settled(_caller, %HubCall{outcome: :refused, reason: "rejected"} = call, _card) do
    case HubCall.refusal(call) do
      nil -> {:done, :refused}
      said -> {:refused, {:rejected, said}}
    end
  end

  defp settled(_caller, %HubCall{outcome: outcome}, _card) when outcome != :asked,
    do: {:done, outcome}

  defp settled(_caller, call, %{state: :open}), do: waits(call)

  defp settled(caller, call, %{state: :answered, answer: %{"answer" => "approved"}} = card),
    do: approved(caller, call, card)

  defp settled(_caller, call, %{state: :answered, answer: answer}), do: said_no(call, answer)
  defp settled(_caller, call, %{state: :taken_back}), do: ended(call, :taken_back)
  defp settled(_caller, call, _card), do: ended(call, :expired)

  # A no with the person's own words, so the agent does not ask the same again.
  defp said_no(call, %{"note" => note}) when is_binary(note) do
    case String.trim(note) do
      "" ->
        ended(call, :rejected)

      words ->
        said =
          plain(
            "default",
            gettext_noop("A person said no, so the call was not run. Their reason: {$why}"),
            why: words
          )

        settle(call, :refused, "rejected", HubCall.said(said, nil), nil)
        {:refused, {:rejected, said}}
    end
  end

  defp said_no(call, _no_words), do: ended(call, :rejected)

  defp approved(caller, call, card) do
    started = System.monotonic_time()

    with {:ok, claimed} <- claim(call),
         :ok <- in_time(call, card),
         {:ok, args} <- opened(claimed.pending),
         {:ok, tool, verdict} <- found(caller, call.tool),
         seen = claimed.pending["seen"],
         {:ok, site_id, verdict} <- sited(caller, tool, args, verdict),
         {:ok, verdict} <- matched(caller, tool, args, site_id, verdict),
         :ok <- as_shown(caller, tool, args, site_id, seen),
         {:ok, _ask?} <- checked(caller, tool, args, site_id, verdict) do
      claims = Claims.approved(call, caller.site_id)

      how =
        Map.merge(sized(%{}, caller.site_id), %{
          approved: true,
          seen: seen,
          key: claims |> List.first(%{}) |> Map.get(:key)
        })

      {outcome, answer, kept} = executed(caller, tool, args, site_id, how)
      Enum.each(claims, &Claims.finish(&1, answer))
      {reason, failed} = failure(answer)
      settle(claimed, outcome, reason, (failed && HubCall.failed(failed)) || kept, started)
      answer
    else
      {:refused, {:invalid, _kind, table}} ->
        unrun(caller, call, "invalid", started)
        {:refused, {:invalid, Error.sentence_of(table), table}}

      {:refused, reason, verdict} ->
        unrun(caller, call, ruled(verdict, reason), started)
        {:refused, reason}

      {:refused, reason} = refused ->
        unrun(caller, call, reason(reason), started)
        refused

      _taken ->
        {:done, :ok}
    end
  end

  # A yes is good for the hours the site gives it (`automation.cards.yes_lasts`).
  defp in_time(%{site_id: site_id}, %{answered_at: answered_at}) do
    hours = Cards.get(site_id).yes_lasts

    case DateTime.diff(DateTime.utc_now(), answered_at, :second) <= hours * 3600 do
      true ->
        :ok

      false ->
        said =
          plain(
            "default",
            gettext_noop(
              "The yes is older than the {$hours} hours it lasts on this site, so the call was not run. Ask again."
            ),
            hours: Integer.to_string(hours)
          )

        {:refused, {:lapsed, said}}
    end
  end

  # A yes belongs to the record as the card showed it. The write holds to the same record once more,
  # in its own transaction (`MishkaAutomation.Hub.Seen.run/4`).
  defp as_shown(_caller, _tool, _args, _site_id, nil), do: :ok

  defp as_shown(_caller, %Tool{server_id: server_id} = tool, _args, _site_id, seen)
       when is_binary(server_id) do
    case seen["tool"] in [nil, Asked.mark(tool)] do
      true ->
        :ok

      false ->
        said =
          plain(
            "default",
            gettext_noop(
              "The server's address or its words for this tool changed since the person was asked, so nothing ran. Read it again and ask again."
            ),
            []
          )

        {:refused, {:changed, said}}
    end
  end

  defp as_shown(caller, tool, args, site_id, seen) do
    {tenant, args} = Tool.on_site(tool, site_id, Map.delete(args, "site"))

    opts = [
      actor: actor(caller, tenant),
      tenant: tenant,
      context: %{shared: shared(caller, %{approved: true})}
    ]

    with {:ok, record} <- DryRun.record(tool, Tool.args(tool, args)["id"], opts),
         [_name | _more] = names <- Seen.changed(seen, record) do
      {:refused, {:changed, Seen.sentence(names, tool.resource)}}
    else
      _as_shown_or_gone -> :ok
    end
  end

  # An approved call its checks refused: its tool did not run, so its key is free again.
  defp unrun(caller, call, reason, started) do
    :ok = Claims.free(call, caller.site_id)
    settle(call, :refused, reason, %{}, started)
  end

  defp claim(call),
    do:
      call
      |> Ash.Changeset.for_update(:claim, %{}, authorize?: false, tenant: call.site_id)
      |> Ash.update()

  @doc "Writes that the asked `call` never runs, and why: its row ends, its kept arguments go."
  @spec ended(
          HubCall.t(),
          :rejected
          | :expired
          | :taken_back
          | :server_removed
          | :person_gone
          | :client_gone
          | :window_closed
        ) :: {:refused, refusal()}
  def ended(call, reason)
      when reason in [
             :rejected,
             :expired,
             :taken_back,
             :server_removed,
             :person_gone,
             :client_gone,
             :window_closed
           ] do
    settle(call, :refused, Atom.to_string(reason), %{}, nil)
    {:refused, reason}
  end

  @doc """
  Ends the tried `call` whose window was closed after its card was answered and before the call
  ran: it never runs. One the window took already keeps how it ended.
  """
  @spec unclaimed(HubCall.t()) :: :ok
  def unclaimed(call) do
    with {:ok, claimed} <- claim(call), do: ended(claimed, :window_closed)
    :ok
  end

  defp settle(call, outcome, reason, answer, started) do
    call
    |> Ash.Changeset.for_update(
      :settle,
      %{outcome: outcome, reason: reason, answer: answer, ms: ms(started)},
      authorize?: false,
      tenant: call.site_id
    )
    |> Ash.update()
    |> sunk()
  end

  @doc """
  Writes one row of the call log for `caller` (`MishkaAutomation.HubCall`), then hands it to the
  sinks: what `run/3` does for every call, and `MishkaAutomation.Hub.Lua` for a script's own row.
  `facts` may hold `:reason`, `:started` (a `System.monotonic_time/0`), `:args` (only short
  scalar values are kept), `:answer` (redacted), `:said` (a refusal's sentence, kept as the
  row's answer instead, `MishkaAutomation.HubCall.said/1`), `:failed` (a failure's sentence, kept
  so, `MishkaAutomation.HubCall.failed/1`), `:card_id`, `:pending`, `:tool_step` and
  `:asked_first`; the row keeps the run of a caller that is a workflow's step (`run_id`, from its
  `origin`).
  """
  @spec log(Caller.t(), String.t(), atom(), map()) ::
          {:ok, struct() | nil} | {:error, term()}
  def log(%Caller{open: true, tool_group: %{mcp_id: mcp_id}} = caller, name, outcome, facts)
      when is_binary(mcp_id) do
    OpenLog.note(
      %{site_id: caller.site_id, group: caller.group, mcp_id: mcp_id},
      outcome,
      %{
        tool: name,
        reason: Map.get(facts, :reason),
        args: Map.get(facts, :args, %{}),
        said: Map.get(facts, :said),
        kind: Map.get(facts, :kind)
      }
    )

    {:ok, nil}
  end

  def log(%Caller{open: true}, _name, _outcome, _facts), do: {:ok, nil}

  def log(%Caller{} = caller, name, outcome, facts) do
    written(caller.site_id, %{
      client_id: caller.client_id,
      user_id: Caller.user_id(caller),
      group: caller.group,
      tool: String.slice(name, 0, 160),
      outcome: outcome,
      reason: Map.get(facts, :reason),
      ms: ms(Map.get(facts, :started)),
      args: kept(Map.get(facts, :args, %{})),
      answer: answer(facts),
      card_id: Map.get(facts, :card_id),
      pending: sealed(Map.get(facts, :pending)),
      run_id: run_of(caller.origin),
      script_id: caller.script,
      script: HubCall.sealed_script(Map.get(facts, :script)),
      tool_step: Map.get(facts, :tool_step, false),
      asked_first: Map.get(facts, :asked_first, false)
    })
  end

  @doc """
  Writes one refused row for `client`, a key or an agent's sign-in the door found by its token
  but refused (`MishkaAutomation.Hub.Auth`): `reason` is `"revoked"`, `"ended"` or
  `"not_allowed"` (its person may no longer use its group), `name` what the agent asked for. At
  most one row a client a minute, so a revoked key in a loop writes one row a minute, not one a
  call; the client was already read by the sign-in, so this reads nothing. A token that matches
  no client is never logged: there is no client to show it under, and anyone could write rows
  with made-up tokens (the address's failures are still counted and slowed down).
  """
  @spec refused_at_door(HubClient.t(), String.t(), String.t()) :: :ok
  def refused_at_door(%HubClient{} = client, reason, name) do
    case RateLimitState.hit("hub:refused:#{client.id}", @window, 1) do
      {:allow, _count} ->
        written(client.site_id, %{
          client_id: client.id,
          user_id: client.user_id,
          group: client.group,
          tool: String.slice(name, 0, 160),
          outcome: :refused,
          reason: reason
        })

        :ok

      {:deny, _ms} ->
        :ok
    end
  end

  defp answer(%{said: sentence} = facts) when is_binary(sentence),
    do: HubCall.said(sentence, facts[:kind])

  defp answer(%{failed: sentence} = facts) when is_binary(sentence),
    do:
      facts |> Map.get(:answer, %{}) |> Redactor.evidence() |> Map.merge(HubCall.failed(sentence))

  defp answer(facts), do: Redactor.evidence(Map.get(facts, :answer, %{}))

  @doc """
  Writes the `refused` row (reason `invalid`, its `sentence` and its `kind` kept,
  `MishkaAutomation.HubCall.said/2`) of a fixed tool `name` whose own input the hub refused
  before it ran (`MishkaAutomation.Hub.DoorInput`), and counts it against the caller's calls a minute as the
  tool's call would have been (`room/2`): over them, no row is written (`room/2` logs the
  caller once a minute), so a client in a loop of bad input cannot fill the log. An open MCP's
  caller is counted in its minute's counts (`MishkaAutomation.Hub.OpenLog`). One insert at
  most; `:ok` either way.
  """
  @spec refused_input(Caller.t(), String.t(), Strict.kind(), String.t()) :: :ok
  def refused_input(%Caller{} = caller, name, kind, sentence) when is_binary(name) do
    case room(caller, name) do
      :ok -> log(caller, name, :refused, %{reason: "invalid", said: sentence, kind: kind})
      {:refused, _slow_down} -> :ok
    end

    :ok
  end

  defp written(site_id, row) do
    HubCall
    |> Ash.Changeset.for_create(:log, row, tenant: site_id, authorize?: false)
    |> Ash.create()
    |> sunk()
  end

  defp run_of(%{run_id: run_id}), do: run_id
  defp run_of(%{"run_id" => run_id}), do: run_id
  defp run_of(_no_run), do: nil

  defp sunk({:ok, call} = written) do
    Hook.call(Events.hub_call_sinks(), %{call: %{call | pending: nil, script: nil}})
    written
  end

  defp sunk(failed), do: failed

  defp kept(args) do
    args
    |> flat()
    |> Enum.filter(fn {key, value} ->
      is_binary(key) and byte_size(key) <= 64 and not Redactor.secret?(key) and
        Redactor.scalar?(value)
    end)
    |> Enum.sort()
    |> Enum.take(16)
    |> Map.new()
  end

  defp flat(%{"input" => %{} = input} = args),
    do: args |> Map.delete("input") |> Map.to_list() |> Kernel.++(Map.to_list(input))

  defp flat(args), do: Map.to_list(args)

  # The clear arguments of an asked call wait sealed (`MishkaCmsCore.Settings.seal/2`), so a copy
  # of the database holds none of them; they are opened once, when the approved call runs. Some
  # that open no more, the server's secret being another by now, run nothing: a yes is for what
  # its card showed.
  defp sealed(%{args: args, seen: seen, mark: mark, asked_on: asked_on}) do
    sealed = args |> JSON.encode!() |> Settings.seal(@pending_salt)
    %{"sealed" => sealed, "seen" => seen, "mark" => mark, "asked_on" => asked_on}
  end

  defp sealed(_none), do: nil

  defp opened(%{"sealed" => sealed}) do
    with text when is_binary(text) <- Settings.open(sealed, @pending_salt),
         {:ok, %{} = args} <- JSON.decode(text) do
      {:ok, args}
    else
      _unreadable -> unreadable()
    end
  end

  defp opened(_none), do: unreadable()

  defp unreadable do
    said =
      plain(
        "default",
        gettext_noop(
          "What this call was asked with can no longer be read, so nothing ran. Ask again."
        ),
        []
      )

    {:refused, {:changed, said}}
  end

  defp ms(nil), do: nil

  defp ms(started),
    do: System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)

  # The row's reason for what a rule decided: its source (`rule:site`), never its line. The
  # site's choice and what the caller's own key, MCP and person say (read only, not staff) keep
  # the reason they always had.
  defp ruled(verdict, reason) do
    case own?(verdict) do
      true -> reason(reason)
      false -> "rule:#{verdict.source}"
    end
  end

  defp own?(%{source: source}) when source in @own_sources, do: true
  defp own?(%{source: source, id: nil}) when source in [:key, :mcp, :hub], do: true
  defp own?(_rule), do: false

  defp reason({:blocked, _sentence}), do: "rule:blocked"
  defp reason(reason), do: Error.code(reason)

  defp meta(caller, name),
    do: %{
      site_id: caller.site_id,
      client_id: caller.client_id,
      user_id: Caller.user_id(caller),
      group: caller.group,
      tool: name
    }
end
