# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeShareRows do
  @moduledoc """
  Knowledge's "Asking to be shared wider" (#235), the template of
  `MishkaAutomation.KnowledgeShareRequest`'s `:knowledge_share_requests` table: one row for each
  open request, with its note's title (it opens the note), where it came from, where it is now,
  an arrow and where it asks to go, and the buttons **Approve** and **Keep narrow** for a person
  who may decide it (`decidable`); whoever asked sees **Take it back** instead. The title is said to
  who may read the note (`note_title`), anyone else reads "A note", and the title of a note
  kept for its writer alone opens it for them only. A new request slides in.

  The buttons send the page `knowledge_share_approve`, `knowledge_share_narrow` and
  `knowledge_share_take_back` with the request's `id`.

  ## Test ids

  `knowledge-share-rows`, `knowledge-share-row` (with `data-origin`, `data-to`),
  `knowledge-share-now`, `knowledge-share-want`, `knowledge-share-approve`,
  `knowledge-share-narrow`, `knowledge-share-take-back`, `knowledge-share-skeleton`,
  `knowledge-share-empty`, `knowledge-share-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Helpers, as: WebHelpers
  alias MishkaAutomationWeb.Knowledge.Words
  alias MishkaAutomationWeb.Templates.Helpers
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @b2 "mk-b2 inline-flex h-[30px] cursor-pointer items-center justify-center gap-1.5 rounded-[10px] border border-[#ecebe6] bg-white px-[13px] text-[12.5px] font-bold text-[#3a382f]"
  @chip "inline-flex items-center gap-1 rounded-full border border-[#ecebe6] bg-[#faf9f6] px-2 py-0.5 text-[11px] font-semibold text-[#5c5a54]"

  @impl true
  def name, do: :knowledge_share_rows

  @impl true
  def label, do: gettext("Asking to be shared wider")

  @impl true
  def icon, do: "hero-user-group"

  @impl true
  def description, do: gettext("The notes that ask to reach more runs, one row each")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="knowledge-share-rows">
      <div :if={@loading?} class="mk-late flex flex-col gap-2" data-testid="knowledge-share-skeleton">
        <span :for={_ <- 1..3} class="mk-skel h-[76px] rounded-xl"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-2", @loading? && "mk-stale"]}
      >
        <.render_item
          :for={{id, record} <- @stream}
          id={id}
          record={record}
          static={@static}
          state={@state}
        />
      </div>
      <div
        :if={@empty? and !@failed? and !@loading?}
        class="flex flex-col items-center gap-1.5 rounded-xl border border-dashed border-[#e1dfd8] px-3 py-[22px] text-center"
        data-testid="knowledge-share-empty"
      >
        <span class="flex size-9 items-center justify-center rounded-[10px] bg-[#edf7f1] text-[#177a53]">
          <Components.glyph name="check" size={17} stroke="2.2" />
        </span>
        <div class="text-[13px] font-bold text-[#17161a]">{gettext("No request is open")}</div>
        <div class="text-xs font-medium text-[#6f6d68]">
          {gettext("A note or a lesson that wants more readers shows here.")}
        </div>
      </div>
      <div :if={@state.has_more?} class="mt-2 flex justify-center" data-testid="knowledge-share-more">
        <Helpers.load_more static={@static} state={@state} myself={@myself} />
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    request = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(request))
      |> assign(:site, WebHelpers.row_site(request, assigns.state))
      |> assign(:decides?, request.decidable == true)
      |> assign(:asked?, request.asked_by_id == user_id(assigns.state.current_user))
      |> assign(:opens?, opens?(request, assigns.state.current_user))
      |> assign(:title, Words.share_title(request))
      |> assign(:from, Words.share_from(request))
      |> assign(:unasked, Words.share_unasked(request))
      |> assign(:now, Words.share_now(request))
      |> assign(:want, Words.share_want(request))

    ~H"""
    <div
      id={@id}
      class={[
        "grid grid-cols-[minmax(0,1fr)_auto] items-center gap-3 rounded-xl border border-[#f0efea] bg-[#faf9f6] px-[13px] py-[11px] max-[640px]:grid-cols-1",
        @new? && "[animation:mk-in_.3s]"
      ]}
      data-testid="knowledge-share-row"
      data-origin={@record.origin}
      data-to={@record.to_scope}
    >
      <div class="min-w-0">
        <.link
          :if={@opens?}
          navigate={Routes.knowledge_note_path(@record.note_id, "sharing")}
          class="block truncate text-[12.5px] font-bold text-[#17161a] no-underline"
          data-testid="knowledge-share-title"
        >
          {@title}
        </.link>
        <div
          :if={!@opens?}
          class="truncate text-[12.5px] font-bold text-[#17161a]"
          data-testid="knowledge-share-title"
        >
          {@title}
        </div>
        <div :if={@site} class="truncate">
          <Components.site_label name={@site} testid="knowledge-share-site" />
        </div>
        <div class="mt-0.5 text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]">{@from}</div>
        <div
          :if={@unasked}
          class="mt-0.5 text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]"
          data-testid="knowledge-share-unasked"
        >
          {@unasked}
        </div>
        <div class="mt-[7px] flex flex-wrap items-center gap-1.5">
          <span class={chip()} data-testid="knowledge-share-now">{@now}</span>
          <Components.glyph name="chevr" size={12} stroke="2" />
          <span
            class={[chip(), "border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]"]}
            data-testid="knowledge-share-want"
          >
            {@want}
          </span>
        </div>
      </div>
      <span class="inline-flex gap-1.5">
        <button
          :if={@decides?}
          type="button"
          phx-click="knowledge_share_approve"
          phx-value-id={@record.id}
          class={[b2(), "border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]"]}
          data-testid="knowledge-share-approve"
        >
          {gettext("Approve")}
        </button>
        <button
          :if={@decides?}
          type="button"
          phx-click="knowledge_share_narrow"
          phx-value-id={@record.id}
          class={b2()}
          data-testid="knowledge-share-narrow"
        >
          {gettext("Keep narrow")}
        </button>
        <button
          :if={@asked? and !@decides?}
          type="button"
          phx-click="knowledge_share_take_back"
          phx-value-id={@record.id}
          class={b2()}
          data-testid="knowledge-share-take-back"
        >
          {gettext("Take it back")}
        </button>
      </span>
    </div>
    """
  end

  # A note kept for one person alone opens for them only.
  defp opens?(%{note_scope: :personal, note_owner_id: owner}, user), do: owner == user_id(user)

  defp opens?(_request, _user), do: true

  defp user_id(%{id: id}), do: id
  defp user_id(_nobody), do: nil

  defp b2, do: @b2
  defp chip, do: @chip
end
