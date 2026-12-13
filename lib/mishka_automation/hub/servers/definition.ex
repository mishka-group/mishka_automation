# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Servers.Definition do
  @moduledoc """
  One tool an outside server listed (`MishkaAutomation.Hub.Servers.read/2`), checked before the
  hub keeps it on the server's row and offers it to agents: what an outside server answers is
  input from outside too.

    * `name`: text of 1 to #{128} letters (the MCP schema's bound for a tool's name);
    * `title`: text up to #{256} letters; `description`: up to #{16} KiB;
    * `inputSchema` (required) and `outputSchema`: objects at most #{64} KiB and #{16} levels
      deep (`MishkaAutomation.Hub.Strict`'s `schema_object`);
    * `annotations` and `_meta`: objects at most #{16} KiB and #{8} levels deep; `icons` a list of
      at most #{20}.

  A tool may carry fields the hub does not read (the MCP `Tool` is open): they are kept as they
  came. A tool that does not build is left out, and the read logs once how many and why.
  """

  use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]

  alias MishkaAutomation.Hub.Strict

  guardedstruct do
    field :name, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=128)"
    field :title, String.t(), derives: "validate(optional=[string, max_len=256])"
    field :description, String.t(), derives: "validate(optional=[string, max_len=16384])"
    dynamic_field :inputSchema, enforce: true, derives: "validate(map, schema_object)"
    field :outputSchema, map(), derives: "validate(optional=[map, schema_object])"
    field :annotations, map(), derives: "validate(optional=[map, open_object])"
    field :_meta, map(), derives: "validate(optional=[map, open_object])"
    field :icons, list(), derives: "validate(optional=[list, max_len=20])"
  end

  @doc """
  `definitions` split into the tools the hub keeps, as they came, and a sentence for each it
  leaves out, `"<name>: <why>"`. No query.
  """
  @spec split([term()]) :: {[map()], [String.t()]}
  def split(definitions) when is_list(definitions) do
    checked = Enum.map(definitions, &{&1, built(&1)})
    kept = for {definition, :ok} <- checked, do: definition
    left = for {_definition, {:error, why}} <- checked, do: why
    {kept, left}
  end

  defp built(%{} = definition) do
    case builder(definition) do
      {:ok, _built} ->
        :ok

      {:error, errors} ->
        {:error, named(definition["name"]) <> ": " <> Strict.sentence(__MODULE__, errors)}
    end
  end

  defp built(_other), do: {:error, "?: " <> Strict.sentence(nil, [%{field: :tool, action: :map}])}

  defp named(name) when is_binary(name), do: Strict.name(name)
  defp named(_name), do: "?"
end
