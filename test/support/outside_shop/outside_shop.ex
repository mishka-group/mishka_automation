# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop do
  @moduledoc """
  A small shop written the way a developer outside Automation writes an extension (#328): its
  products and its search, and the eval suite that says whether the search still finds what people
  can buy (`OutsideShop.Evals`). It names only Automation's published modules;
  `MishkaAutomation.Knowledge.SdkBoundaryTest` reads its files and fails on any other, and on a
  snippet of `docs/evals-plugins.md` that is not its code.

  The search orders by one of two rankings, `"name"` or `"stock"`: the live one, until another
  goes live (`go_live/1`).
  """

  @products [
    %{sku: "s1", name: "Red running shoes", stock: 0},
    %{sku: "s2", name: "Red leather shoes", stock: 4},
    %{sku: "s3", name: "Blue raincoat", stock: 7},
    %{sku: "s4", name: "Wool hat", stock: 0}
  ]

  @doc "The ranking the shop searches with."
  @spec ranking() :: String.t()
  def ranking, do: :persistent_term.get(__MODULE__, "name")

  @doc "Searches with `ranking` from now on."
  @spec go_live(String.t()) :: :ok
  def go_live(ranking), do: :persistent_term.put(__MODULE__, ranking)

  @doc "The shop as it was before any ranking went live."
  @spec reset() :: boolean()
  def reset, do: :persistent_term.erase(__MODULE__)

  @doc "The products whose name has every word of `words`, in the order of `ranking`."
  @spec search(String.t(), String.t()) :: [map()]
  def search(words, ranking) do
    wanted = words(words)

    @products
    |> Enum.filter(&(wanted -- words(&1.name) == []))
    |> Enum.sort_by(&if(ranking == "stock", do: -&1.stock, else: &1.sku))
  end

  defp words(text), do: text |> String.downcase() |> String.split()
end
