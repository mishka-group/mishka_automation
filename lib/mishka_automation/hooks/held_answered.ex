# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HeldAnswered do
  @moduledoc """
  Hears a person's answer to the card of a door at which messages wait (`MishkaAutomation.Guard.Held`, #392), on
  `"automation:decision:answered"`: a yes lets all that wait there begin, a no ends them. Every other card passes.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:decision:answered",
    initial: %{priority: 62}

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.API
  alias MishkaAutomation.Guard.Held

  @impl true
  def call(%{site_id: site_id} = data) do
    with {:ok, %{key: key, answer: answer}} <- API.answer(Held.plugin(), data),
         [trigger_id, _day] <- String.split(key, ":") do
      way = if answer == :approved, do: :begin, else: :left
      {:reply, %{data | said: site_id |> Held.answered(trigger_id, way) |> said(way)}}
    else
      _other -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp said(0, _way), do: gettext("Nothing waits there any more")

  defp said(count, :begin),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 start begins in its turn}}\n* {{{$count} starts begin in their turn}}"
        ),
        count: count
      )

  defp said(count, :left),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 start ended and never ran}}\n* {{{$count} starts ended and never ran}}"
        ),
        count: count
      )
end
