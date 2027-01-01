# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.ReceiptParts do
  @moduledoc """
  The pieces of the Control room that show saved receipts (#82), in the look of the log's own
  (`MishkaAutomationWeb.Control.Parts`):

    * `receipt_line/1`: a receipt as a row of the log, opened in place by a `Phoenix.LiveView.JS`
      toggle, with its trace id, "Open the record" and "Copy as JSON";
    * `receipt_filters/1`: Status, Who, Operation and, when receipts of more than one node are in the
      window, Node, shown while the Receipts source is on;
    * `receipt_days/1`: how many ended how on each of the last 30 days, as bars, with the receipts;
    * `receipt_trace/1`: the open trace of a receipt, its chips and its stage timeline
      (`MishkaAutomationWeb.Control.ReceiptTrace.build/3`); each stage opens in place to what was
      expected and what was seen; `receipt_gone/1` when the receipt cannot be read.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Receipts.Log, as: ReceiptLog
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Control.Parts
  alias MishkaAutomationWeb.Control.ReceiptTrace
  alias MishkaAutomationWeb.Run.Page, as: RunPage
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.LivePage
  alias Phoenix.LiveView.JS

  @doc "A receipt as a row of the log."
  attr(:id, :string, required: true)
  attr(:line, :map, required: true)

  def receipt_line(assigns) do
    assigns =
      assign(assigns,
        level: Parts.level_look(assigns.line.level),
        toggle: Parts.toggle_more(assigns.id),
        grid: Parts.grid()
      )

    ~H"""
    <div
      id={@id}
      class="cr-line border-b border-[#f4f3ef]"
      data-testid="control-line"
      data-receipt={@line.receipt_id}
      data-level={@line.level}
      data-source="receipt"
    >
      <div class="flex items-stretch max-[1100px]:hidden">
        <button
          type="button"
          phx-click={@toggle}
          aria-label={"#{@line.time} #{@level.label}: #{@line.message}"}
          class="mk-row grid min-w-0 flex-auto cursor-pointer items-center gap-3 border-0 bg-transparent py-[7px] pl-5 text-left"
          style={"grid-template-columns: #{@grid}; box-shadow: inset 3px 0 0 #{@level.edge}"}
        >
          <span class={["text-[11px] leading-[14.5px] text-[#5c5a54]", Components.mono_font()]}>
            {@line.time}
          </span>
          <span
            class="inline-flex items-center gap-1.5 text-[10.5px] font-extrabold uppercase tracking-[0.04em]"
            style={"color: #{@level.fg}"}
          >
            <span class="h-[7px] w-[7px] flex-none rounded-[2px]" style={"background: #{@level.dot}"}></span>
            {@level.label}
          </span>
          <span class="inline-flex items-center gap-1.5 whitespace-nowrap text-[11px] font-bold text-[#3a382f]">
            <Components.glyph name={Parts.source_icon(:receipt)} size={12} />
            {Parts.source_label(:receipt)}
          </span>
          <span class="flex min-w-0 items-center gap-[7px]">
            <span
              :if={@line[:site]}
              class={[
                "flex-none rounded-[5px] bg-[#17161a] px-[5px] text-[9.5px] text-white",
                Components.mono_font()
              ]}
            >
              {@line.site}
            </span>
            <span
              class={[
                "truncate text-[11.5px] leading-[15px] font-medium text-[#17161a]",
                Components.mono_font()
              ]}
              data-role="message"
            >
              {@line.message}
            </span>
          </span>
          <span class="truncate text-[11px] font-semibold text-[#5c5a54]">{@line.who}</span>
          <span class={["text-right text-[10.5px] text-[#5c5a54]", Components.mono_font()]}>
            {@line.took}
          </span>
        </button>
        <span class="box-border flex w-32 flex-none items-center justify-end pr-5 pl-3">
          <button
            type="button"
            phx-click="receipt_trace"
            phx-value-receipt={@line.receipt_id}
            aria-label={gettext("Open or close the trace of receipt {$id}", id: @line.trace)}
            title={gettext("Open this receipt as a trace")}
            class={[
              "cr-tr max-w-full cursor-pointer truncate rounded-md border border-[#e2e0d9] bg-white px-1.5 py-0.5 text-[10px] !leading-[13px] font-semibold text-[#4f4bcc]",
              Components.mono_font()
            ]}
            data-testid="control-line-receipt"
          >
            {@line.trace}
          </button>
        </span>
      </div>
      <button
        type="button"
        phx-click="receipt_trace"
        phx-value-receipt={@line.receipt_id}
        class="hidden w-full cursor-pointer border-0 bg-transparent px-3 py-[9px] text-left max-[1100px]:block"
        style={"box-shadow: inset 3px 0 0 #{@level.edge}"}
        aria-label={"#{@line.time} #{@level.label}: #{@line.message}"}
        data-testid="control-line-sheet"
      >
        <span class="flex items-center gap-[7px] text-[10px] text-[#6f6d68]">
          <span class={Components.mono_font()}>{@line.time}</span>
          <span class="font-extrabold" style={"color: #{@level.fg}"}>{@level.label}</span>
          <span class="font-bold text-[#3a382f]">{Parts.source_word(:receipt)}</span>
          <span class="flex-auto"></span>
          <span class={["truncate text-[#4f4bcc]", Components.mono_font()]}>{@line.trace}</span>
        </span>
        <span class="mt-[3px] block text-xs leading-[1.4] font-semibold text-[#17161a]">
          {@line.message}
        </span>
      </button>
      <div
        id={"#{@id}-more"}
        class="mx-5 mb-3 ml-[23px] hidden rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3.5 py-3 max-[640px]:mx-3"
        data-testid="control-line-more"
      >
        <div class="text-xs leading-normal font-medium text-[#17161a]">{@line.message}</div>
        <div class="mt-3 flex flex-wrap gap-1.5">
          <Components.action_button
            icon="route"
            icon_size={12}
            phx-click="receipt_trace"
            phx-value-receipt={@line.receipt_id}
            phx-value-open="true"
            class="!h-[30px] !border-[#c3c1f0] !px-2.5 !text-[11px] !text-[#4f4bcc] max-[640px]:!h-10 max-[640px]:!text-xs"
            data-testid="control-line-stages"
          >
            {gettext("Show its stages")}
          </Components.action_button>
          <Components.action_button
            icon="copy"
            icon_size={12}
            phx-click={LivePage.copy(@line.json)}
            class="!h-[30px] !px-2.5 !text-[11px] max-[640px]:!h-10 max-[640px]:!text-xs"
          >
            {gettext("Copy as JSON")}
          </Components.action_button>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  The receipts' own filters, shown while the Receipts source is on: Status and Who as chips, with
  their counts, and Operation as a select of the operations seen, each with its count.
  """
  attr(:counts, :map, required: true)
  attr(:filters, :map, required: true)

  def receipt_filters(assigns) do
    ~H"""
    <div
      class="flex flex-wrap items-center gap-1.5 px-5 pt-2.5 max-[640px]:px-0"
      data-testid="control-receipt-filters"
    >
      <span class="text-[10.5px] font-bold text-[#8a877f]">{gettext("Status")}</span>
      <.chip
        :for={status <- ReceiptLog.statuses()}
        key="rstatus"
        value={to_string(status)}
        label={ReceiptTrace.status_word(status)}
        count={Map.get(@counts.statuses, status, 0)}
        on?={@filters.rstatus == to_string(status)}
      />
      <span class="ml-2 text-[10.5px] font-bold text-[#8a877f]">{gettext("Who")}</span>
      <.chip
        :for={who <- ReceiptLog.who()}
        key="rsource"
        value={to_string(who)}
        label={ReceiptTrace.who_word(who)}
        count={Map.get(@counts.who, who, 0)}
        on?={@filters.rsource == to_string(who)}
      />
      <form
        id="control-receipt-op-form"
        phx-change="receipt_op"
        class="ml-2 inline-flex flex-wrap items-center gap-x-3 gap-y-1.5 max-[640px]:ml-0"
      >
        <.names
          id="control-receipt-op"
          name="op"
          label={gettext("Operation")}
          any={gettext("Any operation")}
          names={@counts.operations}
          picked={@filters.op}
        />
        <.names
          :if={length(@counts.nodes) > 1 or @filters.rnode}
          id="control-receipt-node"
          name="rnode"
          label={gettext("Node")}
          any={gettext("Any node")}
          names={@counts.nodes}
          picked={@filters.rnode}
        />
      </form>
    </div>
    """
  end

  @doc """
  The receipts of each of the last 30 days (`MishkaAutomationWeb.Control.Receipts.days/3`): a bar a
  day, as tall as its count, in the colours of the statuses, and what each colour adds up to. Nothing
  is drawn when there were none.
  """
  attr(:days, :list, required: true)
  attr(:median, :any, default: nil, doc: "`{fastest, slowest}` in microseconds, nil for none")

  def receipt_days(assigns) do
    all = fn day -> day.verified + day.open + day.failed end
    sum = fn kind -> Enum.sum_by(assigns.days, & &1[kind]) end

    assigns =
      assign(assigns,
        top: assigns.days |> Enum.map(all) |> Enum.max(fn -> 0 end),
        kinds:
          for(
            {kind, word, status} <- [
              {:verified, gettext("Verified"), "verified"},
              {:open, gettext("Partly or not verified"), "unverified"},
              {:failed, gettext("Failed"), "failed"}
            ],
            do: %{kind: kind, word: word, color: dot(status), count: sum.(kind)}
          )
      )

    ~H"""
    <div :if={@top > 0} class="px-5 pt-3.5 max-[640px]:px-0" data-testid="control-receipt-days">
      <div class="flex flex-wrap items-center gap-x-3 gap-y-1 text-[11px]">
        <span class="font-bold text-[#3a382f]">{gettext("Receipts of the last 30 days")}</span>
        <span
          :for={kind <- @kinds}
          class="inline-flex items-center gap-1.5 font-medium text-[#5c5a54]"
          data-role={kind.kind}
        >
          <span class="h-2 w-2 rounded-[2px]" style={"background: #{kind.color}"}></span>
          {kind.word}
          <span class={["font-semibold text-[#17161a]", Components.mono_font()]} data-role="count">
            {Localized.number(kind.count)}
          </span>
        </span>
        <span :if={@median} class="font-medium text-[#6f6d68]" data-role="median">
          {median_word(@median)}
        </span>
      </div>
      <div class="mt-1.5 flex h-12 items-end gap-0.5 border-b border-[#ecebe6]">
        <span
          :for={day <- @days}
          class="flex h-full flex-[1_1_0] flex-col-reverse"
          title={
            gettext("{$day}: {$verified} verified, {$open} partly or not verified, {$failed} failed",
              day: Date.to_iso8601(day.day),
              verified: day.verified,
              open: day.open,
              failed: day.failed
            )
          }
          data-role="day"
          data-day={day.day}
        >
          <span
            :for={kind <- @kinds}
            :if={day[kind.kind] > 0}
            class="min-h-0.5"
            style={"height: #{day[kind.kind] * 100 / @top}%; background: #{kind.color}"}
          ></span>
        </span>
      </div>
      <div class={["mt-1 flex justify-between text-[10px] text-[#6f6d68]", Components.mono_font()]}>
        <span>{Date.to_iso8601(List.first(@days).day)}</span>
        <span>{gettext("today")}</span>
      </div>
    </div>
    """
  end

  defp median_word({same, same}), do: gettext("Median time {$time}", time: spent(same))

  defp median_word({fastest, slowest}),
    do:
      gettext("Median time of an hour {$fastest} to {$slowest}",
        fastest: spent(fastest),
        slowest: spent(slowest)
      )

  defp spent(us) when us < 1_000, do: gettext("{$count} µs", count: us)
  defp spent(us), do: us |> div(1_000) |> RunPage.ms()

  attr(:id, :string, required: true)
  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:any, :string, required: true)
  attr(:names, :list, required: true)
  attr(:picked, :string, default: nil)

  defp names(assigns) do
    ~H"""
    <span class="inline-flex items-center gap-1.5">
      <label for={@id} class="text-[10.5px] font-bold text-[#8a877f]">{@label}</label>
      <select
        id={@id}
        name={@name}
        class="mk-field h-7 max-w-[260px] rounded-lg border border-[#ecebe6] bg-white px-2 text-[11px] font-semibold text-[#3a382f]"
        data-testid={@id}
      >
        <option value="">{@any}</option>
        <option :for={{name, count} <- @names} value={name} selected={@picked == name}>
          {gettext("{$name} ({$count})", name: name, count: count)}
        </option>
      </select>
    </span>
    """
  end

  attr(:key, :string, required: true)
  attr(:value, :string, required: true)
  attr(:label, :string, required: true)
  attr(:count, :integer, required: true)
  attr(:on?, :boolean, required: true)

  defp chip(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="receipt_filter"
      phx-value-key={@key}
      phx-value-pick={@value}
      aria-pressed={to_string(@on?)}
      class={[
        "inline-flex h-7 cursor-pointer items-center gap-1.5 rounded-lg border px-2.5 text-[11px] font-bold",
        (@on? && "border-[#17161a] bg-[#17161a] text-white") ||
          "border-[#ecebe6] bg-white text-[#3a382f]"
      ]}
      data-testid={"control-receipt-#{@key}-#{@value}"}
    >
      {@label}
      <span class={["text-[10px] font-medium opacity-75", Components.mono_font()]} data-role="count">
        {Localized.number(@count)}
      </span>
    </button>
    """
  end

  @doc "The open trace of a receipt."
  attr(:trace, :map, required: true)
  attr(:only?, :boolean, default: false)

  attr(:land?, :boolean,
    default: false,
    doc: "the page was opened on this receipt, so it is gone to"
  )

  def receipt_trace(assigns) do
    ~H"""
    <div
      id="control-receipt-trace"
      tabindex="-1"
      phx-mounted={@land? && JS.focus()}
      class="mk-in scroll-my-6 outline-none mx-5 mt-3.5 rounded-[14px] border border-[#ecebe6] bg-white px-4 py-3.5 max-[640px]:fixed max-[640px]:inset-x-0 max-[640px]:bottom-0 max-[640px]:z-40 max-[640px]:mx-0 max-[640px]:max-h-[85vh] max-[640px]:overflow-y-auto max-[640px]:rounded-b-none max-[640px]:pb-24 max-[640px]:shadow-[0_-8px_30px_rgba(0,0,0,0.18)]"
      role="region"
      aria-label={gettext("Trace of receipt {$id}", id: @trace.receipt_id)}
      data-testid="control-receipt-trace"
      data-status={@trace.status}
    >
      <div class="flex flex-wrap items-center gap-2">
        <span
          class={["text-[11px] font-semibold text-[#4f4bcc]", Components.mono_font()]}
          data-role="id"
        >
          {@trace.receipt_id}
        </span>
        <span class="text-[13px] font-bold text-[#17161a]" data-role="operation">{@trace.operation}</span>
        <span
          class="rounded-full px-2 py-0.5 text-[10.5px] font-extrabold"
          style={pill(@trace.status)}
          data-testid="control-receipt-pill"
        >
          {@trace.status_word}
        </span>
        <span class="flex-auto"></span>
        <Components.action_button
          icon="filter"
          icon_size={12}
          phx-click="trace_only"
          aria-pressed={to_string(@only?)}
          class={[
            "!h-[30px] !px-2.5 !text-[11px]",
            @only? && "!border-[#c3c1f0] !bg-[#f2f1fc] !text-[#4f4bcc]"
          ]}
          data-testid="control-receipt-only"
        >
          {gettext("Only its events")}
        </Components.action_button>
        <Components.action_button
          icon="copy"
          icon_size={12}
          phx-click={LivePage.copy(@trace.receipt_id)}
          class="!h-[30px] !px-2.5 !text-[11px]"
        >
          {gettext("Copy the id")}
        </Components.action_button>
        <Components.action_button
          icon="copy"
          icon_size={12}
          phx-click={LivePage.copy(@trace.json)}
          class="!h-[30px] !px-2.5 !text-[11px]"
        >
          {gettext("Copy as JSON")}
        </Components.action_button>
        <Components.action_button
          variant={:icon}
          icon="x"
          label={gettext("Close the trace")}
          phx-click="receipt_trace"
          phx-value-receipt=""
          class="!bg-white"
          data-testid="control-receipt-close"
        />
      </div>
      <div class="mt-2.5 flex flex-wrap gap-1.5" data-testid="control-receipt-chips">
        <span
          :for={{key, value} <- @trace.chips}
          class="inline-flex items-center gap-1 rounded-lg border border-[#ecebe6] bg-[#faf9f6] px-2 py-1 text-[11px]"
        >
          <span class="font-semibold text-[#8a877f]">{key}</span>
          <span class={["font-semibold text-[#17161a]", Components.mono_font()]}>{value}</span>
        </span>
      </div>
      <div class="mt-2.5 flex flex-wrap items-center gap-1.5" data-testid="control-receipt-record">
        <Components.action_button
          :if={is_map(@trace.link)}
          navigate={@trace.link.path}
          icon="ext"
          icon_size={12}
          class="!h-[30px] !px-2.5 !text-[11px]"
          data-testid="control-receipt-open"
        >
          {@trace.link.label}
        </Components.action_button>
        <span
          :if={@trace.link == :deleted}
          class="text-[11px] font-semibold text-[#5c5a54]"
          data-testid="control-receipt-deleted"
        >
          {gettext("This record was deleted.")}
        </span>
        <span
          :if={!is_map(@trace.link) && @trace.subject_id}
          class="inline-flex items-center gap-1.5 text-[11px] text-[#5c5a54]"
          data-testid="control-receipt-subject"
        >
          {gettext("Record")}
          <button
            type="button"
            phx-click={LivePage.copy(@trace.subject_id)}
            class={[
              "cursor-pointer rounded-md border border-[#e2e0d9] bg-white px-1.5 py-0.5 text-[10.5px] font-semibold",
              Components.mono_font()
            ]}
            aria-label={gettext("Copy the record id {$id}", id: @trace.subject_id)}
          >
            {@trace.subject_id}
          </button>
        </span>
      </div>
      <p
        :if={@trace.thinned}
        class="mt-3 mb-0 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-xs font-medium text-[#5c5a54]"
        data-testid="control-receipt-thinned"
      >
        {@trace.thinned}
      </p>
      <ol class="mt-3 flex flex-col" data-testid="control-receipt-timeline">
        <li
          :for={{group, index} <- Enum.with_index(@trace.groups)}
          class={[index > 0 && "mt-2 border-t border-[#ecebe6] pt-2"]}
        >
          <div
            class="text-[10px] font-extrabold uppercase tracking-[0.05em] text-[#8a877f]"
            data-role="layer"
          >
            {group.label}
          </div>
          <ol class="mt-1 flex flex-col">
            <li
              :for={row <- group.rows}
              data-testid="control-receipt-stage"
              data-status={row.status}
              data-stopped={to_string(row.stopped?)}
            >
              <button
                type="button"
                phx-click={
                  JS.toggle(to: "#receipt-stage-#{row.index}", in: "mk-in", display: "block")
                }
                class="grid w-full cursor-pointer grid-cols-[12px_minmax(0,1fr)_auto] items-center gap-2 rounded-lg border-0 bg-transparent px-1 py-1.5 text-left hover:bg-[#faf9f6] max-[640px]:grid-cols-[12px_minmax(0,1fr)]"
              >
                <span class="h-2.5 w-2.5 rounded-full" style={"background: #{dot(row.status)}"}></span>
                <span class="flex min-w-0 flex-wrap items-center gap-1.5">
                  <span class="text-[12px] font-semibold text-[#17161a]" data-role="name">{row.name}</span>
                  <span class="text-[11px] font-semibold text-[#5c5a54]">{row.status_word}</span>
                  <span :if={row.reason} class="text-[11px] text-[#8a877f]" data-role="reason">· {row.reason}</span>
                  <span :if={row.node} class="text-[11px] text-[#8a877f]" data-role="node">
                    · {gettext("seen on {$node}", node: row.node)}
                  </span>
                  <span
                    :if={row.required?}
                    class="rounded-[5px] border border-[#e2e0d9] px-1 text-[9.5px] font-bold text-[#5c5a54]"
                    data-role="required"
                  >
                    {gettext("Required")}
                  </span>
                  <span
                    :if={row.stopped?}
                    class="rounded-[5px] bg-[#fdecef] px-1 text-[9.5px] font-extrabold text-[#b4234a]"
                    data-role="stopped"
                  >
                    {gettext("Stopped here")}
                  </span>
                </span>
                <span
                  :if={@trace.timed?}
                  class="relative h-1.5 w-40 rounded-full bg-[#f4f3ef] max-[640px]:hidden"
                >
                  <span
                    :if={row.bar}
                    class="absolute top-0 h-1.5 w-1.5 rounded-full"
                    style={"left: #{row.bar.left}%; background: #{dot(row.status)}"}
                  ></span>
                </span>
              </button>
              <div
                id={"receipt-stage-#{row.index}"}
                class="mb-1.5 ml-5 hidden rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5"
                data-testid="control-receipt-evidence"
              >
                <div
                  :if={row.evidence != []}
                  class="grid grid-cols-3 gap-x-3 gap-y-1 text-[11px] max-[640px]:grid-cols-1"
                >
                  <span class="font-semibold text-[#8a877f]">{gettext("Field")}</span>
                  <span class="font-semibold text-[#8a877f] max-[640px]:hidden">{gettext("Expected")}</span>
                  <span class="font-semibold text-[#8a877f] max-[640px]:hidden">{gettext("Seen")}</span>
                  <%= for {field, expected, observed} <- row.evidence do %>
                    <span class={["font-semibold text-[#17161a]", Components.mono_font()]}>{field}</span>
                    <span class={["text-[#3a382f]", Components.mono_font()]} data-role="expected">{expected}</span>
                    <span class={["text-[#3a382f]", Components.mono_font()]} data-role="observed">{observed}</span>
                  <% end %>
                </div>
                <div :if={row.evidence == []} class="text-[11px] text-[#8a877f]">
                  {gettext("The core recorded no evidence for this stage.")}
                </div>
                <div :if={row.limits} class="mt-1.5 text-[11px] text-[#6f6d68]" data-role="limits">
                  {row.limits}
                </div>
              </div>
            </li>
          </ol>
        </li>
      </ol>
    </div>
    """
  end

  @doc "A receipt the reader cannot read, or that is gone."
  attr(:land?, :boolean, default: false)

  def receipt_gone(assigns) do
    ~H"""
    <div
      id="control-receipt-gone"
      tabindex="-1"
      phx-mounted={@land? && JS.focus()}
      role="status"
      class="scroll-my-6 outline-none mk-in mx-5 mt-3.5 flex flex-wrap items-center gap-2.5 rounded-[14px] border border-[#ecebe6] bg-[#faf9f6] px-4 py-3 max-[640px]:mx-3 max-[640px]:px-3"
      data-testid="control-receipt-gone"
    >
      <span class="text-[13px] font-semibold text-[#17161a]">{gettext("This receipt is not here")}</span>
      <span class="text-xs font-medium text-[#6f6d68]">
        {gettext("It may have been removed after its days, or you may not read it.")}
      </span>
      <span class="flex-auto"></span>
      <Components.action_button
        variant={:icon}
        icon="x"
        label={gettext("Close the trace")}
        phx-click="receipt_trace"
        phx-value-receipt=""
        class="!bg-white"
      />
    </div>
    """
  end

  defp dot("verified"), do: "#2f9e6b"
  defp dot("failed"), do: "#d1435b"
  defp dot("skipped"), do: "#a8a5a0"
  defp dot(_unverified), do: "#d99a2b"

  defp pill(:verified), do: "background: #e6f4ec; color: #1f7a50"
  defp pill(:failed), do: "background: #fdecef; color: #b4234a"
  defp pill(_partial), do: "background: #fdf3e1; color: #9a6510"
end
