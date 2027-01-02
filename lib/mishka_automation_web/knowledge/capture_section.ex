# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.CaptureSection do
  @moduledoc """
  Capture, the Knowledge page's section beside Find by meaning (#237, design board Knowledge):
  what the person has, a link, a pasted text, a file or a chat message, in one gervaz form
  (`MishkaAutomation.Knowledge.Page.CaptureForm`), the six steps of their capture as it goes
  (Fetch or Read, Clean, Summarize, Tag, Embed, Ask where it belongs), the question where it belongs
  once it asks, "Captured today" (`MishkaAutomation.KnowledgeCapture`'s
  `:knowledge_captured_today`, `MishkaAutomationWeb.Templates.KnowledgeCapturedToday`), and
  "Sources that capture by themselves" (`MishkaAutomation.KnowledgeSource`'s `:knowledge_sources`,
  `MishkaAutomationWeb.Templates.KnowledgeSourceRows`, #238), whose Add a source sends the page
  `knowledge_add_source`.

  It is drawn with the page's `context` (`MishkaAutomationWeb.Knowledge.Sections`) and these of
  its own: `capture`, the `Phoenix.LiveView.AsyncResult` of the person's capture under way
  (`MishkaAutomation.Knowledge.Capture.current/2`, `nil` for none); `capture_error`, the sentence
  of the last one that could not be captured, until the next Save (the form, mounted with
  `notify_failed`, tells the page of a refused one); `capture_kept`, the note a saved link is kept in
  already (`MishkaAutomation.Knowledge.Page.CaptureForm.Save`), shown with Open it and Keep
  another copy, which sends the page `knowledge_capture_again`; `capture_round`, which starts the form over once a
  capture found its place; `capture_source`, the kind of the last Save (`link` at first), which
  the form starts over on, so after a Save the person stays on the kind they picked, the box
  emptied. A press sends the page `knowledge_capture_busy` (Save while one is
  under way), `knowledge_capture_place` with `place` (`workflow`, `project`, `personal`,
  `site`) or `knowledge_capture_cancel` (Cancel: nothing is kept).

  ## Test ids

  `knowledge-capture` with `knowledge-capture-save` (`data-busy`), `knowledge-capture-error`,
  `knowledge-capture-kept` with `knowledge-capture-kept-open` and `knowledge-capture-again`,
  `knowledge-capture-steps` with each `knowledge-capture-step` (`data-key`, `data-state`),
  `knowledge-capture-ask` with `knowledge-capture-told` (what was done to it,
  `MishkaAutomation.Knowledge.Capture.told/2`), each `knowledge-capture-place` (`data-place`) and
  `knowledge-capture-cancel`,
  `knowledge-add-source`, and the rows' (`MishkaAutomationWeb.Templates.KnowledgeCapturedToday`,
  `MishkaAutomationWeb.Templates.KnowledgeSourceRows`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Html
  alias MishkaAutomation.Knowledge.{Capture, Share}
  alias MishkaAutomation.Knowledge.Page.CaptureForm
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Knowledge.{Sections, Words}
  alias MishkaGervaz.UIAdapters.Tailwind

  @h2 "m-0 text-[15px] font-semibold tracking-[-0.01em] text-[#17161a]"
  @sub "text-[12.5px] font-medium leading-[1.5] text-[#6f6d68]"
  @lbl "text-[10.5px] font-bold uppercase tracking-[0.06em] text-[#8a877f]"

  attr(:sentence, :string, default: nil)
  attr(:may?, :boolean, required: true)

  @doc """
  What to do where `sentence` says that a page is over the size its site reads
  (`MishkaAutomation.Html.over?/1`): the way to the setting for who may change it, else whom to ask. Nothing for
  another sentence.
  """
  def page_size(assigns) do
    ~H"""
    <%= if Html.over?(@sentence) do %>
      <.link
        :if={@may?}
        navigate={MishkaAutomationWeb.Routes.settings_path("limits")}
        class="font-bold text-[#4f4bcc] underline"
        data-testid="knowledge-page-size"
      >
        {gettext("Open the limits")}
      </.link>
      <span :if={!@may?} data-testid="knowledge-page-size-ask">
        {gettext("Ask someone who may change Automation's settings.")}
      </span>
    <% end %>
    """
  end

  @doc "The section: the form, its six steps, the question where it belongs and Captured today."
  def capture(assigns) do
    capture = under_way(assigns.context[:capture])

    assigns =
      assign(assigns,
        under_way: capture,
        steps: steps(capture),
        asking?: match?(%{state: :asking}, capture),
        error: assigns.context[:capture_error],
        kept: assigns.context[:capture_kept],
        round: assigns.context[:capture_round] || 0,
        source: assigns.context[:capture_source] || "link"
      )

    ~H"""
    <section
      id="knowledge-capture"
      tabindex="-1"
      class="group/capture h-full scroll-mt-4 outline-none rounded-2xl border border-[#dcdbf5] bg-[#faf9ff] p-5"
      data-testid="knowledge-capture"
    >
      <div class="flex items-center justify-between gap-2.5">
        <h2 class={h2()}>{gettext("Capture")}</h2>
        <span class={sub()}>{gettext("Nothing is shared wider until a person says so")}</span>
      </div>

      <div class="mt-3 flex items-end gap-2 max-[640px]:flex-col max-[640px]:items-stretch">
        <div class="min-w-0 flex-auto">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={"knowledge-capture-form-#{@round}"}
            resource={CaptureForm}
            current_user={@context.actor}
            defaults={capture_defaults(@source, @context.site_id)}
            navigation={:free}
            submit={:external}
            notify_dirty
            notify_failed={true}
          />
        </div>
        <.save under_way={@under_way} asking?={@asking?} round={@round} />
      </div>

      <div
        :if={@error}
        role="alert"
        class="mk-in mt-1.5 text-[11.5px] font-bold text-[#a23a52]"
        data-testid="knowledge-capture-error"
      >
        {@error}
        <.page_size sentence={@error} may?={@context.may.settings?} />
      </div>

      <div
        :if={@kept && is_nil(@under_way)}
        role="status"
        class="mk-in mt-3 rounded-[13px] border border-[#f0e1b8] bg-[#fffdf6] px-3.5 py-3"
        data-testid="knowledge-capture-kept"
      >
        <div class="text-[12.5px] font-bold text-[#17161a]">
          {gettext("This link is kept already, as \"{$title}\" in {$memory}.",
            title: @kept.title,
            memory: @kept.memory
          )}
        </div>
        <div class={[sub(), "mt-0.5 text-[11.5px]"]}>
          {gettext("Open the note you have, or keep another copy of the page as it is now.")}
        </div>
        <div class="mt-[9px] flex flex-wrap gap-[7px]">
          <.link
            navigate={MishkaAutomationWeb.Routes.knowledge_note_path(@kept.id)}
            class="mk-b2 inline-flex h-8 items-center rounded-[10px] border border-[#c3c1f0] bg-[#f2f1fc] px-[13px] text-[12.5px] font-bold text-[#4f4bcc] no-underline"
            data-testid="knowledge-capture-kept-open"
          >
            {gettext("Open it")}
          </.link>
          <button
            type="button"
            phx-click="knowledge_capture_again"
            class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#f0e1b8] bg-[#fdf8ea] px-[13px] text-[12.5px] font-bold text-[#7a5200] phx-click-loading:cursor-wait phx-click-loading:opacity-60"
            data-testid="knowledge-capture-again"
          >
            {gettext("Keep another copy")}
          </button>
        </div>
      </div>

      <ol class="m-0 mt-4 flex list-none items-start p-0" data-testid="knowledge-capture-steps">
        <li
          :for={{step, index} <- Enum.with_index(@steps)}
          class="flex flex-1 basis-0 flex-col items-center gap-1.5"
          title={step.said}
          data-testid="knowledge-capture-step"
          data-key={step.key}
          data-state={step.state}
        >
          <div class="flex w-full items-center">
            <span class={[
              "h-0.5 flex-1 basis-0 transition-[background] duration-[400ms]",
              left(step, index)
            ]}></span>
            <span class={[
              "grid size-6 flex-none place-items-center rounded-full border-2 text-[10.5px] font-extrabold transition-[background,border-color] duration-[400ms]",
              circle(step),
              pulse(step, @asking?)
            ]}>
              {mark(step, index)}
            </span>
            <span class={[
              "h-0.5 flex-1 basis-0 transition-[background] duration-[400ms]",
              right(step, index)
            ]}></span>
          </div>
          <span class={[
            "text-center text-[11px] font-bold",
            (step.state == "waiting" && "text-[#6f6d68]") || "text-[#17161a]"
          ]}>
            <%= if step[:picked] do %>
              <span class="group-has-[input[value=link]:checked]/capture:hidden">
                {Capture.label(step.key, "text")}
              </span>
              <span class="hidden group-has-[input[value=link]:checked]/capture:inline">
                {Capture.label(step.key, "link")}
              </span>
            <% else %>
              {step.label}
            <% end %>
          </span>
        </li>
      </ol>

      <div
        :if={@asking?}
        class="mk-in mt-3.5 rounded-[13px] border border-[#f0e1b8] bg-[#fffdf6] px-3.5 py-3"
        data-testid="knowledge-capture-ask"
      >
        <div class="text-[12.5px] font-bold text-[#17161a]">
          {gettext("Where does \"{$title}\" belong?", title: @under_way.title)}
        </div>
        <Components.site_label
          :if={is_nil(@context.site_id) && Words.site_name(@under_way.site_id)}
          name={Words.site_name(@under_way.site_id)}
          testid="knowledge-capture-site"
        />
        <div class={[sub(), "mt-0.5 text-[11.5px]"]}>
          <span data-testid="knowledge-capture-told">
            {Capture.told(@under_way, progress(@under_way))}
          </span>
          {ask_line(@under_way, @context.actor)}
        </div>
        <div
          :if={doubt = Capture.doubt(@under_way)}
          class="mt-1.5 text-[12px] font-bold text-[#7a5200]"
          data-testid="knowledge-capture-doubt"
        >
          {gettext("This looks like {$reason}. Keep it all the same, or press Cancel.", reason: doubt)}
        </div>
        <div :if={Capture.left_out?(@under_way)} class="mt-1.5 text-[12px] font-medium">
          <.link
            navigate={MishkaAutomationWeb.Routes.knowledge_note_path(@under_way.note_id)}
            class="font-bold text-[#4f4bcc] hover:underline"
            data-testid="knowledge-capture-see"
          >
            {gettext("See what was left out")}
          </.link>
        </div>
        <div
          :if={alike = Capture.alike(@under_way)}
          class="mt-2 flex flex-wrap items-center gap-x-2.5 gap-y-1.5 rounded-[10px] border border-[#e4e2f7] bg-[#faf9ff] px-3 py-2"
          data-testid="knowledge-capture-alike"
        >
          <span class="min-w-0 flex-auto text-[12px] font-medium text-[#3a382f] [overflow-wrap:anywhere]">
            {gettext("Looks like")}
            <.link
              navigate={MishkaAutomationWeb.Routes.knowledge_note_path(alike["note_id"])}
              class="font-bold text-[#4f4bcc] hover:underline"
            >
              {alike["title"]}
            </.link>
            · {gettext("{$same}% the same. Pick a place below to keep both.", same: alike["same"])}
          </span>
          <button
            :for={
              {event, testid, label} <- [
                {"knowledge_capture_replace", "knowledge-capture-replace",
                 gettext("Replace its text")},
                {"knowledge_capture_cancel", "knowledge-capture-skip", gettext("Skip this one")}
              ]
            }
            type="button"
            phx-click={event}
            phx-value-id={@under_way.id}
            class="mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border border-[#c3c1f0] bg-white px-[13px] text-[12px] font-bold text-[#4f4bcc] phx-click-loading:cursor-wait phx-click-loading:opacity-60"
            data-testid={testid}
          >
            {label}
          </button>
        </div>
        <div class="mt-[9px] flex flex-wrap gap-[7px]">
          <button
            :for={{place, label, asks?} <- places()}
            type="button"
            phx-click="knowledge_capture_place"
            phx-value-place={place}
            phx-value-id={@under_way.id}
            class={[
              "mk-b2 inline-flex h-8 cursor-pointer items-center rounded-[10px] border px-[13px] text-[12.5px] font-bold phx-click-loading:cursor-wait phx-click-loading:opacity-60",
              (asks? && "border-[#f0e1b8] bg-[#fdf8ea] text-[#7a5200]") ||
                "border-[#c3c1f0] bg-[#f2f1fc] text-[#4f4bcc]"
            ]}
            data-testid="knowledge-capture-place"
            data-place={place}
          >
            {label}
          </button>
          <button
            type="button"
            phx-click="knowledge_capture_cancel"
            phx-value-id={@under_way.id}
            class="ms-auto cursor-pointer self-center border-0 bg-transparent p-0 text-[12px] font-bold text-[#6f6d68] hover:underline phx-click-loading:cursor-wait phx-click-loading:opacity-60"
            data-testid="knowledge-capture-cancel"
          >
            {gettext("Cancel")}
          </button>
        </div>
      </div>

      <div class={["mt-4", lbl()]}>{gettext("Captured today")}</div>
      <div class="mt-[7px]">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={Sections.table_id("knowledge-captures-table", @context)}
          resource={MishkaAutomation.KnowledgeCapture}
          current_user={@context.actor}
        />
      </div>

      <div class="mt-4 flex items-center justify-between gap-2.5">
        <span class={lbl()}>{gettext("Sources that capture by themselves")}</span>
        <button
          type="button"
          phx-click="knowledge_add_source"
          class="cursor-pointer border-0 bg-transparent p-0 text-[12px] font-bold text-[#4f4bcc] hover:underline"
          data-testid="knowledge-add-source"
        >
          {gettext("Add a source")}
        </button>
      </div>
      <div class="mt-[7px]">
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={Sections.table_id("knowledge-sources-table", @context)}
          resource={MishkaAutomation.KnowledgeSource}
          current_user={@context.actor}
        />
      </div>
    </section>
    """
  end

  defp capture_defaults(source, nil), do: %{source: source}
  defp capture_defaults(source, site_id), do: %{source: source, site_id: site_id}

  attr(:under_way, :any, required: true)
  attr(:asking?, :boolean, required: true)
  attr(:round, :integer, required: true)

  defp save(%{under_way: nil} = assigns) do
    ~H"""
    <button
      type="submit"
      form={"knowledge-capture-form-#{@round}-form"}
      class={[button(), Tailwind.working_class()]}
      data-testid="knowledge-capture-save"
      data-busy="false"
    >
      <Tailwind.working label={gettext("Capturing…")}>{gettext("Save")}</Tailwind.working>
    </button>
    """
  end

  defp save(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="knowledge_capture_busy"
      class={[button(), "opacity-60"]}
      data-testid="knowledge-capture-save"
      data-busy="true"
    >
      {(@asking? && gettext("Save")) || gettext("Capturing…")}
    </button>
    """
  end

  defp button,
    do:
      "inline-flex h-[42px] flex-none items-center justify-center gap-2 rounded-[11px] bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white shadow-[0_5px_14px_rgba(79,75,204,0.28)] hover:opacity-95"

  @doc "The four answers to where a capture belongs: its place, its label, and whether it asks a person."
  @spec places() :: [{String.t(), String.t(), boolean()}]
  def places,
    do: [
      {"workflow", gettext("This workflow"), false},
      {"project", gettext("The project"), false},
      {"personal", gettext("Only me"), false},
      {"site", gettext("The whole site (asks a person)"), true}
    ]

  # A held note waits for a person: "Only me" is its owner's to say, and so is a project for
  # someone who may share notes.
  defp ask_line(capture, actor) do
    line = where_line(Capture.held?(capture), Share.may_share?(actor))
    line <> " " <> Words.share_reads()
  end

  defp where_line(held?, shares?) do
    case {held?, shares?} do
      {false, _shares?} ->
        gettext("Pick how far it reaches. Wider than the project asks a person.")

      {true, true} ->
        gettext(
          "No search finds it until you pick how far it reaches. Wider than the project asks a person."
        )

      {true, false} ->
        gettext(
          "No search finds it yet. Pick Only me and your own searches find it. Anything wider waits until a person who may share notes approves it."
        )
    end
  end

  defp under_way(%Phoenix.LiveView.AsyncResult{ok?: true, result: %{} = capture}), do: capture
  defp under_way(_async), do: nil

  # No capture under way: the six steps waiting, the first named by the kind picked in the form
  # (Fetch for a link, Read for the others), which the stylesheet reads from the checked segment.
  defp steps(nil),
    do:
      Enum.map(
        Capture.step_keys(),
        &%{
          key: &1,
          label: Capture.label(&1, "link"),
          state: "waiting",
          said: nil,
          picked: &1 == "fetch"
        }
      )

  defp steps(capture), do: Capture.shown(capture, progress(capture))

  defp progress(%{progress: %{} = progress}), do: progress
  defp progress(_capture), do: nil

  defp circle(%{state: "done"}), do: "border-[#1f9d6b] bg-[#1f9d6b] text-white"
  defp circle(%{state: "running"}), do: "border-[#5b57d6] bg-[#5b57d6] text-white"
  defp circle(%{state: "failed"}), do: "border-[#d98a9a] bg-[#fbe9ed] text-[#a23a52]"
  defp circle(_waiting), do: "border-[#dcdbf5] bg-white text-[#6f6d68]"

  defp pulse(%{state: "running", key: "place"}, true), do: "mk-pulse-a"
  defp pulse(%{state: "running"}, _asking?), do: "mk-pulse-i"
  defp pulse(_step, _asking?), do: nil

  defp mark(%{state: "done"}, _index), do: "✓"
  defp mark(%{state: "failed"}, _index), do: "!"
  defp mark(_step, index), do: Integer.to_string(index + 1)

  defp left(_step, 0), do: "bg-transparent"
  defp left(%{state: "waiting"}, _index), do: "bg-[#dcdbf5]"
  defp left(_step, _index), do: "bg-[#1f9d6b]"

  defp right(_step, 5), do: "bg-transparent"
  defp right(%{state: "done"}, _index), do: "bg-[#1f9d6b]"
  defp right(_step, _index), do: "bg-[#dcdbf5]"

  defp h2, do: [@h2, MishkaAutomationWeb.Components.space_font()]
  defp sub, do: @sub
  defp lbl, do: @lbl
end
