# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.MemoryForm do
  @moduledoc """
  The choices of Knowledge's "Add a memory" (#233,
  `MishkaAutomation.Resources.Fragments.KnowledgeMemoryAdmin`): who can read it, its project,
  where the notes are kept, who may add notes, how long a note is kept and the model for
  embeddings it uses.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Systems
  alias MishkaAutomationWeb.{FormState, Pickers}

  @doc "\"Who can read it\": the whole site, one project, only me."
  @spec kind_options() :: [keyword()]
  def kind_options,
    do: [
      [
        label: gettext("The whole site"),
        value: "shared",
        description: gettext("Every workflow and bot of this site.")
      ],
      [
        label: gettext("One project"),
        value: "project",
        description: gettext("Workflows and bots of that project.")
      ],
      [
        label: gettext("Only me"),
        value: "personal",
        description: gettext("Runs that I start, and my own bots.")
      ]
    ]

  @doc "Whether the form makes a project's memory: then it asks for the project and its writers."
  @spec of_project?(map()) :: boolean()
  def of_project?(state), do: FormState.value(state, :kind, "project") == "project"

  @doc "The projects of the form's site the person may see, by name. One read."
  @spec project_options(map()) :: [{String.t(), String.t()}]
  def project_options(state) do
    case Pickers.site_id(state) do
      nil ->
        []

      site_id ->
        MishkaAutomation.Project
        |> Ash.Query.select([:id, :name, :slug])
        |> Ash.Query.sort(name: :asc, id: :asc)
        |> Ash.read!(actor: Map.get(state, :current_user), tenant: site_id)
        |> Enum.map(&{Pickers.project_name(&1), &1.id})
    end
  end

  @doc """
  "Where the notes are kept": every memory system of the site (`MishkaAutomation.Knowledge.Systems`),
  a linked source that does not say when its records changed with the words that every check
  reads all of them.
  """
  @spec system_options() :: [{String.t(), String.t()}]
  def system_options,
    do: Enum.map(Systems.all(), &{system_label(&1), &1.key})

  defp system_label(%{reads_all: true} = system),
    do:
      Systems.label(system) <>
        " · " <>
        Systems.store(system) <>
        " · " <>
        gettext("Its records do not say when they changed, so every check reads all of them")

  defp system_label(system), do: Systems.label(system) <> " · " <> Systems.store(system)

  @doc "\"Who may add notes\" to a project's memory: its roles."
  @spec writer_options() :: [{String.t(), String.t()}]
  def writer_options,
    do: [
      {gettext("Publishers"), "publisher"},
      {gettext("Editors"), "editor"},
      {gettext("Runners"), "runner"}
    ]

  @doc "\"Keep a note for\": one year or 90 days, then it is marked old (none: as long as it is fresh)."
  @spec keep_options() :: [{String.t(), String.t()}]
  def keep_options,
    do: [
      {gettext("One year, then mark it old"), "365"},
      {gettext("90 days, then mark it old"), "90"}
    ]

  @doc """
  "Model for embeddings": the one of the site, set in Settings, Knowledge
  (`MishkaAutomation.Knowledge.Spaces.live/1`, read from the node's cache), or none while the
  site searches by words. Every memory of a site uses the site's model; a smaller one for one
  memory needs an embedding space per memory (#236).
  """
  @spec model_options(map()) :: [{String.t(), String.t()}]
  def model_options(state) do
    case state |> Pickers.site_id() |> live_space() do
      %{model: model} -> [{gettext("The one of the site: {$model}", model: model), "site"}]
      nil -> [{gettext("The one of the site: none yet, search is by words"), "site"}]
    end
  end

  defp live_space(site_id) when is_binary(site_id),
    do: MishkaAutomation.Knowledge.Spaces.live(site_id)

  defp live_space(_none), do: nil
end
