# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Helpers do
  @moduledoc """
  Small pure functions the workflow definition and the draft share when they collect the problems
  of a workflow, in the shape `Ash.Error` and the Builder read: `%{field:, action:, message:}`.
  """

  @doc """
  One problem as the result of a part: `{:error, [problem]}`. `where` adds what points at the part
  (`step: "fetch"`, `trigger: 2`).

      iex> MishkaAutomation.Workflow.Helpers.error(:steps, "No step.", step: "fetch")
      {:error, [%{field: :steps, action: :main_validator, message: "No step.", step: "fetch"}]}
  """
  @spec error(atom(), String.t(), keyword() | map()) :: {:error, [map()]}
  def error(field, message, where \\ []) do
    found = Map.merge(%{field: field, action: :main_validator, message: message}, Map.new(where))
    {:error, [found]}
  end

  @doc """
  The problems of a part's result: its list on `{:error, problems}`, none for anything else.

      iex> MishkaAutomation.Workflow.Helpers.found({:error, [%{message: "No step."}]})
      [%{message: "No step."}]
      iex> MishkaAutomation.Workflow.Helpers.found({:ok, 1})
      []
  """
  @spec found(term()) :: [map()]
  def found({:error, errors}), do: errors
  def found(_ok), do: []

  @doc """
  The whole result once every part is checked: `{:ok, built}` with no problems, `{:error, problems}`
  with any.

      iex> MishkaAutomation.Workflow.Helpers.checked([], %{name: "x"})
      {:ok, %{name: "x"}}
      iex> MishkaAutomation.Workflow.Helpers.checked([%{message: "No step."}], %{name: "x"})
      {:error, [%{message: "No step."}]}
  """
  @spec checked([map()], built) :: {:ok, built} | {:error, [map()]} when built: term()
  def checked([], built), do: {:ok, built}
  def checked(errors, _built), do: {:error, errors}
end
