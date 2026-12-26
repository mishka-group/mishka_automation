# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.KeptNote do
  @moduledoc """
  What became of the note a Keep a note step kept, on the run's page: "This note waits for a person,
  so search does not find it yet.", with a press to its card in Decisions, or to the note when the
  reader may not see the card. It is read as the page is drawn, so once somebody shared the note the
  line says so.

  The note is the one the step handed on (`note_id` of `MishkaAutomation.StepType.KnowledgeSave`).
  Nothing is said of a step that kept none, of one from before it handed the id on, or of a note the
  reader may not read.

  Queries: none for a step of another type; one for the note, and for one that waits its open
  request with its card.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{KnowledgeNote, KnowledgeShareRequest}
  alias MishkaAutomationWeb.Routes

  @typedoc "The line of a note: what it says, and where its press leads."
  @type t :: %{state: atom(), said: String.t(), press: String.t(), path: String.t()}

  @doc "The id of the note the shown `step` handed on, or nil."
  @spec id(map() | nil) :: String.t() | nil
  def id(%{type: "knowledge.save", step_run: %{output: %{"note_id" => id}}})
      when is_binary(id) and id != "",
      do: id

  def id(_step), do: nil

  @doc "The line of the note the shown `step` kept on the site `site_id`, as `actor` may read it."
  @spec read(map() | nil, String.t(), map()) :: t() | nil
  def read(step, site_id, actor) do
    with id when is_binary(id) <- id(step),
         {:ok, %{} = note} <- note(id, actor: actor, tenant: site_id) do
      drawn(note, step.step_run.output["waits"] == true, actor: actor, tenant: site_id)
    else
      _none -> nil
    end
  end

  defp note(id, opts) do
    KnowledgeNote
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id, :state])
    |> Ash.read_one(opts)
  end

  defp drawn(%{state: :needs_approval} = note, _waited?, opts) do
    said = gettext("This note waits for a person, so search does not find it yet.")

    case card(note.id, opts) do
      nil ->
        to_note(note, said)

      card_id ->
        %{
          to_note(note, said)
          | press: gettext("Open its card"),
            path: Routes.decisions_path(card_id)
        }
    end
  end

  defp drawn(%{state: :fresh} = note, true, _opts),
    do: to_note(note, gettext("Somebody shared this note, so search finds it."))

  defp drawn(%{state: :fresh} = note, false, _opts),
    do: to_note(note, gettext("This note is kept, and search finds it."))

  defp drawn(note, _waited?, _opts), do: to_note(note, gettext("This note was marked old."))

  defp to_note(note, said),
    do: %{
      state: note.state,
      said: said,
      press: gettext("Open the note"),
      path: Routes.knowledge_note_path(note.id)
    }

  # Its open request's card, when the reader may see both.
  defp card(note_id, opts) do
    KnowledgeShareRequest
    |> Ash.Query.filter(note_id == ^note_id and state == :open)
    |> Ash.Query.select([:id, :card_id])
    |> Ash.Query.load(card: [:id])
    |> Ash.Query.limit(1)
    |> Ash.read_one(opts)
    |> case do
      {:ok, %{card: %{id: id}}} -> id
      _none -> nil
    end
  end

  attr(:note, :map, default: nil, doc: "of `read/3`")

  @doc "The line under the step's head; nothing without a note."
  def line(assigns) do
    ~H"""
    <p
      :if={@note}
      class={[
        "m-0 mt-3 flex flex-wrap items-center gap-x-2 gap-y-1 rounded-[10px] border px-3 py-2 text-[12.5px] font-semibold",
        (@note.state == :needs_approval && "border-[#f0dcb4] bg-[#fdf6e7] text-[#7a5410]") ||
          "border-[#ecebe6] bg-[#faf9f6] text-[#3a382f]"
      ]}
      data-testid="run-kept-note"
      data-state={@note.state}
    >
      <span>{@note.said}</span>
      <.link
        navigate={@note.path}
        class="font-bold text-[#4f4bcc] no-underline"
        data-testid="run-kept-note-open"
      >
        {@note.press}
      </.link>
    </p>
    """
  end
end
