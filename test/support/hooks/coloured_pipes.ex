# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ColouredPipes do
  @moduledoc """
  A test extension's two pipe kinds on `automation:pipe_kinds`, each in a tone of its own:
  `test.late` (a pipe forwards with its own menu and History words, following one of the
  outcomes that mean the step did not go well) and `test.redo` (a pipe back).
  """

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [__MODULE__.Late, __MODULE__.Redo]}}
end

defmodule MishkaAutomation.Test.Hooks.ColouredPipes.Late do
  @moduledoc "A pipe forwards in the tone `late`, following a failing outcome."
  use MishkaAutomation.PipeKind,
    key: "test.late",
    label: "Late",
    summary: "Taken when the step before it ran late.",
    tone: "late",
    colours: %{line: "#0e7490", fill: "#ecfeff", ink: "#155e75"},
    icon: "clock",
    make_words: "Make it the late path",
    made_words: "Made it the late path"

  alias MishkaAutomation.PipeKind

  @impl true
  def offered?(_pipe, ctx), do: outcomes(ctx) != []

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, on} <- PipeKind.pick(pipe, params, outcomes(ctx)), do: {:ok, %{on: on}}
  end

  @impl true
  def badge(_pipe, _ctx), do: "If late"

  @impl true
  def outcomes(ctx), do: PipeKind.failing(ctx)
end

defmodule MishkaAutomation.Test.Hooks.ColouredPipes.Redo do
  @moduledoc "A pipe back in the tone `redo`, three rounds unless it has a cap."
  use MishkaAutomation.PipeKind,
    key: "test.redo",
    label: "Redo",
    summary: "Goes back and tries again.",
    tone: "redo",
    colours: %{line: "#7c3aed"},
    icon: "loop",
    back?: true

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] == true

  @impl true
  def apply(pipe, params, _ctx),
    do: {:ok, %{max_visits: params["max_visits"] || pipe["max_visits"] || 3, at_cap: "pipe"}}

  @impl true
  def badge(_pipe, _ctx), do: "Redo"
end
