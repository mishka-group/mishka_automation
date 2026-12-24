# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Alert.OnReceipts do
  @moduledoc """
  An alert whose source is "Receipts" (#84): it counts the site's saved agent receipts
  (`MishkaAutomation.Receipt`) in place of the log's lines, so a tool that answered ok over a row
  that is not there reaches a person. `MishkaAutomation.Alert.Watch` hands it every alert with that
  source; its line, window, quiet hours, people and targets are any alert's.

  The rule has three fields of its own:

    * `operation`: one operation (`"blog:post:publish"`), nil for any;
    * `receipt_status`: `"failed"` (the default), `"partial"` (failed or partly verified) or
      `"open"` (anything not verified);
    * `stage`: one kind of stage (`"db_read_back"`) that did not pass, nil for any.

  ## Who is told

  The one who makes it holds "Agent receipts"
  (`MishkaAutomation.Resources.Validations.ReceiptAlert`), and `tell/3` tells each of its people only
  of the receipts they may read themselves, by the receipts' own rule: the permission, and a name of
  the operation's `visibility`. Somebody whose own receipts do not go over the line is not told.

  ## What it says

  A message holds the operation, the stage that stopped it, how many and an address in the Control
  room, never what was expected or found. A decision card is for one failure (an operation and the
  stage it stopped at), not one for each receipt, and one failure has one open card for an alert.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Alert.Deliver
  alias MishkaAutomation.{Receipt, Receipts}
  alias MishkaAutomation.Receipts.Log
  alias MishkaAutomationWeb.Control.ReceiptTrace
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Agent.Operation

  @source "receipt"
  @read "admin:dashboard:agent:receipts"
  @full "admin:dashboard:*"
  @statuses ~w(failed partial open)
  @stages ~w(validated action_committed db_read_back broadcast_published job_enqueued job_done
             ui_observed)
  # Receipts read to name what failed, over the alert's own line.
  @named 200
  @failures 5

  @doc "The source an alert on receipts has."
  @spec source() :: String.t()
  def source, do: @source

  @doc "Whether `alert` counts receipts."
  @spec on?(map()) :: boolean()
  def on?(alert), do: Map.get(alert, :source) == @source

  @doc "The permission that reads receipts, which the maker and the people told hold."
  @spec permission() :: String.t()
  def permission, do: @read

  @doc "The receipts the alert counts at `now`, a query of `MishkaAutomation.Receipt`, no tenant set."
  @spec matching(map(), DateTime.t()) :: Ash.Query.t()
  def matching(alert, now \\ DateTime.utc_now()) do
    since = DateTime.add(now, -alert.within * 60, :second)

    Receipt
    |> Ash.Query.new()
    |> Ash.Query.filter(
      site_id == ^alert.site_id and finished_at >= ^since and status in ^statuses(alert)
    )
    |> of_operation(alert.operation)
    |> stopped_at(alert.stage)
  end

  defp of_operation(query, none) when none in [nil, ""], do: query
  defp of_operation(query, name), do: Ash.Query.filter(query, operation == ^name)

  defp stopped_at(query, none) when none in [nil, ""], do: query

  defp stopped_at(query, kind) do
    Ash.Query.filter(
      query,
      fragment(
        "EXISTS (SELECT 1 FROM unnest(?) AS s WHERE s ->> 'kind' = ? AND s ->> 'status' NOT IN ('verified', 'skipped'))",
        stages,
        ^kind
      )
    )
  end

  defp statuses(%{receipt_status: "open"}), do: Log.statuses() -- [:verified]
  defp statuses(%{receipt_status: "partial"}), do: [:failed, :partial]
  defp statuses(_failed), do: [:failed]

  @doc "The level of the log the alert's status reaches down to, which its message is marked with."
  @spec level(String.t() | nil) :: String.t()
  def level(status) when status in ["partial", "open"], do: "warn"
  def level(_failed), do: "error"

  @doc """
  Tells the alert's people who may read what went over its line (see the moduledoc), or, for
  `:morning`, that it did in its quiet hours. Two reads, whoever is told: the people and the receipts.
  """
  @spec tell(map(), :tell | :morning, non_neg_integer()) :: :ok
  def tell(alert, :morning, _count) do
    case Enum.map(readers(alert), & &1.id) do
      [] ->
        :ok

      people ->
        Deliver.deliver(%{alert | people: people}, %{
          title: title(alert),
          body: morning(alert),
          link: Routes.control_path(log_params(alert))
        })
    end
  end

  def tell(alert, :tell, count) do
    receipts = found(alert)

    alert
    |> readers()
    |> Enum.group_by(&seen(&1, receipts), & &1.id)
    |> Enum.each(fn {seen, people} -> told(%{alert | people: people}, seen, receipts, count) end)
  end

  defp readers(alert) do
    User
    |> Ash.Query.filter(id in ^alert.people)
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read!(authorize?: false, tenant: nil)
    |> Enum.filter(&holds?(&1, [@read]))
  end

  defp holds?(person, names), do: AccessPermissions.match?(person, %{}, permissions: names)

  defp found(alert) do
    alert
    |> matching()
    |> Ash.Query.select([:receipt_id, :operation, :status, :stages, :required, :visibility])
    |> Ash.Query.sort(finished_at: :desc, id: :desc)
    |> Ash.Query.limit(alert.more_than + @named)
    |> Ash.read!(authorize?: false, tenant: alert.site_id)
  end

  defp seen(person, receipts) do
    case holds?(person, [@full]) do
      true -> receipts
      false -> Enum.filter(receipts, &holds?(person, &1.visibility))
    end
  end

  # Whoever sees every receipt that was read is told the whole count; the others what they see.
  defp told(alert, seen, receipts, count) do
    count = if length(seen) == length(receipts), do: count, else: length(seen)

    if count > alert.more_than do
      failures = failures(seen)

      Deliver.deliver(alert, %{
        title: title(alert),
        body: body(alert, count, failures),
        link: Routes.control_path(log_params(alert)),
        cards: Enum.map(failures, &card(alert, &1))
      })
    end
  end

  @doc """
  What went wrong in `receipts`, the newest first: each operation with the stage it stopped at, how
  often, and the newest receipt that says so; at most #{@failures}.
  """
  @spec failures([Receipt.t()]) :: [map()]
  def failures(receipts) do
    receipts
    |> Enum.map(&{&1, Receipts.stopped_at(&1.stages, &1.required)})
    |> Enum.group_by(fn {receipt, stage} -> {receipt.operation, stage["name"]} end)
    |> Enum.map(fn {{operation, name}, [{newest, stage} | _rest] = all} ->
      %{
        operation: operation,
        key: "#{operation} #{name}",
        status: newest.status,
        stage: ReceiptTrace.stage_word(stage),
        receipt_id: newest.receipt_id,
        count: length(all)
      }
    end)
    |> Enum.sort_by(& &1.count, :desc)
    |> Enum.take(@failures)
  end

  defp title(alert), do: plain("default", gettext_noop("Alert: {$name}"), name: alert.name)

  defp body(alert, count, failures) do
    head =
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{{$count} receipt in the last {$minutes} min, more than its line of {$line}.}}\n* {{{$count} receipts in the last {$minutes} min, more than its line of {$line}.}}"
        ),
        minutes: alert.within,
        line: alert.more_than,
        count: count
      )

    Enum.join([head | Enum.map(failures, &(sentence(&1) <> "."))], " ")
  end

  defp sentence(%{operation: operation, stage: stage}),
    do:
      plain("default", gettext_noop("{$operation} stopped at {$stage}"),
        operation: operation,
        stage: stage
      )

  defp morning(alert),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{It went over its line once in the quiet hours: more than {$line} receipts within {$minutes} min.}}\n* {{It went over its line {$count} times in the quiet hours: more than {$line} receipts within {$minutes} min.}}"
        ),
        line: alert.more_than,
        minutes: alert.within,
        count: alert.held
      )

  # A decision card of one failure: `failure` keeps a second one from opening beside it.
  defp card(alert, failure) do
    what = sentence(failure)

    %{
      title: failed(failure.status, what),
      subject: what,
      body:
        plain(
          "default",
          gettext_noop(
            ".input {$count :number}\n.match $count\none {{Once in the last {$minutes} min. The CMS checked it, whatever the tool answered.}}\n* {{{$count} times in the last {$minutes} min. The CMS checked it, whatever the tool answered.}}"
          ),
          minutes: alert.within,
          count: failure.count
        ),
      link: Routes.control_path(receipt: failure.receipt_id),
      failure: failure.key
    }
  end

  defp failed(:failed, what),
    do: plain("default", gettext_noop("Receipt failed: {$what}"), what: what)

  defp failed(:partial, what),
    do: plain("default", gettext_noop("Receipt partly verified: {$what}"), what: what)

  defp failed(_unverified, what),
    do: plain("default", gettext_noop("Receipt not verified: {$what}"), what: what)

  @doc "The Control room's address params that keep the log to what the alert counts."
  @spec log_params(map()) :: map()
  def log_params(alert) do
    %{
      "source" => @source,
      "level" => level(alert.receipt_status),
      "op" => alert.operation,
      "window" => if(alert.within > 60, do: "day", else: "hour")
    }
    |> Map.reject(fn {_key, value} -> value in [nil, ""] end)
  end

  @doc "The operations its form offers, any first: every one an installed extension declares."
  @spec operation_options() :: [{String.t(), String.t()}]
  def operation_options do
    names = Operation.all() |> Enum.map(& &1.name) |> Enum.sort()
    [{dgettext("mishka_gervaz", "Any operation"), ""} | Enum.map(names, &{&1, &1})]
  end

  @doc "The statuses its form offers, `{words, value}`."
  @spec status_options() :: [{String.t(), String.t()}]
  def status_options, do: Enum.map(@statuses, &{status_label(&1), &1})

  @doc "A status of the rule in words."
  @spec status_label(String.t() | nil) :: String.t()
  def status_label("partial"), do: gettext("Failed or partly verified")
  def status_label("open"), do: gettext("Anything not verified")
  def status_label(_failed), do: gettext("Failed")

  @doc "The kinds of stage its form offers, any first."
  @spec stage_options() :: [{String.t(), String.t()}]
  def stage_options,
    do: [{dgettext("mishka_gervaz", "Any stage"), ""} | Enum.map(@stages, &{stage_label(&1), &1})]

  @doc "A kind of stage in words."
  @spec stage_label(String.t() | nil) :: String.t()
  def stage_label(none) when none in [nil, ""], do: gettext("Any stage")
  def stage_label(kind), do: ReceiptTrace.stage_word(%{"kind" => kind})
end
