# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.KnowledgeRunReads do
  @moduledoc """
  Knowledge's "Read by runs today" (#233), the template of `MishkaAutomation.KnowledgeSearch`'s
  `:knowledge_runs_today` table: one line for each search a run step made today, with a green dot
  when it found something (grey for "nothing found"), its workflow and step, how many notes it
  found and its time. A line opens its run on that step. A new search slides in at the top.

  ## Test ids

  `knowledge-reads`, `knowledge-read` (with `data-hits`), `knowledge-reads-skeleton`,
  `knowledge-reads-empty`, `knowledge-reads-more`.
  """

  use MishkaCmsCoreWeb.TableTemplate

  table_template do
    features [:paginate]
  end

  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCoreWeb.TableTemplate
  alias MishkaGervaz.Table.Templates.Shared

  @impl true
  def name, do: :knowledge_run_reads

  @impl true
  def label, do: gettext("Read by runs today")

  @impl true
  def icon, do: "hero-book-open"

  @impl true
  def description, do: gettext("The searches run steps made today, one line each")

  @impl true
  def render(assigns) do
    state = assigns.state

    assigns =
      assign(assigns, :loading?, state.loading == :loading and state.loading_type != :more)

    ~H"""
    <div id={@static.id} data-testid="knowledge-reads">
      <div :if={@loading?} class="mk-late flex flex-col gap-1" data-testid="knowledge-reads-skeleton">
        <span :for={_ <- 1..4} class="mk-skel h-8 rounded-lg"></span>
      </div>
      <div :if={@failed?}>{render_error(assigns)}</div>
      <div
        id={"#{@static.id}-rows"}
        phx-update="stream"
        class={["flex flex-col gap-0.5", @loading? && "mk-stale"]}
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
        data-testid="knowledge-reads-empty"
      >
        <span class="flex size-9 items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[#5c5a54]">
          <Components.glyph name="book" size={17} />
        </span>
        <div class="text-[13px] font-bold text-[#17161a]">
          {gettext("No run read Knowledge today")}
        </div>
        <div class="text-xs font-medium text-[#6f6d68]">
          {gettext("A step that asks for memory shows here, with what it found.")}
        </div>
      </div>
      <div :if={@state.has_more?} class="mt-2 flex justify-center" data-testid="knowledge-reads-more">
        {Shared.render_load_more(assigns)}
      </div>
      {Shared.render_overlays(assigns)}
    </div>
    """
  end

  @impl true
  def render_item(assigns) do
    search = assigns.record

    assigns =
      assigns
      |> assign(:new?, TableTemplate.just_arrived?(search))
      |> assign(:workflow, workflow_name(search))

    ~H"""
    <.link
      id={@id}
      navigate={Routes.run_path(@record.run_id, step: @record.step_id)}
      class={[
        "mk-row flex items-center gap-2.5 rounded-lg p-1.5 text-[12.5px] text-inherit no-underline",
        @new? && "[animation:mk-in_.3s]"
      ]}
      data-testid="knowledge-read"
      data-hits={@record.hits}
    >
      <span class={[
        "size-2 flex-none rounded-full",
        (@record.hits > 0 && "bg-[#1f9d6b]") || "bg-[#cfcdc6]"
      ]}></span>
      <span class="min-w-0 flex-auto truncate font-semibold text-[#3a382f]">
        {Enum.join(Enum.reject([@workflow, @record.step_id], &(&1 in [nil, ""])), " · ")}
      </span>
      <span class="rounded-full border border-[#ecebe6] bg-[#faf9f6] px-2 py-0.5 text-[11px] font-semibold text-[#5c5a54]">
        {found(@record.hits)}
      </span>
      <span class={["text-[11px] text-[#6f6d68]", Components.mono_font()]}>
        {Calendar.strftime(@record.inserted_at, "%H:%M:%S")}
      </span>
    </.link>
    """
  end

  defp workflow_name(%{run: %{workflow: %{name: name}}}), do: name
  defp workflow_name(_search), do: gettext("A run")

  @doc ~s(What a search found, in the board's words: "3 notes", "1 note" or "nothing found".)
  @spec found(non_neg_integer()) :: String.t()
  def found(0), do: gettext("nothing found")

  def found(hits),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 note}}\n* {{{$count} notes}}",
        count: hits
      )
end
