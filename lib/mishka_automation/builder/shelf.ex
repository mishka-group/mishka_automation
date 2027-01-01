# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.Shelf do
  @moduledoc """
  What the pickers of a step (`MishkaAutomationWeb.Builder.Picks`) and the Tools and
  Skills tabs of the Builder's Library (`MishkaAutomationWeb.AI.Library`) list: the hub's tools a
  site offers and the skills a step of it may load. Each entry is
  `%{name:, title:, sub:, source:, group:, risk:, held:, owner?:}`.

  `group` is where the Library lists it (`place/1`): a tool of the CMS (`:cms`), of Knowledge or the
  web (`:web`), of another package or an outside server (`:outside`); a skill of the site (`:site`),
  of every site (`:every`) or from a package (`:package`).

  `held` says that the site's rules decide for a tool whatever its step asks
  (`MishkaAutomation.Hub.Rules.cap/2`): `:never` and `:person` keep it from every agent, `:ask` asks
  a person at every call; `:blocked`, that the site never allows it in a workflow
  (`MishkaAutomation.Hub.Rules.never_allowed/2`). For a skill, `:off` says that it is turned off, so no
  step gets its rules, and `:kept` that it is kept for other workflows (`MishkaAutomation.Skills.Access`).
  `shut?/1` is whether it cannot be picked.

  `owner?` is false for a tool the workflow's owner may not use
  (`MishkaAutomation.Builder.OwnerReach`): a run nobody starts by hand goes on without it.

  `tokens` is what a skill adds to each call of the step (its `SKILL.md`), and `more` what its other
  files hold, sent only when the model asks for one; both nil for a tool.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.OwnerReach
  alias MishkaAutomation.Hub.{Catalog, Rules}
  alias MishkaAutomation.{Skills, Tools}
  alias MishkaAutomation.Skills.Access
  alias MishkaCmsCore.Localized

  @typedoc "One entry of a picker."
  @type entry :: %{
          name: String.t(),
          title: String.t() | nil,
          sub: String.t() | nil,
          source: String.t() | nil,
          group: :cms | :web | :outside | :site | :every | :package,
          risk: atom() | nil,
          held: :blocked | :never | :person | :ask | :kept | :off | nil,
          owner?: boolean(),
          tokens: non_neg_integer() | nil,
          more: non_neg_integer() | nil
        }

  @doc """
  The entries of `kind` on `site_id` for `viewer`, by name. Tools come from the hub's catalogue and
  its rules, both in memory (`MishkaAutomation.Hub.Rules.Kept` reads the rules once on a node), and
  one read of the site's outside servers; skills from one read of the site's and the
  global rows, those with a live version, and the plugins' skills. `about` may say `workflow_id:`
  (nil for one not saved yet): then its owner is read too, for a tool's `owner?`, and its project
  and owner when a skill is kept for some workflows. For a coding task with no workflow it says
  `project_id:`, and `viewer` is who makes it.
  """
  @spec read(:tools | :skills, String.t(), map(), keyword()) :: [entry()]
  def read(kind, site_id, viewer, about \\ [])

  def read(:tools, site_id, viewer, about) do
    rules = Rules.of(site_id, {:workflow, viewer})
    tools = Catalog.site_library(site_id, viewer)
    beyond = beyond(tools, site_id, viewer, about)

    tools
    |> Enum.map(fn tool ->
      %{
        name: tool.name,
        title: nil,
        sub: tool.summary,
        source: tool.source,
        group: group(tool),
        risk: tool.risk,
        held: held(Rules.never_allowed(rules, tool) || Rules.cap(rules, tool)),
        owner?: not MapSet.member?(beyond, tool.name),
        tokens: nil,
        more: nil
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  def read(:skills, site_id, viewer, about) do
    listed =
      %{site_id: site_id}
      |> MishkaAutomation.list_site_skills!(
        actor: viewer,
        tenant: site_id,
        query: [
          select: [
            :slug,
            :title,
            :summary,
            :site_id,
            :live_version,
            :off_at,
            :who,
            :project_ids,
            :owner_id
          ],
          load: [:tokens, :call_tokens]
        ]
      )
      |> listed()
      |> Enum.filter(& &1.live_version)

    shut = kept(listed, site_id, viewer, about)

    rows =
      Enum.map(listed, fn row ->
        group = if row.site_id, do: :site, else: :every

        row
        |> skill(group, row.call_tokens || 0, row.tokens || 0)
        |> Map.put(:held, skill_held(row, shut))
      end)

    taken = MapSet.new(rows, & &1.name)

    plugins =
      for folder <- Skills.plugins(),
          not MapSet.member?(taken, folder.slug),
          do:
            skill(
              folder,
              :package,
              Skills.call_tokens(folder),
              Enum.sum_by(folder.files, & &1.tokens)
            )

    Enum.sort_by(rows ++ plugins, & &1.name)
  end

  defp beyond(tools, site_id, viewer, workflow_id: id),
    do: tools |> Enum.map(& &1.name) |> OwnerReach.not_for_owner(id, site_id, viewer)

  defp beyond(_tools, _site_id, _viewer, _no_workflow), do: MapSet.new()

  # The skills kept for other workflows than this one, which is read only when one is kept at all.
  defp kept(rows, site_id, viewer, workflow_id: id),
    do: shut_to(rows, fn -> Access.of(id, site_id, viewer) end)

  defp kept(rows, _site_id, viewer, project_id: id),
    do: shut_to(rows, fn -> %{project_id: id, owner_id: viewer.id} end)

  defp kept(_rows, _site_id, _viewer, _no_workflow), do: []

  defp shut_to(rows, of) do
    case Enum.reject(rows, &(&1.who == :site)) do
      [] ->
        []

      some ->
        of = of.()
        for row <- some, not Access.open?(row, of), do: row.slug
    end
  end

  defp skill_held(%{off_at: %DateTime{}}, _shut), do: :off
  defp skill_held(%{slug: slug}, shut), do: if(slug in shut, do: :kept)

  @doc "Whether `entry` cannot be put on a step: a rule keeps it from every agent, or it is turned off or kept for others."
  @spec shut?(entry()) :: boolean()
  def shut?(%{held: held}), do: held in [:never, :person, :blocked, :kept, :off]

  defp listed(%{results: rows}), do: rows
  defp listed(rows), do: rows

  defp skill(%{slug: slug, title: title, summary: summary} = skill, group, tokens, all),
    do: %{
      name: slug,
      title: title,
      sub: summary,
      source: skill_source(group, Map.get(skill, :off_at)),
      group: group,
      risk: nil,
      held: nil,
      owner?: true,
      tokens: tokens,
      more: max(all - tokens, 0)
    }

  defp skill_source(group, %DateTime{}),
    do: gettext("{$source}, turned off", source: skill_source(group))

  defp skill_source(group, nil), do: skill_source(group)

  defp skill_source(:site), do: gettext("This site")
  defp skill_source(:every), do: gettext("Every site")
  defp skill_source(:package), do: gettext("From a package")

  defp group(%{server_id: server_id}) when not is_nil(server_id), do: :outside
  defp group(%{name: "automation:knowledge_" <> _rest}), do: :web
  defp group(%{name: "web:" <> _rest}), do: :web

  defp group(%{app: app}) do
    case to_string(app) do
      "mishka_" <> _rest -> :cms
      _another_package -> :outside
    end
  end

  @doc "Where an entry's group stands among those of its list."
  @spec place(entry()) :: non_neg_integer()
  def place(%{group: group}),
    do: Enum.find_index([:cms, :web, :outside, :site, :every, :package], &(&1 == group))

  defp held(%{source: :blocked}), do: :blocked
  defp held(%{cap: cap}) when cap in [:never, :person, :ask], do: cap
  defp held(_open), do: nil

  @doc "The entries of `shelf` that hold every word of `text` in their name, title or line, read without the bidi marks a message puts round its values."
  @spec found([entry()], String.t()) :: [entry()]
  def found(shelf, text) do
    case text |> Localized.unmark() |> String.downcase() |> String.split(~r/\s+/u, trim: true) do
      [] -> shelf
      words -> Enum.filter(shelf, &holds?(&1, words))
    end
  end

  defp holds?(entry, words) do
    text =
      [entry.name, entry.title, entry.sub, entry.source]
      |> Enum.join(" ")
      |> Localized.unmark()
      |> String.downcase()

    Enum.all?(words, &String.contains?(text, &1))
  end

  @doc """
  Whether a tool just added asks a person first until its author says otherwise: one that reaches
  outside or cannot be taken back does.
  """
  @spec asks_first?(entry()) :: boolean()
  def asks_first?(%{risk: risk}), do: risk in [:outside, :permanent]

  @doc "A tool's risk in words, as the Library says it."
  @spec risk(entry()) :: String.t()
  def risk(%{risk: risk}), do: Tools.risk_label(risk)
end
