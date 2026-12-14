# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubRuleChanged do
  @moduledoc """
  The change of `MishkaAutomation.ToolChange :rule` (#193): adds a hub rule to the site's list
  (or All sites' for a master, the master lock), changes what one does, takes one away or puts
  one taken away back, as rows of `MishkaAutomation.HubRule`, in the line's own transaction, so
  both are kept or neither.

    * A site's person changes only their own site's list; only a master writes All sites'.
    * A rule must build (`MishkaAutomation.Hub.Rule`; `:alone` is no rule) and cover at least one
      tool the site has (`MishkaAutomation.Hub.Catalog.site_known/1`), so every line on the card
      is a block the door holds. A rule kept for a person with no sentence takes its one tool's
      summary.
    * Taking a rule away loosens, so it needs a reason, and names a rule this very list keeps: a
      site's person cannot take away All sites' rule (it is not in the site's list). Changing a
      rule (`:rule_changed`, its cap and its line; its tool stays) names one the same way and
      needs a reason when it loosens (from Never to anything, or to Asks first from Read only
      or Only a person). Restoring one archived (`:rule_restored`) tightens, so it needs none,
      and deleting an archived one permanently (`:rule_deleted`) changes no verdict, so it needs
      none either: the rule must be archived first.

  The line it keeps carries the rule in its metadata (`line.__metadata__.rule`). After the commit
  it forgets the scope's rules in memory (`MishkaAutomation.Hub.Rules.Kept.forget/1`), tells the
  rows' table (`Ash.Notifier.PubSub` notifications of `MishkaAutomation.HubRule`), the site's open pages
  (`{:hub_rules, site_id, source}` on `MishkaAutomation.Topics.hub_rules/1`) and the activity log.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :rule, :changed]` (`changed_event/0`) after a rule was
      added or taken away, with the metadata `:site_id`, `:scope` (`:all_sites` or `:site`),
      `:kind` (`:rule_added`, `:rule_changed`, `:rule_removed`, `:rule_restored`,
      `:rule_deleted`), `:cap` and
      `:actor_id`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Expr
  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Hub.{Catalog, Rule, Rules}
  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.HubRule
  alias MishkaCmsCore.Activity.Behaviours.UnionSource

  @changed [:mishka_cms, :automation_hub, :rule, :changed]
  @most 20

  @doc "The telemetry event of a rule added or taken away, see the moduledoc."
  @spec changed_event() :: [atom()]
  def changed_event, do: @changed

  @impl true
  def change(changeset, _opts, context) do
    site_id = changeset.to_tenant

    case own_site?(context.actor, site_id) do
      true ->
        changeset
        |> Changeset.get_attribute(:kind)
        |> changed(changeset, site_id, context.actor)

      false ->
        Changeset.add_error(changeset,
          field: :rule,
          message: gettext("You may change the rules only on your own site.")
        )
    end
  end

  defp own_site?(%{site_id: site_id}, tenant) when is_binary(site_id), do: site_id == tenant
  defp own_site?(_master_or_system, _tenant), do: true

  defp changed(:rule_added, changeset, site_id, actor) do
    with {:ok, maps} <- asked(changeset),
         {:ok, rules} <- built(maps, site_id) do
      [first | _rest] = rules

      changeset
      |> Changeset.force_change_attributes(%{
        tool: rules |> Enum.map_join(", ", & &1.tool) |> String.slice(0, 200),
        to: Atom.to_string(first.cap)
      })
      |> Changeset.before_action(&write(&1, fn -> keep(rules, site_id, actor) end))
      |> Changeset.after_transaction(&committed(&1, &2, actor, rules))
    else
      {:error, {field, message}} ->
        Changeset.add_error(changeset, field: field, message: message)

      {:error, message} when is_binary(message) ->
        Changeset.add_error(changeset, field: :rule, message: message)

      {:error, _reason} ->
        Changeset.add_error(changeset,
          field: :rule,
          message: gettext("A rule names a tool, a prefix or every tool, and what it does.")
        )
    end
  end

  defp changed(:rule_removed, changeset, site_id, actor) do
    reason = changeset |> Changeset.get_attribute(:reason) |> blank()
    id = Changeset.get_argument(changeset, :rule_id)

    case {reason, is_binary(id) && Kept.find(site_id, id, source(site_id))} do
      {nil, _found} ->
        Changeset.add_error(changeset,
          field: :reason,
          message: gettext("Say why: taking a rule away gives agents more freedom.")
        )

      {_reason, {:ok, rule}} ->
        changeset
        |> Changeset.force_change_attributes(%{tool: rule.tool, from: Atom.to_string(rule.cap)})
        |> Changeset.before_action(&write(&1, fn -> take_away(site_id, id) end))
        |> Changeset.after_transaction(&committed(&1, &2, actor, rule))

      {_reason, _none} ->
        no_rule(changeset)
    end
  end

  defp changed(:rule_changed, changeset, site_id, actor) do
    id = Changeset.get_argument(changeset, :rule_id)
    reason = changeset |> Changeset.get_attribute(:reason) |> blank()

    with {:ok, rule} <- (is_binary(id) && Kept.find(site_id, id, source(site_id))) || :error,
         {:ok, new} <- rewritten(rule, changeset, site_id),
         :ok <- why_needed(rule.cap, new.cap, reason) do
      changeset
      |> Changeset.force_change_attributes(%{
        tool: rule.tool,
        from: Atom.to_string(rule.cap),
        to: Atom.to_string(new.cap)
      })
      |> Changeset.before_action(&write(&1, fn -> rewrite(site_id, new) end))
      |> Changeset.after_transaction(&committed(&1, &2, actor, new))
    else
      :error -> no_rule(changeset)
      {:error, {field, message}} -> Changeset.add_error(changeset, field: field, message: message)
      {:error, message} -> Changeset.add_error(changeset, field: :rule, message: message)
    end
  end

  defp changed(:rule_restored, changeset, site_id, actor) do
    id = Changeset.get_argument(changeset, :rule_id)

    case is_binary(id) && taken_away(site_id, id) do
      {:ok, row, rule} ->
        changeset
        |> Changeset.force_change_attributes(%{tool: rule.tool, to: Atom.to_string(rule.cap)})
        |> Changeset.before_action(&write(&1, fn -> put_back(row) end))
        |> Changeset.after_transaction(&committed(&1, &2, actor, rule))

      _none ->
        no_rule(changeset)
    end
  end

  defp changed(:rule_deleted, changeset, site_id, actor) do
    id = Changeset.get_argument(changeset, :rule_id)

    case is_binary(id) && taken_away(site_id, id) do
      {:ok, row, rule} ->
        changeset
        |> Changeset.force_change_attributes(%{tool: rule.tool, from: Atom.to_string(rule.cap)})
        |> Changeset.before_action(&write(&1, fn -> forget(row) end))
        |> Changeset.after_transaction(&committed(&1, &2, actor, rule))

      _none ->
        no_rule(changeset)
    end
  end

  defp changed(_kind, changeset, _site_id, _actor), do: changeset

  defp no_rule(changeset),
    do:
      Changeset.add_error(changeset,
        field: :rule_id,
        message: gettext("This list keeps no rule of that id.")
      )

  # An edit keeps the rule's id, tool and scope; it changes what it does and its line, checked as
  # a new rule is.
  defp rewritten(rule, changeset, site_id) do
    cap = Changeset.get_argument(changeset, :cap) || rule.cap
    line = changeset |> Changeset.get_argument(:line) |> blank()

    rule
    |> Rule.kept()
    |> Map.merge(%{"cap" => Atom.to_string(cap), "line" => line})
    |> Rules.built(rule.source)
    |> case do
      {:ok, new} ->
        covering(new, site_id)

      {:error, _invalid_or_allows} ->
        {:error, gettext("A rule names a tool, a prefix or every tool, and what it does.")}
    end
  end

  @strictness %{never: 3, person: 2, read_only: 1, ask: 0}

  # A change that loosens a rule gives agents more freedom, so it says why, as taking one away does.
  defp why_needed(from, to, reason) do
    case {Map.fetch!(@strictness, to) < Map.fetch!(@strictness, from), reason} do
      {true, nil} ->
        {:error, {:reason, gettext("Say why: this change gives agents more freedom.")}}

      _tightens_or_said ->
        :ok
    end
  end

  # The rule handed whole (`MishkaAutomation.Hub.Rules.add/3`), or the form's: the tools picked
  # (or every tool), what they do and the line, one rule a tool.
  defp asked(changeset) do
    case Changeset.get_argument(changeset, :rule) do
      %{} = rule ->
        {:ok, [rule]}

      _form ->
        picked(%{
          tools: Changeset.get_argument(changeset, :tools),
          every: Changeset.get_argument(changeset, :every),
          cap: Changeset.get_argument(changeset, :cap),
          line: Changeset.get_argument(changeset, :line)
        })
    end
  end

  @doc """
  The rules a form asks for, built and checked as this change checks the site's: `args` holds
  `tools` (the names picked, up to 20), `every` (every tool instead), `cap` and `line`; each rule
  covers a tool of `site_id` and a person's rule says what a person does (one tool lends its
  summary). `source` is the rule's source (`:mcp` or `:key` for a row's Rules tab). Answers
  `{:ok, rules}` or `{:error, {field, message}}`, `{:error, message}`.
  """
  @spec form_rules(map(), String.t() | nil, atom()) ::
          {:ok, [Rule.t()]} | {:error, {atom(), String.t()} | String.t() | term()}
  def form_rules(args, site_id, source) do
    with {:ok, maps} <- picked(args), do: built(maps, site_id, source)
  end

  defp picked(args) do
    cap = args[:cap]
    line = blank(args[:line])

    tools =
      case args[:every] do
        true -> ["*"]
        _picked -> args[:tools] || []
      end

    case {tools, length(tools) > @most} do
      {[], _many} -> {:error, {:tools, gettext("Pick the tools it covers, or every tool.")}}
      {_tools, true} -> {:error, {:tools, gettext("Up to 20 tools at a time.")}}
      {tools, false} -> {:ok, Enum.map(tools, &%{tool: &1, cap: cap, line: line})}
    end
  end

  defp built(maps, site_id, source \\ nil) do
    Enum.reduce_while(maps, {:ok, []}, fn map, {:ok, rules} ->
      map = map |> Map.drop(["id", :id]) |> Map.put(:id, Ecto.UUID.generate())

      with {:ok, rule} <- Rules.built(map, source || source(site_id)),
           {:ok, rule} <- covering(rule, site_id) do
        {:cont, {:ok, rules ++ [rule]}}
      else
        error -> {:halt, error}
      end
    end)
  end

  defp source(nil), do: :master
  defp source(_site_id), do: :site

  # Every rule covers at least one tool the site offers; a person's rule with no sentence takes
  # its one tool's summary.
  defp covering(%Rule{} = rule, site_id) do
    covered = Enum.filter(Catalog.site_known(site_id), &Rule.covers?(rule, &1.name, &1.risk))

    case {covered, rule, held(covered, rule, site_id)} do
      {[], _rule, _held} ->
        {:error, gettext("This rule covers no tool on this site.")}

      {_tools, _rule, %Rule{} = locked} ->
        {:error,
         gettext(
           "{$from} already keeps {$tool} at {$cap}. A rule here that is {$yours} would change nothing: the strictest rule wins.",
           from: Agent.source_text(locked.source),
           tool: (locked.tool == "*" && gettext("every tool")) || locked.tool,
           cap: Agent.cap_text(locked.cap),
           yours: Agent.cap_text(rule.cap)
         )}

      {[tool], %Rule{cap: :person, line: nil}, nil} ->
        {:ok, %{rule | line: tool.summary || tool.name}}

      {_tools, %Rule{cap: :person, line: nil}, nil} ->
        {:error, {:line, gettext("Say what a person does here: it is the line on the card.")}}

      {_tools, rule, nil} ->
        {:ok, rule}
    end
  end

  # A locked rule (an extension's, or All sites' on a site) as strict as `rule` or stricter on
  # every tool `rule` covers: `rule` would change nothing, so it is refused. No query.
  defp held([], _rule, _site_id), do: nil

  defp held(covered, rule, site_id) do
    locked =
      site_id
      |> Rules.of()
      |> Map.fetch!(:rules)
      |> Enum.filter(
        &(&1.source in locked_sources(site_id) and everyone?(&1) and
            Map.fetch!(@strictness, &1.cap) >= Map.fetch!(@strictness, rule.cap))
      )

    holding = fn tool -> Enum.find(locked, &Rule.covers?(&1, tool.name, tool.risk)) end

    case Enum.all?(covered, holding) do
      true -> covered |> hd() |> then(holding)
      false -> nil
    end
  end

  # A locked rule holds for every caller only with no scope beyond its site.
  defp everyone?(%Rule{scope: nil}), do: true

  defp everyone?(%Rule{scope: scope}),
    do:
      is_nil(scope.group) and is_nil(scope.client_id) and is_nil(scope.who) and
        scope.via in [nil, :any]

  defp locked_sources(nil), do: [:plugin]
  defp locked_sources(_site_id), do: [:plugin, :master]

  defp blank(nil), do: nil

  defp blank(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  # The rows are written in the line's transaction by the system: the person's right to change
  # the rules was held by the line's own policy and by `own_site?/2`. Their notifications wait
  # for the commit (`committed/4`).
  defp write(changeset, fun) do
    case fun.() do
      {:ok, notifications} ->
        Changeset.put_context(changeset, :hub_rule_notices, notifications)

      {:error, _error} ->
        Changeset.add_error(changeset,
          field: :rule,
          message: gettext("You may not change the rules here.")
        )
    end
  end

  @row [authorize?: false, return_notifications?: true]

  defp keep(rules, site_id, actor) do
    Enum.reduce_while(rules, {:ok, []}, fn rule, {:ok, notices} ->
      input = %{
        id: rule.id,
        site_id: site_id,
        rule: rule |> Rule.kept() |> Map.delete("id"),
        tool: rule.tool,
        cap: rule.cap,
        line: rule.line,
        made_by_id: actor && Map.get(actor, :id)
      }

      case HubRule |> Changeset.for_create(:keep, input, @row) |> Ash.create() |> noticed() do
        {:ok, more} -> {:cont, {:ok, notices ++ more}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp live_row(site_id, id) do
    HubRule
    |> Ash.Query.for_read(:kept, %{site_id: site_id}, authorize?: false)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one()
  end

  defp take_away(site_id, id) do
    with {:ok, %HubRule{} = row} <- live_row(site_id, id),
         {:ok, notices} <-
           row |> Changeset.for_destroy(:take_away, %{}, @row) |> Ash.destroy() |> noticed() do
      {:ok, notices}
    else
      _missing -> {:error, :missing}
    end
  end

  # Inside the line's transaction Ash may keep the notifications itself and answer without them.
  defp noticed({:ok, _row, notices}) when is_list(notices), do: {:ok, notices}
  defp noticed({:ok, notices}) when is_list(notices), do: {:ok, notices}
  defp noticed({:ok, _row}), do: {:ok, []}
  defp noticed(:ok), do: {:ok, []}
  defp noticed(error), do: error

  defp rewrite(site_id, %Rule{} = rule) do
    with {:ok, %HubRule{} = row} <- live_row(site_id, rule.id),
         {:ok, notices} <-
           row
           |> Changeset.for_update(
             :rewrite,
             %{rule: rule |> Rule.kept() |> Map.delete("id"), cap: rule.cap, line: rule.line},
             @row
           )
           |> Ash.update()
           |> noticed() do
      {:ok, notices}
    else
      _missing -> {:error, :missing}
    end
  end

  defp taken_away(site_id, id) do
    HubRule
    |> Ash.Query.for_read(:archived, %{}, authorize?: false, tenant: site_id)
    |> Ash.Query.filter(id == ^id and ^scoped(site_id))
    |> Ash.read_one()
    |> case do
      {:ok, %HubRule{} = row} ->
        with {:ok, rule} <- Rules.built(Map.put(row.rule, "id", row.id), source(site_id)),
             do: {:ok, row, rule}

      _none ->
        :error
    end
  end

  defp scoped(nil), do: Ash.Expr.expr(is_nil(site_id))
  defp scoped(site_id), do: Ash.Expr.expr(site_id == ^site_id)

  defp put_back(row) do
    row |> Changeset.for_update(:put_back, %{}, @row) |> Ash.update() |> noticed()
  end

  defp forget(row) do
    row |> Changeset.for_destroy(:forget, %{}, @row) |> Ash.destroy() |> noticed()
  end

  defp committed(changeset, {:ok, line}, actor, rules) do
    site_id = changeset.to_tenant
    rules = List.wrap(rules)
    :ok = Kept.forget(site_id)
    changeset.context |> Map.get(:hub_rule_notices, []) |> Ash.Notifier.notify()

    for rule <- rules do
      :telemetry.execute(@changed, %{count: 1}, %{
        site_id: site_id,
        scope: if(is_nil(site_id), do: :all_sites, else: :site),
        kind: line.kind,
        cap: rule.cap,
        actor_id: actor && Map.get(actor, :id)
      })
    end

    Rules.told(site_id, source(site_id))

    UnionSource.changed(site_id)

    {:ok,
     line
     |> Ash.Resource.put_metadata(:rule, hd(rules))
     |> Ash.Resource.put_metadata(:rules, rules)}
  end

  defp committed(_changeset, error, _actor, _rule), do: error
end
