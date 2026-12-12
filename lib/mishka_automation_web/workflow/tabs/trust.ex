# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Trust do
  @moduledoc """
  The "Trust and budget" tab of One workflow (#56), its level part (the owner's Question 1): the
  level with its rule, "Lower it" and "Ask to go up", the four levels with the current one marked,
  the evidence for the next level with the groups that have a level of their own
  (`group_levels/1`), "What it may do alone" at each level, its budget and its level
  history (`MishkaAutomation.LevelChange`).

  "Lower it" is the page's (`lower`): a window with the new level and why; at level 1 it only
  says so. "Ask to go up" is the page's too (`raise`): the window that asks a person who may
  raise it, when the rule holds, else what is missing in a toast. The evidence is measured from
  its runs (`MishkaAutomationWeb.Workflow.Page.evidence/1`); the budget comes from
  `MishkaAutomationWeb.Workflow.Sample`.

  What it may do alone (`rows/0`, `cell_word/1`) and the words of a level history entry
  (`entry_title/1`, `entry_note/2`, `entry_dot/1`) are shared with the builder's Level drawer
  (`MishkaAutomationWeb.Builder.RunLog.Level`) and with Trust and budgets' ledger. An entry the
  reader made says "By you", as Decisions says "You".
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.{Components, Design}
  alias MishkaAutomationWeb.Workflow.{Page, Sample}
  alias MishkaCmsCoreWeb.Live.Admin.Panel

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}
  def update(%{changed: true}, socket), do: {:ok, read(socket)}
  def update(%{retry: "history"}, socket), do: {:ok, read(socket)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(workflow: assigns.record, context: assigns.context)
      |> read()

    {:ok, new_socket}
  end

  defp read(socket) do
    %{id: id, site_id: site} = socket.assigns.workflow
    actor = socket.assigns.context.actor

    MishkaGervaz.Messages.assign_async(socket, :history, fn ->
      case MishkaAutomation.level_history(id, actor: actor, tenant: site, load: [:by_text]) do
        {:ok, rows} -> {:ok, %{history: rows}}
        {:error, reason} -> {:error, reason}
      end
    end)
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        may?: MishkaAutomation.Hooks.WorkflowPage.publisher?(assigns.context),
        rows: rows(),
        lane: Page.lane(assigns.workflow),
        me: assigns.context.actor && assigns.context.actor.id
      )

    assigns =
      assign(assigns,
        evidence: Page.evidence(assigns.workflow),
        budget: Sample.budget(assigns.workflow, assigns.lane),
        budget_rows: Sample.budget_rows(assigns.workflow, assigns.lane),
        group_levels: group_levels(assigns.workflow)
      )

    ~H"""
    <div
      class="grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)]"
      data-testid="workflow-trust"
    >
      <div class="flex min-w-0 flex-col gap-4">
        <section class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
          <div class="flex flex-wrap items-center justify-between gap-2.5">
            <div>
              <h2
                class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
                data-testid="trust-level"
              >
                {gettext("Level %{n}: %{rule}",
                  n: @workflow.level,
                  rule: Design.level(@workflow.level).rule
                )}
              </h2>
              <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
                {gettext(
                  "Freedom is earned from evidence. Going up needs a person, going down is instant."
                )}
              </div>
            </div>
            <div class="flex flex-wrap gap-2">
              <Components.action_button :if={@may?} phx-click="lower" data-testid="trust-lower">
                {gettext("Lower it")}
              </Components.action_button>
              <Components.action_button
                :if={@may?}
                variant={:primary}
                phx-click="raise"
                class={!@evidence.ask? && "opacity-50"}
                title={Page.why_not(@evidence)}
                data-testid="trust-raise"
                data-ready={to_string(@evidence.ask?)}
              >
                {gettext("Ask to go up")}
              </Components.action_button>
            </div>
          </div>
          <div class="mt-3.5 grid grid-cols-2 gap-2 sm:grid-cols-4">
            <div
              :for={level <- Design.levels()}
              class={[
                "rounded-[13px] border px-[11px] py-2.5",
                level == @workflow.level && "border-[#5b57d6] bg-[#faf9ff]",
                level < @workflow.level && "border-[#ecebe6] bg-[#f7f6f3]",
                level > @workflow.level && "border-[#ecebe6] bg-white"
              ]}
              data-testid={"trust-ladder-#{level}"}
              data-current={to_string(level == @workflow.level)}
            >
              <div class={[
                "text-[13.5px] font-semibold",
                Components.space_font(),
                level == @workflow.level && "text-[#4f4bcc]",
                level != @workflow.level && "text-[#17161a]"
              ]}>
                {Design.level(level).label}
              </div>
              <div class="mt-0.5 text-[11px] font-medium leading-[1.4] text-[#6f6d68]">
                {Design.level(level).rule}
              </div>
            </div>
          </div>
          <div
            class={[
              "mt-3.5 rounded-xl border px-3 py-2.5 text-[12.5px] font-semibold leading-[1.55]",
              evidence_class(@evidence.tone)
            ]}
            data-testid="trust-evidence"
            data-tone={@evidence.tone}
          >
            <p class="m-0 flex items-start gap-2">
              <Components.glyph
                :if={@evidence.checks != []}
                name={if @evidence.tone == :bad, do: "warn", else: "info"}
                size={15}
                class="mt-[3px] flex-none"
              />
              <span>{@evidence.text}</span>
            </p>
            <ul
              :if={@evidence.checks != []}
              class="m-0 mt-2 flex list-none flex-col gap-1.5 p-0 pl-[23px]"
              data-testid="trust-checks"
            >
              <li
                :for={check <- @evidence.checks}
                class="flex items-start gap-2 font-medium text-[#3a382f]"
                data-testid="trust-check"
                data-met={to_string(check.met?)}
              >
                <span class={[
                  "mt-[3px] flex h-4 w-4 flex-none items-center justify-center rounded-full",
                  check.met? && "bg-[#e9f6ef] text-[#177a53]",
                  !check.met? && "bg-[#fbeef1] text-[#a23a52]"
                ]}>
                  <Components.glyph
                    name={if check.met?, do: "check", else: "x"}
                    size={11}
                    stroke="2.4"
                  />
                </span>
                <span>{check.text}</span>
              </li>
            </ul>
          </div>
          <div :if={@group_levels != []} class="mt-3.5" data-testid="trust-group-levels">
            <div class="text-[11px] font-bold text-[#6f6d68]">
              {gettext("Groups with their own level")}
            </div>
            <ul class="m-0 mt-1.5 flex list-none flex-wrap gap-1.5 p-0">
              <li
                :for={{name, level} <- @group_levels}
                class="rounded-lg border border-[#ecebe6] bg-[#f7f6f3] px-2.5 py-1 text-xs font-semibold text-[#3a382f]"
                data-testid="trust-group-level"
              >
                {gettext("%{group} · level %{n}", group: name, n: level)}
              </li>
            </ul>
          </div>
        </section>

        <section class="overflow-hidden rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
          <div class="px-5 pt-4 pb-3">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("What it may do alone")}
            </h2>
            <div class="mt-[3px] text-xs font-medium text-[#6f6d68]">
              {gettext("At its level. A step can be stricter, never looser.")}
            </div>
          </div>
          <div class="overflow-x-auto">
            <table class="w-full min-w-[560px] border-collapse text-left" data-testid="trust-may">
              <thead>
                <tr class="border-y border-[#f0efea] bg-[#faf9f6] text-xs font-semibold text-[#5c5a54]">
                  <th class="px-5 py-2.5 font-semibold">{gettext("Action")}</th>
                  <th
                    :for={level <- Design.levels()}
                    class={["px-2 py-2.5 font-semibold", level == @workflow.level && "text-[#4f4bcc]"]}
                  >
                    {gettext("Level %{n}", n: level)}
                  </th>
                </tr>
              </thead>
              <tbody>
                <tr :for={{action, cells} <- @rows} class="border-b border-[#f0efea]">
                  <td class="px-5 py-2.5 text-[12.5px] font-bold text-[#17161a]">{action}</td>
                  <td :for={{cell, index} <- Enum.with_index(cells, 1)} class="px-2 py-2.5">
                    <span
                      class={[
                        "inline-flex whitespace-nowrap rounded-[20px] border px-2.5 py-1 text-[10.5px] font-bold",
                        cell_class(cell),
                        cell_border(cell, index == @workflow.level)
                      ]}
                      data-testid="trust-cell"
                      data-current={to_string(index == @workflow.level)}
                    >
                      {cell_word(cell)}
                    </span>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      </div>

      <div class="flex min-w-0 flex-col gap-4">
        <section
          class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          data-testid="trust-budget"
        >
          <div class="flex items-center justify-between gap-3">
            <h2 class={[
              "m-0 flex items-center gap-2 text-base font-semibold text-[#17161a]",
              Components.space_font()
            ]}>
              {gettext("Budget")}
              <Components.sample_chip
                title={
                  gettext(
                    "Budgets and spend come with the AI steps. These numbers are samples until then."
                  )
                }
                testid="trust-budget-sample"
              />
            </h2>
            <Components.action_button
              :if={@may?}
              navigate={Sample.budget_path(@workflow)}
              data-testid="trust-budget-change"
            >
              {gettext("Change")}
            </Components.action_button>
          </div>
          <div class="mt-3 flex items-baseline gap-2">
            <span class={[
              "text-[26px] font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}>
              {Sample.money((@budget && @budget.used) || 0)}
            </span>
            <span class="text-[13px] font-semibold text-[#5c5a54]">
              {budget_of(@budget)}
            </span>
          </div>
          <div class="mt-2.5 h-2.5 overflow-hidden rounded-md bg-[#eceae4]">
            <div
              class={[
                "h-full rounded-md",
                (@budget && @budget.percent >= 90 && "bg-[#e0a23a]") || "bg-[#5b57d6]"
              ]}
              style={"width: #{(@budget && @budget.percent) || 0}%"}
            >
            </div>
          </div>
          <dl class="m-0 mt-3 flex flex-col">
            <div
              :for={{label, value} <- @budget_rows}
              class="flex items-baseline justify-between gap-3 border-t border-[#f0efea] py-2"
            >
              <dt class="text-xs font-medium text-[#6f6d68]">{label}</dt>
              <dd class="m-0 text-right text-[12.5px] font-bold text-[#17161a]">{value}</dd>
            </div>
          </dl>
        </section>

        <section class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
          <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("Level history")}
          </h2>
          <Panel.panel :let={history} async={@history} key={:history} class="mt-3">
            <ol class="m-0 flex list-none flex-col gap-2 p-0" data-testid="trust-history">
              <li
                :for={entry <- history}
                class="flex items-start gap-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-[9px]"
                data-testid="trust-history-entry"
              >
                <span class={["mt-[5px] h-2 w-2 flex-none rounded-full", entry_dot(entry)]}></span>
                <span class="min-w-0 flex-auto">
                  <span class="block text-[12.5px] font-bold text-[#17161a]">{entry_title(entry)}</span>
                  <span class="block text-[11.5px] font-medium text-[#6f6d68]">{entry_note(entry, @me)}</span>
                </span>
                <span class={[
                  "whitespace-nowrap text-[10.5px] text-[#5c5a54]",
                  Components.mono_font()
                ]}>
                  {MishkaAutomationWeb.Run.Words.day(entry.inserted_at)}
                </span>
              </li>
            </ol>
          </Panel.panel>
        </section>
      </div>
    </div>
    """
  end

  @doc """
  The groups of `workflow`'s draft that have a level of their own ("Level for this group" in the
  builder), `{name, level}` in the draft's order, each at the level its steps run at: its own, or
  the workflow's when that is lower now. Read from the draft the page holds, with no query.
  """
  @spec group_levels(map()) :: [{String.t(), pos_integer()}]
  def group_levels(%{draft: %{} = draft, level: level}) do
    draft = MishkaAutomation.Helpers.Value.string_keys(draft)

    for group <- draft["groups"] || [],
        group = MishkaAutomation.Helpers.Value.string_keys(group),
        own = group["level"],
        is_integer(own),
        do: {group["name"] || group["key"], min(own, level || own)}
  end

  def group_levels(_workflow), do: []

  defp evidence_class(:bad), do: "border-[#f0d5dc] bg-[#fdf4f6] text-[#a23a52]"
  defp evidence_class(:ok), do: "border-[#cfe9dc] bg-[#f3f8f4] text-[#177a53]"
  defp evidence_class(:warn), do: "border-[#f1dfb5] bg-[#fdf8ec] text-[#8a5a00]"
  defp evidence_class(_mute), do: "border-[#ecebe6] bg-[#f7f6f3] text-[#5c5a54]"

  defp budget_of(nil), do: gettext("It calls no model.")

  defp budget_of(%{cap: cap}),
    do: gettext("of %{cap} this month", cap: Sample.money(cap))

  @doc """
  What a run may do alone: each action with what it does at each level, from 1 to 4: `:alone`,
  `:asks`, `:unsure` or `:never`.
  """
  @spec rows() :: [{String.t(), [:alone | :asks | :unsure | :never]}]
  def rows do
    [
      {gettext("Read from the CMS"), [:alone, :alone, :alone, :alone]},
      {gettext("Call a model"), [:alone, :alone, :alone, :alone]},
      {gettext("Write a draft in the CMS"), [:asks, :alone, :alone, :alone]},
      {gettext("Publish on the site"), [:asks, :asks, :unsure, :alone]},
      {gettext("Send a message outside"), [:asks, :asks, :unsure, :alone]},
      {gettext("Spend money or refund"), [:asks, :asks, :asks, :unsure]},
      {gettext("Delete something"), [:never, :never, :never, :asks]}
    ]
  end

  @doc "The words of one cell of `rows/0`."
  @spec cell_word(:alone | :asks | :unsure | :never) :: String.t()
  def cell_word(:alone), do: gettext("Runs alone")
  def cell_word(:asks), do: gettext("Asks first")
  def cell_word(:unsure), do: gettext("Asks when unsure")
  def cell_word(:never), do: gettext("Never")

  defp cell_class(:alone), do: "bg-[#e9f6ef] text-[#177a53]"
  defp cell_class(:asks), do: "bg-[#fdf3dc] text-[#8a5a00]"
  defp cell_class(:unsure), do: "bg-[#f2f1fc] text-[#4f4bcc]"
  defp cell_class(:never), do: "bg-[#fbeef1] text-[#a23a52]"

  # The workflow's own level is marked by a thin border in the pill's own tone, never a ring.
  defp cell_border(_cell, false), do: "border-transparent"
  defp cell_border(:alone, true), do: "border-[#9fd4b8]"
  defp cell_border(:asks, true), do: "border-[#e8c674]"
  defp cell_border(:unsure, true), do: "border-[#c9c5f2]"
  defp cell_border(:never, true), do: "border-[#e5aebb]"

  defp who(%{by_text: text}) when is_binary(text), do: text
  defp who(_entry), do: gettext("someone")

  @doc """
  The dot of a level history entry: grey when made or when an answer was taken back, green when
  raised, amber when a raise was refused, rose when lowered or dropped.
  """
  @spec entry_dot(map()) :: String.t()
  def entry_dot(%{kind: :refused}), do: "bg-[#e0a23a]"
  def entry_dot(%{kind: :undone}), do: "bg-[#a8a5a0]"
  def entry_dot(%{from: nil}), do: "bg-[#a8a5a0]"
  def entry_dot(%{from: from, level: level}) when level > from, do: "bg-[#1f9d6b]"
  def entry_dot(_lowered), do: "bg-[#c8546d]"

  @doc ~s(What a level history entry did: "Dropped from level 3 to level 2".)
  @spec entry_title(map()) :: String.t()
  def entry_title(%{kind: :refused, level: level}),
    do: gettext("Asked for level %{n}, refused", n: level)

  def entry_title(%{kind: :undone, from: level, level: level}),
    do: gettext("The refusal was taken back")

  def entry_title(%{kind: :undone, from: from}),
    do: gettext("The raise to level %{n} was taken back", n: from)

  def entry_title(%{from: nil, level: level}), do: gettext("Created at level %{n}", n: level)

  def entry_title(%{from: from, level: level}) when level > from,
    do: gettext("Raised from level %{from} to level %{to}", from: from, to: level)

  def entry_title(%{from: from, level: level}),
    do: gettext("Dropped from level %{from} to level %{to}", from: from, to: level)

  @doc """
  Why and by whom, under a level history entry (its `by_text` loaded), for the reader `me` (their
  id, or nil): "By Owen Ward" when it was made, "Approved by Alex Brandt after 34 clean runs"
  when raised, who refused and why, the reason and who when lowered, the reason alone when it
  dropped by itself, and who took an answer back. An entry `me` made says "By you…" instead of
  their name: "By you: No tested undo", "By you, after 34 clean runs".
  """
  @spec entry_note(map(), String.t() | nil) :: String.t()
  def entry_note(entry, me \\ nil)
  def entry_note(%{by_id: id} = entry, id) when is_binary(id), do: your_note(entry)
  def entry_note(entry, _me), do: note(entry)

  defp note(%{from: nil} = entry), do: gettext("By %{who}", who: who(entry))
  defp note(%{kind: :undone} = entry), do: gettext("Taken back by %{who}", who: who(entry))

  defp note(%{kind: :refused} = entry) do
    case entry.reason do
      reason when reason in [nil, ""] -> gettext("Refused by %{who}", who: who(entry))
      reason -> gettext("Refused by %{who}: %{reason}", who: who(entry), reason: reason)
    end
  end

  defp note(%{from: from, level: level} = entry) when level > from do
    approved = approved(entry, Map.get(entry, :evidence))

    case entry.reason do
      reason when reason in [nil, ""] -> approved
      reason -> gettext("%{approved}. %{reason}", approved: approved, reason: reason)
    end
  end

  defp note(%{by_id: nil, reason: reason}) when is_binary(reason) and reason != "",
    do: reason

  defp note(entry) do
    who = who(entry)

    case entry.reason do
      reason when reason in [nil, ""] -> gettext("By %{who}", who: who)
      reason -> gettext("%{reason} · %{who}", reason: reason, who: who)
    end
  end

  defp your_note(%{from: nil}), do: gettext("By you")
  defp your_note(%{kind: :undone}), do: gettext("Taken back by you")

  defp your_note(%{kind: :raised} = entry) do
    after_runs =
      case Map.get(entry, :evidence) do
        %{"clean" => clean} when is_integer(clean) ->
          gettext("By you, after %{n} clean runs", n: clean)

        _none ->
          gettext("By you")
      end

    case entry.reason do
      reason when reason in [nil, ""] -> after_runs
      reason -> gettext("%{approved}. %{reason}", approved: after_runs, reason: reason)
    end
  end

  defp your_note(entry) do
    case entry.reason do
      reason when reason in [nil, ""] -> gettext("By you")
      reason -> gettext("By you: %{reason}", reason: reason)
    end
  end

  defp approved(entry, %{"clean" => clean}) when is_integer(clean),
    do: gettext("Approved by %{who} after %{n} clean runs", who: who(entry), n: clean)

  defp approved(entry, _evidence), do: gettext("Approved by %{who}", who: who(entry))
end
