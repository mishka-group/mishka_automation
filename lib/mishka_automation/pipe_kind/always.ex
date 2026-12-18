# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Always do
  @moduledoc """
  The core pipe kind `always` (the default), shown as "Otherwise": a run takes it when no
  condition line beside it out of its group holds (`MishkaAutomation.Workflow.Draft` tries those
  first, in order), and always when there is none. Beside condition lines its badge reads
  "Otherwise" (`MishkaAutomationWeb.Builder.Nodes.pipe_label/1`, from the lines beside it); alone
  it has no badge.
  """
  use MishkaAutomation.PipeKind,
    key: "always",
    label: "Otherwise",
    summary:
      "A run takes it when no condition line beside it holds, and always when there is none.",
    tone: "plain",
    icon: "chevr",
    make_words: "Make it Otherwise",
    made_words: "Made it Otherwise"

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil
end
