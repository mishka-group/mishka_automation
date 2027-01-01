# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Rules do
  @moduledoc """
  The one reader of the MCP hub's rules (#193, ADR 0023): what an agent may see, change or never
  do with a tool, for the hub card, the Library, `tools/list`, `find_tools`, `describe_tool`, the
  call itself and a workflow's tool step, so they cannot disagree.

      set = Hub.Rules.of(site_id)
      #=> every rule that may apply on the site, with its tool choices. No query.

      Hub.Rules.verdict(set, tool, caller)
      #=> %Hub.Rule{cap: :ask, source: :site, line: "Publishing asks a person on this site"}
      #=> %Hub.Rule{cap: :alone, source: :default}     nothing capped it

      Hub.Rules.box(verdict, tool)
      #=> :see | :change | :person | :hidden

  ## The strictest wins

  A rule and a choice are about an act, whatever its name: one on `runs.start` holds for
  `automation:run:start` too (`MishkaAutomation.Hub.Rules.Names`).

  The **base** is the site's own choice in the Library, else All sites', else the tool's default
  (`:alone`, `:ask`, `:never`; a locked tool keeps its default). Every rule that covers the tool
  (`MishkaAutomation.Hub.Rule.covers?/3`) and holds for the caller (its `scope`) can only take
  away: the verdict is the strictest of the base and of them all, on `alone < ask < person <
  never`, with `:read_only` nothing for a tool that reads and `:never` for any other. The order of
  the plugins and of the saves does not matter, adding a rule never loosens the verdict, and adding
  the same rule twice changes nothing. Between two rules equally strict, the one named as the reason
  is the first of Ash, the hub, All sites, the site, the MCP, the key, a plugin, then the base.

  ## Where the rules come from

    * `of/1`: the rules of every plugin of `"hub:rules"` (each handed `%{rules: [], site_id:
      site_id}`, adding plain maps; a map that does not build, or that says `:alone`, is dropped
      with one warning; source `:plugin`), and the rules kept for All sites and for the site
      (`MishkaAutomation.Hub.Rules.Kept`, sources `:master` and `:site`). The settings' rules are
      added after the event returns, so no plugin can take them away. A plugin that raises, or
      plugins that cannot run, put one rule in their place: every tool Never on the site, its
      line naming the plugin, until the plugin is fixed (`MishkaAutomation.Helpers.Chain.run/2`).
    * `verdict/4`, from what the request already holds: the caller's key (`read_only`, its
      `rules`, source `:key`), its MCP (`reads_only`, its `rules`, source `:mcp`), the hub's own
      rule that a caller who is not staff only reads (source `:hub`), for a run that read words from
      outside the site that it asks before a call that reaches outside or cannot be taken back (source `:outside`,
      `MishkaAutomation.Guard.Floor`), and the Ash rule of the
      tool's action (`MishkaAutomation.Hub.AgentRules`, source `:ash`, read from the compiled
      resource), and a derived tool's own `rule` (`MishkaAutomation.Hub.Tool`, ADR 0026, source
      `:plugin`): its extension's default, which the site may make stricter and never looser.

  ## A rule about some input

  A rule with `when` (`MishkaAutomation.Hub.Rule`; a derived tool's `rule_when`, #201) holds only
  for a call whose input matches it, such as a Blog post's `update` that asks first only when it
  sets `status` to `published`. `verdict/4` has no input, so it leaves such a rule out: the tool
  is offered and listed as its other rules say. The door then makes its verdict stricter with the
  rules the call's own input matches (`with_input/3`), after it checked the input, so a call that
  publishes asks and one that fixes a typo runs alone. The site's own rules still hold over it:
  they may make the tool stricter for every call, never looser.

  An input the call leaves out counts as the value the action gives it: a new page is active unless
  the call says otherwise, so making one asks. A default nobody knows before the action runs (a
  function), or an attribute a `create` sets itself with `set_attribute`, holds. A change of a
  record gives nothing to what it leaves out.

  A derived tool's rule may be about the record too (its `rule_on`): a call that changes a record
  which has one of those values now asks as well, so a published post's words ask, setting it back to
  a draft asks, and a draft's words run alone. The two lists stand apart, since what a call may not
  make alone and what may not be changed alone differ: marking a comment as spam asks, the words of
  a spam comment do not. `called/6` reads the record for it, once, and only when the rule could
  still make the verdict stricter (`MishkaAutomation.Hub.Rules.OnRecord`). An extension that names
  no `rule_on` yet is asked by its `rule_when` for both. A plugin's rule with `when`
  (`"hub:rules"`) stays about the input alone; no page makes a rule with `when`.

  A key that staff trust with what is live (`MishkaAutomation.HubClient`'s `live_alone`, ADR 0098)
  is not asked for the record on its own site: `called/6` leaves that ask out for it, and nothing
  else. What the call itself makes live asks it still, and so does a call that may take the record off
  the site: the ask is left out only while the record stays live (`MishkaAutomation.Hub.Rules.StaysLive`).

  ## Never allowed, at any level

  A site's "Never allowed, at any level" (Autonomy levels, `MishkaAutomation.BlockRule`) names step
  types and tools no workflow of the site may run, whatever its level, a person or a prompt says.
  For a call that comes from a run (`via: :workflow`: a caller with an `origin`, or a workflow's
  tool step) each of them that covers the tool is a rule of the verdict here, Never, with the
  source `:blocked`, its pattern in `tool` and its why in `line`, and is the one named. So a tool
  one names is not in the run's catalogue, and the door refuses a call of it, whichever way the run
  came to it: an agent step, a script, a tool step, or a call after its card was approved. An agent
  outside a run is no workflow: the hub's own rules are for it.

  They are asked anew with each set of rules (`of/2` with the asker, so once a call), from
  `MishkaAutomation.Hub.Rules.Kept.never/1` (no query once kept). When they cannot be read, every tool is Never for a run until they can.

  The tools of a person's own notifications (`MishkaCmsCore.Notify.Notification`) are Never for a
  run the same way, on every site: a run acts for a person and other people read what it hands on
  (ADR 0037). A record of Automation says so in its own read policy
  (`MishkaAutomation.Resources.Checks.OwnRow`); this one is the core's.

  With no caller (the hub card, the Library on a site) the verdict is the site's, for staff and
  for an agent outside: rules of one MCP or one key hold only where that MCP or key is used.

  ## Nobody (an open MCP)

  For nobody, a stranger on an open MCP (#188 stage 7, ADR 0024), the hub adds one rule of its own
  (source `:hub`, removed only by a change of the code): a tool not open to anyone
  (`MishkaAutomation.Hub.Tool`'s `open_to`) is Never. And every cap but `:alone` hides a tool
  there: nobody may answer a card for a stranger (`:ask`), and a stranger is told no person's line
  (`:person`), so both read as `:never`. Rules scoped `who: :anyone` hold for nobody only; `:any`
  and `:site_user` hold for nobody too. So the strictest still wins, and no rule can open a tool.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :rules, :read]` (`read_event/0`) after `of/1`, with the
      measurements `:count` (the rules), `:dropped` (the maps that did not build) and `:duration`,
      and the metadata `:site_id`.
    * `[:mishka_cms, :automation_hub, :rule, :dropped]` (`dropped_event/0`) for each map of
      `"hub:rules"` that did not build, with the metadata `:tool` (its `tool` when it has one) and
      `:reason` (`:invalid` or `:allows`).
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias MishkaAutomation.{BlockRule, Events, ToolChange, Topics}
  alias MishkaAutomation.Guard.Floor
  alias MishkaAutomation.Helpers.Chain
  alias MishkaAutomation.Hub.{AgentRules, Caller, Group, Rule}
  alias MishkaAutomation.Hub.Rules.{Kept, OnRecord, StaysLive}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Trust.Gate
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @read [:mishka_cms, :automation_hub, :rules, :read]
  @dropped [:mishka_cms, :automation_hub, :rule, :dropped]
  @one_persons [MishkaCmsCore.Notify.Notification]

  @rank %{alone: 0, ask: 1, person: 2, never: 3}
  @named %{
    blocked: -1,
    ash: 0,
    hub: 1,
    master: 2,
    site: 3,
    mcp: 4,
    key: 5,
    plugin: 6,
    policy: 7,
    default: 8
  }

  guardedstruct do
    field :site_id, String.t()
    field :rules, list(struct()), default: []
    field :policies, map(), default: %{}
    field :never, any()
  end

  @doc "The telemetry event of `of/1`, see the moduledoc."
  @spec read_event() :: [atom()]
  def read_event, do: @read

  @doc "The telemetry event of a plugin's map that was dropped, see the moduledoc."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped

  @doc """
  Every rule that may apply on `site_id` (nil: All sites), and its tool choices: see the
  moduledoc. No query: the plugins and the settings' memory. With an `asker` that is a run's
  (`verdict/4`), the site's "Never allowed" too.
  """
  @spec of(String.t() | nil, Caller.t() | nil | {:workflow, map() | nil}) :: t()
  def of(site_id, asker \\ nil) do
    started = System.monotonic_time()
    {plugins, dropped} = plugins(site_id)
    rules = Kept.of(site_id) ++ plugins

    :telemetry.execute(
      @read,
      %{count: length(rules), dropped: dropped, duration: System.monotonic_time() - started},
      %{site_id: site_id}
    )

    struct!(__MODULE__,
      site_id: site_id,
      rules: rules,
      policies: StandIns.tool_policies(site_id),
      never: if(via(asker) == :workflow, do: never_of(site_id))
    )
  end

  @doc """
  What `set` is equal by: `set` with only the rules that hold on its site and none naming it. Two
  sites whose sets are alike give every tool the same verdict (`verdict/4`) while no caller asks,
  so a count on All sites asks one of them. A call never goes by it: the door reads its own site's
  rules.
  """
  @spec alike(t()) :: t()
  def alike(%__MODULE__{site_id: site_id} = set) do
    rules =
      for rule <- set.rules,
          here?(rule.scope, site_id),
          do: %{rule | scope: rule.scope && %{rule.scope | site_id: nil}}

    %{set | site_id: nil, rules: rules}
  end

  defp never_of(site_id) when is_binary(site_id), do: Kept.never(site_id)
  defp never_of(_all_sites), do: {:ok, []}

  # How a call reaches the tools: from a workflow's run, or from outside one.
  defp via({:workflow, _actor}), do: :workflow
  defp via(%Caller{origin: %{}}), do: :workflow
  defp via(_asker), do: :outside

  defp plugins(site_id) do
    Events.hub_rules()
    |> Chain.run(%{rules: [], site_id: site_id})
    |> listed()
    |> Enum.reduce({[], 0}, fn map, {rules, dropped} ->
      case built(map, :plugin) do
        {:ok, rule} -> {[rule | rules], dropped}
        {:error, reason} -> {rules, dropped + drop(map, reason)}
      end
    end)
    |> then(fn {rules, dropped} -> {Enum.reverse(rules), dropped} end)
  end

  defp listed(%{rules: rules}) when is_list(rules), do: rules

  defp listed({:raised, plugin}),
    do: [
      %{
        tool: "*",
        cap: :never,
        line:
          plain(
            "default",
            gettext_noop("Refused: a plugin of the hub's rules failed: {$plugin}."),
            plugin: inspect(plugin)
          )
      }
    ]

  defp listed(:cannot_run),
    do: [
      %{tool: "*", cap: :never, line: gettext_noop("Refused: the hub's rules cannot run now.")}
    ]

  defp listed(_data), do: []

  defp drop(entry, reason) do
    tool = if is_map(entry) and is_binary(entry[:tool]), do: entry[:tool], else: nil

    Logger.warning(
      "[MishkaAutomation.Hub] a hub:rules entry was dropped (#{reason}): #{inspect(tool)}"
    )

    :telemetry.execute(@dropped, %{count: 1}, %{tool: tool, reason: reason})
    1
  end

  @doc """
  `map` (atom or string keys, as a plugin or a kept setting has it) built as a rule of `source`,
  which the hub sets whatever the map says: `{:ok, rule}`, or `{:error, :invalid}` for a map that
  does not build and `{:error, :allows}` for one that says `:alone`.
  """
  @spec built(term(), atom()) :: {:ok, Rule.t()} | {:error, :invalid | :allows}
  def built(map, source) when is_map(map) do
    case map |> atomized() |> Map.put(:source, source) |> Rule.builder() do
      {:ok, %Rule{cap: :alone}} -> {:error, :allows}
      {:ok, rule} -> {:ok, rule}
      {:error, _errors} -> {:error, :invalid}
    end
  end

  def built(_not_a_map, _source), do: {:error, :invalid}

  @doc """
  The rules of a list kept on a row (an MCP's or a key's `rules`) or handed by a plugin of
  `"hub:groups"`, each with `source`; a rule struct is kept as it is, a map that does not build
  is left out (the row's own change refused it when it was saved). No query.
  """
  @spec from_kept([map() | Rule.t()] | nil, atom()) :: [Rule.t()]
  def from_kept(rules, source) when is_list(rules) do
    Enum.flat_map(rules, fn
      %Rule{} = rule ->
        [rule]

      map ->
        case built(map, source) do
          {:ok, rule} -> [rule]
          {:error, _reason} -> []
        end
    end)
  end

  def from_kept(_none, _source), do: []

  @rule_keys %{
    "id" => :id,
    "tool" => :tool,
    "risks" => :risks,
    "cap" => :cap,
    "line" => :line,
    "when" => :when,
    "scope" => :scope,
    "source" => :source
  }
  @scope_keys %{
    "site_id" => :site_id,
    "group" => :group,
    "client_id" => :client_id,
    "who" => :who,
    "via" => :via
  }
  @words %{
    cap: Rule.caps(),
    who: [:any, :staff, :site_user, :anyone],
    via: [:any, :outside, :workflow]
  }

  # A kept rule is JSON: its keys and its words come back as strings. Only the names this shape
  # knows become atoms; anything else is left for the builder to refuse.
  defp atomized(map) do
    map
    |> Map.new(fn {key, value} -> {Map.get(@rule_keys, key, key), value} end)
    |> Map.update(:cap, nil, &word(&1, :cap))
    |> Map.update(:scope, nil, &scope/1)
    |> Map.reject(fn {key, value} -> key in [:id, :line, :scope, :when] and is_nil(value) end)
  end

  defp scope(%{} = scope) do
    scope
    |> Map.new(fn {key, value} -> {Map.get(@scope_keys, key, key), value} end)
    |> Map.update(:who, :any, &word(&1, :who))
    |> Map.update(:via, :any, &word(&1, :via))
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp scope(other), do: other

  defp word(value, field) when is_binary(value),
    do: Enum.find(@words[field], value, &(Atom.to_string(&1) == value))

  defp word(value, _field), do: value

  @doc """
  The verdict on `tool` (a `MishkaAutomation.Hub.Tool` or the Library's `MishkaAutomation.Tools`)
  for `asker` through `group`, see the moduledoc: the rule that holds, its `cap` one of `:alone`,
  `:ask`, `:person` and `:never`. `asker` is a `MishkaAutomation.Hub.Caller`, nil for the site
  (the card, the Library), or `{:workflow, actor}` for a workflow's tool step; `group` is the
  group the caller uses (its `tool_group` unless given). No query.
  """
  @spec verdict(t(), map(), Caller.t() | nil | {:workflow, map() | nil}, Group.t() | nil) ::
          Rule.t()
  def verdict(%__MODULE__{} = set, tool, asker, group \\ nil) do
    who = who(set, asker, group)

    (set.rules ++ who.rules ++ ash(tool) ++ declared(tool) ++ anyone(tool, who))
    |> Enum.reject(&(is_map(&1.when) or is_map(&1.on)))
    |> Enum.flat_map(&capped(&1, tool, who))
    |> Enum.concat(blocked(set, tool, who))
    |> Enum.reduce(base(tool, set.policies), &stricter/2)
    |> for_nobody(who)
  end

  @doc "The core's resources whose records belong to one person alone: no run uses their tools."
  @spec one_persons() :: [module()]
  def one_persons, do: @one_persons

  @doc """
  What really happens with `tool` on the site under the tightest rule, as the Library's tool page
  says it in three places (its head, "What that means at each level" and "Rules on this tool"):

    * `agent`: the verdict for an agent outside a run;
    * `step`: the verdict for a workflow's "Use a CMS tool" step whose run acts as `actor`, with
      the rules for workflows only and the site's "Never allowed, at any level";
    * `levels`: what such a step does at levels 1 to 4, each `:alone`, `:reports` (alone, reported
      after), `:ask`, `:person` or `:never`. A cap holds at every level; only a tool that runs
      alone is left to the level, by what it does (`MishkaAutomation.Trust.Gate.of_tool/1`), and
      one that waits when unsure asks, since nothing is sure without a confidence source.

  No query once the rules are kept.
  """
  @spec here(t(), map(), map() | nil) :: %{agent: Rule.t(), step: Rule.t(), levels: [atom()]}
  def here(%__MODULE__{} = set, tool, actor) do
    step = verdict(set, tool, {:workflow, actor})
    %{agent: verdict(set, tool, nil), step: step, levels: levels(step.cap, tool)}
  end

  defp levels(:alone, tool) do
    tool
    |> Gate.of_tool()
    |> Gate.kind()
    |> Gate.cells()
    |> Enum.map(fn
      waits when waits in [:wait, :unsure] -> :ask
      :after -> :reports
      _runs -> :alone
    end)
  end

  defp levels(cap, _tool), do: List.duplicate(cap, 4)

  @doc """
  The verdict of one call of `tool` with the `input` it is called with, for `asker`: `verdict`
  (of `verdict/4`) made stricter by the rules about that input on each site of `site_ids`, the ones
  the call reaches (`with_input/6`). Every way to a tool that writes asks it before it calls: the
  hub's door (`MishkaAutomation.Hub.Call`, so an agent, a script's `hub.call` and Try it) and a
  workflow's "Use a CMS tool" step (`MishkaAutomation.StepType.ToolCall`).

  `record` is the record the call names, its id and the Ash options the call runs with
  (`t:MishkaAutomation.Hub.Rules.OnRecord.named/0`): the tool's own rule about its record is asked
  for it, see "A rule about some input". The answer's `on` or `when` says which of the two held. No query once the rules are kept, but one read of that
  record when the rule could make the verdict stricter.

      Rules.called(verdict, tool, %{"status" => "published"}, {:workflow, actor}, [site_id])
      #=> %Hub.Rule{cap: :ask, source: :plugin, when: %{"status" => ["published", "scheduled"]}}
  """
  @spec called(
          Rule.t(),
          map(),
          map() | nil,
          Caller.t() | nil | {:workflow, map() | nil},
          [String.t() | nil],
          OnRecord.named() | nil
        ) :: Rule.t()
  def called(%Rule{} = verdict, tool, input, asker, site_ids, record \\ nil) do
    site_ids
    |> Enum.uniq()
    |> Enum.reduce(verdict, fn site_id, held ->
      site_id |> of() |> with_input(held, tool, input, asked_on(asker, site_id))
    end)
    |> with_record(tool, input, record, trusted?(asker, site_ids))
  end

  defp with_record(verdict, _tool, _input, nil, _trusted?), do: verdict

  defp with_record(verdict, tool, input, record, trusted?) do
    with %Rule{} = rule <- on_record(verdict, tool),
         false <- trusted? and lifted?(rule, tool, input),
         true <- OnRecord.holds?(rule, tool, record) do
      rule |> of_record() |> stricter(verdict)
    else
      _nothing_stricter -> verdict
    end
  end

  # The trust is with a change of what stays live: one that may take it off the site asks.
  defp lifted?(%Rule{cap: :ask} = rule, tool, input) do
    {given, unknown} = filled(input, tool)
    StaysLive.stays?(rule, tool, given, unknown)
  end

  defp lifted?(_rule, _tool, _input), do: false

  # A master's key may name another site, which its own site's staff do not speak for. A run's
  # caller, a bot's too, is trusted with nothing here: its level says what it does alone.
  defp trusted?(%Caller{live_alone: true, origin: nil, site_id: own}, site_ids),
    do: Enum.all?(site_ids, &(&1 == own))

  defp trusted?(_asker, _site_ids), do: false

  # Held by the record, so the input it is about too has no part in the answer.
  defp of_record(%Rule{on: nil} = rule), do: rule
  defp of_record(rule), do: %{rule | when: nil}

  @doc """
  The tool's own rule when a record that has one of its values could make `verdict` stricter, or nil: also for a tool that changes no record. No query.
  """
  @spec on_record(Rule.t(), map()) :: Rule.t() | nil
  def on_record(%Rule{} = verdict, tool) do
    Enum.find(declared(tool), fn rule ->
      looser?(verdict.cap, rule) and OnRecord.names(rule, tool) != []
    end)
  end

  @doc """
  The strictest verdict a call of `tool` on `site_id` could get once the inputs `names` have a
  value nobody knows yet (a workflow fills it when it runs): `verdict` made stricter by every rule
  about one of them. The Builder's Audit asks it before a run; a call itself asks `called/6`.
  """
  @spec could_be(Rule.t(), map(), [String.t()], {:workflow, map() | nil}, String.t() | nil) ::
          Rule.t()
  def could_be(%Rule{} = verdict, tool, names, asker, site_id) do
    set = of(site_id)
    who = who(set, asker, nil)

    set
    |> about_input(tool, who)
    |> Enum.filter(&about_any?(&1, names))
    |> strictest(verdict, tool, who)
  end

  defp asked_on(%Caller{} = caller, site_id), do: %{caller | site_id: site_id}
  defp asked_on(asker, _site_id), do: asker

  @doc """
  `verdict` (of `verdict/4`) made stricter by every rule of `set` and of `tool` that is about
  some input (`when`) and that the call's `input` (its `"input"` object, as the door arranged it)
  matches, for `asker` through `group`, see "A rule about some input". `verdict` itself when none
  matches: a rule about input never loosens. No query.

      Rules.with_input(set, verdict, tool, %{"status" => "published"}, caller)
      #=> %Hub.Rule{cap: :ask, source: :plugin, when: %{"status" => ["published", "scheduled"]}}
  """
  @spec with_input(
          t(),
          Rule.t(),
          map(),
          map() | nil,
          Caller.t() | nil | {:workflow, map() | nil},
          Group.t() | nil
        ) :: Rule.t()
  def with_input(%__MODULE__{} = set, %Rule{} = verdict, tool, input, asker, group \\ nil) do
    who = who(set, asker, group)

    case about_input(set, tool, who) do
      [] ->
        verdict

      conditional ->
        {given, unknown} = filled(input, tool)

        conditional
        |> Enum.filter(&(Rule.holds_for?(&1, given) or about_any?(&1, unknown)))
        |> strictest(verdict, tool, who)
    end
  end

  defp about_input(set, tool, who),
    do: Enum.filter(set.rules ++ who.rules ++ declared(tool), &is_map(&1.when))

  defp strictest(rules, verdict, tool, who) do
    rules
    |> Enum.flat_map(&capped(%{&1 | on: nil}, tool, who))
    |> Enum.reduce(verdict, &stricter/2)
    |> for_nobody(who)
  end

  defp about_any?(%Rule{when: wanted}, names), do: Enum.any?(names, &is_map_key(wanted, &1))

  # `{given, unknown}`: the call's input with what the action takes for each input it left out, so
  # a rule about a value the call did not send (`sandbox: false`, a page made active) holds as the
  # action would run it, and each value beside the one its type makes of it (" final " is saved as
  # "final"); and the names of those whose value nobody knows before it runs. Read from the compiled
  # resource.
  defp filled(input, %{resource: resource, action: action})
       when is_atom(resource) and not is_nil(resource) and is_atom(action) and not is_nil(action) do
    given = Map.new(input || %{}, fn {key, value} -> {to_string(key), value} end)

    case Ash.Resource.Info.action(resource, action) do
      nil ->
        {given, []}

      found ->
        left_out = left_out(found, resource, given)
        known = for {name, value} <- left_out, static?(value), into: %{}, do: {name, value}
        unknown = for {name, value} <- left_out, computed?(value), do: name

        {Map.merge(typed(given, found, resource), known), unknown ++ set_by(found, resource)}
    end
  end

  defp filled(input, _tool), do: {input || %{}, []}

  defp typed(given, action, resource) do
    for %{name: name, type: type, constraints: constraints} <- inputs(action, resource),
        value = given[to_string(name)],
        {:ok, cast} <- [Ash.Type.cast_input(type, value, constraints)],
        {:ok, saved} <- [Ash.Type.apply_constraints(type, cast, constraints)],
        into: given,
        do: {to_string(name), List.wrap(value) ++ List.wrap(saved)}
  end

  defp inputs(action, resource) do
    accepted =
      for name <- Map.get(action, :accept) || [], do: Ash.Resource.Info.attribute(resource, name)

    Enum.reject(accepted, &is_nil/1) ++ action.arguments
  end

  # What Ash gives each input the call left out: an argument its default, an attribute the default of
  # a new record, or on a change its `update_default`, never the default a new one would get.
  defp left_out(action, resource, given) do
    for input <- inputs(action, resource),
        name = to_string(input.name),
        not is_map_key(given, name) or (action.type == :create and is_nil(given[name])),
        do: {name, default_of(input, action.type)}
  end

  defp default_of(%Ash.Resource.Attribute{update_default: default}, :update), do: default
  defp default_of(%{default: default}, _type), do: default

  # The attributes a new record gets from the action itself, whatever the call says.
  defp set_by(%{type: :create} = action, resource) do
    for %{change: {Ash.Resource.Change.SetAttribute, opts}} <-
          action.changes ++ Ash.Resource.Info.changes(resource, :create),
        do: to_string(opts[:attribute])
  end

  defp set_by(_action, _resource), do: []

  defp computed?(value), do: is_function(value) or match?({_module, _function, _args}, value)

  defp static?(value),
    do: is_binary(value) or is_number(value) or (is_atom(value) and not is_nil(value))

  defp blocked(_set, %{resource: resource, name: name}, %{via: :workflow})
       when resource in @one_persons do
    line =
      plain("default", gettext_noop("A run reads nothing that belongs to one person alone."), [])

    [%Rule{tool: name, cap: :never, risks: [], source: :blocked, line: line}]
  end

  defp blocked(set, tool, %{via: :workflow}), do: set |> never_allowed(tool) |> List.wrap()
  defp blocked(_set, _tool, _who), do: []

  @doc """
  The site's rule under "Never allowed, at any level" that names `tool`, the oldest first, as the
  rule a run's call of it meets (source `:blocked`), or nil. When they cannot be read it is a rule
  for every tool with no `line`. A set built with no asker holds none, so they are read here.
  """
  @spec never_allowed(t(), map()) :: Rule.t() | nil
  def never_allowed(%__MODULE__{} = set, tool) do
    case set.never || never_of(set.site_id) do
      {:ok, rules} ->
        Enum.find_value(rules, fn %{pattern: pattern, why: why} ->
          BlockRule.blocks?(pattern, tool.name) && never_rule(pattern, why)
        end)

      {:error, _error} ->
        never_rule("*", nil)
    end
  end

  defp never_rule(pattern, why),
    do: %Rule{tool: pattern, cap: :never, risks: [], source: :blocked, line: why}

  # The hub's own rule for nobody: only a tool open to anyone.
  defp anyone(%{open_to: :anyone}, _who), do: []

  defp anyone(tool, %{nobody?: true}),
    do: [%Rule{tool: tool.name, cap: :never, risks: [], source: :hub}]

  defp anyone(_tool, _who), do: []

  # For nobody, every cap but `:alone` hides the tool.
  defp for_nobody(%Rule{cap: cap} = verdict, %{nobody?: true}) when cap in [:ask, :person],
    do: %{verdict | cap: :never}

  defp for_nobody(verdict, _who), do: verdict

  @doc """
  Every rule of the site's set that covers `tool` (the settings', the plugins' and its action's,
  not one MCP's or one key's), each as it holds for this tool (a read-only rule on a change reads
  as Never; on a read it is gone), strictest first: the Library tool page's "Rules on this tool".
  No query.
  """
  @spec on(t(), map()) :: [Rule.t()]
  def on(%__MODULE__{} = set, tool) do
    (set.rules ++ ash(tool) ++ declared(tool))
    |> Enum.filter(&(Rule.covers?(&1, tool.name, tool.risk) and here?(&1.scope, set.site_id)))
    |> Enum.flat_map(&resolved(&1, tool))
    |> Enum.sort_by(&key/1, :desc)
  end

  @doc """
  The strictest rule of `on/2` that holds for every caller on the site (no scope narrows it to a
  group, a key, a kind of person or a way of calling), or nil: the cap the Library's own choice
  can never pass. No query.
  """
  @spec cap(t(), map()) :: Rule.t() | nil
  def cap(%__MODULE__{} = set, tool),
    do: set |> on(tool) |> Enum.find(&(is_nil(&1.when) and is_nil(&1.on) and everyone?(&1.scope)))

  @doc """
  Whether the Library's choice `policy` (`:alone`, `:ask` or `:never`) is looser than `cap`, so
  a rule would hold over it: the page disables it and names the cap instead of saving a choice
  that changes nothing.
  """
  @spec looser?(atom(), Rule.t() | nil) :: boolean()
  def looser?(_policy, nil), do: false
  def looser?(policy, %Rule{cap: cap}), do: Map.fetch!(@rank, policy) < Map.fetch!(@rank, cap)

  defp here?(nil, _site_id), do: true
  defp here?(scope, site_id), do: same?(scope.site_id, site_id)

  defp everyone?(nil), do: true

  defp everyone?(scope),
    do:
      is_nil(scope.group) and is_nil(scope.client_id) and scope.who == :any and
        scope.via == :any

  @doc """
  Where the hub card puts `tool` by its `verdict`: `:hidden` (Never), `:person` ("Only a person"),
  `:see` (it only reads) or `:change` ("Change and run", asking first or not).
  """
  @spec box(Rule.t(), map()) :: :see | :change | :person | :hidden
  def box(%Rule{cap: :never}, _tool), do: :hidden
  def box(%Rule{cap: :person}, _tool), do: :person
  def box(%Rule{}, %{risk: :read}), do: :see
  def box(%Rule{}, _tool), do: :change

  @doc "Whether a tool of this `verdict` is offered and callable: neither Never nor a person's."
  @spec open?(Rule.t()) :: boolean()
  def open?(%Rule{cap: cap}), do: cap in [:alone, :ask]

  @doc """
  The hub's own rules for `caller` through `group`, besides the kept and the plugins' ones: the
  key's (`read_only` and its `rules`, source `:key`), the MCP's (`reads_only` and its `rules`,
  source `:mcp`), that a caller who is not staff only reads (source `:hub`), and that a run which read words
  from outside asks before a call that reaches outside or cannot be taken back (source `:outside`,
  `MishkaAutomation.Guard.Floor`).
  """
  @spec of_caller(Caller.t(), Group.t() | nil) :: [Rule.t()]
  def of_caller(%Caller{} = caller, group) do
    key = Enum.map(caller.rules, &%{&1 | source: :key})
    key = if caller.read_only, do: [reads(:key) | key], else: key
    hub = if Caller.staff?(caller), do: [], else: [reads(:hub)]
    hub ++ of_group(group) ++ key ++ Floor.rules(caller.origin)
  end

  @doc "The rules of `group` (an MCP's `reads_only` and its `rules`, source `:mcp`)."
  @spec of_group(Group.t() | nil) :: [Rule.t()]
  def of_group(%Group{} = group) do
    own = Enum.map(group.rules, &%{&1 | source: :mcp})
    if group.reads_only, do: [reads(:mcp) | own], else: own
  end

  def of_group(nil), do: []

  defp reads(source), do: %Rule{tool: "*", cap: :read_only, risks: [], source: source}

  defp who(set, nil, group),
    do: %{
      site_id: set.site_id,
      group: group && group.key,
      client_id: nil,
      staff?: true,
      nobody?: false,
      via: :outside,
      rules: of_group(group)
    }

  defp who(set, {:workflow, actor}, _group),
    do: %{
      site_id: set.site_id,
      group: nil,
      client_id: nil,
      staff?: staff?(actor),
      nobody?: false,
      via: :workflow,
      rules: if(staff?(actor), do: [], else: [reads(:hub)])
    }

  defp who(set, %Caller{} = caller, group) do
    group = group || caller.tool_group

    %{
      site_id: set.site_id || caller.site_id,
      group: (group && group.key) || caller.group,
      client_id: caller.client_id,
      staff?: Caller.staff?(caller),
      nobody?: Caller.nobody?(caller),
      via: via(caller),
      rules: of_caller(caller, group)
    }
  end

  defp staff?(%{site_id: nil}), do: true
  defp staff?(%{} = user), do: AccessPermissions.holds_under?(user, "admin:dashboard")
  defp staff?(_nobody), do: false

  # The rule as it holds for `tool` here, its `:read_only` resolved, or none.
  defp capped(%Rule{} = rule, tool, who) do
    case Rule.covers?(rule, tool.name, tool.risk) and holds?(rule.scope, who) do
      false -> []
      true -> resolved(rule, tool)
    end
  end

  defp resolved(%Rule{cap: :read_only}, %{risk: :read}), do: []
  defp resolved(%Rule{cap: :read_only} = rule, _tool), do: [%{rule | cap: :never}]
  defp resolved(rule, _tool), do: [rule]

  defp holds?(nil, _who), do: true

  defp holds?(scope, who),
    do:
      same?(scope.site_id, who.site_id) and same?(scope.group, who.group) and
        same?(scope.client_id, who.client_id) and person?(scope.who, who) and
        scope.via in [:any, who.via]

  defp same?(nil, _value), do: true
  defp same?(wanted, value), do: wanted == value

  defp person?(:any, _who), do: true
  defp person?(:staff, who), do: who.staff?
  defp person?(:site_user, who), do: not who.staff?
  defp person?(:anyone, who), do: who.nobody?

  defp base(tool, policies) do
    chosen? = is_map_key(policies, tool.name) and not match?(%{locked?: true}, tool)

    %Rule{
      tool: tool.name,
      cap: StandIns.policy_of(tool, policies),
      source: if(chosen?, do: :policy, else: :default)
    }
  end

  # The stricter of two, then the better named reason; past that, a fixed order of what a person
  # reads, then of every other field, so two rules tie only when they are the same rule and the
  # verdict is the same in whatever order the rules came.
  defp stricter(%Rule{} = rule, %Rule{} = held),
    do: if(key(rule) > key(held), do: rule, else: held)

  defp key(rule),
    do:
      {@rank[rule.cap], -named(rule), rule.line || "", rule.tool, rule.source, rule.risks,
       rule.scope, rule.id}

  defp named(%Rule{source: source}), do: Map.get(@named, source, 9)

  # The rule the tool's action declares (`MishkaAutomation.Hub.AgentRules`), from the compiled
  # resource: the same rule its policy holds, so the list and the action agree.
  defp ash(%{resource: resource, action: action, name: name}) when is_atom(resource),
    do: AgentRules.Info.hub_rules(resource, action, name)

  defp ash(_tool), do: []

  # The rule a derived action carries (`MishkaCmsCore.Agent.Actions`, its map's `rule`), source
  # `:plugin` as an extension's: it only caps, so a site's choice may be stricter, never looser.
  # Its `rule_when` is the rule's `when` and its `rule_on` the rule's `on`: it holds only for a call
  # whose input matches the one, or whose record the other.
  defp declared(%{rule: rule, name: name} = tool) when rule in [:ask, :person, :never],
    do: [
      %Rule{
        tool: name,
        cap: rule,
        risks: [],
        source: :plugin,
        when: wanted(Map.get(tool, :rule_when)),
        on: wanted(Map.get(tool, :rule_on))
      }
    ]

  defp declared(_tool), do: []

  defp wanted(%{} = wanted) when map_size(wanted) > 0,
    do:
      Map.new(wanted, fn {key, values} ->
        {to_string(key), values |> List.wrap() |> Enum.map(&to_string/1)}
      end)

  defp wanted(_every_call), do: nil

  @doc """
  What only a person does on `site_id`, as the hub card says it: the line of every `:person` rule
  the Ash actions of Automation and of the hub's tools declare (`MishkaAutomation.Hub.AgentRules`),
  then of the site's rules (`of/1`), each once. No query.
  """
  @spec person_lines(String.t() | nil) :: [String.t()]
  def person_lines(site_id) do
    resources =
      Enum.uniq(
        Ash.Domain.Info.resources(MishkaAutomation) ++
          Enum.map(MishkaAutomation.Hub.Catalog.tools(), & &1.resource)
      )

    declared =
      for {_resource, %{cap: :person, line: line}} <- AgentRules.Info.declared(resources),
          is_binary(line),
          do: line

    kept = for %Rule{cap: :person, line: line} <- of(site_id).rules, is_binary(line), do: line
    Enum.uniq(declared ++ kept)
  end

  ## Kept rules

  @doc """
  Adds the rule `attrs` (`MishkaAutomation.Hub.Rule`'s fields) for `site_id`, or for every site
  (nil, a master: the master lock), as `actor`, through `MishkaAutomation.ToolChange :rule`: one
  line of the activity log and one message on the site's topic. `{:ok, rule}` with its `id` and
  source (`:site` or `:master`), or `{:error, error}`.

      Hub.Rules.add(admin, site.id, %{tool: "runs.start", cap: :never})
      #=> {:ok, %Hub.Rule{source: :site}}
  """
  @spec add(map(), String.t() | nil, map()) :: {:ok, Rule.t()} | {:error, term()}
  def add(actor, site_id, attrs) when is_map(attrs) do
    {reason, attrs} = Map.pop(attrs, :reason)

    ToolChange
    |> Ash.Changeset.for_create(:rule, %{kind: :rule_added, rule: attrs, reason: reason},
      actor: actor,
      tenant: site_id
    )
    |> Ash.create()
    |> case do
      {:ok, line} -> {:ok, line.__metadata__.rule}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Takes the kept rule `id` away from `site_id`'s own list (nil: All sites', a master), as
  `actor`, with `reason`, which taking a rule away needs: `:ok` or `{:error, error}`. A site's
  person cannot take away All sites' rule: the site's list does not keep it.
  """
  @spec remove(map(), String.t() | nil, String.t(), String.t() | nil) :: :ok | {:error, term()}
  def remove(actor, site_id, id, reason) do
    ToolChange
    |> Ash.Changeset.for_create(:rule, %{kind: :rule_removed, rule_id: id, reason: reason},
      actor: actor,
      tenant: site_id
    )
    |> Ash.create()
    |> case do
      {:ok, _line} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Changes what the kept rule `id` of `site_id`'s own list does (`cap`) and its `line`, as
  `actor`; a change that loosens it needs `reason`: `:ok` or `{:error, error}`.
  """
  @spec change(map(), String.t() | nil, String.t(), map()) :: :ok | {:error, term()}
  def change(actor, site_id, id, %{} = attrs) do
    ToolChange
    |> Ash.Changeset.for_create(
      :rule,
      %{
        kind: :rule_changed,
        rule_id: id,
        cap: attrs[:cap],
        line: attrs[:line],
        reason: attrs[:reason]
      },
      actor: actor,
      tenant: site_id
    )
    |> Ash.create()
    |> case do
      {:ok, _line} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Deletes the archived rule `id` of `site_id`'s own list (nil: All sites', a master)
  permanently, as `actor`: `:ok` or `{:error, error}`. A live rule is archived first
  (`remove/4`); a site's person reaches only their own site's.
  """
  @spec permanent_destroy(map(), String.t() | nil, String.t()) :: :ok | {:error, term()}
  def permanent_destroy(actor, site_id, id) do
    ToolChange
    |> Ash.Changeset.for_create(:rule, %{kind: :rule_deleted, rule_id: id},
      actor: actor,
      tenant: site_id
    )
    |> Ash.create()
    |> case do
      {:ok, _line} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  @doc "Puts the rule `id` taken away from `site_id`'s own list back, as `actor`: `:ok` or `{:error, error}`."
  @spec restore(map(), String.t() | nil, String.t()) :: :ok | {:error, term()}
  def restore(actor, site_id, id) do
    ToolChange
    |> Ash.Changeset.for_create(:rule, %{kind: :rule_restored, rule_id: id},
      actor: actor,
      tenant: site_id
    )
    |> Ash.create()
    |> case do
      {:ok, _line} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  ## Live

  @doc """
  Tells the open pages of `site_id` (every site's for nil) and a master's on All sites that its rules
  changed: `{:hub_rules, site_id, source}` on `MishkaAutomation.Topics.hub_rules/1`.
  """
  @spec told(String.t() | nil, atom()) :: :ok
  def told(site_id, source) do
    for topic <- told_on(site_id) do
      Phoenix.PubSub.broadcast(MishkaCmsCore.PubSub, topic, {:hub_rules, site_id, source})
    end

    :ok
  end

  defp told_on(nil), do: Enum.take(Topics.hub_rules(nil), 1)

  defp told_on(site_id),
    do: Enum.take(Topics.hub_rules(site_id), 1) ++ Enum.drop(Topics.hub_rules(nil), 1)

  @doc """
  Subscribes the calling process to what changes the rules of `site_id`: its own topic and All
  sites' (`MishkaAutomation.Topics.hub_rules/1`), and the installer's broadcast of its plugins,
  so a `"hub:rules"` plugin started or stopped is heard too (`changed?/1`).
  """
  @spec follow(String.t() | nil) :: :ok
  def follow(site_id) do
    for topic <- Topics.hub_rules(site_id),
        do: :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

    MishkaInstaller.subscribe("event")
  end

  @doc """
  Whether `message` says the rules changed: a rule kept for a site, an MCP or a key, or a plugin
  of `"hub:rules"` started or stopped (the installer rebuilt the event).
  """
  @spec changed?(term()) :: boolean()
  def changed?({:hub_rules, _site_id, _source}), do: true
  def changed?(%{channel: "event", status: :purge_create, data: "hub:rules"}), do: true
  def changed?(_message), do: false
end
