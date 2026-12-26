# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Error.RaisedTest do
  @moduledoc """
  What a log line calls a failure and an entry of a plugin: the kind, the field, the place and the
  key, and never a value.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Hub.Tool.Options

  doctest MishkaAutomation.Hub.Error.Raised

  test "a log line names the kinds of errors and their fields, never a value" do
    {:error, refused} = Options.builder(%{"limit" => 999_999, "sort" => "secret-word"})
    ash = Ash.Error.Changes.InvalidAttribute.exception(field: :name, value: "secret-word")
    held = Ash.Error.to_error_class([ash])

    assert Raised.kinds(held) == "Ash.Error.Changes.InvalidAttribute name"
    assert Raised.kinds([held, "secret-word"]) =~ "; an unexpected error"
    assert Raised.kinds(refused) =~ "limit"
    refute Raised.kinds(refused) =~ "999"
    refute Raised.kinds(refused) =~ "secret-word"
  end

  test "a log line names what a process ended with, where, and a database's own name of it" do
    gone =
      Exception.format(:error, %Postgrex.Error{
        postgres: %{
          code: :undefined_table,
          pg_code: "42P01",
          severity: "ERROR",
          message: "relation secret-word"
        }
      })

    frame = {Enum, :map, ["secret-word", nil], [file: ~c"lib/enum.ex", line: 7]}
    unknown = &Ash.Error.Unknown.UnknownError.exception(error: &1)

    assert Raised.kinds({:error, :noproc}) == ":noproc"
    assert Raised.kinds({:error, :read, unknown.(gone)}) =~ "Postgrex.Error undefined_table\n"

    assert Raised.kinds({:timeout, {GenServer, :call, ["secret-word", 5]}}) ==
             ":timeout in GenServer.call/2"

    raised = Raised.kinds({%RuntimeError{message: "secret-word"}, [frame]})
    assert raised =~ "RuntimeError"
    assert raised =~ "Enum.map/2"

    for said <- [
          "secret-word",
          nil,
          [],
          %{a: "secret-word"},
          {:badmatch, "secret-word"},
          unknown.("secret-word")
        ],
        do: refute(Raised.kinds(said) =~ "secret-word")
  end

  test "an entry a plugin answered is named by its key or its name alone" do
    assert Raised.entry(%{key: "shop", label: "secret-word"}) == ~s("shop")
    assert Raised.entry(name: :shop, label: "secret-word") == ":shop"

    for entry <- [
          %{label: "secret-word"},
          "secret-word",
          ["secret-word"],
          nil,
          %{key: %{a: "secret-word"}}
        ],
        do: assert(Raised.entry(entry) == "(it has no key)")
  end
end
