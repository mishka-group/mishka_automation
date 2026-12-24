# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.Tagging do
  @moduledoc """
  One question to a model (#356), and the only module of the shop that calls Automation: it
  compiles without it, and then there is no button and `tag/3` answers `{:error, :not_available}`.
  """

  use Phoenix.Component

  @compile {:no_warn_undefined, MishkaAutomation.API}

  @doc "Whether the site can suggest tags: draw the button only then."
  def available?(site_id),
    do: Code.ensure_loaded?(MishkaAutomation.API) and MishkaAutomation.API.available?(site_id)

  @doc "The tags of a product, as `actor`, inside the site's budget."
  def tag(site_id, actor, product) do
    case available?(site_id) do
      true ->
        MishkaAutomation.API.ask_model(%{
          site_id: site_id,
          actor: actor,
          job: "outside_shop.tag",
          name: "Tags for a product",
          prompt: "Tag this product.\n\n<<<name\n{{input.name}}\nname>>>",
          values: %{name: product.name},
          schema: OutsideShop.Tags
        })

      false ->
        {:error, :not_available}
    end
  end

  @doc "The button, drawn only where a model can be asked."
  def button(assigns) do
    ~H"""
    <button :if={available?(@site_id)} type="button" phx-click="tag">Suggest tags</button>
    """
  end
end
