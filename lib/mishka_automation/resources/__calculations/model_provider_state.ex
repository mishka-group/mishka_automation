# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Calculations.ModelProviderState do
  @moduledoc """
  A model provider's `state` (`MishkaAutomation.ModelProvider`): `:turned_off` while it is turned
  off; else `:connected` when it has what its kind needs (`needs` of its provider plugin: a key,
  an address, or both; an address is its own `base_url` or its kind's), else `:not_connected`. A
  kind no plugin offers any more is not connected. Its keys are counted by the `key_count`
  aggregate, in the same query as the row; the plugin is read from the installer, no query.
  """

  use Ash.Resource.Calculation

  alias MishkaAutomation.Plugins

  @impl true
  def load(_query, _opts, _context), do: [:turned_off_at, :kind, :base_url, :key_count]

  @impl true
  def calculate(providers, _opts, _context), do: Enum.map(providers, &state/1)

  @doc "The state of one provider with `turned_off_at`, `kind`, `base_url` and `key_count` read."
  @spec state(map()) :: :connected | :not_connected | :turned_off
  def state(%{turned_off_at: %DateTime{}}), do: :turned_off

  def state(%{kind: kind} = provider) do
    case Plugins.fetch(:model_providers, kind) do
      {:ok, module} ->
        values = Plugins.values(module)
        key? = (provider.key_count || 0) > 0
        address? = is_binary(provider.base_url || values.base_url)

        case {values.needs, key?, address?} do
          {:key, true, _address?} -> :connected
          {:address, _key?, true} -> :connected
          {:both, true, true} -> :connected
          _missing -> :not_connected
        end

      :error ->
        :not_connected
    end
  end
end
