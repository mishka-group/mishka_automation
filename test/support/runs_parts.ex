# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.RunsParts do
  @moduledoc """
  A test extension that adds to the Runs page (`"automation.runs"`) what #29 lets another
  extension add: a column (the run's `started_by_label`), a row action (it says which run it was
  pressed on, in a toast), a filter (by that label, applied through `"automation:runs:filters"`
  by `MishkaAutomation.Test.Plugins.RunsFilter`) and a header action.
  """

  use Phoenix.Component

  @page "automation.runs"

  def call(%{page: @page, kind: :column, parts: parts} = data) do
    column = %{key: "test.channel", label: "Channel", order: 50, render: {__MODULE__, :cell}}
    {:reply, %{data | parts: parts ++ [column]}}
  end

  def call(%{page: @page, kind: :row_action, parts: parts} = data) do
    action = %{key: "test.flag", label: "Flag", handle: {__MODULE__, :flag}}
    {:reply, %{data | parts: parts ++ [action]}}
  end

  def call(%{page: @page, kind: :filter, parts: parts} = data) do
    filter = %{key: "test.channel", label: "Channel", render: {__MODULE__, :filter}}
    {:reply, %{data | parts: parts ++ [filter]}}
  end

  def call(%{page: @page, kind: :header_action, parts: parts} = data) do
    action = %{key: "test.sync", label: "Sync", handle: {__MODULE__, :sync}}
    {:reply, %{data | parts: parts ++ [action]}}
  end

  def call(data), do: {:reply, data}

  def cell(assigns) do
    ~H"""
    <span data-testid="test-channel">{@record.started_by_label}</span>
    """
  end

  def filter(assigns) do
    ~H"""
    <select name="test.channel" data-testid="test-channel-filter">
      <option value="">Any channel</option>
      <option value="Telegram" selected={@record == "Telegram"}>Telegram</option>
    </select>
    """
  end

  def flag(socket, %{"id" => id}), do: MishkaGervaz.Toast.push(socket, :ok, "Flagged #{id}")
  def sync(socket, _params), do: MishkaGervaz.Toast.push(socket, :ok, "Synced")
end

defmodule MishkaAutomation.Test.Plugins.RunsFilter do
  @moduledoc "The test extension's filter of the Runs list: the runs whose label is the one picked."

  require Ash.Query

  def call(%{query: query, values: %{"test.channel" => label}} = data),
    do: {:reply, %{data | query: Ash.Query.filter(query, started_by_label == ^label)}}

  def call(data), do: {:reply, data}
end

defmodule MishkaAutomation.Test.Plugins.RunsLoads do
  @moduledoc """
  A test column whose rows load what `:persistent_term` says: nothing at first, then a load the
  read refuses, so a later page of the Runs list fails to read.
  """

  use Phoenix.Component

  def call(%{page: "automation.runs", kind: :column, parts: parts} = data) do
    loads = :persistent_term.get(__MODULE__, [])
    column = %{key: "test.loads", label: "Loads", render: {__MODULE__, :cell}, loads: loads}
    {:reply, %{data | parts: parts ++ [column]}}
  end

  def call(data), do: {:reply, data}

  def cell(assigns), do: ~H"<span></span>"
end

defmodule MishkaAutomation.Test.Plugins.ExportColumns do
  @moduledoc "A test extension's column group of the runs file: the run's label."

  def call(%{groups: groups} = data) do
    group = %{
      key: "test.label",
      label: "Label",
      columns: ["label"],
      values: {__MODULE__, :values}
    }

    {:reply, %{data | groups: groups ++ [group]}}
  end

  def values(run), do: [run.started_by_label]
end
