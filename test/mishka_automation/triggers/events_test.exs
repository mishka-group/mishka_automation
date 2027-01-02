# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.EventsTest do
  @moduledoc "Whose words an event a trigger may start on hands over (`MishkaAutomation.Triggers.Events.words/1`, #389)."
  # Extensions describe their events on a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Triggers.Events

  doctest Events, only: [words: 1]

  test "each event of the CMS's own a trigger is offered that hands over no record says whose words it has" do
    offered = MapSet.new(Events.flat_options(nil), &elem(&1, 1))

    unsaid =
      for %{key: key, apps: apps} <- Events.all(),
          key in offered and not String.starts_with?(key, "probe_"),
          Enum.any?(apps, &String.starts_with?("#{&1}", "mishka_")),
          Events.record(key) == nil and Events.words(key) == nil,
          do: key

    assert unsaid == []
  end
end
