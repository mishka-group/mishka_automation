# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.RuleCells do
  @moduledoc """
  The cells of a rules table (`MishkaAutomation.HubSiteRule` on the hub page,
  `MishkaAutomation.HubRowRule` on an MCP's or a key's Rules tab, rows of
  `MishkaAutomation.Hub.RuleRows`): the tool a rule covers in mono, what it does as a coloured
  chip, its line, and where it comes from as a small chip, with the lock drawn once on a locked
  rule. The last row of a folded table says how many locked rules it holds and opens them
  (`set_filter` `open` on the table): its cells are `fold/2` and `fold_parts/1`.

  ## Test ids

  `hub-rule-tool`, `hub-rule-cap` (with `data-cap`), `hub-rule-line`, `hub-rule-source` (with
  `data-source`: `own`, `site`, `all_sites`, `extension` or `taken_away`), `hub-rule-locked` on a
  locked row, `hub-rules-fold` (with `data-kind`: `more` or `less`, `data-count`, and
  `data-alone` when the table has no rule of its own) and `hub-rules-alone`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Page.Agent
  alias MishkaAutomationWeb.Components
  alias Phoenix.LiveView.JS

  @caps %{
    never: "bg-[#fbeef1] text-[#a23a52]",
    person: "bg-[#fdf3e4] text-[#9a5b12]",
    ask: "bg-[#eeedfb] text-[#4f4bcc]",
    read_only: "bg-[#e9f5ee] text-[#2f7a4b]"
  }

  @fold_row "max-[980px]:[&_span.uppercase]:hidden!"

  @doc """
  The class a fold row adds: on a phone, where a row is a card, it drops the column labels so
  the card holds only its Show or Hide line.
  """
  @spec fold_row() :: String.t()
  def fold_row, do: @fold_row

  @doc "The class of a row: `fold_row/0` for a fold row, none for a rule."
  @spec row_class(map()) :: [String.t()]
  def row_class(%{kind: kind}) when kind in [:more, :less], do: [@fold_row]
  def row_class(_record), do: []

  @doc "The tool, prefix or every tool a rule covers; on the folded row, the button that opens it."
  def tool(%{kind: kind} = record, state) when kind in [:more, :less], do: fold(record, state)

  def tool(record, _state) do
    assigns = %{tool: record.tool}

    ~H"""
    <span
      class={[Components.mono_font(), "text-xs font-semibold text-[#17161a] [overflow-wrap:anywhere]"]}
      data-testid="hub-rule-tool"
    >
      {(@tool == "*" && gettext("Every tool")) || @tool}
    </span>
    """
  end

  @doc "What a rule does, as a coloured chip on one line."
  def cap(%{kind: :rule} = record) do
    assigns = %{cap: record.cap, tone: Map.get(@caps, record.cap, @caps.never)}

    ~H"""
    <span
      class={["rounded-full px-2 py-0.5 text-[11px] font-bold whitespace-nowrap", @tone]}
      data-testid="hub-rule-cap"
      data-cap={@cap}
    >
      {Agent.cap_text(@cap)}
    </span>
    """
  end

  def cap(_fold), do: nil

  @doc "Why the rule holds: its line, the one a person reads; on the folded row, what it holds."
  def line(%{kind: :rule} = record) do
    assigns = %{line: record.line}

    ~H"""
    <span class="text-xs text-[#3a382f]" data-testid="hub-rule-line">{@line || "—"}</span>
    """
  end

  def line(record), do: fold_parts(record)

  @doc "Where a rule comes from, as a small chip (a site by its name on All sites), the lock drawn once on a locked rule."
  def source(%{kind: :rule} = record) do
    assigns = %{
      from: record.from,
      source: record.source,
      site: record.site_name,
      locked: record.locked,
      mine: record.mine
    }

    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1 rounded-[7px] border px-[7px] py-px text-[11px] font-semibold whitespace-nowrap",
        (@mine && not @locked && "border-[#d9d7f3] bg-[#f7f6fd] text-[#4f4bcc]") ||
          "border-[#ecebe6] text-[#5c5a54]"
      ]}
      data-testid="hub-rule-source"
      data-source={@from}
    >
      <span :if={@locked} class="inline-flex" data-testid="hub-rule-locked">
        <Components.glyph name="lock" size={11} />
      </span>
      {@site || from_text(@from, @source)}
    </span>
    """
  end

  def source(_fold), do: nil

  @doc "The folded row's button: shows or hides the locked rules of the table `state`."
  def fold(record, state) do
    assigns = %{
      kind: record.kind,
      count: record.count,
      alone: record.alone,
      js:
        JS.push("set_filter",
          value: %{name: "open", value: open(record.kind)},
          target: "#" <> state.static.id
        )
    }

    ~H"""
    <span
      :if={@alone}
      class="me-2 text-xs font-bold text-[#17161a]"
      data-testid="hub-rules-alone"
    >
      {gettext("No rule of its own yet.")}
    </span>
    <button
      type="button"
      phx-click={@js}
      class="mk-b2 inline-flex cursor-pointer items-center gap-1.5 border-0 bg-transparent p-0 text-xs font-bold text-[#4f4bcc] max-[640px]:min-h-11"
      data-testid="hub-rules-fold"
      data-kind={@kind}
      data-count={@count}
      data-alone={@alone}
    >
      <Components.glyph name={(@kind == :more && "chevd") || "chevr"} size={13} />
      {fold_text(@kind, @count)}
    </button>
    """
  end

  @doc "What the folded row holds, by where the rules come from."
  def fold_parts(record) do
    assigns = %{parts: record.parts || []}

    ~H"""
    <span class="text-xs font-medium text-[#8a877f]">
      {Enum.map_join(@parts, " · ", fn {from, count} -> part_text(from, count) end)}
    </span>
    """
  end

  defp open(:more), do: "true"
  defp open(:less), do: ""

  defp fold_text(:less, _count), do: gettext("Hide the locked rules")

  defp fold_text(:more, count),
    do:
      gettext(
        ".input {$count :number} .match $count one {{Show the locked rule}} * {{Show the {$count} locked rules}}",
        count: count
      )

  defp part_text(:own, count), do: gettext("{$count :number} of its own", count: count)
  defp part_text(:site, count), do: gettext("{$count :number} from this site", count: count)
  defp part_text(:all_sites, count), do: gettext("{$count :number} from All sites", count: count)

  defp part_text(:extension, count),
    do: gettext("{$count :number} from extensions", count: count)

  defp part_text(_other, count), do: gettext("{$count :number} more", count: count)

  defp from_text(:extension, _source), do: gettext("Extension")
  defp from_text(:all_sites, _source), do: gettext("All sites")
  defp from_text(:site, _source), do: gettext("This site")

  defp from_text(:taken_away, source) when source in [:master, :mcp, :key],
    do: Agent.source_text(source)

  defp from_text(:taken_away, _source), do: gettext("This site")
  defp from_text(:own, source), do: Agent.source_text(source)
end
