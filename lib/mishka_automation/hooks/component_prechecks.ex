# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ComponentPrechecks do
  @moduledoc """
  The answer of `components.add` on the core's `"agent:prechecks"` (`MishkaCmsCore.Agent.Prechecks`): what
  the new component certainly is refused with, said before a person is asked
  (`MishkaAutomation.Builder.NewComponent.refused/2`). Nothing is written.
  """
  use MishkaInstaller.Event.Hook, event: "agent:prechecks", initial: %{priority: 50}

  alias MishkaAutomation.Builder.{NewComponent, PageParts}

  @impl true
  def call(%{resource: PageParts, action: :add_component, refused: nil, site_id: "" <> _} = data) do
    ctx = %{actor: data.actor, site_id: data.site_id}
    {:reply, %{data | refused: data.input |> NewComponent.given() |> NewComponent.refused(ctx)}}
  end

  def call(data), do: {:reply, data}
end
