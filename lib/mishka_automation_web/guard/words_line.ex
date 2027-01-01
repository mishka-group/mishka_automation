# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Guard.WordsLine do
  @moduledoc """
  One line that says what a run, a step or a card holds of words from outside
  (`MishkaAutomation.Guard.Said`); nothing when it holds none.
  """
  use Phoenix.Component

  attr(:said, :string, default: nil, doc: "the sentence, nil for none")
  attr(:testid, :string, required: true)
  attr(:class, :any, default: nil)

  @doc "The line."
  def line(assigns) do
    ~H"""
    <p
      :if={@said}
      class={[
        "m-0 rounded-xl border border-[#f0e2bd] bg-[#fdf8ea] px-[13px] py-2.5 text-[12.5px] font-medium leading-[1.55] text-[#6b5416] [overflow-wrap:anywhere]",
        @class
      ]}
      data-testid={@testid}
    >
      {@said}
    </p>
    """
  end
end
