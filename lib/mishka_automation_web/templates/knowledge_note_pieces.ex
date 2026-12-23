# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeNotePieces do
  @moduledoc """
  "Its pieces" on a note's Text tab (#234, #236, design board Note), the template of
  `MishkaAutomation.KnowledgePiece`'s `:knowledge_note_pieces` table: each piece's place, its
  first words, its size in tokens and its state in the site's live space, "done" once it has its
  vector, "embedding" while it waits for one, or "full text" when the site embeds nothing
  (`MishkaAutomation.Knowledge.Spaces.live/1`, read from the node's cache, no query).

  ## Test ids

  `knowledge-note-pieces-rows`, `knowledge-note-piece` (with `data-state`: `embedded`,
  `waiting` or `words`), `knowledge-note-pieces-skeleton`, `knowledge-note-pieces-empty`,
  `knowledge-note-pieces-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomation.Knowledge.Spaces
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaGervaz.Table.Templates.Shared

  @grid "grid grid-cols-[70px_minmax(0,1fr)_100px_130px] items-center gap-x-3"

  @impl true
  def name, do: :knowledge_note_pieces

  @impl true
  def label, do: gettext("Its pieces")

  @impl true
  def icon, do: "hero-squares-2x2"

  @impl true
  def description, do: gettext("The pieces of one note and whether each is embedded")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assigns
      |> assign(:loading?, state.loading == :loading and state.loading_type != :more)
      |> assign(:grid, @grid)

    ~H"""
    <div id={@static.id} data-testid="knowledge-note-pieces-rows">
      <div class={[
        @grid,
        "border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2 text-[11px] font-bold uppercase tracking-[0.04em] text-[#6f6d68]"
      ]}>
        <span>{gettext("Piece")}</span>
        <span>{gettext("First words")}</span>
        <span class="text-right">{gettext("Size")}</span>
        <span>{gettext("Embedded")}</span>
      </div>
      <div
        :if={@loading?}
        class="mk-late flex flex-col gap-1 px-5 py-2"
        data-testid="knowledge-note-pieces-skeleton"
      >
        <span :for={_ <- 1..3} class="mk-skel h-8 rounded-lg"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col", @loading? && "mk-stale"]}
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
          myself={@myself}
        />
      </div>
      <div
        :if={@empty? and !@failed? and !@loading?}
        class="px-5 py-6 text-center"
        data-testid="knowledge-note-pieces-empty"
      >
        <div class="text-[13px] font-bold text-[#17161a]">{gettext("No pieces yet")}</div>
        <div class="mt-1 text-xs font-medium text-[#6f6d68]">
          {gettext("They show here once the note is cut, a moment after it is saved.")}
        </div>
      </div>
      <div
        :if={@state.has_more?}
        class="flex justify-center py-2"
        data-testid="knowledge-note-pieces-more"
      >
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    piece = assigns.record
    piece_state = state_of(piece, Spaces.live(piece.site_id))

    assigns =
      assigns
      |> assign(:grid, @grid)
      |> assign(:piece_state, piece_state)

    ~H"""
    <div
      id={@id}
      class={[
        @grid,
        "border-t border-[#f0efea] px-5 py-[11px] text-[12.5px] first:border-t-0"
      ]}
      data-testid="knowledge-note-piece"
      data-state={@piece_state}
    >
      <span class={["font-semibold text-[#17161a]", Components.mono_font()]}>
        #{@record.place + 1}
      </span>
      <span class="truncate font-medium text-[#3a382f]">{first_words(@record.text)}</span>
      <span class={["text-right text-[#5c5a54]", Components.mono_font()]}>
        {gettext("{$n} tokens", n: @record.tokens)}
      </span>
      <span>
        <span class={[
          "inline-flex whitespace-nowrap rounded-[20px] px-[9px] py-[3px] text-[10.5px] font-bold",
          pill(@piece_state)
        ]}>
          {state_text(@piece_state)}
        </span>
      </span>
    </div>
    """
  end

  @doc """
  A piece's state in the site's live space: `:embedded` once it has its vector, `:waiting`
  while it has none, `:words` when the site has no live space.
  """
  @spec state_of(map(), map() | nil) :: :embedded | :waiting | :words
  def state_of(_piece, nil), do: :words
  def state_of(%{embedded: true}, _space), do: :embedded
  def state_of(_piece, _space), do: :waiting

  defp state_text(:embedded), do: gettext("done")
  defp state_text(:waiting), do: gettext("embedding")
  defp state_text(:words), do: gettext("full text")

  defp pill(:embedded), do: "bg-[#edf7f1] text-[#177a53]"
  defp pill(:waiting), do: "bg-[#f2f1fc] text-[#4f4bcc]"
  defp pill(:words), do: "bg-[#f3f2ee] text-[#5c5a54]"

  defp first_words(text) when is_binary(text), do: String.slice(text, 0, 160)
  defp first_words(_text), do: ""

  @impl true
  def render_loading(assigns) do
    ~H"""
    <div class="mk-late flex flex-col gap-1 px-5 py-2" data-testid="knowledge-note-pieces-skeleton">
      <span :for={_ <- 1..3} class="mk-skel h-8 rounded-lg"></span>
    </div>
    """
  end
end
