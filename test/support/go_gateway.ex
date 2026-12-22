# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.GoGateway do
  @moduledoc """
  A row of OpenCode Go as a site adds it, for the recorded tests: models added by hand on
  `openai_compatible`, which think as `llm_db` lists them at OpenCode Go's address
  (`MishkaAutomation.AI.Provider.model_abilities/3`). The stand-in has an address of its own, so
  this kind answers for the row it stands in for. A test registers it with
  `plug_in("automation:models", MishkaAutomation.Test.GoGateway.Models)`.
  """
  use MishkaAutomation.AI.Provider,
    key: "test.opencode_go",
    label: "OpenCode Go",
    summary: "OpenCode Go, as a row of models added by hand.",
    wire: :anthropic,
    wires: [:openai_chat],
    needs: :both

  alias MishkaAutomation.AI.Provider

  @address %{base_url: "https://opencode.ai/inference/go/openai/v1"}

  defmodule Models do
    @moduledoc "Adds the kind on `\"automation:models\"`."
    use MishkaInstaller.Event.Hook, event: "automation:models"

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: Enum.uniq(modules ++ [MishkaAutomation.Test.GoGateway])}}
  end

  @impl true
  def models(_provider), do: []

  @impl true
  defdelegate spec(provider, id), to: Provider.OpenAiCompatible

  @impl true
  def abilities(id), do: Provider.model_abilities(Provider.OpenAiCompatible, @address, id)
end
