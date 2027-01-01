# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Versions do
  @moduledoc """
  The Versions tab of One workflow (#56): one card per version, newest first, the view `:cards` of
  `MishkaAutomation.Resources.Fragments.VersionTable`, six at a time with "Show older versions",
  which reads only the next ones. A card says its label, Live or Older, the note it was published with, who and when,
  what it changed against the one before (`MishkaAutomation.Version`'s `changes`), and its
  buttons. A version that was never live says on how many of the runs it is, or that it is on none, with what
  its runs came to (`MishkaAutomation.Learning.Share`), and cannot be rolled back to. "What is in it" and "Compare with live" open the page's version drawer; "Roll back to
  it" asks the page why first. A workflow never published shows its draft as the one card, and one whose
  draft has changes that are not published shows it first.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.Share
  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.Workflow.Readable
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Templates.{VersionCards, WorkflowParts}
  alias MishkaAutomationWeb.Trust.When
  alias MishkaAutomationWeb.Workflow.Page
  alias MishkaGervaz.Table

  @table "workflow-versions-table"

  # A version published or made live meanwhile comes in by itself. What a share of the runs came to
  # moves with no such event, so its card is read again.
  @impl true
  def update(%{changed: true}, %{assigns: %{workflow: workflow}} = socket) do
    if id = workflow.candidate_version_id,
      do: send_update(Table.Web.Live, id: table_id(workflow), touch: [id])

    {:ok, socket}
  end

  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(assigns, socket),
    do: {:ok, assign(socket, workflow: assigns.record, context: assigns.context)}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex flex-col gap-3" data-testid="workflow-versions">
      <.draft_card
        :if={is_nil(@workflow.last_number) or WorkflowParts.unpublished?(@workflow)}
        workflow={@workflow}
      />
      <.live_component
        :if={@workflow.last_number}
        module={Table.Web.Live}
        id={table_id(@workflow)}
        resource={MishkaAutomation.Version}
        current_user={@context.actor}
        view={:cards}
        template={VersionCards}
        fixed_filters={%{workflow: @workflow.id, site: @workflow.site_id}}
      />
    </div>
    """
  end

  # Archiving it and restoring it change the buttons of every card, so the list is read afresh.
  defp table_id(%{state: :archived}), do: @table <> "-archived"
  defp table_id(_workflow), do: @table

  attr(:workflow, :map, required: true)

  defp draft_card(assigns) do
    live? = WorkflowParts.unpublished?(assigns.workflow)

    assigns =
      assign(assigns,
        live?: live?,
        changes: if(live?, do: [], else: VersionChanges.diff(nil, Readable.of(assigns.workflow)))
      )

    ~H"""
    <section class="rounded-2xl border border-[#ecebe6] bg-white p-5" data-testid="version-draft">
      <div class="flex flex-wrap items-center gap-3">
        <span class={["text-[20px] font-semibold tracking-[-0.02em]", Components.space_font()]}>
          {gettext("Draft")}
        </span>
        <.tag kind={:draft} />
        <div class="min-w-0 flex-[1_1_320px]">
          <div class="text-[13.5px] font-bold text-[#17161a]">
            {if @live?,
              do: gettext("The draft has changes that are not published."),
              else: gettext("The first draft. It was never published.")}
          </div>
        </div>
        <.chips changes={@changes} />
        <Components.action_button
          phx-click="open_version"
          phx-value-id="draft"
          data-testid="version-open-draft"
        >
          {if @live?, do: gettext("Compare with live"), else: gettext("What is in it")}
        </Components.action_button>
      </div>
    </section>
    """
  end

  attr(:version, :map,
    required: true,
    doc: "as the action `:cards` of `MishkaAutomation.Version` reads it"
  )

  attr(:user, :map, required: true)

  @doc "The card of one version, as `MishkaAutomationWeb.Templates.VersionCards` lists them."
  def card(%{version: version} = assigns) do
    assigns =
      assign(assigns,
        kind: kind(version),
        tried: tried(version),
        evals: evals(version.evals),
        publisher?: WorkflowParts.may?(version, assigns.user, :publisher)
      )

    ~H"""
    <section
      class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid={"version-#{@version.number}"}
    >
      <div class="flex flex-wrap items-center gap-3">
        <span class={[
          "text-[20px] font-semibold tracking-[-0.02em] text-[#17161a]",
          Components.space_font()
        ]}>
          v{@version.number}
        </span>
        <.tag kind={@kind} share={@version.shares} />
        <div class="min-w-0 flex-[1_1_320px]">
          <div class="text-[13.5px] font-bold text-[#17161a]">
            {@version.note || @tried || gettext("No note was written.")}
          </div>
          <div
            class="mt-0.5 text-xs font-medium text-[#6f6d68]"
            title={When.title(@version.published_at, @version.site_id)}
          >
            {WorkflowParts.published_by_name(@version)} · {When.text(
              @version.published_at,
              @version.site_id
            )}
          </div>
        </div>
        <div class="flex flex-wrap gap-1.5">
          <.chips changes={@version.changes} total={@version.step_count} />
          <span
            :if={@evals}
            class={[
              "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[7px] border px-2 py-[3px] text-[11px] font-semibold",
              @evals.class
            ]}
            title={@evals.why}
            data-testid="version-evals"
            data-said={@evals.said}
          >
            {gettext("evals: {$result}", result: @evals.text)}
          </span>
        </div>
        <div class="flex gap-1.5">
          <Components.action_button
            phx-click="open_version"
            phx-value-id={@version.id}
            data-testid={"version-#{@version.number}-open"}
          >
            {if @kind == :live, do: gettext("What is in it"), else: gettext("Compare with live")}
          </Components.action_button>
          <Components.action_button
            :if={@kind == :older and @publisher?}
            why={WorkflowParts.rests(%{state: @version.workflow_state})}
            phx-click="roll_back"
            phx-value-id={@version.id}
            data-testid={"version-#{@version.number}-back"}
          >
            {gettext("Roll back to it")}
          </Components.action_button>
        </div>
      </div>
    </section>
    """
  end

  # What its examples said before it was published; none for a version nothing asked them for. What was
  # not checked is grey, never green.
  defp evals(nil), do: nil

  defp evals(%{"said" => said} = kept) do
    %{
      said: said,
      text: passed(kept),
      why: kept["anyway"] && gettext("It went live anyway: {$reason}", reason: kept["anyway"]),
      class: evals_class(said)
    }
  end

  defp passed(%{"said" => "not_checked"}), do: gettext("not checked")
  defp passed(kept), do: Words.passed(kept)

  defp evals_class("open"), do: "border-[#cfe9dc] bg-[#edf7f1] text-[#177a53]"
  defp evals_class("warn"), do: "border-[#f2dfb3] bg-[#fdf3dc] text-[#8a5a00]"
  defp evals_class("stop"), do: "border-[#f0c9d3] bg-[#fdf1f4] text-[#a5294a]"
  defp evals_class(_not_checked), do: "border-[#ecebe6] bg-[#faf9f6] text-[#5c5a54]"

  defp kind(%{live?: true}), do: :live
  defp kind(%{candidate: true}), do: :tried
  defp kind(_version), do: :older

  # What a version that was never live came to, or why it has no share any more.
  defp tried(%{candidate: true, share: %{state: :running} = share}),
    do: share |> Share.counts() |> Share.says()

  defp tried(%{candidate: true, share: %{why: why}}), do: why
  defp tried(_version), do: nil

  attr(:kind, :atom, required: true)
  attr(:share, :integer, default: nil)

  defp tag(assigns) do
    ~H"""
    <Components.pill entry={tag_entry(@kind, @share)} testid="version-tag" />
    """
  end

  defp tag_entry(:tried, share),
    do: %{
      label: Page.share_word(share),
      bg: "bg-[#f2f1fc]",
      fg: "text-[#4f4bcc]",
      dot: "bg-[#5b57d6]"
    }

  defp tag_entry(:live, _share),
    do: %{label: gettext("Live"), bg: "bg-[#e9f6ef]", fg: "text-[#177a53]", dot: "bg-[#1f9d6b]"}

  defp tag_entry(:older, _share),
    do: %{label: gettext("Older"), bg: "bg-[#f2f1ec]", fg: "text-[#5c5a54]", dot: "bg-[#a8a5a0]"}

  defp tag_entry(:draft, _share),
    do: %{label: gettext("Draft"), bg: "bg-[#f2f1ec]", fg: "text-[#5c5a54]", dot: "bg-[#d6d3cb]"}

  attr(:changes, :list, required: true)
  attr(:total, :integer, default: nil)

  @doc "The chips of what a version changed."
  def chips(assigns) do
    ~H"""
    <div class="flex flex-wrap gap-1.5" data-testid="version-changes">
      <Components.chip :for={change <- @changes}>{change_words(change)}</Components.chip>
      <Components.chip :if={@total}>
        {gettext(
          ".input {$count :number}\n.match $count\none {{{$count} step}}\n* {{{$count} steps}}",
          count: @total
        )}
      </Components.chip>
    </div>
    """
  end

  @doc ~s(The words of one change: "1 step added", "the trigger changed".)
  @spec change_words(map()) :: String.t()
  def change_words(%{kind: :steps_added, count: n}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} step added}}\n* {{{$count} steps added}}",
        count: n
      )

  def change_words(%{kind: :steps_removed, count: n}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} step removed}}\n* {{{$count} steps removed}}",
        count: n
      )

  def change_words(%{kind: :steps_changed, count: n}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{{$count} step changed}}\n* {{{$count} steps changed}}",
        count: n
      )

  def change_words(%{kind: :trigger_changed}), do: gettext("the trigger changed")
  def change_words(%{kind: :pipes_changed}), do: gettext("its pipes changed")
  def change_words(%{kind: :settings_changed}), do: gettext("its settings changed")
  def change_words(%{kind: :about_changed}), do: gettext("its description changed")
end
