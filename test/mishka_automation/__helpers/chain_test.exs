# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.ChainTest do
  @moduledoc """
  A chain of plugins run one by one keeps the installer's rules (in order, `:halt` ends it) and
  names the plugin that fails: a raise or a reply that is no reply stops the chain with
  `{:raised, plugin}`, and the plugins after it never run.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias MishkaAutomation.Helpers.Chain

  @event "automation:chain_test:never_registered"

  defmodule Adds do
    @moduledoc false
    def call(%{seen: seen} = data), do: {:reply, %{data | seen: seen ++ [:adds]}}
  end

  defmodule Halts do
    @moduledoc false
    def call(%{seen: seen} = data), do: {:reply, :halt, %{data | seen: seen ++ [:halts]}}
  end

  defmodule Raises do
    @moduledoc false
    def call(_data), do: raise(ArgumentError, "a chain plugin's own bug")
  end

  defmodule Wrong do
    @moduledoc false
    def call(_data), do: :not_a_reply
  end

  defmodule TakesMeta do
    @moduledoc false
    def call(%{seen: seen} = data, meta), do: {:reply, %{data | seen: seen ++ [{:meta, meta}]}}
  end

  defp data, do: %{seen: []}

  test "the plugins run in order, each on what the one before answered" do
    assert %{seen: [:adds, :adds]} = Chain.run(@event, data(), [Adds, Adds])
  end

  test "a halt ends the chain" do
    assert %{seen: [:halts]} = Chain.run(@event, data(), [Halts, Adds])
  end

  test "a raise names its plugin and the plugins after it never run" do
    {result, log} = with_log(fn -> Chain.run(@event, data(), [Adds, Raises, Adds]) end)

    assert result == {:raised, Raises}
    assert log =~ inspect(Raises)
    assert log =~ "a chain plugin's own bug"
  end

  test "a reply that is no reply names its plugin like a raise" do
    {result, log} = with_log(fn -> Chain.run(@event, data(), [Wrong, Adds]) end)

    assert result == {:raised, Wrong}
    assert log =~ ":not_a_reply"
  end

  test "a plugin that takes meta is handed none" do
    assert %{seen: [{:meta, nil}]} = Chain.run(@event, data(), [TakesMeta])
  end

  test "an event with no plugin answers the data it was handed" do
    assert Chain.run(@event, data()) == data()
  end
end
