# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Success do
  @moduledoc """
  The core pipe kind `success`: a run takes it when its group's last step ends with one of its
  good outcomes (any outcome that is not one of its step type's failures), the first one unless
  `params["on"]` names another.
  """
  use MishkaAutomation.PipeKind,
    key: "success",
    label: "Success path",
    summary: "A run takes it when the step before it went well.",
    tone: "ok",
    icon: "check",
    make_words: "Make it the success path",
    made_words: "Made it the success path"

  alias MishkaAutomation.PipeKind

  @impl true
  def outcomes(ctx), do: PipeKind.good(ctx)

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and PipeKind.good(ctx) != []

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, on} <- PipeKind.pick(pipe, params, PipeKind.good(ctx)), do: {:ok, %{on: on}}
  end

  @impl true
  def badge(pipe, ctx), do: PipeKind.words(pipe["on"], Map.get(ctx, :labels, %{}))
end
