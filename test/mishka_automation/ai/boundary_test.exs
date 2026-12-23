# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.BoundaryTest do
  @moduledoc """
  The AI parts are one folder behind installer events (ADR 0041): no module of Automation outside
  `MishkaAutomation.AI` and `MishkaAutomationWeb.AI` names one of them, so the AI folder can move
  to its own package and the rest reaches it only through the plugin kinds
  (`MishkaAutomation.Plugins`, which lists the core's) and the test kits that hold its contract
  (`MishkaAutomation.Test.AIProviderCase`, `MishkaAutomation.Test.AI`). Knowledge's `req_llm`
  embedder and reranker share the call's key and its "the provider said" sentences
  (`MishkaAutomation.AI.Auth`, `MishkaAutomation.AI.Said`, #256): they move with the AI folder.
  Read from each compiled module's atoms, so an alias, a call or a struct all count.
  """
  use ExUnit.Case, async: true

  # The Inspect of an AI resource is made with it (Ash), so it moves with it.
  @inside [
    "Elixir.MishkaAutomation.AI.",
    "Elixir.MishkaAutomationWeb.AI.",
    "Elixir.Inspect.MishkaAutomation.AI."
  ]
  @allowed [
    MishkaAutomation.Plugins,
    MishkaAutomation.Test.AIProviderCase,
    MishkaAutomation.Test.AI,
    MishkaAutomation.Test.AI.Provider,
    MishkaAutomation.Test.GoGateway,
    MishkaAutomation.Test.AssistantPage,
    MishkaAutomation.Knowledge.Embedder.ReqLlm,
    MishkaAutomation.Knowledge.Reranker.ReqLlm
  ]

  test "no module outside the AI folder names an AI module" do
    {:ok, modules} = :application.get_key(:mishka_automation, :modules)

    naming =
      for module <- modules,
          name = Atom.to_string(module),
          module == MishkaAutomation.AI or not String.starts_with?(name, @inside),
          module not in @allowed,
          ai = ai_atoms(module),
          ai != [],
          do: {module, ai}

    assert naming == [], "these modules name an AI module: #{inspect(naming, pretty: true)}"
  end

  defp ai_atoms(module) do
    {^module, binary, _file} = :code.get_object_code(module)
    {:ok, {^module, [atoms: atoms]}} = :beam_lib.chunks(binary, [:atoms])

    for {_index, atom} <- atoms,
        name = Atom.to_string(atom),
        Enum.any?(@inside, &String.starts_with?(name, &1)),
        uniq: true,
        do: atom
  end
end
