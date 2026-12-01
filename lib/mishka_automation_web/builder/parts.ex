# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.Parts do
  @moduledoc "Small pieces the workflow builder's rail tabs share."
  use Phoenix.Component

  attr(:id, :string, required: true)
  attr(:click, :string, required: true)
  attr(:value, :string, default: nil, doc: "sent as `form`")
  attr(:target, :any, required: true)
  attr(:danger, :boolean, default: false)
  slot(:inner_block, required: true)

  @doc "A small button of a rail head: Rename, Move, Remove."
  def small(assigns) do
    ~H"""
    <button
      type="button"
      id={@id}
      phx-click={@click}
      phx-value-form={@value}
      phx-target={@target}
      class={[
        "h-7 rounded-[8px] border px-2.5 text-[11px] font-bold",
        (@danger && "border-[#f0d5dc] bg-white text-[#a23a52] hover:bg-[#fbeef1]") ||
          "border-[#ecebe6] bg-white text-[#3a382f] hover:bg-[#faf9f6]"
      ]}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end
end
