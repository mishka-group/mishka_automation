# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Failure do
  @moduledoc """
  The core pipe kind `failure`: a run takes it when its group's last step fails (`error`) or ends
  with one of its step type's failures (`rejected`, `timed_out`). Where the step has failures of
  its own it follows them all (`MishkaAutomation.PipeKind.any_failure/0`, "If it does not go
  well") unless `params["on"]` names one; where a step can only fail it follows `error`.
  """
  use MishkaAutomation.PipeKind,
    key: "failure",
    label: "Failure path",
    summary: "A run takes it when the step before it did not go well.",
    tone: "no",
    icon: "x",
    make_words: "Make it the failure path",
    made_words: "Made it the failure path"

  alias MishkaAutomation.PipeKind

  @impl true
  def outcomes(ctx) do
    case PipeKind.failing(ctx) do
      [_own, _error | _more] = failing -> [PipeKind.any_failure() | failing]
      failing -> failing
    end
  end

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and Map.get(ctx, :outcomes, []) != []

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, on} <- PipeKind.pick(pipe, params, outcomes(ctx)), do: {:ok, %{on: on}}
  end

  @impl true
  def badge(pipe, ctx), do: PipeKind.words(pipe["on"] || "error", Map.get(ctx, :labels, %{}))
end
