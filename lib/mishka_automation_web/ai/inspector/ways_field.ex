# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.WaysField do
  @moduledoc """
  The segmented choice of the board Editor that `MishkaAutomationWeb.AI.Inspector.WorkField` and
  `MishkaAutomationWeb.AI.Inspector.ReachField` draw: one of a few ways, some closed.
  """
  use Phoenix.Component

  attr(:name, :string, required: true)
  attr(:label_id, :string, default: nil)
  attr(:ways, :list, required: true, doc: "`{value, label}` of each")
  attr(:open, :list, required: true, doc: "the values a person may pick")
  attr(:picked, :string, required: true)
  attr(:disabled, :boolean, default: false)
  attr(:testid, :string, required: true)

  @doc "The choice, each way with the test id `<testid>-<value>`."
  def ways(assigns) do
    ~H"""
    <div
      role="radiogroup"
      aria-labelledby={@label_id}
      class="flex gap-[3px] rounded-[10px] border border-(--pb-border) bg-(--pb-subtle) p-[3px]"
      data-testid={@testid}
    >
      <label
        :for={{key, label} <- @ways}
        class={[
          "relative flex h-7 min-w-0 flex-1 items-center justify-center rounded-[7px] px-1 text-center text-[11px] font-bold has-focus-visible:outline-2",
          key == @picked && "bg-(--pb-float) shadow-sm",
          (key in @open && "cursor-pointer") || "cursor-not-allowed",
          colour(key == @picked, key in @open)
        ]}
        data-testid={@testid <> "-" <> key}
      >
        <input
          type="radio"
          name={@name}
          value={key}
          checked={key == @picked}
          disabled={key not in @open or @disabled}
          class="absolute inset-0 m-0 size-full cursor-[inherit] appearance-none rounded-[7px] opacity-0"
        />
        {label}
      </label>
    </div>
    """
  end

  # Each says its own colour: what the page around it gives is not the inspector's in the dark theme.
  defp colour(true, _open?), do: "text-(--pb-ink)"
  defp colour(false, true), do: "text-(--pb-text)"
  defp colour(false, false), do: "text-(--pb-text-muted)"

  @doc "What `kind` of machine lacks to start agents, from what the site offers; nil when one is ready."
  @spec lacks(map(), :runner | :server) :: String.t() | nil
  def lacks(%{defaults: %{offers: %{agents: agents}}}, kind) do
    case agents[kind] do
      {:error, why} -> why
      _ready -> nil
    end
  end

  def lacks(_not_read_yet, _kind), do: nil
end
