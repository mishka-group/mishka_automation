# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Strict.Refused do
  @moduledoc """
  A call the door did not run, or one whose action failed, as the action's error of a fixed tool
  of `MishkaAutomation.HubDoor`: `:table` is its error table (`MishkaAutomation.Hub.Error`) and
  `:sentence` what a person reads of it. Ash AI answers it as a tool error (`isError: true`)
  whose text is the table's JSON (`AshAi.ToToolError`), as the MCP spec asks of a tool that ran
  and could not do the work, so an agent reads one shape whatever kept the call: its input, a
  rule, a check, a limit, the site, or the action itself (#201).

      Refused.of({:refused, :not_found})
      #=> %Refused{table: %{"class" => "not_found", "errors" => [...]}, sentence: "No tool of …"}
  """

  use Splode.Error, fields: [:sentence, :table], class: :invalid

  alias MishkaAutomation.Hub.Error

  @type t :: %__MODULE__{}

  @impl true
  def message(%{sentence: sentence}), do: sentence

  @doc "The refusal of a door answer that did not run (`MishkaAutomation.Hub.Error.of/1`)."
  @spec of(term()) :: t()
  def of(answer), do: answer |> Error.of() |> table()

  @doc "The refusal of the door's own input guarded_struct refused (`Error.input/3`)."
  @spec input(module() | nil, [map()], String.t()) :: t()
  def input(shape, errors, where \\ ""), do: shape |> Error.input(errors, where) |> table()

  @doc "The refusal of an error table as it is."
  @spec table(Error.t()) :: t()
  def table(table), do: exception(table: table, sentence: Error.sentence_of(table))

  @doc "The error table of a refusal; one made of a sentence alone is invalid input."
  @spec table_of(t()) :: Error.t()
  def table_of(%__MODULE__{table: %{} = table}), do: table
  def table_of(%__MODULE__{sentence: sentence}), do: Error.of({:refused, {:invalid, sentence}})
end

defimpl AshAi.ToToolError, for: MishkaAutomation.Hub.Strict.Refused do
  def to_tool_error(refused),
    do:
      refused
      |> MishkaAutomation.Hub.Strict.Refused.table_of()
      |> MishkaAutomation.Hub.Error.text()
end

# A read of one record (`get?`) whose call named none finds many. Ash AI has no words for it and
# would say the tool broke; the agent has to say which one.
defimpl AshAi.ToToolError, for: Ash.Error.Invalid.MultipleResults do
  def to_tool_error(_error),
    do:
      ~s(invalid query: this tool reads one record and more than one is here. Say which in filter, such as {"id": {"eq": "<id from a read>"}})
end
