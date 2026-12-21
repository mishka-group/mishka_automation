# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.CatalogCells do
  @moduledoc """
  Draws "Add a model"'s list of the models a provider's plugin lists
  (`MishkaAutomation.ProviderCatalogModel`): the model's name over its id, marked "current" when
  it is the newest of its family, and its prices for 1M tokens.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components

  @doc "The model's name over its id, with the chip \"current\" for the newest of its family."
  def name(record) do
    assigns = %{record: record}

    ~H"""
    <span class="block min-w-0" data-testid="provider-catalog-model" data-id={@record.id}>
      <span class="flex items-center gap-1.5 text-[13px] font-bold text-[#17161a]">
        {@record.name}
        <span
          :if={@record.current}
          class="rounded-[6px] bg-[#edf7f1] px-1.5 py-px text-[10px] font-bold text-[#177a53]"
        >
          {gettext("current")}
        </span>
      </span>
      <span class={["block text-[10.5px] text-[#5c5a54]", Components.mono_font()]}>
        {@record.id}
      </span>
    </span>
    """
  end

  @doc "Its prices for 1M tokens in and out, or \"not listed\"."
  def price(record) do
    assigns = %{text: price_text(record.price_in, record.price_out)}

    ~H"""
    <span class={["text-[11px] text-[#17161a]", Components.mono_font()]}>{@text}</span>
    """
  end

  defp price_text(nil, nil), do: gettext("not listed")

  defp price_text(price_in, price_out),
    do:
      gettext("${$in} in · ${$out} out",
        in: to_string(price_in || 0),
        out: to_string(price_out || 0)
      )
end
