# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Templates.Helpers do
  @moduledoc """
  What the table templates share: small pure functions, and Load more with its failed read.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaGervaz.Table.Templates.Shared

  @doc """
  What a table's filter holds, from the state a table keeps: the typed or chosen text; `nil` when
  the filter is empty or not there.

      iex> alias MishkaAutomationWeb.Templates.Helpers
      iex> Helpers.filter_value(%{filter_values: %{q: "digest"}}, :q)
      "digest"
      iex> Helpers.filter_value(%{filter_values: %{q: ""}}, :q)
      nil
  """
  @spec filter_value(%{filter_values: map()}, atom()) :: String.t() | nil
  def filter_value(state, name) do
    case state.filter_values do
      %{^name => value} when is_binary(value) and value != "" -> value
      _none -> nil
    end
  end

  @doc """
  The Load more of a table: gervaz's button (`Shared.render_load_more/1`, the same attributes), and
  after a next page that could not be read the reason with Try again, which asks for that page once
  more. The rows drawn before it stay.
  """
  attr(:static, :map, required: true)
  attr(:state, :map, required: true)
  attr(:myself, :any, default: nil)
  attr(:label, :string, default: nil)
  attr(:class, :any, default: nil)

  @spec load_more(map()) :: Phoenix.LiveView.Rendered.t()
  def load_more(%{state: %{loading: :error, has_initial_data?: true}} = assigns) do
    ~H"""
    <div
      role="alert"
      class="mk-in flex w-full flex-wrap items-center gap-3 rounded-xl border border-[#f0d5dc] bg-[#fdf4f6] px-3.5 py-2.5 text-left"
      data-testid="load-more-error"
    >
      <span class="h-2 w-2 flex-none rounded-full bg-[#c8546d]"></span>
      <span class="min-w-0 flex-[1_1_200px] text-[12.5px] font-semibold text-[#a23a52]">
        {gettext("The next rows could not be read. The ones you see are still correct.")}
      </span>
      <button
        type="button"
        phx-click="load_more"
        phx-target={@myself}
        data-testid="load-more-retry"
        class="mk-b2 inline-flex h-[30px] cursor-pointer items-center rounded-[10px] border border-[#f0d5dc] bg-white px-[13px] text-xs font-bold text-[#a23a52]"
      >
        {gettext("Try again")}
      </button>
    </div>
    """
  end

  def load_more(assigns), do: Shared.render_load_more(assigns)
end
