# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Page.Agent do
  @moduledoc """
  The hub card "What an agent may do" (#193, stage 6): every tool the site has, by where the
  verdict puts it (`MishkaAutomation.Hub.Rules.box/2`), so the card says what the door does:

    * `see`: tools that only read, `change`: the rest an agent may call, each with `asks?` when a
      person answers a card first and `asks_when`, what it does otherwise with some input
      (`MishkaAutomation.Hub.AloneWhen.beside/2`);
    * `person`: what only a person does, a line each with the rule's source: the lines the Ash
      actions declare (`MishkaAutomation.Hub.Rules.person_lines/1`) and every tool kept for a
      person by a rule;
    * `never`: how many tools are Never on the site, by the Library or a rule;
    * `sources`: each source of tools (an extension or an outside server) with its count, for the
      card's filter, Automation first;
    * `rules`: the rules kept for the site (`MishkaAutomation.Hub.Rules.Kept`): on a site All
      sites' come first, `locked`, then the site's own; on All sites only All sites'.

  No query: the catalogue, the settings memory and the compiled resources.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{AloneWhen, Rule, Rules}
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Settings.StandIns
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Sidebar

  @own "mishka_automation"

  @type item :: %{
          name: String.t(),
          summary: String.t() | nil,
          source: String.t(),
          asks?: boolean(),
          asks_when: String.t() | nil
        }

  @doc "The card's facts for `site_id` (nil: All sites) over `tools`, the hub tools the site has."
  @spec of(String.t() | nil, [MishkaAutomation.Hub.Tool.t()]) :: map()
  def of(site_id, tools) do
    set = Rules.of(site_id)
    off = StandIns.tools_off(site_id)

    judged =
      for tool <- tools, not MapSet.member?(off, tool.name) do
        verdict = Rules.verdict(set, tool, nil)
        {Rules.box(verdict, tool), tool, verdict}
      end

    by_box = Enum.group_by(judged, &elem(&1, 0), &Tuple.delete_at(&1, 0))

    %{
      see: by_box |> Map.get(:see, []) |> Enum.map(&item/1),
      change: by_box |> Map.get(:change, []) |> Enum.map(&item/1),
      person: person(site_id, Map.get(by_box, :person, [])),
      never: length(Map.get(by_box, :hidden, [])),
      sources: sources(judged),
      rules: rules(site_id)
    }
  end

  defp item({tool, verdict}),
    do: %{
      name: tool.name,
      summary: tool.summary,
      source: source(tool),
      asks?: verdict.cap == :ask,
      asks_when: AloneWhen.beside(tool, verdict)
    }

  defp person(site_id, kept) do
    declared = Enum.map(Rules.person_lines(site_id), &%{line: &1, source: :ash})

    ruled =
      Enum.map(kept, fn {tool, verdict} ->
        %{line: verdict.line || short_line(tool.summary) || tool.name, source: verdict.source}
      end)

    Enum.uniq_by(declared ++ ruled, & &1.line)
  end

  @doc """
  The short sentence the card shows for a tool kept for a person whose rule says no line of its
  own: the first clause of its summary, without what is said for a developer (a note in
  brackets, "via MishkaGervaz form", a name in backticks). Nil for no summary.

      Agent.short_line("Updates a user via MishkaGervaz form (master users only)")
      #=> "Updates a user"
  """
  @spec short_line(String.t() | nil) :: String.t() | nil
  def short_line(nil), do: nil

  def short_line(summary) do
    summary
    |> String.replace(~r/\s*\([^)]*\)/u, "")
    |> String.replace(~r/\s+via\s+MishkaGervaz\s+\w+/u, "")
    |> String.replace(~r/\s*`[^`]*`/u, "")
    |> String.split(~r/[.;:](\s|$)/u, parts: 2)
    |> hd()
    |> clause()
    |> String.trim()
    |> case do
      "" -> nil
      line -> line
    end
  end

  # A long sentence keeps its first clause, when that clause says enough on its own.
  defp clause(sentence) when byte_size(sentence) > 60 do
    with [first, _rest] <- String.split(sentence, ", ", parts: 2),
         [_one, _two, _three, _four | _more] <- String.split(first) do
      first
    else
      _short -> sentence
    end
  end

  defp clause(sentence), do: sentence

  defp sources(judged) do
    counts = Enum.frequencies_by(judged, fn {_box, tool, _verdict} -> source(tool) end)
    names = counts |> Map.keys() |> labels()

    counts
    |> Enum.map(fn {key, count} -> %{key: key, label: Map.fetch!(names, key), count: count} end)
    |> Enum.sort_by(&{&1.key != @own, -&1.count, &1.label})
  end

  # The rules kept here, then the extensions' (`"hub:rules"`, the hub's own defaults among them,
  # #201), which nobody takes away here.
  defp rules(nil), do: Enum.map(Kept.own(nil, :master), &row(&1, false)) ++ plugins(nil)

  defp rules(site_id),
    do: Enum.map(Kept.of(site_id), &row(&1, &1.source == :master)) ++ plugins(site_id)

  defp plugins(site_id) do
    for %Rule{source: :plugin} = rule <- Rules.of(site_id).rules, do: row(rule, true)
  end

  defp row(%Rule{} = rule, locked?), do: %{rule: rule, locked?: locked?}

  @doc "The key of `tool`'s source: its application, else its outside server."
  @spec source(map()) :: String.t()
  def source(%{app: app}) when is_atom(app) and not is_nil(app), do: Atom.to_string(app)
  def source(%{source: source}) when is_binary(source), do: source
  def source(_tool), do: "mishka_cms_core"

  @doc """
  A source's short name for people, as a `MishkaCmsCore.Gettext` msgid translated where it is
  drawn: the core's own tools are "Mishka CMS"; an extension's name is the label it installs under
  (its `"installer:extension:install"` plugin's `:extra`, `MishkaCmsCore.Install.Extensions`), else
  the label of its top sidebar entry (`MishkaCmsCore.Sidebar`), else its app name made readable
  (`MishkaCmsCore.Install.Extensions.humanise/1`); an outside server is its own name.
  """
  @spec label(String.t()) :: String.t()
  def label(key), do: [key] |> labels() |> Map.fetch!(key)

  @doc "The short name of each source of `keys`, read once: `%{key => label}` (see `label/1`)."
  @spec labels([String.t()]) :: %{String.t() => String.t()}
  def labels(keys) do
    installed = Map.new(Extensions.installable(), &{&1.app, &1.label})
    menu = menu_labels()

    Map.new(keys, fn key ->
      app = known_app(key)
      {key, named(app, key, Map.get(installed, app) || Map.get(menu, app))}
    end)
  end

  defp named(:mishka_cms_core, _key, _given), do: gettext_noop("Mishka CMS")
  defp named(nil, key, _given), do: key
  defp named(_app, _key, given) when is_binary(given) and given != "", do: given
  defp named(app, _key, _none), do: Extensions.humanise(app)

  defp known_app(key) do
    Enum.find_value(Application.loaded_applications(), fn {app, _description, _vsn} ->
      Atom.to_string(app) == key && app
    end)
  end

  # The label of each extension's top sidebar entry, by the app that owns it: the entry's own
  # `extension`, else the app of the page it opens.
  defp menu_labels do
    for %{parent: nil, label: label} = item <- Sidebar.collect().items,
        app = item.extension || (item.module && Application.get_application(item.module)),
        app != nil,
        reduce: %{} do
      labels -> Map.put_new(labels, app, label)
    end
  end

  @doc "A rule's cap in words, as the card's rules say it."
  @spec cap_text(atom()) :: String.t()
  def cap_text(:ask), do: gettext("Asks first")
  def cap_text(:read_only), do: gettext("Read only")
  def cap_text(:person), do: gettext("Only a person")
  def cap_text(_never), do: gettext("Never")

  @doc """
  Who set a rule, in words, for a reader who may look at more than one site: the site's own rule
  names the site (`"second-store"`), so a master with a site picked never reads "This site" about
  a site they may have forgotten they picked. `nil` (a site admin) reads as `source_text/1`.
  """
  @spec source_text(atom(), String.t() | nil) :: String.t()
  def source_text(:site, name) when is_binary(name) and name != "", do: name
  def source_text(source, _name), do: source_text(source)

  @doc "Who set a rule, in words."
  @spec source_text(atom()) :: String.t()
  def source_text(:ash), do: gettext("Its action")
  def source_text(:plugin), do: gettext("An extension")
  def source_text(:master), do: gettext("All sites")
  def source_text(:site), do: gettext("This site")
  def source_text(:mcp), do: gettext("This MCP")
  def source_text(:key), do: gettext("This key")
  def source_text(:policy), do: gettext("The Library")
  def source_text(_default), do: gettext("Its default")
end
