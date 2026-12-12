# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Charts do
  @moduledoc """
  The small graphs of Autonomy levels (#168), drawn as inline SVG from numbers the page already
  read, with no script: the last 30 days of raises above a line and drops below it, refusals as
  amber dots (`days/1`), a sparkline (`spark/1`), a ring of one measured number against what the
  rule needs (`ring/1`) and a bar split in parts (`split/1`). Each says its numbers in its
  `title` for a reader that points at it and in an `aria-label` for a screen reader.

  ## Test ids

  `trust-days` (each day a `trust-day` with `data-day`, `data-raised`, `data-dropped` and
  `data-refused`), `trust-ring` (with `data-have` and `data-need`), `trust-split` (each part a
  `trust-split-<key>` with `data-count`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @width 640
  @height 168
  @base 78
  @unit 11

  @doc """
  The last 30 days: each day a column, its raises in green above the line, its drops in rose
  under it and its refusals as amber dots over the raises. `days` is the head's `history.days`
  (`MishkaAutomationWeb.Trust.Page.history_counts/2`), the oldest first. The bars grow to fit the
  busiest day.
  """
  attr(:days, :list, required: true)
  attr(:class, :any, default: nil)

  def days(assigns) do
    slot = @width / max(length(assigns.days), 1)
    top = Enum.max([1 | Enum.map(assigns.days, &max(&1.raised + &1.refused, &1.dropped))])
    unit = min(@unit, (@base - 14) / top)

    assigns =
      assign(assigns,
        width: @width,
        height: @height,
        base: @base,
        bars: bars(assigns.days, slot, unit),
        ticks: ticks(assigns.days, slot),
        label: days_label(assigns.days)
      )

    ~H"""
    <svg
      viewBox={"0 0 #{@width} #{@height}"}
      preserveAspectRatio="none"
      role="img"
      aria-label={@label}
      class={["block h-[168px] w-full", @class]}
      data-testid="trust-days"
    >
      <line x1="0" x2={@width} y1={@base} y2={@base} stroke="#d6d3cb" stroke-width="1" />
      <g
        :for={bar <- @bars}
        data-testid="trust-day"
        data-day={Date.to_iso8601(bar.day)}
        data-raised={bar.raised}
        data-dropped={bar.dropped}
        data-refused={bar.refused}
      >
        <title>{bar.title}</title>
        <rect x={bar.x} y="0" width={bar.slot} height={@height} fill="transparent" />
        <rect
          :if={bar.raised > 0}
          x={bar.x}
          y={@base - bar.up}
          width={bar.width}
          height={max(bar.up - 1, 1)}
          rx="2.5"
          fill="#1f9d6b"
        />
        <rect
          :if={bar.dropped > 0}
          x={bar.x}
          y={@base + 1}
          width={bar.width}
          height={max(bar.down - 1, 1)}
          rx="2.5"
          fill="#c8546d"
        />
        <circle
          :for={dot <- bar.dots}
          cx={bar.x + bar.width / 2}
          cy={dot}
          r="2.6"
          fill="#e0a23a"
        />
      </g>
      <text
        :for={tick <- @ticks}
        x={tick.x}
        y={@height - 4}
        text-anchor={tick.anchor}
        class="fill-[#9b988f] font-['JetBrains_Mono',ui-monospace,monospace] text-[9.5px]"
      >
        {tick.text}
      </text>
    </svg>
    """
  end

  defp bars(days, slot, unit) do
    width = slot * 0.58

    for {day, index} <- Enum.with_index(days) do
      up = day.raised * unit

      %{
        day: day.day,
        raised: day.raised,
        dropped: day.dropped,
        refused: day.refused,
        x: Float.round(index * slot + (slot - width) / 2, 1),
        slot: slot,
        width: Float.round(width, 1),
        up: up,
        down: day.dropped * unit,
        dots: for(n <- 1..day.refused//1, do: @base - up - n * 7),
        title: day_title(day)
      }
    end
  end

  defp ticks([], _slot), do: []

  defp ticks(days, slot) do
    last = length(days) - 1

    for index <- Enum.uniq([0, div(last, 4), div(last, 2), div(last * 3, 4), last]),
        day = Enum.at(days, index) do
      %{
        x: Float.round(index * slot + slot / 2, 1),
        anchor: anchor(index, last),
        text: (index == last && gettext("today")) || Calendar.strftime(day.day, "%-d %b")
      }
    end
  end

  defp anchor(0, _last), do: "start"
  defp anchor(last, last), do: "end"
  defp anchor(_index, _last), do: "middle"

  defp day_title(day),
    do:
      gettext("%{day}: %{raised} raised, %{dropped} lowered, %{refused} refused",
        day: Calendar.strftime(day.day, "%-d %b"),
        raised: day.raised,
        dropped: day.dropped,
        refused: day.refused
      )

  defp days_label(days) do
    sum = fn key -> days |> Enum.map(&Map.fetch!(&1, key)) |> Enum.sum() end

    gettext("The last %{count} days: %{raised} raised, %{dropped} lowered, %{refused} refused",
      count: length(days),
      raised: sum.(:raised),
      dropped: sum.(:dropped),
      refused: sum.(:refused)
    )
  end

  @doc "A sparkline of `values` in `color`, the area under it lightly tinted."
  attr(:values, :list, required: true)
  attr(:color, :string, required: true)
  attr(:width, :integer, default: 120)
  attr(:height, :integer, default: 28)

  def spark(assigns) do
    assigns = assign(assigns, points: spark_points(assigns), area: spark_area(assigns))

    ~H"""
    <svg
      width={@width}
      height={@height}
      viewBox={"0 0 #{@width} #{@height}"}
      aria-hidden="true"
      class="block max-w-full"
    >
      <polygon points={@area} fill={@color} opacity="0.12" />
      <polyline
        points={@points}
        fill="none"
        stroke={@color}
        stroke-width="1.8"
        stroke-linejoin="round"
        stroke-linecap="round"
      />
    </svg>
    """
  end

  defp spark_points(%{values: values, width: width, height: height}) do
    top = max(Enum.max([0 | values]), 1)
    step = width / max(length(values) - 1, 1)

    values
    |> Enum.with_index()
    |> Enum.map_join(" ", fn {value, index} ->
      "#{Float.round(index * step, 1)},#{Float.round(height - 2 - value / top * (height - 6), 1)}"
    end)
  end

  defp spark_area(%{width: width, height: height} = assigns),
    do: "0,#{height} #{spark_points(assigns)} #{width},#{height}"

  @doc """
  A ring of one measured number against what the rule needs: full and green once it holds,
  amber while it does not. `invert` is for a number that must stay at 0 (failed runs): green with
  a tick at 0, a rose sliver above it.
  """
  attr(:have, :integer, required: true)
  attr(:need, :integer, required: true)
  attr(:invert, :boolean, default: false)
  attr(:size, :integer, default: 52)

  def ring(assigns) do
    circle = 2 * :math.pi() * 22
    {part, ok?} = ring_part(assigns)

    assigns =
      assign(assigns,
        dash: "#{Float.round(circle * part, 1)} #{Float.round(circle, 1)}",
        ok?: ok?,
        tone: ring_tone(ok?, assigns.invert)
      )

    ~H"""
    <svg
      width={@size}
      height={@size}
      viewBox="0 0 52 52"
      aria-hidden="true"
      class="flex-none"
      data-testid="trust-ring"
      data-have={@have}
      data-need={@need}
    >
      <circle cx="26" cy="26" r="22" fill="none" stroke="#efede7" stroke-width="5" />
      <circle
        cx="26"
        cy="26"
        r="22"
        fill="none"
        stroke={@tone}
        stroke-width="5"
        stroke-linecap="round"
        stroke-dasharray={@dash}
        transform="rotate(-90 26 26)"
      />
      <path
        :if={@invert and @ok?}
        d="M19.5 26.5l4.5 4.5 8.5-9"
        fill="none"
        stroke="#1f9d6b"
        stroke-width="2.6"
        stroke-linecap="round"
        stroke-linejoin="round"
      />
      <text
        :if={!(@invert and @ok?)}
        x="26"
        y="30"
        text-anchor="middle"
        class="fill-[#17161a] font-['JetBrains_Mono',ui-monospace,monospace] text-[12px] font-bold"
      >
        {@have}
      </text>
    </svg>
    """
  end

  defp ring_part(%{invert: true, have: 0}), do: {1.0, true}
  defp ring_part(%{invert: true}), do: {0.18, false}

  defp ring_part(%{have: have, need: need}) when need > 0,
    do: {min(have / need, 1.0), have >= need}

  defp ring_part(_none), do: {1.0, true}

  defp ring_tone(true, _invert), do: "#1f9d6b"
  defp ring_tone(false, true), do: "#c8546d"
  defp ring_tone(false, false), do: "#e0a23a"

  @doc """
  A bar split in parts, each `%{key:, count:, class:, title:}` as wide as its share, every part a
  link when it has `patch`. Nothing to split draws an empty grey bar.
  """
  attr(:parts, :list, required: true)
  attr(:height, :string, default: "h-3.5")
  attr(:label, :string, required: true)

  def split(assigns) do
    assigns = assign(assigns, :shown, Enum.filter(assigns.parts, &(&1.count > 0)))

    ~H"""
    <div
      role="img"
      aria-label={@label}
      class={["flex gap-0.5 overflow-hidden rounded-[7px] bg-[#efede7]", @height]}
      data-testid="trust-split"
    >
      <.link
        :for={part <- @shown}
        patch={part[:patch]}
        title={part.title}
        class={["block h-full min-w-[3px]", part.class]}
        style={"flex: #{part.count} 0 0"}
        data-testid={"trust-split-#{part.key}"}
        data-count={part.count}
      ></.link>
    </div>
    """
  end
end
