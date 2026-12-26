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

  An agent must send an input's name, and a value of an `enum` or a `const`, letter by letter, and a
  person reads them on the tool's page, so they are never changed here. A tool with one that cannot
  be shown as it is, for a letter nobody sees or a line break in it
  (`MishkaAutomation.Tools.Handed.hidden_letters?/1`) or a name longer than #{200} letters, is left
  out, and so is one whose own name holds such a letter.

  A tool may carry fields the hub does not read (the MCP `Tool` is open): they are kept as they
  came. A tool that does not build is left out, and the read logs once how many and why.
  """

  use GuardedStruct, derive_extensions: [MishkaAutomation.Hub.Strict]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Strict
  alias MishkaAutomation.Tools.Handed

  @longest_name 200
  @exact ["enum", "const", "required"]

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
        shown(definition)

      {:error, errors} ->
        {:error, named(definition["name"]) <> ": " <> Strict.sentence(__MODULE__, errors)}
    end
  end

  defp built(_other), do: {:error, "?: " <> Strict.sentence(nil, [%{field: :tool, action: :map}])}

  # A schema is at most 16 levels deep and 64 KiB by now.
  defp shown(%{"name" => name} = definition) do
    schemas = [definition["inputSchema"], definition["outputSchema"]]

    case Handed.hidden_letters?(name) or Enum.any?(schemas, &unshown?/1) do
      false ->
        :ok

      true ->
        {:error,
         named(name) <>
           ": " <>
           gettext(
             "Its name, an input's name or a choice holds a letter nobody sees, or is too long, so it cannot be shown as it is."
           )}
    end
  end

  defp unshown?(%{} = schema) do
    Enum.any?(schema, fn {name, held} ->
      String.length(name) > @longest_name or Handed.hidden_letters?(name) or
        (name in @exact and exact_unshown?(held)) or unshown?(held)
    end)
  end

  defp unshown?(held) when is_list(held), do: Enum.any?(held, &unshown?/1)
  defp unshown?(_value), do: false

  defp exact_unshown?(text) when is_binary(text), do: Handed.hidden_letters?(text)
  defp exact_unshown?(held) when is_list(held), do: Enum.any?(held, &exact_unshown?/1)
  defp exact_unshown?(_other), do: false

  defp named(name) when is_binary(name), do: name |> Handed.clean() |> Strict.name()
  defp named(_name), do: "?"
end
