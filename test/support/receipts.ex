# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Receipts do
  @moduledoc """
  Agent receipts for the tests of `MishkaAutomation.Receipt`, built with the core's own structs
  (`MishkaCmsCore.Agent.Receipt`, `Receipt.Stage.new/3`) and its `to_public/1`, so a test hands
  the writer exactly what the core announces.
  """

  alias MishkaCmsCore.Agent.Receipt
  alias MishkaCmsCore.Agent.Receipt.Stage
  alias MishkaCmsCore.Runtime.States.SettingsState

  @required [:action_committed, :db_read_back]

  @doc """
  Marks `site_id` as a site that installed Automation, as the core's installer records it, in the
  settings cache the writer reads (`SettingsState.put/3`, a sync call: a row written in the test's
  sandbox reaches the cache only through a broadcast, later). The key is dropped from the cache
  when the test ends.
  """
  @spec install!(String.t()) :: :ok
  def install!(site_id), do: setting!(site_id, "mishka_automation.installed", "0.0.1")

  @doc "Puts `key` of `site_id` in the settings cache until the test ends, as `install!/1` does."
  @spec setting!(String.t(), String.t(), term()) :: :ok
  def setting!(site_id, key, value) do
    :ok = SettingsState.put(site_id, key, value)
    ExUnit.Callbacks.on_exit(fn -> SettingsState.delete(site_id, key) end)
    :ok
  end

  @doc """
  A core receipt of `site_id`. `opts`: `:operation`, `:resource`, `:subject_id`, `:visibility`,
  `:source`, `:failed` (the read-back found another value), `:ui` (`:pending` adds a `:ui_observed` stage still waiting),
  `:required` (the stage names the operation requires) and `:finished_at`.
  """
  @spec receipt(String.t() | nil, keyword()) :: Receipt.t()
  def receipt(site_id, opts \\ []) do
    finished_at = Keyword.get(opts, :finished_at, DateTime.utc_now())

    read_back =
      case opts[:failed] do
        true -> {:mismatch, %{status: :published}, %{status: :draft}}
        _ok -> {:ok, %{status: :published}}
      end

    stages =
      [
        Stage.new(%{kind: :action_committed, name: :action_committed, layer: :app}, {:ok, %{}}),
        Stage.new(%{kind: :db_read_back, name: :db_read_back, layer: :db}, read_back)
      ] ++ ui(opts[:ui])

    %Receipt{
      id: Receipt.new_id(),
      operation: Keyword.get(opts, :operation, "blog:blog_post:publish"),
      resource: Keyword.get(opts, :resource, MishkaAutomation.Workflow),
      action: :publish,
      subject_id: Keyword.get(opts, :subject_id, Ecto.UUID.generate()),
      site_id: site_id,
      actor: %{id: Ecto.UUID.generate(), kind: :user},
      source: Keyword.get(opts, :source, :agent),
      status: Receipt.status(stages, Keyword.get(opts, :required, @required)),
      stages: stages,
      required: Keyword.get(opts, :required, @required),
      visibility: Keyword.get(opts, :visibility, ["admin:dashboard:automation:workflow"]),
      started_at: DateTime.add(finished_at, -4, :millisecond),
      started_mono: System.monotonic_time(),
      finished_at: finished_at,
      elapsed_us: 4_120,
      node: Keyword.get(opts, :node, node())
    }
  end

  defp ui(:pending),
    do: [
      Stage.new(
        %{kind: :ui_observed, name: :ui_observed, layer: :ui},
        {:unverified, :pending}
      )
    ]

  defp ui(_none), do: []

  @doc "`receipt` with its waiting `:ui_observed` stage seen by a page, as the core keeps it late."
  @spec late_ui(Receipt.t()) :: Receipt.t()
  def late_ui(receipt) do
    seen =
      %{kind: :ui_observed, name: :ui_observed, layer: :ui}
      |> Stage.new({:ok, %{views: 1}})
      |> Map.put(:at, DateTime.add(DateTime.utc_now(), 1, :second))

    Receipt.with_late([seen], receipt)
  end

  @doc """
  Saves `receipt` (a core receipt, `receipt/2` by default) as the writer does, through the
  `:save` action, and answers the row.
  """
  @spec save!(String.t(), Receipt.t() | keyword()) :: struct()
  def save!(site_id, opts \\ [])

  def save!(site_id, opts) when is_list(opts), do: save!(site_id, receipt(site_id, opts))

  def save!(site_id, %Receipt{} = receipt) do
    {:ok, ^site_id, attrs} = receipt |> Receipt.to_public() |> MishkaAutomation.Receipts.input()

    Ash.create!(MishkaAutomation.Receipt, attrs,
      action: :save,
      tenant: site_id,
      context: %{private: %{ash_oban?: true}}
    )
  end

  @doc "The public receipt the core announces for `receipt/2`."
  @spec public(String.t() | nil, keyword()) :: map()
  def public(site_id, opts \\ []), do: site_id |> receipt(opts) |> Receipt.to_public()

  @doc """
  From now to the end of the test, something else on the database sends each new redirect elsewhere:
  the action answers the redirect it wrote, and the row that is there says otherwise. A trigger of
  the test's own transaction, gone with it.
  """
  @spec move_new_redirects!() :: :ok
  def move_new_redirects! do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    repo.query!("""
    CREATE FUNCTION move_new_redirects() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
      UPDATE cms_redirects SET "to" = '/somewhere-else' WHERE id = NEW.id;
      RETURN NULL;
    END $$
    """)

    repo.query!("""
    CREATE TRIGGER move_new_redirects AFTER INSERT ON cms_redirects
    FOR EACH ROW EXECUTE FUNCTION move_new_redirects()
    """)

    :ok
  end

  @doc """
  Turns "Keep agent receipts" on for the calling test, as the setting does on this node, and lets
  the node's writer use the test's database. The test is `async: false`.
  """
  @spec keep!() :: :ok
  def keep! do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)
    writer = Process.whereis(MishkaAutomation.Receipts.Writer)
    Ecto.Adapters.SQL.Sandbox.allow(repo, self(), writer)
    MishkaCmsCore.Agent.Receipts.switch(true)
    ExUnit.Callbacks.on_exit(fn -> MishkaCmsCore.Agent.Receipts.switch(false) end)
    :ok
  end
end
