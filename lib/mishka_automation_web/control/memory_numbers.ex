# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.MemoryNumbers do
  @moduledoc """
  The live numbers of one row of the Memory runs part (#142,
  `MishkaAutomationWeb.Templates.MemoryRows`): the workflow's runs in flight against its cap, and
  the last minute's (sliding) started, finished well, failed, refused and run durable instead (a
  start the site or the workflow moved to durable, or a full limit spilled), and its run time p50
  and p99 from the buckets (`MishkaAutomation.Memory.Stats.percentile/2`). The row draws it with the numbers of
  its read; afterwards `MishkaAutomationWeb.Control.Memory` sends it every node's numbers each
  second (`send_update/2` with `in_flight` and `counts`), only to the rows its table shows, so the
  row's stream item is never drawn again for a number. A workflow's "How it runs" panel draws it
  `labelled`, with "In flight now / cap" and "In the last minute" over the numbers, and hands it
  the numbers as it draws (`MishkaAutomationWeb.Workflow.MemoryPanel`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Memory.Stats
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCore.Localized

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :workflow_id, :cap, :in_flight, :counts, :labelled]))
      |> assign_new(:cap, fn -> nil end)
      |> assign_new(:labelled, fn -> false end)

    {:ok, new_socket}
  end

  @impl true
  def render(assigns) do
    counts = assigns.counts || %{}

    assigns =
      assigns
      |> assign(:share, share(assigns.in_flight, assigns.cap))
      |> assign(:ok, counts[:ok] || 0)
      |> assign(:failed, failed(counts))
      |> assign(:refused, counts[:refused] || 0)
      |> assign(:spilled, counts[:spilled] || 0)
      |> assign(:started, counts[:started] || 0)
      |> assign(:p50, Stats.percentile(counts, 0.5))
      |> assign(:p99, Stats.percentile(counts, 0.99))

    ~H"""
    <span class="contents">
      <span
        class={["text-xs", Components.card_mode(:cell)]}
        data-testid={"memory-in-flight-#{@workflow_id}"}
      >
        <Components.card_label>{gettext("In flight / cap")}</Components.card_label>
        <span :if={@labelled} class="mb-0.5 block text-[10.5px] font-bold text-[#6f6d68]">
          {gettext("In flight now / cap")}
        </span>
        <span class={["font-bold text-[#17161a]", Components.mono_font()]}>
          {Localized.number(@in_flight || 0)}<span class="font-medium text-[#8a8780]"> / {cap(@cap)}</span>
        </span>
        <span
          :if={@share}
          class="mt-1 block h-1 w-full max-w-[90px] overflow-hidden rounded-full bg-[#f0efea]"
        >
          <span
            class={["block h-full rounded-full", (@share >= 90 && "bg-[#d97706]") || "bg-[#6d69e6]"]}
            style={"width: #{@share}%"}
          ></span>
        </span>
      </span>
      <span
        class={["text-[11.5px] font-medium text-[#5c5a54]", Components.card_mode(:cell)]}
        data-testid={"memory-minute-#{@workflow_id}"}
      >
        <Components.card_label>{gettext("Last minute")}</Components.card_label>
        <span :if={@labelled} class="mb-0.5 block text-[10.5px] font-bold text-[#6f6d68]">
          {gettext("In the last minute")}
        </span>
        <span :if={@started == 0 and @refused == 0 and @spilled == 0} class="text-[#8a8780]">
          {gettext("Nothing yet")}
        </span>
        <span :if={@started > 0 or @refused > 0 or @spilled > 0} class="flex flex-wrap gap-x-2">
          <span :if={@started > 0 or @refused > 0}>
            {gettext(".input {$count :number}\n.match $count\none {{1 ended}}\n* {{{$count} ended}}",
              count: @started
            )}
          </span>
          <span :if={@started > 0 or @refused > 0} class="text-[#15803d]">
            {gettext("{$count} well", count: @ok)}
          </span>
          <span :if={@failed > 0} class="text-[#be123c]">
            {gettext("{$count} failed", count: @failed)}
          </span>
          <span :if={@refused > 0} class="text-[#b45309]">
            {gettext("{$count} refused", count: @refused)}
          </span>
          <span :if={@spilled > 0} data-testid={"memory-spilled-#{@workflow_id}"}>
            {gettext("{$count} ran durable", count: @spilled)}
          </span>
        </span>
        <span
          :if={@p50}
          class={["mt-0.5 block text-[11px] text-[#6f6d68]", Components.mono_font()]}
          data-testid={"memory-time-#{@workflow_id}"}
        >
          {gettext("p50 {$p50} · p99 {$p99}", p50: time(@p50), p99: time(@p99))}
        </span>
      </span>
    </span>
    """
  end

  @doc ~s(A run time percentile in words: "≤ 25 ms", "≤ 2.5 s", or past the last bound.)
  @spec time(pos_integer() | :over) :: String.t()
  def time(:over), do: gettext("over {$s} s", s: div(List.last(Stats.bounds()), 1000))
  def time(ms) when ms >= 1000, do: gettext("≤ {$s} s", s: seconds(ms))
  def time(ms), do: gettext("≤ {$ms} ms", ms: ms)

  defp seconds(ms) when rem(ms, 1000) == 0, do: div(ms, 1000)
  defp seconds(ms), do: ms / 1000

  defp cap(nil), do: gettext("site's")
  defp cap(cap), do: Localized.number(cap)

  defp share(_in_flight, nil), do: nil
  defp share(in_flight, cap) when cap > 0, do: min(round((in_flight || 0) * 100 / cap), 100)
  defp share(_in_flight, _cap), do: nil

  defp failed(counts),
    do:
      Enum.sum(
        for key <- [:failed, :timeout, :over_budget, :crashed, :cancelled],
            do: counts[key] || 0
      )
end
