# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts do
  @moduledoc """
  The agent receipts Automation saves (#80, #81): what the CMS core verified of an operation,
  kept in `MishkaAutomation.Receipt` after the core forgets it.

  The way in is one plugin on the core's `"agent:receipt:finished"` event
  (`MishkaAutomation.Hooks.SaveReceipts`), which hands the public receipt to the node's writer
  (`MishkaAutomation.Receipts.Writer`) and does nothing else. The core sends it from a task after
  the operation returned, only while "Keep agent receipts" is on, so saving never slows or fails
  the operation and adds no query to it.

  `input/1` is what a saved row holds of a public receipt (`MishkaCmsCore.Agent.Receipt.to_public/1`):
  only the keys listed there, so a key the core may add later, or anything that is not part of a
  receipt, is never kept. A receipt with no site (a master's own operation, a global record) or of
  a site that has not installed Automation is not saved.

  Out of Automation a receipt goes as `public/1` says it: `fetch/3` answers one, from this node's
  memory while the core holds it and else the saved row, and `list/3` a short list. Both read as a
  person, on one site.

  In IEx, `recent/1` lists the newest receipts, `show/1` opens one and `tail/1` follows new ones, as
  `mix mishka_automation.receipts` does in a terminal (`MishkaAutomation.Receipts.Terminal`):

      MishkaAutomation.Receipts.recent(site: "shop.example.com", status: :failed)

  A test asserts one with `MishkaAutomation.Test.ReceiptAssertions`.
  """

  alias MishkaAutomation.Receipt
  alias MishkaAutomation.Receipts.{Finished, Terminal}
  alias MishkaAutomation.Topics
  alias MishkaCmsCore.Agent.Receipt, as: CoreReceipt
  alias MishkaCmsCore.Agent.Receipts, as: CoreReceipts

  require Ash.Query

  @app :mishka_automation
  @kinds %{"master" => :master, "user" => :user, "system" => :system}
  @stage_keys ~w(kind name key layer status reason limits at elapsed_us expected observed)

  @doc """
  The attributes of a `MishkaAutomation.Receipt` for the public receipt `public`, with the site
  it belongs to: `{:ok, site_id, attributes}`, or `:skip` for a receipt with no site or no id, or
  of a site that has not installed Automation (one settings cache read, no query).
  """
  @spec input(map()) :: {:ok, String.t(), map()} | :skip
  def input(%{"id" => "rcpt_" <> _rest = id, "site_id" => site_id} = public)
      when is_binary(site_id) and site_id != "" do
    case MishkaCmsCore.Install.Extensions.installed?(site_id, @app) do
      true -> {:ok, site_id, attributes(id, public)}
      false -> :skip
    end
  end

  def input(_public), do: :skip

  defp attributes(id, public) do
    actor = map(public["actor"])
    stages = public["stages"] |> list() |> Enum.map(&Map.take(map(&1), ["node" | @stage_keys]))

    %{
      receipt_id: id,
      operation: public["operation"],
      resource: public["resource"],
      action: public["action"],
      subject_id: text(public["subject_id"]),
      actor_id: text(actor["id"]),
      actor_kind: Map.get(@kinds, actor["kind"], :system),
      source: public["source"] || "system",
      status: public["status"],
      required: list(public["required"]),
      visibility: list(public["visibility"]),
      stages: stages,
      started_at: public["started_at"],
      finished_at: public["finished_at"],
      elapsed_us: public["elapsed_us"],
      evidence_at: evidence_at(stages, public["finished_at"]),
      node: public["node"],
      origin: Finished.origin(public),
      error: public["error"]
    }
  end

  # The newest `at` of the stages, ISO 8601 in UTC, so the strings sort as the times do.
  defp evidence_at(stages, finished_at) do
    stages
    |> Enum.map(& &1["at"])
    |> Enum.filter(&is_binary/1)
    |> Enum.max(fn -> finished_at end)
  end

  defp text(nil), do: nil
  defp text(value) when is_binary(value), do: value
  defp text(value), do: to_string(value)

  defp map(value) when is_map(value), do: value
  defp map(_value), do: %{}

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  @doc """
  The stage that stopped a receipt with `stages`, or nil when none did: the first that failed, else
  the first of the `required` names not verified, else the first not verified. `stages` are the
  core's or a saved row's.

      iex> stages = [%{"name" => "ui", "status" => "unverified"}, %{"name" => "db", "status" => "failed"}]
      iex> MishkaAutomation.Receipts.stopped_at(stages, ["db"])
      %{"name" => "db", "status" => "failed"}
      iex> MishkaAutomation.Receipts.stopped_at([%{"name" => "db", "status" => "verified"}], ["db"])
      nil
  """
  @spec stopped_at([map()], [String.t() | atom()]) :: map() | nil
  def stopped_at(stages, required) do
    required = Enum.map(required, &to_string/1)
    open = Enum.reject(stages, &(stood(&1, :status) in ["verified", "skipped"]))

    Enum.find(open, &(stood(&1, :status) == "failed")) ||
      Enum.find(open, &(stood(&1, :name) in required)) ||
      List.first(open)
  end

  defp stood(stage, key),
    do: to_string(Map.get(stage, key) || Map.get(stage, Atom.to_string(key)))

  @doc """
  The saved receipts of `ids` on `site_id` that `actor` may read, by their id: what a page shows
  beside the steps or the calls that name them. One query, none for no id. One not saved yet, gone
  or not the reader's is not in it.
  """
  @spec of([String.t() | nil], map() | nil, String.t()) :: %{String.t() => Receipt.t()}
  def of(ids, actor, site_id) do
    case ids |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [] ->
        %{}

      ids ->
        Receipt
        |> Ash.Query.filter(receipt_id in ^ids)
        |> Ash.read!(actor: actor, tenant: site_id)
        |> Map.new(&{&1.receipt_id, &1})
    end
  end

  @doc """
  One receipt as `public/1` says it, for `actor`, or `{:error, :not_found}`: the same for an id
  that is not there, one of another site and one the actor may not read. `opts`: `:site_id` (the
  one site it is read on; every site the actor reaches when it is nil) and `:surface` (`:api`, else
  the dashboard).

  The core's memory answers with no query, so a receipt that has just ended is found before the
  writer has saved it; else the saved row does, one query, so one of another node is found too.
  """
  @spec fetch(String.t(), map() | nil, keyword()) :: {:ok, map()} | {:error, :not_found}
  def fetch(id, actor, opts \\ []) do
    site_id = opts[:site_id]

    case CoreReceipts.get(id, actor, surface: opts[:surface]) do
      {:ok, %{site_id: at} = receipt} when is_nil(site_id) or at == site_id ->
        {:ok, public(receipt)}

      _not_here ->
        saved(id, actor, opts)
    end
  end

  defp saved(id, actor, opts) do
    Receipt
    |> Ash.Query.for_read(:get_by_receipt_id, %{receipt_id: id}, reads(actor, opts))
    |> of_site(opts[:site_id])
    |> Ash.read_one()
    |> case do
      {:ok, %Receipt{} = receipt} -> {:ok, public(receipt)}
      _none -> {:error, :not_found}
    end
  end

  defp of_site(query, nil), do: query
  defp of_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp reads(actor, opts) do
    surface = if opts[:surface] == :api, do: %{shared: %{admin_surface: :api}}, else: %{}
    [actor: actor, tenant: opts[:site_id], context: surface]
  end

  @doc """
  The newest saved receipts `actor` may read that `args` keep (`:operation`, `:status`,
  `:subject_id`, `:since` and `:limit`, 20 by default and 100 at most), each only what one picks a
  receipt by: `"id"`, `"operation"`, `"status"`, `"finished_at"`, `"subject_id"` and
  `"stopped_at"`. `opts` as `fetch/3`. One query.
  """
  @spec list(map(), map() | nil, keyword()) :: [map()]
  def list(args, actor, opts \\ []), do: args |> read(actor, opts) |> Enum.map(&line/1)

  defp read(args, actor, opts) do
    action = if is_nil(opts[:site_id]), do: :master_recent, else: :recent

    args =
      args |> Map.take([:operation, :status, :subject_id, :limit]) |> Map.put(:from, args[:since])

    Receipt
    |> Ash.Query.for_read(action, args, reads(actor, opts))
    |> Ash.read()
    |> case do
      {:ok, receipts} -> receipts
      {:error, _refused} -> []
    end
  end

  defp line(receipt),
    do:
      receipt
      |> public()
      |> Map.take(~w(id operation status finished_at subject_id stopped_at))

  @doc """
  A receipt as it leaves Automation, to an agent or a script, a map with string keys: what the core
  verified, stage by stage, with `"stopped_at"` (the name of the stage that stopped it, nil for
  none), `"pending_stages"` (the ones a job or a screen has still to answer, which are not failures)
  and `"updated_at"` (when the newest of its evidence was seen). `receipt` is the core's or a saved
  row, and both say the same. One whose evidence the nightly job removed has `"evidence_removed_at"` and
  of its stages only the one that stopped it. Never the permission names it is read by, nor the server's name.
  """
  @spec public(CoreReceipt.t() | Receipt.t()) :: map()
  def public(%CoreReceipt{} = receipt) do
    public = CoreReceipt.to_public(receipt)
    stages = public["stages"] |> list() |> Enum.map(&Map.take(map(&1), @stage_keys))
    said(public, map(public["actor"]), stages, evidence_at(stages, public["finished_at"]))
  end

  def public(%Receipt{} = receipt) do
    %{
      "id" => receipt.receipt_id,
      "operation" => receipt.operation,
      "resource" => receipt.resource,
      "action" => receipt.action,
      "subject_id" => receipt.subject_id,
      "source" => to_string(receipt.source),
      "status" => to_string(receipt.status),
      "required" => receipt.required,
      "started_at" => iso(receipt.started_at),
      "finished_at" => iso(receipt.finished_at),
      "elapsed_us" => receipt.elapsed_us,
      "error" => receipt.error
    }
    |> said(
      %{"id" => receipt.actor_id, "kind" => to_string(receipt.actor_kind)},
      Enum.map(receipt.stages, &Map.take(&1, @stage_keys)),
      iso(receipt.evidence_at)
    )
    |> thinned(receipt)
  end

  defp thinned(public, %{thinned_at: %DateTime{} = at}),
    do: Map.put(public, "evidence_removed_at", iso(at))

  defp thinned(public, _whole), do: public

  defp said(receipt, actor, stages, updated_at) do
    receipt
    |> Map.take(~w(id operation resource action subject_id source status required started_at
                   finished_at elapsed_us error))
    |> Map.merge(%{
      "actor" => Map.take(actor, ["id", "kind"]),
      "stages" => stages,
      "stopped_at" => (stopped_at(stages, list(receipt["required"])) || %{})["name"],
      "pending_stages" => for(%{"reason" => "pending"} = stage <- stages, do: stage["name"]),
      "updated_at" => updated_at
    })
  end

  defp iso(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp iso(_none), do: nil

  @doc """
  Where the saved receipt `id` of `site_id` stands, for a check that no person asked
  (`MishkaAutomation.Receipts.Check`): `%{id:, status:, required:, stages:}`, each stage its
  `"kind"`, `"name"` and `"status"` and nothing else, or nil. One query, read as the system.
  """
  @spec standing(String.t(), String.t()) :: map() | nil
  def standing(id, site_id), do: id |> saved(site_id) |> stands()

  @doc """
  As `standing/2`, for a check that asks right after the change (#336): it waits until the receipt is
  saved and none of its stages waits any more (`MishkaAutomation.Receipts.Finished.settled?/1`),
  each save told on the site's events topic. It has no end of its own: the caller's time is its
  limit, and the caller is a process of the check alone, for it subscribes.
  """
  @spec settled(String.t(), String.t()) :: map()
  def settled(id, site_id) do
    Enum.each(Topics.events(site_id), &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
    await_settled(saved(id, site_id), id, site_id)
  end

  defp await_settled(receipt, id, site_id) do
    case receipt && Finished.settled?(receipt) do
      true ->
        stands(receipt)

      _not_yet ->
        receive do
          %Phoenix.Socket.Broadcast{payload: %{data: %Receipt{receipt_id: ^id}}} ->
            await_settled(saved(id, site_id), id, site_id)
        end
    end
  end

  defp saved(id, site_id) do
    Receipt
    |> Ash.Query.filter(receipt_id == ^id)
    |> Ash.Query.select([:receipt_id, :status, :required, :stages])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp stands(nil), do: nil

  defp stands(receipt),
    do: %{
      id: receipt.receipt_id,
      status: to_string(receipt.status),
      required: receipt.required,
      stages: Enum.map(receipt.stages, &Map.take(&1, ["kind", "name", "status"]))
    }

  @doc """
  How many receipts the runs of `workflow` left in the last 30 days, by status, as `actor` may read
  them: `%{verified: 12, failed: 1, open: 0}`, `open` the partly verified and the not verified.
  A sandbox run leaves none. One query. It is shown beside the evidence for the next level and
  changes no level.
  """
  @spec counts(map(), map() | nil) :: %{
          verified: non_neg_integer(),
          failed: non_neg_integer(),
          open: non_neg_integer()
        }
  def counts(workflow, actor) do
    since = DateTime.add(DateTime.utc_now(), -30, :day)
    of = fn statuses -> Ash.Query.filter(Receipt, status in ^statuses) end

    Receipt
    |> Ash.Query.filter(finished_at >= ^since)
    |> Ash.Query.filter(
      fragment(
        "? IN (SELECT s.receipt_id FROM mishka_automation_step_runs AS s JOIN mishka_automation_runs AS r ON r.id = s.run_id WHERE r.workflow_id = ? AND s.receipt_id IS NOT NULL AND r.inserted_at >= ?)",
        receipt_id,
        type(^workflow.id, :uuid),
        type(^since, :utc_datetime_usec)
      )
    )
    |> Ash.aggregate(
      [
        {:verified, :count, query: of.([:verified])},
        {:failed, :count, query: of.([:failed])},
        {:open, :count, query: of.([:partial, :unverified])}
      ],
      actor: actor,
      tenant: workflow.site_id
    )
    |> case do
      {:ok, counts} -> Map.new(counts, fn {name, count} -> {name, count || 0} end)
      {:error, _refused} -> %{verified: 0, failed: 0, open: 0}
    end
  end

  @doc """
  How the receipts of the items of a "For each item" ended at the step `step_id` of `run`, by
  status, as `actor` may read them: `%{verified: 198, failed: 2}`, a status with none left out. An
  item tried again counts by its last try. One query.
  """
  @spec of_items(map(), String.t(), map() | nil) :: %{atom() => pos_integer()}
  def of_items(run, step_id, actor) do
    of = fn status -> Ash.Query.filter(Receipt, status == ^status) end

    Receipt
    |> Ash.Query.filter(
      fragment(
        "? IN (SELECT s.receipt_id FROM mishka_automation_step_runs AS s WHERE s.run_id = ? AND s.step_id = ? AND s.branch_id IS NOT NULL AND s.receipt_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM mishka_automation_step_runs AS l WHERE l.run_id = s.run_id AND l.branch_id = s.branch_id AND l.step_id = s.step_id AND l.visit = s.visit AND l.attempt > s.attempt))",
        receipt_id,
        type(^run.id, :uuid),
        ^step_id
      )
    )
    |> Ash.aggregate(
      for(status <- Receipt.statuses(), do: {status, :count, query: of.(status)}),
      actor: actor,
      tenant: run.site_id
    )
    |> case do
      {:ok, counts} -> Map.filter(counts, fn {_status, count} -> (count || 0) > 0 end)
      {:error, _refused} -> %{}
    end
  end

  @doc "As `list/3`, each receipt whole (`public/1`)."
  @spec newest(map(), map() | nil, keyword()) :: [map()]
  def newest(args, actor, opts \\ []), do: args |> read(actor, opts) |> Enum.map(&public/1)

  @doc "Prints one receipt stage by stage in IEx, see `MishkaAutomation.Receipts.Terminal`."
  @spec show(String.t()) :: :ok
  defdelegate show(id), to: Terminal

  @doc "Prints the newest receipts in IEx, with the options of `MishkaAutomation.Receipts.Terminal`."
  @spec recent(keyword()) :: :ok
  defdelegate recent(opts \\ []), to: Terminal

  @doc "Prints new receipts as they arrive in IEx until Enter, see `MishkaAutomation.Receipts.Terminal`."
  @spec tail(keyword()) :: :ok
  defdelegate tail(opts \\ []), to: Terminal
end
