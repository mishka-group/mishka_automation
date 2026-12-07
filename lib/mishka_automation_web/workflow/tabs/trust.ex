# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Workflow.Tabs.Trust do
  @moduledoc """
  The Trust tab of One workflow (#56), its level part (the owner's Question 1): the level with its
  rule and "Lower it", the four levels with the current one marked, "What it may do alone" at each
  level, and its level history (`MishkaAutomation.LevelChange`). The budget, "Ask to go up" and
  the evidence for it come with the AI stage and are not drawn.

  "Lower it" is the page's (`lower`): a window with the new level and why; at level 1 it only
  says so.

  What it may do alone (`rows/0`, `cell_word/1`) and the words of a level history entry
  (`entry_title/1`, `entry_note/1`, `entry_dot/1`) are shared with the builder's Level drawer
  (`MishkaAutomationWeb.Builder.RunLog.Level`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.Features
  alias MishkaAutomationWeb.{Components, Design}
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
        rows: rows()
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
            <Components.action_button :if={@may?} phx-click="lower" data-testid="trust-lower">
              {gettext("Lower it")}
            </Components.action_button>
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
          <p
            :if={@workflow.state == :draft}
            class="mt-3.5 mb-0 rounded-xl border border-[#ecebe6] bg-[#f7f6f3] px-3 py-2.5 text-xs font-semibold text-[#5c5a54]"
            data-testid="trust-draft"
          >
            {gettext("A draft has no evidence yet. It starts at level 1 when it is published.")}
          </p>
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

      <section class="rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]">
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Level history")}
        </h2>
        <Panel.panel :let={history} async={@history} key={:history} class="mt-3">
          <ol class="m-0 flex list-none flex-col gap-2 p-0" data-testid="trust-history">
            <li
              :for={entry <- history}
              class="flex items-start gap-2.5 rounded-xl border border-[#ecebe6] px-3 py-2.5"
              data-testid="trust-history-entry"
            >
              <span class={["mt-[5px] h-2 w-2 flex-none rounded-full", entry_dot(entry)]}></span>
              <span class="min-w-0 flex-auto">
                <span class="block text-[12.5px] font-bold text-[#17161a]">{entry_title(entry)}</span>
                <span class="block text-[11.5px] font-medium text-[#6f6d68]">{entry_note(entry)}</span>
              </span>
              <span class={["text-[10.5px] text-[#5c5a54]", Components.mono_font()]}>
                {Calendar.strftime(entry.inserted_at, "%-d %b")}
              </span>
            </li>
          </ol>
        </Panel.panel>
      </section>
    </div>
    """
  end

  @doc """
  What a run may do alone: each action with what it does at each level, from 1 to 4: `:alone`,
  `:asks`, `:unsure` or `:never`. "Call a model" is there only while spending is on.
  """
  @spec rows() :: [{String.t(), [:alone | :asks | :unsure | :never]}]
  def rows do
    [
      {gettext("Read from the CMS"), [:alone, :alone, :alone, :alone]},
      {:model, gettext("Call a model"), [:alone, :alone, :alone, :alone]},
      {gettext("Write a draft in the CMS"), [:asks, :alone, :alone, :alone]},
      {gettext("Publish on the site"), [:asks, :asks, :unsure, :alone]},
      {gettext("Send a message outside"), [:asks, :asks, :unsure, :alone]},
      {gettext("Spend money or refund"), [:asks, :asks, :asks, :unsure]},
      {gettext("Delete something"), [:never, :never, :never, :asks]}
    ]
    |> Enum.flat_map(fn
      {:model, action, cells} -> if Features.on?(:spend), do: [{action, cells}], else: []
      row -> [row]
    end)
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

  @doc "The dot of a level history entry: grey when made, green when raised, rose when lowered."
  @spec entry_dot(map()) :: String.t()
  def entry_dot(%{from: nil}), do: "bg-[#a8a5a0]"
  def entry_dot(%{from: from, level: level}) when level > from, do: "bg-[#1f9d6b]"
  def entry_dot(_lowered), do: "bg-[#c8546d]"

  @doc ~s(What a level history entry did: "Dropped from level 3 to level 2".)
  @spec entry_title(map()) :: String.t()
  def entry_title(%{from: nil, level: level}), do: gettext("Created at level %{n}", n: level)

  def entry_title(%{from: from, level: level}) when level > from,
    do: gettext("Raised from level %{from} to level %{to}", from: from, to: level)

  def entry_title(%{from: from, level: level}),
    do: gettext("Dropped from level %{from} to level %{to}", from: from, to: level)

  @doc "Why and by whom, under a level history entry (its `by_text` loaded)."
  @spec entry_note(map()) :: String.t()
  def entry_note(%{from: nil} = entry), do: gettext("By %{who}", who: who(entry))

  def entry_note(entry) do
    who = who(entry)

    case entry.reason do
      reason when reason in [nil, ""] -> gettext("By %{who}", who: who)
      reason -> gettext("%{reason} · %{who}", reason: reason, who: who)
    end
  end
end
