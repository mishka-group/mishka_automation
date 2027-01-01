# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RuleRows do
  @moduledoc """
  The rows of one rules table (#193): every rule that holds in one place, in the order the
  table draws them, each with where it comes from and whether the reader may change it. The
  hub page's table (`MishkaAutomation.HubSiteRule`) and the Rules tab of an MCP or a key
  (`MishkaAutomation.HubRowRule`) read them here, so both tables say the same.

  A place is a `scope`:

    * `{:site, site_id}`: a site's page (nil: All sites, a master's). Its own rules are the
      site's; All sites' and the extensions' are locked. On All sites they are All sites' and then
      every site's with its name (`site_name`), the newest 500 of them, in one query that the words of
      `q` narrow.
    * `{:mcp, site_id, key}`: one MCP's Rules tab. Its own rules are the MCP's; the site's, All
      sites' and the extensions' are locked.
    * `{:key, client_id}`: one key's or sign-in's Rules tab, the same with the key's own.

  Each rule sits under one `from`: `:own` (an MCP's or a key's), `:site`, `:all_sites` or
  `:extension`, and `:taken_away` (the table's own rules taken away, waiting to be put back). The table's own rules (`mine`) come first: the site's on a site's page, All sites' on
  All sites, the row's on its tab. `from` picks the rows: `nil` every rule, or one `from`. With
  `from: nil` and `open: false` the other rules, all locked, are folded into one last row that
  says how many there are (`kind: :more`); `open: true` lists them under a `kind: :less` row
  in its place, which folds them again. A fold row says with `alone: true` that the table has no
  rule of its own.
  `q` keeps the rules whose tool or line holds its words.

  A rule for the tools of an outside server that was removed is not listed: it names nothing. It is
  kept, so a server added again under the same prefix has it, and lists it, again.

  The site's and All sites' rules come from `MishkaAutomation.Hub.Rules.of/1` (no query), an
  MCP's from its group (one read of a made MCP's row), a key's from memory after one read of its
  row (`MishkaAutomation.Hub.Rules.Kept.of_row/1`); the taken-away rules are one query, read only
  when asked for. A reader who may not read the hub, or a site admin asking of
  another site, reads none.
  """

  alias MishkaAutomation.Hub.{Catalog, Group, Rules, Servers}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.{HubClient, HubRule}
  alias MishkaAutomationWeb.Hub.McpWindow
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @area [
    "admin:dashboard:automation:hub",
    "admin:api:automation:hub",
    "admin:dashboard:automation:hub:manage",
    "admin:api:automation:hub:manage"
  ]

  @of_sites 500
  @order %{own: 0, site: 1, all_sites: 2, extension: 3, taken_away: 4}

  @typedoc "Where a table's rules are read: see the moduledoc."
  @type scope ::
          {:site, String.t() | nil}
          | {:mcp, String.t() | nil, String.t()}
          | {:key, String.t()}

  @typedoc "Which rows: see the moduledoc."
  @type from :: nil | :own | :site | :all_sites | :extension | :taken_away

  @doc """
  The rows of `scope` for `actor`: maps with `:id`, `:rule_id` (the kept rule's id, nil for a
  rule with none), `:tool`, `:cap`, `:line`, `:from`, `:mine`, `:source` (as `Hub.Page.Agent.source_text/1`
  reads it), `:locked`, `:editable`, `:kind` (`:rule`, `:more` or `:less`), `:count` (the locked
  rules a `:more` or `:less` row folds), `:parts` (those rules counted by `from`, in order) and
  `:position`. Options `from`, `open` and `q`, see the moduledoc.
  """
  @spec rows(scope() | nil, map() | nil, keyword()) :: [map()]
  def rows(scope, actor, opts \\ [])
  def rows(nil, _actor, _opts), do: []

  def rows(scope, actor, opts) do
    from = Keyword.get(opts, :from)

    scope
    |> every(actor, from == :taken_away, Keyword.get(opts, :q))
    |> searched(Keyword.get(opts, :q))
    |> picked(from, Keyword.get(opts, :open, false))
    |> Enum.with_index(fn row, position -> Map.put(row, :position, position) end)
  end

  @doc """
  How many rules each choice of `from` shows for `actor` under the words `q`, by the choice's
  value as text (`""` for every rule), as a table's tabs count them.
  """
  @spec counts(scope(), map() | nil, String.t() | nil) :: %{String.t() => non_neg_integer()}
  def counts(scope, actor, q) do
    rows = scope |> every(actor, true, q) |> searched(q)
    {gone, live} = Enum.split_with(rows, &(&1.from == :taken_away))

    @order
    |> Map.new(fn {from, _order} -> {Atom.to_string(from), 0} end)
    |> Map.merge(Enum.frequencies_by(live, &Atom.to_string(&1.from)))
    |> Map.put("", length(live))
    |> Map.put("taken_away", length(gone))
  end

  @doc "The site the kept rule `id` is of (nil: All sites'), live or taken away, for a master."
  @spec site_of_rule(map(), String.t()) :: {:ok, String.t() | nil} | {:error, :not_found}
  def site_of_rule(master, id) do
    case Ash.get(HubRule, id, action: :master_get, actor: master) do
      {:ok, %HubRule{site_id: site_id}} -> {:ok, site_id}
      {:error, _gone} -> {:error, :not_found}
    end
  end

  @doc "Whether `actor` may read the rules of `scope`: the hub's area, and only their own site."
  @spec readable?(scope(), map() | nil) :: boolean()
  def readable?(_scope, nil), do: false

  def readable?(scope, actor),
    do:
      AccessPermissions.match?(actor, %{}, permissions: @area) and
        own_site?(site_of(scope), actor)

  defp own_site?(:read_as_actor, _actor), do: true
  defp own_site?(_site_id, %{site_id: nil}), do: true
  defp own_site?(site_id, %{site_id: site_id}), do: true
  defp own_site?(_other, _actor), do: false

  defp site_of({:site, site_id}), do: site_id
  defp site_of({:mcp, site_id, _key}), do: site_id
  # A key is read as the actor, whose policies keep it to their own site.
  defp site_of({:key, _client_id}), do: :read_as_actor

  defp every({:site, nil}, actor, gone?, q) do
    case readable?({:site, nil}, actor) do
      true ->
        {own, others} = {:site, nil} |> live(actor) |> Enum.split_with(& &1.mine)

        taken =
          if gone?, do: gone({:site, nil}, actor, true) ++ of_sites(actor, true, q), else: []

        own ++ of_sites(actor, false, q) ++ others ++ taken

      false ->
        []
    end
  end

  defp every(scope, actor, gone?, _q) do
    case readable?(scope, actor) do
      true -> scope |> held(actor) |> then(&(listed(&1, actor) ++ gone(&1, actor, gone?)))
      false -> []
    end
  end

  # Every site's own rules for a master on All sites, each theirs to change on its own site.
  defp of_sites(master, gone?, q) do
    from = if gone?, do: :taken_away, else: :site
    may? = McpWindow.manage?(master)

    HubRule
    |> Ash.Query.for_read(:master_of_sites, %{gone: gone?}, actor: master, authorize?: false)
    |> with_words(q)
    |> Ash.Query.limit(@of_sites)
    |> Ash.read!()
    |> Enum.flat_map(fn kept ->
      case Rules.built(Map.put(kept.rule, "id", kept.id), :site) do
        {:ok, rule} ->
          name = kept.site && kept.site.name
          [%{drawn(rule, from, kept.site_id, fn -> may? end) | site_name: name}]

        {:error, _invalid} ->
          []
      end
    end)
  end

  defp with_words(query, q) do
    (q || "")
    |> String.downcase()
    |> String.split()
    |> Enum.reduce(query, fn word, query ->
      Ash.Query.filter(
        query,
        contains(string_downcase(tool), ^word) or contains(string_downcase(line), ^word)
      )
    end)
  end

  # The rules in force without those of a removed server: one query, only when a rule names a
  # server's tools. On All sites a rule may be for any site's server, so each is listed.
  defp listed(scope, actor) do
    rows = live(scope, actor)

    case {Enum.any?(rows, &Servers.prefix(&1.tool)), home(scope)} do
      {true, site_id} when is_binary(site_id) ->
        there = Servers.prefixes(site_id)
        Enum.filter(rows, &(is_nil(Servers.prefix(&1.tool)) or Servers.prefix(&1.tool) in there))

      _none_to_ask_of ->
        rows
    end
  end

  defp home({:key, %HubClient{site_id: site_id}}), do: site_id
  defp home({:key, nil}), do: nil
  defp home(scope), do: site_of(scope)

  # The scope with the row it names, read once: an MCP's group, a key's record.
  defp held({:mcp, site_id, key}, _actor), do: {:mcp, site_id, Catalog.group(site_id, key)}
  defp held({:key, client_id}, actor), do: {:key, client(client_id, actor)}
  defp held(site, _actor), do: site

  defp live({:site, site_id}, actor) do
    site_id
    |> Rules.of()
    |> Map.fetch!(:rules)
    |> Enum.map(&row(&1, placed(&1.source, site_id), actor, site_id))
    |> Enum.sort_by(&{not &1.mine, @order[&1.from]})
  end

  defp live({:mcp, site_id, group}, actor) do
    own = group |> Rules.of_group() |> Enum.map(&row(&1, :own, actor, :mcp))
    own ++ inherited(site_id, actor)
  end

  defp live({:key, %HubClient{} = client}, actor) do
    reads = if client.read_only, do: [read_only(:key)], else: []

    own =
      (reads ++ Kept.of_row({:key, client.id}))
      |> Enum.map(&row(&1, :own, actor, {:key, client}))

    own ++ inherited(client.site_id, actor)
  end

  defp live({:key, nil}, _actor), do: []

  defp inherited(site_id, actor) do
    site_id
    |> Rules.of()
    |> Map.fetch!(:rules)
    |> Enum.map(&row(&1, placed(&1.source, site_id), actor, :inherited))
    |> Enum.sort_by(&@order[&1.from])
  end

  defp read_only(source),
    do: %MishkaAutomation.Hub.Rule{tool: "*", cap: :read_only, source: source}

  # Which tab a rule of `source` sits under.
  defp placed(:site, _site_id), do: :site
  defp placed(:master, _site_id), do: :all_sites
  defp placed(_plugin, _site_id), do: :extension

  defp row(rule, from, actor, owner),
    do: drawn(rule, from, owner, fn -> editable?(owner, actor) end)

  defp drawn(rule, from, owner, may?) do
    mine = mine?(from, owner)
    locked = not mine or is_nil(rule.id)

    %{
      id: rule.id || synthetic(rule),
      rule_id: rule.id,
      tool: rule.tool,
      cap: rule.cap,
      line: line(rule),
      from: from,
      source: rule.source,
      site_name: nil,
      mine: mine,
      locked: locked,
      editable: not locked and may?.(),
      kind: :rule,
      alone: false,
      count: nil,
      parts: nil
    }
  end

  # An MCP's or a key's Read only is a rule with no line of its own: it says what it keeps.
  defp line(%{line: nil, cap: :read_only, tool: "*", id: nil, source: source})
       when source in [:mcp, :key],
       do:
         gettext("Only the tools that read. Change it with Edit or \"Change what it may call\".")

  defp line(%{line: line}) when is_binary(line), do: Gettext.gettext(MishkaCmsCore.Gettext, line)
  defp line(_rule), do: nil

  # A table's own rules: the site's on a site's page, All sites' on All sites, the row's on an
  # MCP's or a key's tab, and the taken-away ones of the page's own scope.
  defp mine?(:taken_away, _owner), do: true
  defp mine?(:own, _owner), do: true
  defp mine?(:site, site_id) when is_binary(site_id), do: true
  defp mine?(:all_sites, nil), do: true
  defp mine?(_from, _owner), do: false

  defp synthetic(rule),
    do:
      "locked:" <> (:erlang.phash2({rule.source, rule.tool, rule.cap, rule.line}) |> to_string())

  defp editable?(:mcp, actor), do: McpWindow.manage?(actor)

  defp editable?({:key, client}, actor),
    do: is_nil(client.revoked_at) and McpWindow.manage?(actor)

  defp editable?(nil, actor), do: McpWindow.manage?(actor) and AdminSite.master?(actor)
  defp editable?(site_id, actor) when is_binary(site_id), do: McpWindow.manage?(actor)
  defp editable?(_inherited, _actor), do: false

  defp gone(_scope, _actor, false), do: []

  defp gone({:site, site_id}, actor, true),
    do: archived(%{}, site_id, if(is_nil(site_id), do: :master, else: :site), actor, site_id)

  defp gone({:mcp, site_id, %Group{mcp_id: mcp_id}}, actor, true) when is_binary(mcp_id),
    do: archived(%{mcp_id: mcp_id}, site_id, :mcp, actor, :mcp)

  defp gone({:key, %HubClient{} = client}, actor, true),
    do: archived(%{client_id: client.id}, client.site_id, :key, actor, {:key, client})

  defp gone(_built_in_or_gone, _actor, true), do: []

  defp archived(owner, site_id, source, actor, holder) do
    HubRule
    |> Ash.Query.for_read(:archived, owner, authorize?: false, tenant: site_id)
    |> scoped(site_id)
    |> Ash.read!(authorize?: false, tenant: site_id)
    |> Enum.flat_map(fn kept ->
      case Rules.built(kept.rule, source) do
        {:ok, rule} -> [row(%{rule | id: kept.id}, :taken_away, actor, holder)]
        {:error, _invalid} -> []
      end
    end)
  end

  defp scoped(query, nil), do: Ash.Query.filter(query, is_nil(site_id))
  defp scoped(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp client(id, %{site_id: nil} = actor) do
    case Ash.get(HubClient, id, action: :master_get, actor: actor) do
      {:ok, client} -> client
      _not_here -> nil
    end
  end

  defp client(id, actor) do
    case Ash.get(HubClient, id, actor: actor, tenant: actor.site_id) do
      {:ok, client} -> client
      _not_here -> nil
    end
  end

  defp searched(rows, blank) when blank in [nil, ""], do: rows

  defp searched(rows, q) do
    words = q |> String.downcase() |> String.split()

    Enum.filter(rows, fn row ->
      text = String.downcase("#{row.tool} #{row.line}")
      Enum.all?(words, &String.contains?(text, &1))
    end)
  end

  defp picked(rows, nil, open) do
    {own, locked} =
      rows |> Enum.reject(&(&1.from == :taken_away)) |> Enum.split_with(& &1.mine)

    case {locked, open} do
      {[], _open} -> own
      {locked, false} -> own ++ [fold(:more, locked, own == [])]
      {locked, true} -> own ++ [fold(:less, locked, own == []) | locked]
    end
  end

  defp picked(rows, from, _open), do: Enum.filter(rows, &(&1.from == from))

  defp fold(kind, locked, alone) do
    %{
      id: Atom.to_string(kind),
      rule_id: nil,
      tool: nil,
      cap: nil,
      line: nil,
      from: nil,
      source: nil,
      site_name: nil,
      mine: false,
      locked: true,
      editable: false,
      kind: kind,
      alone: alone,
      count: length(locked),
      parts: locked |> Enum.frequencies_by(& &1.from) |> Enum.sort_by(&@order[elem(&1, 0)])
    }
  end
end
