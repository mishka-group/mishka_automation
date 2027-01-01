# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Trust.Cells do
  @moduledoc """
  The cells of the Trust page's three gervaz tables (#168): Requests
  (`MishkaAutomation.Resources.Fragments.LevelRequestTable`), History
  (`MishkaAutomation.Resources.Fragments.LevelChangeTable`) and Never allowed
  (`MishkaAutomation.BlockRule`'s `:trust_rules`). Each draws only the fields its column
  `requires`, every number with its unit ("24 of 30", "refused 4 times this month") and every
  time in the site's time zone (`MishkaAutomationWeb.Trust.When`).

  ## Test ids

    * Requests: `trust-request-name` (with `trust-request-reason`), `trust-request-move`, `trust-request-runs`,
      `trust-request-in-a-row`, `trust-request-checks`, `trust-request-status` (with
      `data-status`, `ready`, `runs`, `days`, `in_a_row`, `failed` or `checks`), `trust-request-asked`
      (with `trust-request-expires`)
    * History: `trust-history-what` (with `data-kind`), `trust-history-why`, `trust-history-when`
      (with `trust-history-undo`)
    * Never allowed: `trust-rule-pattern`, `trust-rule-refused`, `trust-rule-added`
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{BlockRule, PlainWords}
  alias MishkaAutomation.Resources.Fragments.LevelChangeTable
  alias MishkaAutomationWeb.{FormState, Routes}
  alias MishkaAutomationWeb.Trust.{History, Request, When}
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.JS

  @muted "text-[11.5px] font-medium text-[#6f6d68]"
  @value "text-[12.5px] font-semibold text-[#3a382f]"

  @status %{
    ready: "bg-[#edf7f1] text-[#177a53]",
    runs: "bg-[#f2f1ec] text-[#5c5a54]",
    days: "bg-[#f2f1ec] text-[#5c5a54]",
    in_a_row: "bg-[#f2f1ec] text-[#5c5a54]",
    failed: "bg-[#fbeef1] text-[#a23a52]",
    checks: "bg-[#fdf3dc] text-[#8a5a00]"
  }

  @kinds %{
    ok: "bg-[#edf7f1] text-[#177a53]",
    danger: "bg-[#fbeef1] text-[#a23a52]",
    mute: "bg-[#f2f1ec] text-[#5c5a54]"
  }

  ## Small parts

  @doc "A level as a small square on its colour (`MishkaAutomationWeb.Design.level/1`): `2`."
  attr(:level, :integer, required: true)
  attr(:size, :atom, default: :small, values: [:small, :big])

  def level_chip(assigns) do
    assigns =
      assign(assigns, :entry, MishkaAutomationWeb.Design.level(min(max(assigns.level, 1), 4)))

    ~H"""
    <span
      class={[
        "inline-flex flex-none items-center justify-center rounded-[7px] border font-extrabold",
        (@size == :big && "h-9 w-9 text-[15px]") || "h-[22px] w-[22px] text-[11px]",
        @entry.bg,
        @entry.fg,
        @entry.border
      ]}
      title={@entry.label}
    >
      {@level}
    </span>
    """
  end

  @doc ~s(A move as two level squares and an arrow, its words for a screen reader: "Level 2 → 3".)
  attr(:from, :integer, required: true)
  attr(:to, :integer, required: true)
  attr(:size, :atom, default: :small)

  def move_chips(assigns) do
    ~H"""
    <span class="relative inline-flex items-center gap-1 text-[#8a877f]">
      <.level_chip level={@from} size={@size} />
      <svg width="14" height="10" viewBox="0 0 14 10" aria-hidden="true">
        <path
          d="M1 5h11M8 1l4 4-4 4"
          fill="none"
          stroke="currentColor"
          stroke-width="1.6"
          stroke-linecap="round"
          stroke-linejoin="round"
        />
      </svg>
      <.level_chip level={@to} size={@size} />
      <span class="sr-only">{gettext("Level {$from} → {$to}", from: @from, to: @to)}</span>
    </span>
    """
  end

  @doc """
  A meter: a short name, what was measured over what the rule needs ("24/30") and a bar, green
  once it holds, amber while not. Its whole sentence ("24 runs (needs 30)") is its title and is
  read by a screen reader.
  """
  attr(:label, :string, required: true)
  attr(:have, :integer, required: true)
  attr(:need, :integer, required: true)
  attr(:text, :string, required: true)
  attr(:testid, :string, required: true)

  def meter(assigns) do
    assigns =
      assign(assigns,
        done?: assigns.have >= assigns.need,
        width: (assigns.need > 0 && min(round(assigns.have * 100 / assigns.need), 100)) || 100
      )

    ~H"""
    <span
      class="relative flex min-w-0 flex-col gap-1"
      title={@text}
      data-testid={@testid}
      data-have={@have}
      data-need={@need}
    >
      <span class="flex items-baseline justify-between gap-1.5" aria-hidden="true">
        <span class="truncate text-[10.5px] font-bold text-[#6f6d68]">{@label}</span>
        <span class="text-[11.5px] font-bold whitespace-nowrap text-[#17161a]">
          {Localized.number(@have)}<span class="text-[10px] font-semibold text-[#8a877f]">/{@need}</span>
        </span>
      </span>
      <span class="block h-[5px] overflow-hidden rounded-full bg-[#efede7]" aria-hidden="true">
        <span
          class={["block h-full rounded-full", (@done? && "bg-[#1f9d6b]") || "bg-[#e0a23a]"]}
          style={"width: #{@width}%"}
        ></span>
      </span>
      <span class="sr-only">{@text}</span>
    </span>
    """
  end

  ## Requests

  @doc "The workflow a request is for, and the project it is in."
  @spec request_workflow(map()) :: Phoenix.LiveView.Rendered.t()
  def request_workflow(card) do
    request = Request.summary(card)
    assigns = %{name: request.name, reason: request.reason}

    ~H"""
    <span class="flex min-w-0 flex-col">
      <span class="truncate text-[13px] font-bold text-[#17161a]" data-testid="trust-request-name">
        {@name}
      </span>
      <span
        :if={@reason not in [nil, ""]}
        class={["truncate", muted()]}
        data-testid="trust-request-reason"
      >
        {@reason}
      </span>
    </span>
    """
  end

  @doc ~s(The move: "Level 2 → 3".)
  @spec request_move(map()) :: Phoenix.LiveView.Rendered.t()
  def request_move(card) do
    assigns = %{text: card |> Request.summary() |> Request.move_text()}

    ~H"""
    <span class={["whitespace-nowrap", value()]} data-testid="trust-request-move">{@text}</span>
    """
  end

  @doc ~s{Runs at this level against the rule: "24 runs (needs 30)".}
  @spec request_runs(map()) :: Phoenix.LiveView.Rendered.t()
  def request_runs(card) do
    request = Request.summary(card)

    assigns = %{
      text: Request.of_text(request.runs, :runs),
      done?: request.runs.have >= request.runs.need
    }

    ~H"""
    <span
      class={["whitespace-nowrap", value(), @done? && "text-[#177a53]"]}
      title={gettext("Runs that finished at this level, against what the site's rule asks")}
      data-testid="trust-request-runs"
    >
      {@text}
    </span>
    """
  end

  @doc ~s{Runs in a row that finished well against the rule: "18 in a row (needs 20)".}
  @spec request_in_a_row(map()) :: Phoenix.LiveView.Rendered.t()
  def request_in_a_row(card) do
    request = Request.summary(card)

    assigns = %{
      text: Request.of_text(request.in_a_row, :in_a_row),
      done?: request.in_a_row.have >= request.in_a_row.need
    }

    ~H"""
    <span
      class={["whitespace-nowrap", value(), @done? && "text-[#177a53]"]}
      title={gettext("The last runs that finished well, one after another")}
      data-testid="trust-request-in-a-row"
    >
      {@text}
    </span>
    """
  end

  @doc ~s{The person checks on record against those this move needs: "3 done (needs 5)".}
  @spec request_checks(map()) :: Phoenix.LiveView.Rendered.t()
  def request_checks(card) do
    request = Request.summary(card)

    assigns = %{
      text: Request.checks_text(request),
      done?: request.checks_done == length(request.checks)
    }

    ~H"""
    <span
      class={["whitespace-nowrap", value(), @done? && "text-[#177a53]"]}
      data-testid="trust-request-checks"
    >
      {@text}
    </span>
    """
  end

  @doc ~s(The status badge: "Ready", "Needs 6 more runs", "Needs 2 more checks"…)
  @spec request_status(map()) :: Phoenix.LiveView.Rendered.t()
  def request_status(card) do
    status = Request.summary(card).status
    key = status_key(status)
    assigns = %{text: Request.status_text(status), key: key, class: Map.fetch!(@status, key)}

    ~H"""
    <span
      class={[
        "inline-flex max-w-full items-center rounded-[12px] px-[11px] py-1 text-[10.5px] leading-snug font-bold",
        @class
      ]}
      data-testid="trust-request-status"
      data-status={@key}
    >
      {@text}
    </span>
    """
  end

  defp status_key(:ready), do: :ready
  defp status_key({key, _count}), do: key

  @doc "Who asked and when, in the site's time zone."
  @spec request_asked(map()) :: Phoenix.LiveView.Rendered.t()
  def request_asked(card) do
    request = Request.summary(card)

    assigns = %{
      who: request.asked_by,
      at: When.text(request.asked_at, card.site_id),
      title: When.title(request.asked_at, card.site_id),
      expires: Request.expires_text(request)
    }

    ~H"""
    <span class="flex min-w-0 flex-col" data-testid="trust-request-asked">
      <span class={["truncate", value()]}>{@who}</span>
      <span class={muted()} title={@title}>{@at}</span>
      <span :if={@expires} class={muted()} data-testid="trust-request-expires">{@expires}</span>
    </span>
    """
  end

  ## History

  @doc "What happened, with its kind's badge and the workflow it was about."
  @spec history_what(map()) :: Phoenix.LiveView.Rendered.t()
  def history_what(entry) do
    assigns = %{
      kind: entry.kind,
      word: History.kind_name(entry.kind),
      class: Map.fetch!(@kinds, History.tone(entry)),
      name: History.workflow_name(entry),
      title: History.title(entry)
    }

    ~H"""
    <span class="flex min-w-0 flex-col gap-1" data-testid="trust-history-what" data-kind={@kind}>
      <span class="flex min-w-0 items-center gap-2">
        <span class={[
          "inline-flex flex-none items-center rounded-[20px] px-[9px] py-0.5 text-[10.5px] font-bold",
          @class
        ]}>
          {@word}
        </span>
        <span class="truncate text-[13px] font-bold text-[#17161a]">{@name}</span>
      </span>
      <span class={["[overflow-wrap:anywhere]", muted()]} data-testid="trust-history-title">
        {@title}
      </span>
    </span>
    """
  end

  @doc "Why it happened and who did it, as the reader may see them."
  @spec history_why(map(), map()) :: Phoenix.LiveView.Rendered.t()
  def history_why(entry, state) do
    me = state |> Map.get(:current_user) |> id_of()
    assigns = %{text: History.note(entry, me), runs: History.held_runs(entry)}

    ~H"""
    <span class={["[overflow-wrap:anywhere]", value()]} data-testid="trust-history-why">{@text}</span>
    <span :if={@runs != []} class="flex flex-wrap gap-x-2" data-testid="trust-history-runs">
      <.link
        :for={run <- @runs}
        navigate={Routes.run_path(run["id"])}
        class="text-[11.5px] font-bold text-[#4f4bcc] no-underline"
      >
        {gettext("Run \#{$number}", number: run["number"])}
      </.link>
    </span>
    """
  end

  defp id_of(%{id: id}), do: id
  defp id_of(_nobody), do: nil

  @doc """
  When, in the site's time zone, with the year when it is not this one; under a raise or a
  refusal the reader gave less than `MishkaAutomation.Workflow.Trust.undo_seconds/0` ago, **Undo**
  (`trust_undo_entry`, `MishkaAutomationWeb.Trust.Decide`), which takes the answer back and hides
  itself when that window closes (`mk-stale` of `MishkaAutomationWeb.Components.design_styles/1`).
  The line that says an answer was taken back hides the Undo of the line it names
  (`evidence["undoes"]`) as it comes in, since that line is drawn once.
  """
  @spec history_when(map(), map()) :: Phoenix.LiveView.Rendered.t()
  def history_when(entry, state) do
    now = DateTime.utc_now()

    assigns = %{
      at: When.text(entry.inserted_at, entry.site_id),
      title: When.title(entry.inserted_at, entry.site_id),
      undo?: undo?(entry, state |> Map.get(:current_user) |> id_of(), now),
      left: undo_left(entry, now),
      entry: entry,
      over: over(entry)
    }

    ~H"""
    <span class="flex flex-col items-start gap-1" phx-mounted={@over}>
      <span class={["whitespace-nowrap", muted()]} title={@title} data-testid="trust-history-when">
        {@at}
      </span>
      <button
        :if={@undo?}
        id={undo_id(@entry.id)}
        type="button"
        phx-click="trust_undo_entry"
        phx-value-kind={@entry.kind}
        phx-value-workflow={@entry.workflow_id}
        phx-value-site={@entry.site_id}
        class="cursor-pointer rounded-lg border border-[#ecebe6] bg-white px-2 py-0.5 text-[11.5px] font-bold text-[#3a382f]"
        style={"animation: mk-stale 0s #{@left}s forwards"}
        data-testid="trust-history-undo"
      >
        {gettext("Undo")}
      </button>
    </span>
    """
  end

  defp over(%{kind: :undone, evidence: %{"undoes" => id}}), do: JS.hide(to: "#" <> undo_id(id))
  defp over(_entry), do: nil

  defp undo_id(id), do: "trust-history-undo-#{id}"

  @doc """
  Whether History offers Undo on `entry` to the reader `me` at `now`: a raise or a refusal they
  gave less than `MishkaAutomation.Workflow.Trust.undo_seconds/0` ago.
  """
  @spec undo?(map(), String.t() | nil, DateTime.t()) :: boolean()
  def undo?(%{kind: kind, by_id: me, inserted_at: %DateTime{} = at}, me, now)
      when kind in [:raised, :refused] and is_binary(me),
      do: DateTime.diff(now, at, :second) < MishkaAutomation.Workflow.Trust.undo_seconds()

  def undo?(_entry, _me, _now), do: false

  # The seconds an entry's Undo has left: its row is drawn once (a stream), so the button hides
  # itself when the window closes, with no read and no timer on the page.
  defp undo_left(%{inserted_at: %DateTime{} = at}, now),
    do: max(MishkaAutomation.Workflow.Trust.undo_seconds() - DateTime.diff(now, at, :second), 1)

  defp undo_left(_entry, _now), do: 1

  @doc "The choices of History's kind filter, in the ledger's order."
  @spec kind_options() :: [{String.t(), String.t()}]
  def kind_options, do: for(kind <- LevelChangeTable.kinds(), do: {History.kind_name(kind), kind})

  ## Never allowed

  @doc """
  The line under a rule's pattern in its form: how it is written and what it holds for, and, once
  one is picked, the other names of the same act it stops (`MishkaAutomation.BlockRule.beside/1`).
  """
  @spec pattern_text(map()) :: String.t()
  def pattern_text(state) do
    how =
      dgettext(
        "mishka_gervaz",
        "Pick an installed step type or tool, or type a pattern (advanced): a * stands for any part, so deploy.* blocks every step type of deploy and blog:*:destroy every blog tool that destroys. It holds for workflows, not for an agent that connects from outside: the MCP hub's rules are for it."
      )

    case state |> FormState.value(:pattern, "") |> BlockRule.beside() do
      [] -> how
      names -> how <> " " <> beside_text(names)
    end
  end

  @doc ~s(The other names a rule holds for, in words: "It also holds for a, b: other names of the same act.")
  @spec beside_text([String.t()]) :: String.t()
  def beside_text(names),
    do:
      gettext("It also holds for {$names}: other names of the same act.",
        names: names |> Enum.map(&PlainWords.rule/1) |> Enum.uniq() |> Enum.join(", ")
      )

  @doc "What the rule holds for, in words, its pattern in the hint, and why it is blocked."
  @spec rule_pattern(map()) :: Phoenix.LiveView.Rendered.t()
  def rule_pattern(rule) do
    assigns = %{pattern: rule.pattern, why: rule.why}

    ~H"""
    <span class="flex min-w-0 flex-col">
      <span
        class="truncate text-[12.5px] font-bold text-[#17161a]"
        title={@pattern}
        data-testid="trust-rule-words"
      >
        {PlainWords.rule(@pattern)}
      </span>
      <span class={["truncate", muted()]}>{@why}</span>
    </span>
    """
  end

  @doc ~s(How many steps it refused this month: "refused 4 times", "no step tried it". An agent's refused calls are not among them.)
  @spec rule_refused(map()) :: Phoenix.LiveView.Rendered.t()
  def rule_refused(rule) do
    assigns = %{text: refused_text(rule.refused_since)}

    ~H"""
    <span class={["whitespace-nowrap", value()]} data-testid="trust-rule-refused">{@text}</span>
    """
  end

  @doc ~s(A rule's refusals this month in words: "refused 4 times this month".)
  @spec refused_text(non_neg_integer() | nil) :: String.t()
  def refused_text(count) when count in [0, nil], do: gettext("no step tried it this month")

  def refused_text(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{refused 1 time this month}}\n* {{refused {$count} times this month}}",
        count: count
      )

  @doc "When the rule was added, in the site's time zone."
  @spec rule_added(map()) :: Phoenix.LiveView.Rendered.t()
  def rule_added(rule) do
    assigns = %{
      at: When.text(rule.inserted_at, rule.site_id),
      title: When.title(rule.inserted_at, rule.site_id)
    }

    ~H"""
    <span class={["whitespace-nowrap", muted()]} title={@title} data-testid="trust-rule-added">
      {@at}
    </span>
    """
  end

  defp muted, do: @muted
  defp value, do: @value
end
