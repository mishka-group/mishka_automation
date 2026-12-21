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

  @typedoc "Dollars for 1M tokens, as the site typed them or the plugin lists them; nil when not known."
  @type price :: Decimal.t() | number() | nil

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

  @doc "Its prices for 1M tokens (`prices/2`)."
  def price(record) do
    assigns = %{text: prices(record.price_in, record.price_out)}

    ~H"""
    <span class={["text-[11px] text-[#17161a]", Components.mono_font()]}>{@text}</span>
    """
  end

  @doc """
  A model's prices for 1M tokens as every list of models writes them: "$5 in · $25 out", "price not
  known" when neither is.
  """
  @spec prices(price(), price()) :: String.t()
  def prices(nil, nil), do: gettext("price not known")

  def prices(price_in, price_out),
    do: gettext("{$in} in · {$out} out", in: dollars(price_in), out: dollars(price_out))

  @doc """
  One price for 1M tokens, with no more digits than it needs.

      iex> MishkaAutomationWeb.Settings.CatalogCells.dollars(Decimal.new("5.00"))
      "$5"
      iex> MishkaAutomationWeb.Settings.CatalogCells.dollars(0.25)
      "$0.25"
      iex> MishkaAutomationWeb.Settings.CatalogCells.dollars(nil)
      "not known"
  """
  @spec dollars(price()) :: String.t()
  def dollars(nil), do: gettext("not known")
  def dollars(price), do: "$" <> (price |> decimal() |> Decimal.to_string(:normal))

  @doc """
  Whether nothing is asked for the model's tokens: each price is 0 or not known.

      iex> MishkaAutomationWeb.Settings.CatalogCells.free?(%{price_in: Decimal.new(0), price_out: nil})
      true
      iex> MishkaAutomationWeb.Settings.CatalogCells.free?(%{price_in: 0, price_out: 0.4})
      false
  """
  @spec free?(%{price_in: price(), price_out: price()}) :: boolean()
  def free?(%{price_in: price_in, price_out: price_out}),
    do: Enum.all?([price_in, price_out], &(is_nil(&1) or Decimal.equal?(decimal(&1), 0)))

  defp decimal(price), do: price |> to_string() |> Decimal.new() |> Decimal.normalize()
end
