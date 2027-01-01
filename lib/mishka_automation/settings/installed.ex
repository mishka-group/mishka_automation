# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Installed do
  @moduledoc """
  The plugins Automation is built from, as the Settings page's Plugins part (#31) and a plugin's
  page (#74) list them: Automation's own, the engine (`mishka_automation`) and its Autonomy
  levels (`MishkaAutomation.Workflow.Trust.plugin/0`, whose settings the engine reads), always on,
  and Budget (`budget/0`), Coding agents (`MishkaAutomation.Coding`) and each chat platform that
  ships with it (Telegram, Slack, Discord), which a site may switch off; then every package that
  registers a hook on one of Automation's mishka_installer events
  (`automation:…`), read from the installer's own registry (`MishkaInstaller.Event.Event.get/0`),
  grouped by the package (`extension`) that holds each hook. Nothing is copied or cached: a
  package installed or removed shows at once, and a plugin that is not installed is not listed.

  ## Who uses a plugin

  A plugin's step types and trigger types are its modules of those kinds and the ones keyed with
  its package's name and a dot. `used_by/3` reads the workflows that hold any of them, a page at a
  time (`MishkaAutomation.Workflow`'s `:holding_plugin`); the engine and a plugin whose hooks run
  on every run are used by every workflow. A package that is gone while workflows still name its
  step types is `missing/2`'s, shown as not installed.

  ## Its own settings

  An installed plugin's `settings` are the fields it declares on `"automation:plugin:settings"`
  (`MishkaAutomation.Settings.PluginSettings`), read once for the whole list; its page shows and
  saves them per site.

  ## On and off for a site

  A site switches an installed plugin off under `automation.plugins.off` (`%{package => true}`,
  a master on All sites every site's default, through `MishkaAutomation.Settings.Store`). Its
  hooks are then skipped on that site's runs, before a run starts, around every step and before
  each tool call of an agent step (`MishkaAutomation.Settings.Pipeline.chain/2`); the installer
  keeps running them for the other sites. A plugin the installer itself stopped or holds
  (`:stopped`, `:held`) is off everywhere, and only the installer turns it on again
  (`installer_off?`).

  Switching one off that workflows use needs a reason (`needs_reason?/2`), kept with who gave it
  and when under `automation.plugins.off.why` (`%{package => why}`) for the others to read
  (`why/3`).

  Budget off, the site's model calls and starts are held by no budget and no provider's cap
  (`budget_on?/1`, read by the budget gate itself: the other plugins of
  `"automation:ai:before_call"` keep running, since a master may rely on one). What each call cost
  is still kept, and the runs that waited for room in a budget go on at once
  (`MishkaAutomation.Resources.Actions.ReleaseBudgetHeld`).

  ## Telemetry

  A switch is saved through `MishkaAutomation.Settings.Store` (`Store.saved_event/0`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Channels.{Discord, Slack, Telegram}
  alias MishkaAutomation.{Coding, Events, Plugins, StepFamily}
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Resources.Actions.ReleaseBudgetHeld
  alias MishkaAutomation.Settings.{PluginSettings, Store, Why}
  alias MishkaAutomation.Workflow.Trust
  alias MishkaCmsCore.Install.Extensions

  @off "automation.plugins.off"
  @why "automation.plugins.off.why"
  @core "mishka_automation"
  @budget "mishka_automation_budget"
  @coding Coding.plugin()
  # The chat platforms that ship with Automation, each with the step type it brings.
  @chats [
    {Telegram, Telegram.SendStep},
    {Slack, Slack.SendStep},
    {Discord, Discord.SendStep}
  ]
  @runs_on [
    "automation:step:before_run",
    "automation:step:after_run",
    "automation:step:on_error",
    "automation:run:before_start"
  ]

  @typedoc "One plugin, as the pages draw it: its `id` (package), `title` (a short name: Blog for `mishka_blog`), `about` (what an installed package says of itself), `off_text` and `off_ask` (what a page says when it is off, and asks before that, when not the usual words), `adds`, `events`, `gives`, `settings`, `hooks`, `needs_family` (a line for each of its step types naming a family no plugin registers) and the rest."
  @type plugin :: map()

  @doc "The settings key the switches of a site are kept under."
  @spec off_key() :: String.t()
  def off_key, do: @off

  @doc "The package of the engine: `\"mishka_automation\"`."
  @spec core() :: String.t()
  def core, do: @core

  @doc "The id of Budget, Automation's own plugin a site may switch off."
  @spec budget() :: String.t()
  def budget, do: @budget

  @doc "Whether the budgets and the providers' caps of `site_id` hold its model calls. From memory, no query."
  @spec budget_on?(String.t() | nil) :: boolean()
  def budget_on?(site_id), do: Map.get(Store.map(@off, site_id), @budget) != true

  @doc """
  Every plugin: Automation's own, then the installed ones (by package name). One read of the
  installer's registry; a plugin that adds step types, a chat platform among them, counts the workflows
  that use them (one count each).
  """
  @spec list(String.t() | nil) :: [plugin()]
  def list(site_id),
    do:
      [engine(), levels(), budgets(site_id), coding()] ++
        chats(site_id) ++ installed(site_id, nil)

  @doc """
  The plugin `id` (its package name), or nil: one of Automation's own or an installed package. It
  reads only that plugin (one count when it adds step or trigger types).
  """
  @spec fetch(String.t(), String.t() | nil) :: plugin() | nil
  def fetch(id, site_id) do
    case {id, Trust.plugin()} do
      {@core, _levels} -> engine()
      {levels, levels} -> levels()
      {@budget, _levels} -> budgets(site_id)
      {@coding, _levels} -> coding()
      _another -> of_a_chat(id, site_id) || List.first(installed(site_id, id))
    end
  end

  defp of_a_chat(id, site_id) do
    case Enum.find(@chats, fn {platform, _step} -> platform.plugin() == id end) do
      nil -> nil
      chat -> chat(chat, site_id)
    end
  end

  @doc """
  A package that is not installed, while the workflows of `site_id` (every site's for nil) still
  name step types of it (their key starts with `id` and a dot): `missing?: true`, used by the
  workflows that name it, and what it would bring, the step types they name. Nil when nothing
  names it or `id` cannot be a package name. One query.
  """
  @spec missing(String.t(), String.t() | nil) :: plugin() | nil
  def missing(id, site_id) when is_binary(id) do
    case Regex.match?(~r/^[a-z][a-z0-9_]{0,63}$/, id) do
      true -> named(id, site_id)
      false -> nil
    end
  end

  defp named(id, site_id) do
    prefix = id <> "."

    held =
      MishkaAutomation.Workflow
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
      |> on_site(site_id)
      |> Ash.Query.filter(
        state != :archived and listed and
          fragment(
            "EXISTS (SELECT 1 FROM unnest(?) AS k(v) WHERE starts_with(k.v, ?))",
            step_types,
            ^prefix
          )
      )
      |> Ash.Query.select([:step_types])
      |> Ash.Query.unset([:load])
      |> Ash.read!(authorize?: false, page: false)

    keys =
      held
      |> Enum.flat_map(& &1.step_types)
      |> Enum.filter(&String.starts_with?(&1, prefix))
      |> Enum.uniq()
      |> Enum.sort()

    case keys do
      [] -> nil
      keys -> not_installed(id, keys, length(held))
    end
  end

  defp on_site(query, nil), do: query
  defp on_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp not_installed(id, keys, count) do
    %{
      id: id,
      title: Extensions.humanise(id),
      adds:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 step type its workflows name}}\n* {{{$count} step types its workflows name}}",
          count: length(keys)
        ),
      events: [],
      icon: "plug",
      tone: :n,
      used: count,
      core?: false,
      page: :settings,
      gives: [{gettext("Step types"), Enum.join(keys, ", ")}],
      settings: [],
      missing?: true,
      installer_off?: false,
      version: nil,
      hooks: [],
      step_types: keys,
      trigger_types: []
    }
  end

  @doc """
  The workflows that use `plugin` on `site_id` (every site's for nil, each with its `site`), a
  page at a time, newest change first: those that hold one of its step or trigger types, or every
  one when its hooks run on every run. Each comes with `plugin_step_count` and
  `plugin_trigger_count`, its `step_count`, `shown_state` and `project_name` (and `site_name`
  for every site). `q` keeps the ones whose name holds every word of it; `page` is the page (from
  1), `per` its size. Two queries: the page and its count.
  """
  @spec used_by(plugin(), String.t() | nil, keyword()) ::
          {:ok, %{workflows: [struct()], count: non_neg_integer()}} | {:error, term()}
  def used_by(plugin, site_id, opts \\ []) do
    per = Keyword.get(opts, :per, 20)
    page = max(Keyword.get(opts, :page, 1), 1)

    plugin.step_types
    |> holding(plugin.trigger_types, plugin.used == :all, site_id)
    |> search(Keyword.get(opts, :q))
    |> Ash.Query.load(
      plugin_step_count: %{types: plugin.step_types},
      plugin_trigger_count: %{types: plugin.trigger_types}
    )
    |> Ash.Query.load([:step_count, :shown_state, :project_name])
    |> with_site(site_id)
    |> Ash.read(
      tenant: site_id,
      authorize?: false,
      page: [limit: per, offset: (page - 1) * per, count: true]
    )
    |> case do
      {:ok, found} -> {:ok, %{workflows: found.results, count: found.count || 0}}
      {:error, error} -> {:error, error}
    end
  end

  @doc "How many workflows `site_id` keeps (every site's for nil), archived ones left out: the ones a plugin used by every workflow counts."
  @spec workflow_count(String.t() | nil) :: non_neg_integer()
  def workflow_count(site_id),
    do: [] |> holding([], true, site_id) |> Ash.count!(tenant: site_id, authorize?: false)

  defp holding(step_types, trigger_types, every?, site_id) do
    Ash.Query.for_read(
      MishkaAutomation.Workflow,
      :holding_plugin,
      %{step_types: step_types, trigger_types: trigger_types, every: every?},
      tenant: site_id,
      authorize?: false
    )
  end

  defp search(query, text) when is_binary(text) do
    text
    |> String.split()
    |> Enum.take(8)
    |> Enum.reduce(query, fn word, query ->
      like = "%" <> Value.escape_like(word) <> "%"
      Ash.Query.filter(query, ilike(name, ^like))
    end)
  end

  defp search(query, _text), do: query

  defp with_site(query, nil), do: Ash.Query.load(query, :site_name)
  defp with_site(query, _site_id), do: query

  @doc "Whether `plugin` is on for `site_id`: Automation's own always; the installer's stop wins; one not installed never."
  @spec on?(plugin(), String.t() | nil) :: boolean()
  def on?(%{core?: true}, _site_id), do: true
  def on?(%{missing?: true}, _site_id), do: false
  def on?(%{installer_off?: true}, _site_id), do: false

  def on?(plugin, site_id) do
    case Map.get(Store.map(@off, site_id), plugin.id) do
      off when is_boolean(off) -> not off
      _unset -> true
    end
  end

  @doc """
  The packages switched off on `site_id`, as atoms of their applications: what
  `MishkaAutomation.Settings.Pipeline.chain/2` skips. Read from memory, no query.
  """
  @spec off(String.t() | nil) :: MapSet.t()
  def off(site_id) do
    for {id, true} <- Store.map(@off, site_id), into: MapSet.new(), do: id
  end

  @doc "The short name of the plugin `id`, as its page has it. No query."
  @spec title(String.t()) :: String.t()
  def title(@coding), do: gettext("Coding agents")

  def title(id) do
    case Trust.plugin() do
      ^id -> gettext("Autonomy levels")
      _installed -> Extensions.humanise(id)
    end
  end

  @doc "Whether switching `plugin` off on `site_id` needs a reason: a workflow uses it. One count for a plugin every workflow uses."
  @spec needs_reason?(plugin(), String.t() | nil) :: boolean()
  def needs_reason?(%{used: :all}, site_id), do: workflow_count(site_id) > 0
  def needs_reason?(%{used: count}, _site_id), do: count > 0

  @doc """
  Who switched `plugin` off for `site_id`, when and why, named as `reader` may read them
  (`t:MishkaAutomation.Settings.Why.t/0`), or nil while it is on or the installer holds it. One
  query, only while it is off.
  """
  @spec why(plugin(), String.t() | nil, map() | nil) :: Why.t() | nil
  def why(plugin, site_id, reader) do
    case Map.get(Store.map(@off, site_id), plugin.id) do
      true -> @why |> Store.map(site_id) |> Map.get(plugin.id) |> Why.named(reader)
      _on -> nil
    end
  end

  @doc """
  Switches the plugin `id` on or off for `site_id`, as `actor`; Automation's own are always on.
  Off with no `reason` while a workflow uses it is `{:error, :reason}`.
  """
  @spec set(map(), String.t() | nil, String.t(), boolean(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  def set(actor, site_id, id, on?, reason \\ nil) do
    case fetch(id, site_id) do
      %{core?: false, installer_off?: false} = plugin ->
        with :ok <- reasoned(plugin, site_id, on?, reason),
             :ok <- explained(actor, site_id, id, on?, reason) do
          actor
          |> Store.put(site_id, @off, Map.put(Store.map(@off, site_id), id, not on?))
          |> switched(id, on?)
        end

      _engine_stopped_or_unknown ->
        {:error, :refused}
    end
  end

  defp reasoned(_plugin, _site_id, true, _reason), do: :ok

  defp reasoned(plugin, site_id, false, reason) do
    case Why.words(reason) == nil and needs_reason?(plugin, site_id) do
      true -> {:error, :reason}
      false -> :ok
    end
  end

  # Before the switch, so who hears of the switch reads its words.
  defp explained(_actor, _site_id, _id, true, _reason), do: :ok

  defp explained(actor, site_id, id, false, reason) do
    whys = @why |> Store.map(site_id) |> Map.put(id, Why.of(actor, reason))
    with {:ok, _whys} <- Store.put(actor, site_id, @why, whys), do: :ok
  end

  defp switched({:ok, _switches} = saved, @budget, false) do
    :ok = ReleaseBudgetHeld.soon()
    saved
  end

  defp switched(result, _id, _on?), do: result

  ## Automation's own

  defp engine do
    own(@core, gettext("The engine"),
      adds: gettext("Workflows, runs, decisions, the core step types and triggers"),
      icon: "flow",
      tone: :l,
      gives: [
        {gettext("Step types"), labels(:step_types)},
        {gettext("Triggers"), labels(:trigger_types)},
        {gettext("Events it offers"), Enum.map_join(Plugins.kinds(), ", ", &Plugins.event/1)},
        {gettext("Admin pages"),
         gettext("Overview, Workflows, Runs, Decisions, Templates, Settings")}
      ],
      settings: []
    )
  end

  defp levels do
    own(Trust.plugin(), gettext("Autonomy levels"),
      adds: gettext("Gates, the ledger and the blocklist"),
      events: [Events.step_before_run()],
      icon: "shield",
      tone: :r,
      gives: [
        {gettext("Hooks"),
         gettext("Level gate: may it run alone? (before), run by the engine of Automation")},
        {gettext("Other"),
         gettext("The ledger of every outside action, the list of actions that are never allowed")}
      ],
      settings: Trust.settings()
    )
  end

  defp budgets(site_id) do
    @budget
    |> own(gettext("Budget"),
      adds: gettext("Budgets, and the caps of the model providers"),
      events: [Events.ai_before_call(), Events.run_before_start()],
      icon: "coin",
      tone: :a,
      gives: [
        {gettext("Hooks"),
         gettext(
           "Before a model call: is money left for it? Before a run starts: is its budget spent?"
         )}
      ],
      settings: []
    )
    |> Map.merge(budgets_off(site_id))
    |> Map.put(:core?, false)
  end

  # Switched for every site at once by a master on All sites.
  defp budgets_off(nil),
    do: %{
      off_text: gettext("Off: no site's calls are held by its budgets."),
      off_ask:
        gettext(
          "No budget and no provider's cap holds any site's model calls while it is off. What each call costs is still counted."
        )
    }

  defp budgets_off(_site_id),
    do: %{
      off_text: gettext("Off: this site's calls are not held by its budgets."),
      off_ask:
        gettext(
          "No budget and no provider's cap holds this site's model calls while it is off. What each call costs is still counted."
        )
    }

  defp coding do
    @coding
    |> own(title(@coding),
      adds: gettext("Claude Code, Codex and OpenCode take work from this site"),
      icon: "git",
      tone: :n,
      page: :agents,
      gives: [
        {gettext("Step types"), "agent.session"},
        {gettext("Coding agents"), labels(:coding_agents)},
        {gettext("Sandboxes"), labels(:coding_boxes)},
        {gettext("Checks of the work"), labels(:coding_checks)},
        {gettext("Code hosts"), labels(:coding_hosts)},
        {gettext("Admin pages"), gettext("Coding agents, One task, One machine")}
      ],
      settings: PluginSettings.fields(@coding)
    )
    |> Map.merge(%{
      core?: false,
      off_text: gettext("Off: no coding agent takes work from here."),
      off_ask:
        gettext(
          "No machine is paired and no agent claims a task while it is off. What is there stays."
        )
    })
  end

  defp chats(site_id), do: Enum.map(@chats, &chat(&1, site_id))

  defp chat({platform, step}, site_id) do
    %{label: name, plugin: plugin} = platform.info()
    step_types = [Plugins.key(step)]

    plugin
    |> own(name,
      adds:
        gettext("Your bot in {$name}: its rooms, its private chats and its buttons", name: name),
      events: [Events.channel_platforms(), Plugins.event(:step_types)],
      icon: "chat",
      tone: :b,
      page: :channels,
      gives: [
        {gettext("Step types"), Enum.join(step_types, ", ")},
        {gettext("Chat platforms"), name}
      ],
      settings: []
    )
    |> Map.merge(%{
      core?: false,
      step_types: step_types,
      used: used([], step_types, [], site_id),
      off_text:
        gettext("Off: nothing is heard from {$name} and nothing is sent there.", name: name),
      off_ask:
        gettext(
          "Nothing is heard from {$name} and nothing is sent there while it is off. Messages wait. A workflow with a step of {$name} shows \"missing step type\" and cannot be published until it is back on. The accounts stay.",
          name: name
        )
    })
  end

  defp own(id, title, opts) do
    %{
      id: id,
      title: title,
      adds: Keyword.fetch!(opts, :adds),
      events: Keyword.get(opts, :events, []),
      icon: Keyword.fetch!(opts, :icon),
      tone: Keyword.fetch!(opts, :tone),
      used: :all,
      core?: true,
      page: Keyword.get(opts, :page, :workflows),
      gives: Keyword.fetch!(opts, :gives),
      settings: Keyword.fetch!(opts, :settings),
      installer_off?: false,
      version: version(:mishka_automation),
      hooks: [],
      step_types: [],
      trigger_types: [],
      needs_family: []
    }
  end

  defp labels(kind), do: Enum.map_join(Plugins.core(kind), ", ", & &1.info().label)

  ## What the installer holds

  defp installed(site_id, only) do
    declared = PluginSettings.declared()

    MishkaInstaller.Event.Event.get()
    |> Enum.filter(&(automation_event?(&1.event) and only?(&1.extension, only)))
    |> Enum.reject(&(&1.extension == :mishka_automation))
    |> Enum.group_by(& &1.extension)
    |> Enum.sort_by(fn {app, _hooks} -> app end)
    |> Enum.map(fn {app, hooks} -> plugin(app, hooks, site_id, declared) end)
  end

  defp automation_event?("automation:" <> _rest), do: true
  defp automation_event?(_event), do: false

  defp only?(_app, nil), do: true
  defp only?(app, id), do: to_string(app) == id

  defp plugin(app, hooks, site_id, declared) do
    hooks = Enum.sort_by(hooks, &{&1.event, &1.priority})
    events = hooks |> Enum.map(& &1.event) |> Enum.uniq()
    step_types = keys(:step_types, app)
    trigger_types = keys(:trigger_types, app)

    %{
      id: to_string(app),
      title: title(to_string(app)),
      about: about(app),
      adds: adds(hooks, step_types, trigger_types),
      events: events,
      icon: "plug",
      tone: :b,
      used: used(events, step_types, trigger_types, site_id),
      core?: false,
      page: (Events.channels() in events && :channels) || :settings,
      gives: gives(hooks, step_types, trigger_types),
      settings: Map.get(declared, to_string(app), []),
      installer_off?: Enum.all?(hooks, &(&1.status in [:stopped, :held])),
      version: version(app),
      step_types: step_types,
      trigger_types: trigger_types,
      needs_family: needs_family(app),
      hooks:
        Enum.map(hooks, fn hook ->
          %{
            module: hook.name,
            event: hook.event,
            priority: hook.priority,
            status: hook.status,
            name: hook_name(hook.name)
          }
        end)
    }
  end

  # What the package says of itself, under its short name.
  defp about(app) do
    case Application.spec(app, :description) do
      [_ | _] = description -> description |> to_string() |> String.trim()
      _none -> nil
    end
  end

  defp version(app) do
    case Application.spec(app, :vsn) do
      nil -> nil
      vsn -> to_string(vsn)
    end
  end

  @doc "A hook module's name as a page shows it: its last part in words (`QuietHours` is \"Quiet hours\")."
  @spec hook_name(module()) :: String.t()
  def hook_name(module) do
    module
    |> Module.split()
    |> List.last()
    |> Macro.underscore()
    |> String.replace("_", " ")
    |> String.capitalize()
  end

  # The keys of `kind` a package adds: its modules (their application is the package) and the
  # ones keyed with its name and a dot, as `MishkaAutomation.Plugins` asks an extension to key them.
  defp keys(kind, app), do: kind |> modules(app) |> Enum.map(&Plugins.key/1) |> Enum.uniq()

  defp modules(kind, app) do
    prefix = to_string(app) <> "."

    for module <- Plugins.all(kind),
        Application.get_application(module) == app or
          String.starts_with?(Plugins.key(module), prefix),
        do: module
  end

  # A line for each step type of the package that names a family no plugin registers
  # (`MishkaAutomation.StepFamily.unregistered/2`).
  defp needs_family(app) do
    families = Plugins.all(:step_families)

    for module <- modules(:step_types, app),
        family = StepFamily.unregistered(module.info(), families),
        do:
          gettext(
            "The step type {$step} names the family {$family}, which no plugin registers on {$event}. Add the family and its hook to this plugin.",
            step: Plugins.key(module),
            family: family,
            event: Plugins.event(:step_families)
          )
  end

  # A hook around runs or steps touches every workflow; step and trigger types, the workflows
  # that hold one (`:holding_plugin`, as its Used by lists them).
  defp used(events, step_types, trigger_types, site_id) do
    cond do
      Enum.any?(events, &(&1 in @runs_on)) ->
        :all

      step_types == [] and trigger_types == [] ->
        0

      true ->
        step_types
        |> holding(trigger_types, false, site_id)
        |> Ash.count!(tenant: site_id, authorize?: false)
    end
  end

  defp adds(hooks, step_types, trigger_types) do
    [
      step_types != [] &&
        gettext(
          ".input {$count :number}\n.match $count\none {{1 step type}}\n* {{{$count} step types}}",
          count: length(step_types)
        ),
      trigger_types != [] &&
        gettext(
          ".input {$count :number}\n.match $count\none {{1 trigger}}\n* {{{$count} triggers}}",
          count: length(trigger_types)
        ),
      hooks != [] &&
        gettext(".input {$count :number}\n.match $count\none {{1 hook}}\n* {{{$count} hooks}}",
          count: length(hooks)
        )
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(", ")
  end

  defp gives(hooks, step_types, trigger_types) do
    [
      step_types != [] && {gettext("Step types"), Enum.join(step_types, ", ")},
      trigger_types != [] && {gettext("Triggers"), Enum.join(trigger_types, ", ")},
      hooks != [] &&
        {gettext("Hooks"), Enum.map_join(hooks, ", ", &"#{hook_name(&1.name)} (#{&1.event})")}
    ]
    |> Enum.filter(&is_tuple/1)
  end
end
