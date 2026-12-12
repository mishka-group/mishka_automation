# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.BorderTest do
  @moduledoc """
  The hub keeps its border (#169): no module under `MishkaAutomation.Hub` names a module of the
  engine in its compiled code, so the hub can become its own package later without a rewrite.
  The tool step's own runner (`MishkaAutomation.Tools.Run`) is outside the engine and may be used.
  """
  use ExUnit.Case, async: true

  # It reads the compiled modules of the hub, not their behaviour.
  # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
  test "no module under MishkaAutomation.Hub names an engine module" do
    {:ok, modules} = :application.get_key(:mishka_automation, :modules)

    hub =
      Enum.filter(
        modules,
        &String.starts_with?(Atom.to_string(&1), "Elixir.MishkaAutomation.Hub.")
      )

    assert MishkaAutomation.Hub.Catalog in hub

    for module <- hub do
      {:ok, {^module, [atoms: atoms]}} = :beam_lib.chunks(:code.which(module), [:atoms])

      engine =
        for {_index, atom} <- atoms,
            String.starts_with?(Atom.to_string(atom), "Elixir.MishkaAutomation.Engine"),
            do: atom

      assert engine == [], "#{inspect(module)} names #{inspect(engine)}"
    end
  end
end
