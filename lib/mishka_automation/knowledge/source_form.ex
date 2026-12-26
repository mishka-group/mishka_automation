# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SourceForm do
  @moduledoc """
  The choices of Knowledge's "Add a source" (#238,
  `MishkaAutomation.Resources.Fragments.KnowledgeSourceAdmin`): what it is (every source that
  captures by itself, `MishkaAutomation.Knowledge.Source.running/0`; a chat room only once a
  channel plugin registers one, #46), when it is read, how far a crawl follows links, the folder,
  and the memory its notes go to.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.{NoteForm, Source}
  alias MishkaAutomation.Knowledge.Source.Folder
  alias MishkaAutomationWeb.{FormState, Pickers}

  @addressed ["crawl", "feed"]

  @doc "\"What is it?\": the sources that capture by themselves, each with its sentence."
  @spec kind_options() :: [keyword()]
  def kind_options,
    do:
      Enum.map(
        Source.running(),
        &[label: &1.source.label, value: &1.source.key, description: &1.source.summary]
      )

  @doc "Whether the form asks for an address: a crawl and a feed."
  @spec addressed?(map()) :: boolean()
  def addressed?(state), do: kind(state) in @addressed

  @doc "Whether the form asks how far a crawl follows links."
  @spec crawl?(map()) :: boolean()
  def crawl?(state), do: kind(state) == "crawl"

  @doc "Whether the form asks for a folder of the media library."
  @spec folder?(map()) :: boolean()
  def folder?(state), do: kind(state) == "folder"

  defp kind(state), do: FormState.value(state, :kind, "feed")

  @doc "\"Read it\": every hour, every night at 03:00, every Monday."
  @spec every_options() :: [{String.t(), String.t()}]
  def every_options,
    do: [
      {gettext("Every hour"), "hour"},
      {gettext("Every night at 03:00"), "night"},
      {gettext("Every Monday"), "week"}
    ]

  @doc "\"Follow links\": only this page, 2 links deep on the same site, the whole site."
  @spec depth_options() :: [{String.t(), String.t()}]
  def depth_options,
    do: [
      {gettext("Only this page"), "page"},
      {gettext("2 links deep, same site"), "near"},
      {gettext("The whole site, up to 500 pages"), "site"}
    ]

  @doc "\"Folder\": the folders of the form's site the person may read, by their path. One read."
  @spec folder_options(map()) :: [{String.t(), String.t()}]
  def folder_options(state),
    do: Folder.folders(Map.get(state, :current_user), Pickers.site_id(state))

  @doc "\"Put the notes in\": the memories the person may add notes to on the form's site. One read."
  @spec memory_options(map()) :: [{String.t(), String.t()}]
  def memory_options(state) do
    state
    |> Map.get(:current_user)
    |> NoteForm.writable(Pickers.site_id(state))
    |> Enum.map(
      &{Pickers.memory_name(&1) <> " · " <> String.downcase(NoteForm.kind_text(&1.kind)), &1.id}
    )
  end

  @doc "What a schedule is called on the page."
  @spec every_text(atom()) :: String.t()
  def every_text(:hour), do: gettext("Read every hour")
  def every_text(:week), do: gettext("Read every Monday")
  def every_text(_night), do: gettext("Read every night at 03:00")
end
