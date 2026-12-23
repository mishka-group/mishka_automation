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

  In IEx, `recent/1` lists the newest saved receipts:

      MishkaAutomation.Receipts.recent(site_id: site.id, status: :failed)
  """

  alias MishkaAutomation.Receipt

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
    stages = public["stages"] |> list() |> Enum.map(&Map.take(map(&1), @stage_keys))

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
  The newest saved receipts, for a developer in IEx. `opts`: `:site_id` (one site; every site when
  left out), `:actor` (read as that person, through the receipts' reading rule; without one the
  read is the system's and sees every receipt, which is why this is for IEx only), and the filters
  of `MishkaAutomation.Receipt`'s `:recent`: `:operation`, `:status`, `:source`, `:actor_kind`,
  `:from`, `:to` and `:limit` (20 by default).
  """
  @spec recent(keyword()) :: [Receipt.t()]
  def recent(opts \\ []) do
    {site_id, opts} = Keyword.pop(opts, :site_id)
    {actor, args} = Keyword.pop(opts, :actor)
    action = if is_nil(site_id), do: :master_recent, else: :recent
    read_opts = if actor, do: [actor: actor], else: [authorize?: false]

    Receipt
    |> Ash.Query.for_read(action, Map.new(args), [tenant: site_id] ++ read_opts)
    |> Ash.read!([tenant: site_id] ++ read_opts)
  end
end
