# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.ProviderTest do
  @moduledoc """
  Runs a provider's conformance test (`MishkaAutomation.AI.Conformance.run/2`) on
  `"automation:models:test"`, which the provider's `:conform` job fires after a person pressed
  "Test it" (`MishkaAutomation.ModelProvider`). The test keeps its outcome on the provider's row
  and each model's results on the model's, so the hook answers only `tested?: true`.
  """

  use MishkaInstaller.Event.Hook, event: "automation:models:test", initial: %{priority: 50}

  alias MishkaAutomation.AI.Conformance

  @impl true
  def call(%{provider: provider, tested?: false} = data) do
    Conformance.run(provider, actor_id: data[:actor_id])
    {:reply, %{data | tested?: true}}
  end

  def call(data), do: {:reply, data}
end
