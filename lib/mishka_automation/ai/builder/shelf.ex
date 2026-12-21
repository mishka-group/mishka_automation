# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.Shelf do
  @moduledoc """
  What the pickers of an AI step list (`MishkaAutomationWeb.AI.Inspector.Picks`): the hub's tools a
  site offers and the skills an AI step of it may load. Each entry is
  `%{name:, title:, sub:, source:, risk:, held:}`.

  `held` says that the site's rules decide for a tool whatever its step asks
  (`MishkaAutomation.Hub.Rules.cap/2`): `:never` and `:person` keep it from every agent, `:ask` asks
  a person at every call.
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Catalog, Rules}
  alias MishkaAutomation.{Skills, Tools}

  @typedoc "One entry of a picker."
  @type entry :: %{
          name: String.t(),
          title: String.t() | nil,
          sub: String.t() | nil,
          source: String.t() | nil,
          risk: atom() | nil,
          held: :never | :person | :ask | nil
        }

  @doc """
  The entries of `kind` on `site_id` for `viewer`, by name. Tools come from the hub's catalogue in
  memory and one read of the site's outside servers; skills from one read of the site's and the
  global rows, those with a live version, and the plugins' skills.
  """
  @spec read(:tools | :skills, String.t(), map()) :: [entry()]
  def read(:tools, site_id, viewer) do
    rules = Rules.of(site_id)

    site_id
    |> Catalog.site_library(viewer)
    |> Enum.map(fn tool ->
      %{
        name: tool.name,
        title: nil,
        sub: tool.summary,
        source: tool.source,
        risk: tool.risk,
        held: rules |> Rules.cap(tool) |> held()
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  def read(:skills, site_id, viewer) do
    rows =
      %{site_id: site_id}
      |> MishkaAutomation.list_site_skills!(
        actor: viewer,
        tenant: site_id,
        query: [select: [:slug, :title, :summary, :site_id, :live_version]]
      )
      |> listed()
      |> Enum.filter(& &1.live_version)
      |> Enum.map(&skill(&1, (&1.site_id && gettext("This site")) || gettext("Every site")))

    taken = MapSet.new(rows, & &1.name)

    plugins =
      for folder <- Skills.plugins(),
          not MapSet.member?(taken, folder.slug),
          do: skill(folder, gettext("From a package"))

    Enum.sort_by(rows ++ plugins, & &1.name)
  end

  defp listed(%{results: rows}), do: rows
  defp listed(rows), do: rows

  defp skill(%{slug: slug, title: title, summary: summary}, source),
    do: %{name: slug, title: title, sub: summary, source: source, risk: nil, held: nil}

  defp held(%{cap: cap}) when cap in [:never, :person, :ask], do: cap
  defp held(_open), do: nil

  @doc "The entries of `shelf` that hold every word of `text` in their name, title or line."
  @spec found([entry()], String.t()) :: [entry()]
  def found(shelf, text) do
    case text |> String.downcase() |> String.split(~r/\s+/u, trim: true) do
      [] -> shelf
      words -> Enum.filter(shelf, &holds?(&1, words))
    end
  end

  defp holds?(entry, words) do
    text =
      [entry.name, entry.title, entry.sub, entry.source] |> Enum.join(" ") |> String.downcase()

    Enum.all?(words, &String.contains?(text, &1))
  end

  @doc """
  Whether a tool just added asks a person first until its author says otherwise: one that reaches
  outside or cannot be undone does.
  """
  @spec asks_first?(entry()) :: boolean()
  def asks_first?(%{risk: risk}), do: risk in [:outside, :permanent]

  @doc "A tool's risk in words, as the Library says it."
  @spec risk(entry()) :: String.t()
  def risk(%{risk: risk}), do: Tools.risk_label(risk)
end
