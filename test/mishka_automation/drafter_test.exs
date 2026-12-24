# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.DrafterTest do
  @moduledoc """
  Who drafts a workflow from a person's words is a plugin (`MishkaAutomation.Drafter`): an extension's
  own takes the place of the AI part's, and a site without the extension has none.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Drafter, Events}

  defmodule Scribe do
    @behaviour MishkaAutomation.Drafter

    use MishkaInstaller.Event.Hook, event: "automation:drafter"

    @closed "The scribe is out."

    @impl MishkaInstaller.Event.Hook
    def call(%{drafter: _another} = data), do: {:reply, %{data | drafter: __MODULE__}}

    @impl MishkaAutomation.Drafter
    def missing(site_id), do: if(:persistent_term.get(__MODULE__, nil) == site_id, do: @closed)
  end

  setup :automation_site

  setup do
    :ok = plug_in(Events.drafter(), Scribe, %{priority: 90})
    on_exit(fn -> :persistent_term.erase(Scribe) end)
  end

  test "an extension's drafter answers for the site, with its own sentence when it cannot", ctx do
    assert Drafter.on(ctx.site.id) == Scribe
    assert Drafter.ready(ctx.site.id) == :ok

    :persistent_term.put(Scribe, ctx.site.id)
    assert Drafter.ready(ctx.site.id) == {:error, "The scribe is out."}
  end

  test "with no site picked yet it is offered, and the site is asked once it is picked", ctx do
    :persistent_term.put(Scribe, ctx.site.id)
    assert Drafter.ready(nil) == :ok
  end
end
