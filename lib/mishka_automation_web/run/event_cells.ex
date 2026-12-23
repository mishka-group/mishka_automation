# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.EventCells do
  @moduledoc """
  Draws the events of a gathered run (`MishkaAutomation.GatheredItem`) in the run page's "Its
  events" window: its place, and what it holds on one line that opens to the whole of it.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.Parts
  alias MishkaCmsCore.Localized

  @doc "The event's place in the run, counted from 1."
  def number(record) do
    assigns = %{number: Localized.number(record.position)}

    ~H"""
    <span
      class={["text-[11.5px] text-[#6f6d68]", Components.mono_font()]}
      data-testid="gathered-event"
    >
      {@number}
    </span>
    """
  end

  @doc "What the event holds: one line, and the whole of it once opened."
  def event(record) do
    assigns = %{line: line(record.event), whole: Parts.json(record.event)}

    ~H"""
    <details class="min-w-0 text-[11.5px]">
      <summary class={["cursor-pointer truncate text-[#3a382f]", Components.mono_font()]}>
        {@line}
      </summary>
      <pre class={["m-0 mt-1.5 whitespace-pre-wrap break-all", Components.mono_font()]}>{@whole}</pre>
    </details>
    """
  end

  defp line(event) when event in [nil, %{}], do: gettext("nothing")

  defp line(%{} = event) do
    event
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map_join(" · ", fn {name, value} -> "#{name}: #{said(value)}" end)
    |> String.slice(0, 300)
  end

  defp line(event), do: said(event)

  defp said(value) when is_binary(value), do: value
  defp said(value), do: JSON.encode!(value)
end
