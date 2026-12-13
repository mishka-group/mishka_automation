# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.HubRuleChanged do
  @moduledoc """
  The change of `MishkaAutomation.ToolChange :rule` (#193): adds a hub rule to the site's list
  (or All sites' for a master, the master lock), or takes one away, in the setting
  `automation.hub.rules` (`MishkaAutomation.Hub.Rules.Kept`), in the line's own transaction
  (`MishkaAutomation.Settings.Store.write/4`), so both are kept or neither.

    * A site's person changes only their own site's list; only a master writes All sites'.
    * A rule must build (`MishkaAutomation.Hub.Rule`; `:alone` is no rule) and cover at least one
      tool the site has (`MishkaAutomation.Hub.Catalog.site_known/1`), so every line on the card
      is a block the door holds. A rule kept for a person with no sentence takes its one tool's
      summary.
    * Taking a rule away loosens, so it needs a reason, and names a rule this very list keeps: a
      site's person cannot take away All sites' rule (it is not in the site's list).

  The line it keeps carries the rule in its metadata (`line.__metadata__.rule`). After the commit
  it refreshes the settings' memory, tells the site's open pages
  (`{:hub_rules, site_id, source}` on `MishkaAutomation.Topics.hub_rules/1`) and the activity log.

  ## Telemetry

    * `[:mishka_cms, :automation_hub, :rule, :changed]` (`changed_event/0`) after a rule was
      added or taken away, with the metadata `:site_id`, `:scope` (`:all_sites` or `:site`),
      `:kind` (`:rule_added`, `:rule_removed`), `:cap` and `:actor_id`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Hub.{Catalog, Rule, Rules}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Settings.Store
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
      own = Enum.reduce(rules, Kept.own_map(site_id), &Kept.put(&2, &1))
      [first | _rest] = rules

      changeset
      |> Changeset.force_change_attributes(%{
        tool: rules |> Enum.map_join(", ", & &1.tool) |> String.slice(0, 200),
        to: Atom.to_string(first.cap)
      })
      |> Changeset.before_action(&save(&1, actor, site_id, own))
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

    case {reason, is_binary(id) && Kept.removed(site_id, id)} do
      {nil, _found} ->
        Changeset.add_error(changeset,
          field: :reason,
          message: gettext("Say why: taking a rule away gives agents more freedom.")
        )

      {_reason, {:ok, own, rule}} ->
        rule = %{rule | source: source(site_id)}

        changeset
        |> Changeset.force_change_attributes(%{tool: rule.tool, from: Atom.to_string(rule.cap)})
        |> Changeset.before_action(&save(&1, actor, site_id, own))
        |> Changeset.after_transaction(&committed(&1, &2, actor, rule))

      {_reason, _none} ->
        Changeset.add_error(changeset,
          field: :rule_id,
          message: gettext("This list keeps no rule of that id.")
        )
    end
  end

  defp changed(_kind, changeset, _site_id, _actor), do: changeset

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

    case {covered, rule} do
      {[], _rule} ->
        {:error, gettext("This rule covers no tool on this site.")}

      {[tool], %Rule{cap: :person, line: nil}} ->
        {:ok, %{rule | line: tool.summary || tool.name}}

      {_tools, %Rule{cap: :person, line: nil}} ->
        {:error, {:line, gettext("Say what a person does here: it is the line on the card.")}}

      {_tools, rule} ->
        {:ok, rule}
    end
  end

  defp blank(nil), do: nil

  defp blank(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp save(changeset, actor, site_id, own) do
    case Store.write(actor, site_id, Kept.key(), own) do
      {:ok, _own} ->
        Changeset.put_context(changeset, :hub_rules, own)

      {:error, _error} ->
        Changeset.add_error(changeset,
          field: :rule,
          message: gettext("You may not change the rules here.")
        )
    end
  end

  defp committed(changeset, {:ok, line}, actor, rules) do
    site_id = changeset.to_tenant
    rules = List.wrap(rules)
    :ok = Store.written(actor, site_id, Kept.key(), {:ok, changeset.context.hub_rules})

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
