# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ElixirScript.Allowed do
  @moduledoc """
  The functions an Elixir expression may call (#128), a closed list read by name, so a name the
  code writes is never made an atom: the pure functions of `Enum`, `Map`, `List`, `String`,
  `Integer`, `Float`, `Date` and `DateTime`, and a few of `Kernel` written without a module.

  Left out on purpose: whatever makes an atom (`String.to_atom/1`, `List.to_atom/1` and their
  `existing` twins), and whatever makes text or a list many times longer than what it was handed
  in one call, which the process's memory limit would meet only after it was made
  (`String.duplicate/2`, `List.duplicate/2`, `String.pad_leading/3`, `String.pad_trailing/3`,
  `String.replace/4` and its kin). `Regex` is not offered (a pattern can take exponential time),
  nor `apply`, `spawn`, `send`, `Process`, `System`, `File`, `Code` or any Erlang module.

  `Kernel.to_string/1` and `Kernel.is_nil/1` are macros, so a call of them runs
  `String.Chars.to_string/1` and `nil?/1`.
  """

  @modules [Enum, Map, List, String, Integer, Float, Date, DateTime]

  @left_out %{
    List => [:to_atom, :to_existing_atom, :duplicate],
    String => [
      :to_atom,
      :to_existing_atom,
      :duplicate,
      :pad_leading,
      :pad_trailing,
      :replace,
      :replace_leading,
      :replace_trailing,
      :replace_invalid
    ]
  }

  @kernel ~w(abs binary_part byte_size ceil div elem floor get_in hd is_atom is_binary is_boolean
             is_float is_function is_integer is_list is_map is_map_key is_number is_tuple length
             map_size max min put_in rem round tl trunc tuple_size update_in)a

  @remote (for module <- @modules,
               {fun, arity} <- module.__info__(:functions),
               fun not in Map.get(@left_out, module, []),
               not String.starts_with?(Atom.to_string(fun), "_"),
               into: %{} do
             {{inspect(module), Atom.to_string(fun), arity}, {module, fun}}
           end)

  @local (for fun <- @kernel,
              arity <- 0..3,
              function_exported?(Kernel, fun, arity),
              into: %{} do
            {{Atom.to_string(fun), arity}, {Kernel, fun}}
          end)
         |> Map.merge(%{
           {"to_string", 1} => {String.Chars, :to_string},
           {"is_nil", 1} => {__MODULE__, :nil?}
         })

  @doc "The modules whose functions may be called."
  @spec modules() :: [module()]
  def modules, do: @modules

  @doc """
  The function `module.fun/arity` stands for, by the names the code wrote (`"Enum"`, `"map"`,
  2), or `:error` when it may not be called. `Kernel` names the functions `local/2` offers.
  """
  @spec remote(String.t(), String.t(), non_neg_integer()) :: {:ok, {module(), atom()}} | :error
  def remote("Kernel", fun, arity), do: local(fun, arity)
  def remote(module, fun, arity), do: Map.fetch(@remote, {module, fun, arity})

  @doc "The function a call written without a module stands for, or `:error`."
  @spec local(String.t(), non_neg_integer()) :: {:ok, {module(), atom()}} | :error
  def local(fun, arity), do: Map.fetch(@local, {fun, arity})

  @doc false
  @spec nil?(term()) :: boolean()
  def nil?(value), do: value == nil
end
