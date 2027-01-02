# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.TidyActions do
  @moduledoc """
  "Clean what is here" beside the notes of a memory on the Knowledge page (`MishkaAutomation.Knowledge.Tidy`), as the person
  on the page on the memory's own site, for a master on All sites too: the press reads what would change, off the page's process (`read/2`), the window says it
  (`ask/3`), and yes queues the job (`run/3` with `:clean`). Undo queues it back (`:undo_clean`). The header follows the
  memory's broadcast while the job runs.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 2]

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Capture, LeftOut, Tidy}
  alias MishkaAutomation.{KnowledgeMemory, Scope}
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaCmsCoreWeb.Live.Admin.Ask
  alias MishkaGervaz.Toast

  @doc "Reads what cleaning memory `id` would change; the answer comes to `handle_async/3` as `:knowledge_tidy`."
  @spec read(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def read(%{assigns: %{tidying: nil, reader: reader}} = socket, id) do
    socket
    |> assign(tidying: id)
    |> MishkaGervaz.Messages.start_async(:knowledge_tidy, fn ->
      with {:ok, %{site_id: site_id} = memory} <- memory(reader, id),
           do: {:ok, memory, Tidy.preview(memory.id, site_id, Scope.on_site(reader, site_id))}
    end)
  end

  def read(socket, _id), do: socket

  @doc "Asks with what was read."
  @spec ask(Phoenix.LiveView.Socket.t(), KnowledgeMemory.t(), Tidy.preview()) ::
          Phoenix.LiveView.Socket.t()
  def ask(socket, memory, preview) do
    confirm = [
      title: gettext("Clean the notes of \"{$name}\"?", name: memory.name),
      body: said(preview),
      confirm_label: gettext("Clean them")
    ]

    Ask.ask(socket, confirm, memory, "knowledge_do_clean", %{"id" => memory.id})
  end

  @doc "Queues the cleaning of memory `id` (`:clean`) or its undoing (`:undo_clean`)."
  @spec run(Phoenix.LiveView.Socket.t(), String.t(), :clean | :undo_clean) ::
          Phoenix.LiveView.Socket.t()
  def run(%{assigns: %{reader: reader}} = socket, id, action) do
    with {:ok, %{site_id: site_id} = memory} <- memory(reader, id),
         opts = [actor: Scope.on_site(reader, site_id), tenant: site_id],
         {:ok, _asked} <- memory |> Ash.Changeset.for_update(action, %{}, opts) |> Ash.update() do
      Toast.push(socket, :info, gettext("It runs in the background. This page follows it."))
    else
      {:error, error} -> Toast.push(socket, :warn, Capture.sentence(error))
    end
  end

  # The memory as the reader may read it: another site's is not found for a site admin.
  defp memory(reader, id) do
    KnowledgeMemory
    |> Scope.reading(reader, reader.site_id)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one(not_found_error?: true)
  end

  @doc """
  What a cleaning would change, in plain sentences.

      iex> MishkaAutomationWeb.Knowledge.TidyActions.said(%{notes: 0, changed: 0, whys: %{}, examples: []})
      "No captured note is here. Notes a person typed are never cleaned."
  """
  @spec said(Tidy.preview()) :: String.t()
  def said(%{notes: 0}),
    do: gettext("No captured note is here. Notes a person typed are never cleaned.")

  def said(%{changed: 0} = preview) do
    gettext(
      "Nothing is left out of its {$notes}. They are cut into pieces again, so short pieces join and the same words are kept once.",
      notes: Words.notes(preview.notes)
    )
  end

  def said(preview) do
    [
      gettext("Captured here: {$notes}. To be cleaned: {$n}.",
        notes: Words.notes(preview.notes),
        n: preview.changed
      ),
      whys(preview.whys),
      example(preview.examples),
      gettext(
        "Each gets a new version, so you can undo it. Notes a person typed are not touched, and all are cut into pieces again."
      )
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" ")
  end

  defp whys(whys) when whys == %{}, do: nil

  defp whys(whys) do
    left_out =
      whys
      |> Enum.sort_by(fn {why, count} -> {-count, why} end)
      |> Enum.map_join(", ", fn {why, count} -> "#{count} × #{LeftOut.why(why)}" end)

    gettext("Left out: {$whys}.", whys: left_out)
  end

  defp example([%{title: title, text: text} | _more]) do
    gettext(~s(For example "{$text}" in "{$title}".),
      text: String.slice(text, 0, 80),
      title: title
    )
  end

  defp example([]), do: nil
end
