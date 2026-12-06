# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKind.Always do
  @moduledoc "The core pipe kind `always` (the default): a run always takes it."
  use MishkaAutomation.PipeKind,
    key: "always",
    label: "Always",
    summary: "A run always takes it.",
    tone: "plain",
    icon: "chevr",
    make_words: "Make it always",
    made_words: "Made it always"

  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil
end
