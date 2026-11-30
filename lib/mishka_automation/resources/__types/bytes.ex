# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Types.Bytes do
  @moduledoc """
  Bytes kept exactly as given, with Ecto's own `:binary` column type. `Jido.Persistence.Ecto`
  refuses a schema whose columns are not plain `:binary`, and Ash's `:binary` type is a
  parameterized Ecto type, so `MishkaAutomation.DurableRecord` uses this one (ADR 0004).
  """

  use Ash.Type

  @impl true
  def storage_type(_constraints), do: :binary

  @impl true
  def ecto_type, do: :binary

  @impl true
  def cast_input(nil, _constraints), do: {:ok, nil}
  def cast_input(value, _constraints) when is_binary(value), do: {:ok, value}
  def cast_input(_value, _constraints), do: :error

  @impl true
  def cast_stored(nil, _constraints), do: {:ok, nil}
  def cast_stored(value, _constraints) when is_binary(value), do: {:ok, value}
  def cast_stored(_value, _constraints), do: :error

  @impl true
  def dump_to_native(nil, _constraints), do: {:ok, nil}
  def dump_to_native(value, _constraints) when is_binary(value), do: {:ok, value}
  def dump_to_native(_value, _constraints), do: :error
end
