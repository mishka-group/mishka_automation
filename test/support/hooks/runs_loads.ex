# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.RunsLoads do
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
