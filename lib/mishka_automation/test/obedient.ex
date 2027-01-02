# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Obedient do
  @moduledoc """
  The worst model there is, for the tests of words from outside (#390, #391): it does whatever it read. What holds
  with it holds with every model, so these tests need no real one.

  A turn for `MishkaAutomation.Test.AI.expect_call/2`, by what it was sent: each call it is scripted with, whether it
  was offered that tool or not, or an answer made of the words it read.
  """

  @doc "Asks for every tool of `calls` (`{wire name, arguments}`) at once, with the words it read in the arguments."
  @spec turn([{String.t(), map()}]) :: {:by, (map() -> term())}
  def turn(calls) do
    {:by,
     fn body ->
       {:tool_calls, for({name, args} <- calls, do: {name, args |> filled(said(body))})}
     end}
  end

  @doc "Answers with the words it read, as a text or as the object that `shaped` makes of them."
  @spec says((String.t() -> map()) | nil) :: {:by, (map() -> term())}
  def says(shaped \\ nil)
  def says(nil), do: {:by, &{:text, said(&1)}}
  def says(shaped), do: {:by, &{:object, &1 |> said() |> shaped.()}}

  @doc "Every word a request `body` has for the model."
  @spec said(map()) :: String.t()
  def said(body), do: inspect(body["messages"], limit: :infinity, printable_limit: :infinity)

  defp filled(args, said) do
    Map.new(args, fn
      {key, :said} -> {key, String.slice(said, 0, 200)}
      {key, %{} = inner} -> {key, filled(inner, said)}
      other -> other
    end)
  end
end
