# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.ReceiptTrace do
  @moduledoc """
  A saved receipt as a trace on the Control room (#82), and as a line of its log, worked out from
  the `MishkaAutomation.Receipt` row with no query of its own.

    * `line/2` is the receipt as one line of the log: its level from the status
      (`MishkaAutomation.Receipts.Log.level_of/1`), the sentence of its status, who made it
      (`actor_word/1`) and through what (its source, said once when both read the same) and how
      long it took.
    * `build/3` is the open trace: the id, the operation, a state pill, the chips (Started, Took,
      Stages, Site, Who, Source, Node) and a timeline of the stages in the order the core gave,
      grouped by layer (App, Database, Screen) where the layer changes. A stage row has its dot,
      its name in words, its status, the reason when it is not verified, a "Required" mark when
      the operation requires it, and what was expected and seen, as the core saved them. The
      first stage that is not verified is marked "Stopped here". A stage with a time gets a bar
      placed by it; with no time, no bar is drawn and no time is made up.

  A stage another node saw names that node. A receipt whose evidence the nightly job removed says so,
  and after how many days, over the one stage that is left.

  Evidence is shown as saved: a field the core kept as `:matches` or `:differs` says only that.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Receipts.Log, as: ReceiptLog
  alias MishkaAutomationWeb.Control.Trace
  alias MishkaAutomationWeb.Run.Page, as: RunPage

  @doc "The trace id of a receipt: its receipt id."
  @spec trace_id(map()) :: String.t()
  def trace_id(%{receipt_id: id}), do: id

  @doc """
  The receipt as one line of the log, as the page's rows read a run's line: `%{id:, kind:
  :receipt, receipt_id:, at:, time:, level:, source: :receipt, message:, who:, took:, site_id:,
  trace:, json:}`.
  """
  @spec line(map(), String.t()) :: map()
  def line(receipt, zone) do
    %{
      id: "receipt-#{receipt.id}",
      kind: :receipt,
      receipt_id: receipt.receipt_id,
      at: receipt.finished_at,
      time: Trace.clock(receipt.finished_at, zone),
      level: ReceiptLog.level_of(receipt.status),
      source: :receipt,
      message: message(receipt),
      who: who(receipt),
      took: took(receipt.elapsed_us),
      site_id: receipt.site_id,
      trace: trace_id(receipt),
      json: json(receipt)
    }
  end

  @doc """
  The sentence of a receipt: "<operation> verified", "<operation> partly verified: <first stage
  not reached>", "<operation> not verified: <first stage>" or "<operation> failed at <stage>".
  """
  @spec message(map()) :: String.t()
  def message(%{status: :verified, operation: operation}),
    do: gettext("{$operation} verified", operation: operation)

  def message(%{status: :failed, operation: operation} = receipt) do
    stage = Enum.find(receipt.stages || [], &(field(&1, "status") == "failed"))
    gettext("{$operation} failed at {$stage}", operation: operation, stage: stage_word(stage))
  end

  def message(%{status: :partial, operation: operation} = receipt) do
    gettext("{$operation} partly verified: {$stage}",
      operation: operation,
      stage: stage_word(stopped(receipt))
    )
  end

  def message(%{operation: operation} = receipt) do
    gettext("{$operation} not verified: {$stage}",
      operation: operation,
      stage: stage_word(stopped(receipt))
    )
  end

  @doc "The words of a receipt's status, an atom or its name, as its pill says them."
  @spec status_word(atom() | String.t()) :: String.t()
  def status_word(:verified), do: gettext("Verified")
  def status_word(:partial), do: gettext("Partly verified")
  def status_word(:unverified), do: gettext("Not verified")
  def status_word(:failed), do: gettext("Failed")

  def status_word(name) when is_binary(name) do
    MishkaAutomation.Receipt.statuses()
    |> Enum.find(:unverified, &(Atom.to_string(&1) == name))
    |> status_word()
  end

  @doc "Who made a receipt, as the Who filter says it."
  @spec who_word(atom()) :: String.t()
  def who_word(:agent), do: gettext("Agent")
  def who_word(:person), do: gettext("Person")
  def who_word(:system), do: gettext("System")

  @doc """
  Who made `receipt`, in words: "A person" when its actor is a master or a site user, as a run's
  line says it, otherwise who its source names (`who_word/1`).
  """
  @spec actor_word(map()) :: String.t()
  def actor_word(%{actor_kind: kind}) when kind in [:master, :user], do: gettext("A person")
  def actor_word(receipt), do: who_word(ReceiptLog.who_of(receipt.source))

  defp who(receipt) do
    case {actor_word(receipt), source_word(receipt.source)} do
      {same, same} -> same
      {who, source} -> gettext("{$who} · {$source}", who: who, source: source)
    end
  end

  @doc "The core's source of a receipt in words."
  @spec source_word(atom()) :: String.t()
  def source_word(:admin), do: gettext("Admin page")
  def source_word(:api), do: gettext("API")
  def source_word(:agent), do: gettext("Agent")
  def source_word(:job), do: gettext("Job")
  def source_word(:test), do: gettext("Test")
  def source_word(_system), do: gettext("System")

  defp took(us) when is_integer(us) and us >= 0, do: RunPage.ms(div(us, 1000))
  defp took(_us), do: ""

  @doc """
  The open trace of `receipt` for a page in `zone`: `%{receipt_id:, operation:, status:,
  status_word:, chips:, groups:, timed?:, subject_id:, link:, json:}`. `groups` are
  `%{layer:, label:, rows:}` in the order of the stages; `link` is the record's page
  (`MishkaAutomation.Receipts.Links.link/2`), `:deleted` when the record is gone, nil for none. `site` names the
  site in the chips (a master on All sites), nil for none.
  """
  @spec build(map(), String.t(), keyword()) :: map()
  def build(receipt, zone, opts \\ []) do
    stages = receipt.stages || []
    stop = stop_index(stages)
    required = receipt.required || []
    bars = bars(stages)

    rows =
      stages
      |> Enum.with_index()
      |> Enum.map(fn {stage, index} ->
        row(stage, index, stop, required, Enum.at(bars, index))
      end)

    groups =
      rows
      |> Enum.chunk_by(& &1.layer)
      |> Enum.map(fn [first | _rest] = rows ->
        %{layer: first.layer, label: layer_word(first.layer), rows: rows}
      end)

    %{
      receipt_id: receipt.receipt_id,
      operation: receipt.operation,
      status: receipt.status,
      status_word: status_word(receipt.status),
      chips: chips(receipt, stages, zone, opts[:site]),
      groups: groups,
      timed?: Enum.any?(bars),
      subject_id: receipt.subject_id,
      link: opts[:link],
      json: json(receipt),
      thinned: thinned(receipt)
    }
  end

  # The days it kept its evidence, from its own times: the site's setting may have changed since.
  defp thinned(%{thinned_at: %DateTime{} = at, finished_at: finished_at}) do
    gettext(
      ".input {$days :number}\n.match $days\none {{The evidence was removed after 1 day.}}\n* {{The evidence was removed after {$days} days.}}",
      days: DateTime.diff(at, finished_at, :day)
    )
  end

  defp thinned(_whole), do: nil

  # A receipt is kept for months: one that is not of today names its day.
  defp started(at, zone) do
    clock = Trace.clock(at, zone)
    day = day(at, zone)
    if day == day(DateTime.utc_now(), zone), do: clock, else: "#{day} #{clock}"
  end

  defp day(at, zone) do
    case DateTime.shift_zone(at, zone) do
      {:ok, local} -> DateTime.to_date(local)
      {:error, _zone} -> DateTime.to_date(at)
    end
  end

  defp chips(receipt, stages, zone, site) do
    verified = Enum.count(stages, &(field(&1, "status") == "verified"))

    [
      {gettext("Started"), receipt.started_at && started(receipt.started_at, zone)},
      {gettext("Took"), took(receipt.elapsed_us)},
      {gettext("Stages"),
       if(is_nil(receipt.thinned_at),
         do:
           gettext("{$verified} of {$total} verified", verified: verified, total: length(stages))
       )},
      {gettext("Site"), site},
      {gettext("Who"), actor_word(receipt)},
      {gettext("Source"), source_word(receipt.source)},
      {gettext("Node"), receipt.node}
    ]
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
  end

  defp row(stage, index, stop, required, bar) do
    status = field(stage, "status")
    name = field(stage, "name")

    %{
      index: index,
      layer: field(stage, "layer") || "app",
      name: stage_word(stage),
      status: status,
      status_word: stage_status_word(status),
      reason: reason(status, field(stage, "reason")),
      required?: name in required or field(stage, "kind") in required,
      stopped?: index == stop,
      evidence: evidence(field(stage, "expected"), field(stage, "observed")),
      limits: limits(field(stage, "kind")),
      node: field(stage, "node"),
      bar: bar
    }
  end

  defp stop_index(stages),
    do: Enum.find_index(stages, &(field(&1, "status") not in ["verified", "skipped"]))

  defp stopped(receipt) do
    stages = receipt.stages || []

    case stop_index(stages) do
      nil -> nil
      index -> Enum.at(stages, index)
    end
  end

  @doc "A stage's name in words; a side effect or a stage of an extension by its own name."
  @spec stage_word(map() | nil) :: String.t()
  def stage_word(nil), do: gettext("a stage")

  def stage_word(stage) do
    case core_stage_word(field(stage, "kind")) do
      nil -> to_string(field(stage, "name") || field(stage, "kind"))
      word -> word
    end
  end

  defp core_stage_word("validated"), do: gettext("Input validated")
  defp core_stage_word("action_committed"), do: gettext("Action committed")
  defp core_stage_word("db_read_back"), do: gettext("Read back from the database")
  defp core_stage_word("job_enqueued"), do: gettext("Job queued")
  defp core_stage_word("job_done"), do: gettext("Job done")
  defp core_stage_word("broadcast_published"), do: gettext("Broadcast published")
  defp core_stage_word("ui_observed"), do: gettext("Seen by a page")
  defp core_stage_word("dispatched"), do: gettext("Handed on")
  defp core_stage_word(_side_effect), do: nil

  @doc "A stage's status in words."
  @spec stage_status_word(String.t() | nil) :: String.t()
  def stage_status_word("verified"), do: gettext("Verified")
  def stage_status_word("failed"), do: gettext("Failed")
  def stage_status_word("skipped"), do: gettext("Skipped")
  def stage_status_word(_unverified), do: gettext("Not verified")

  defp reason("verified", _reason), do: nil
  defp reason(_status, nil), do: nil
  defp reason(_status, "not_reached"), do: gettext("not reached")
  defp reason(_status, "no_observer"), do: gettext("no page was watching")
  defp reason(_status, "pending"), do: gettext("still waiting for its evidence")
  defp reason(_status, "timeout"), do: gettext("no evidence came in time")
  defp reason(_status, "mismatch"), do: gettext("what was found differs from what was expected")
  defp reason(_status, "not_found"), do: gettext("the record was not found")
  defp reason(_status, "raised"), do: gettext("the check itself failed")
  defp reason(_status, "refused"), do: gettext("refused")
  defp reason(_status, "invalid"), do: gettext("the input was not valid")
  defp reason(_status, "off"), do: gettext("turned off")
  defp reason(_status, "other_node"), do: gettext("the job ran on another node")
  defp reason(_status, reason), do: to_string(reason)

  @doc "The layer of a stage in words."
  @spec layer_word(String.t()) :: String.t()
  def layer_word("db"), do: gettext("Database")
  def layer_word("ui"), do: gettext("Screen")
  def layer_word(_app), do: gettext("App")

  # What was expected and what was seen, field by field when both are maps, as saved.
  defp evidence(nil, nil), do: []

  defp evidence(expected, observed) when is_map(expected) or is_map(observed) do
    expected = if is_map(expected), do: expected, else: %{}
    observed = if is_map(observed), do: observed, else: %{}

    (Map.keys(expected) ++ Map.keys(observed))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.map(&{to_string(&1), shown(Map.get(expected, &1)), shown(Map.get(observed, &1))})
  end

  defp evidence(expected, observed), do: [{"", shown(expected), shown(observed)}]

  defp shown(nil), do: "—"
  defp shown("matches"), do: gettext("matches")
  defp shown("differs"), do: gettext("differs")
  defp shown(value) when is_binary(value), do: value
  defp shown(value), do: Jason.encode!(value)

  @doc "One line on what a verified stage of `kind` does not prove."
  @spec limits(String.t() | nil) :: String.t() | nil
  def limits("action_committed"),
    do: gettext("The action said it committed; this does not read the database itself.")

  def limits("db_read_back"),
    do:
      gettext(
        "The row held the values right after; caches, other nodes and side effects are not the table."
      )

  def limits("job_enqueued"), do: gettext("The job was queued; this does not say it ran.")
  def limits("job_done"), do: gettext("The job ended; what it changed is not checked here.")

  def limits("broadcast_published"),
    do: gettext("The message was sent; this does not say a page received it.")

  def limits("ui_observed"),
    do: gettext("One page saw the change; other pages and visitors are not checked.")

  def limits("validated"), do: gettext("The input passed its checks; nothing was saved by this.")
  def limits(_kind), do: nil

  # A bar for each stage the core gave a time, placed between the first and the last time; none
  # when fewer than two stages have a time.
  defp bars(stages) do
    times = Enum.map(stages, &time(field(&1, "at")))

    case Enum.reject(times, &is_nil/1) do
      [_one, _two | _more] = known ->
        first = Enum.min(known, DateTime)
        span = max(DateTime.diff(Enum.max(known, DateTime), first, :microsecond), 1)

        Enum.map(times, fn
          nil -> nil
          at -> %{left: Float.round(DateTime.diff(at, first, :microsecond) * 100 / span, 2)}
        end)

      _too_few ->
        Enum.map(stages, fn _stage -> nil end)
    end
  end

  defp time(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, time, _offset} -> time
      {:error, _reason} -> nil
    end
  end

  defp time(_at), do: nil

  defp field(stage, key) when is_map(stage),
    do: Map.get(stage, key) || Map.get(stage, String.to_existing_atom(key))

  @doc "The receipt as JSON, the public receipt the core announced, as saved."
  @spec json(map()) :: String.t()
  def json(receipt) do
    %{
      id: receipt.receipt_id,
      site_id: receipt.site_id,
      operation: receipt.operation,
      resource: receipt.resource,
      action: receipt.action,
      subject_id: receipt.subject_id,
      actor_id: receipt.actor_id,
      actor_kind: receipt.actor_kind,
      source: receipt.source,
      status: receipt.status,
      required: receipt.required,
      visibility: receipt.visibility,
      stages: receipt.stages,
      thinned_at: receipt.thinned_at,
      started_at: receipt.started_at,
      finished_at: receipt.finished_at,
      elapsed_us: receipt.elapsed_us,
      node: receipt.node,
      error: receipt.error
    }
    |> Jason.encode!(pretty: true)
  end
end
