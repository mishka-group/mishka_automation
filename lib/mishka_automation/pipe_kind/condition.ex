# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Condition do
  @moduledoc """
  The core pipe kind `condition`: a run takes it when its condition holds. It keeps the
  condition the pipe already had, or takes `params["condition"]` (a condition map, or `nil` to
  write it later); its badge is the condition's line. It is drawn blue by default (tone
  `blue`, the builder's `--pb-focus-cool` tokens, which follow dark mode), so a condition never
  reads as the green success path.
  """
  use MishkaAutomation.PipeKind,
    key: "condition",
    label: "Condition",
    summary: "A run takes it when its condition holds.",
    tone: "blue",
    colours: %{
      line: "var(--pb-focus-cool)",
      fill: "var(--pb-focus-cool-soft)",
      border: "var(--pb-focus-line-3)",
      ink: "var(--pb-focus-cool)"
    },
    icon: "split",
    make_words: "Make it a condition",
    made_words: "Made it a condition"

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.PipeRule
  alias MishkaAutomation.PipeKind

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true

  @impl true
  def apply(_pipe, %{"condition" => condition}, _ctx)
      when is_map(condition) or is_nil(condition),
      do: {:ok, %{condition: condition}}

  def apply(pipe, _params, _ctx), do: {:ok, %{condition: pipe["condition"]}}

  @impl true
  def badge(%{"condition" => %{} = condition}, _ctx) do
    case PipeRule.text(condition) do
      "" -> gettext("No condition yet")
      line -> PipeKind.fit(line)
    end
  end

  def badge(_pipe, _ctx), do: gettext("No condition yet")
end
