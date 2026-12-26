# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.ChainTest do
  @moduledoc """
  A chain of plugins run one by one keeps the installer's rules (in order, `:halt` ends it) and
  names the plugin that fails: a raise or a reply that is no reply stops the chain with
  `{:raised, plugin}`, and the plugins after it never run. A checked chain survives every way a
  plugin fails, leaves out only the ones that say `optional?/0`, and logs none of what it was
  handed.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias MishkaAutomation.Helpers.Chain
  alias MishkaInstaller.Event.{Event, ModuleStateCompiler}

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
    assert log =~ "raised ArgumentError"
    refute log =~ "a chain plugin's own bug"
  end

  test "a reply that is no reply names its plugin like a raise" do
    {result, log} = with_log(fn -> Chain.run(@event, data(), [Wrong, Adds]) end)

    assert result == {:raised, Wrong}
    assert log =~ inspect(Wrong)
    refute log =~ "not_a_reply"
  end

  test "a plugin that takes meta is handed none" do
    assert %{seen: [{:meta, nil}]} = Chain.run(@event, data(), [TakesMeta])
  end

  test "an event with no plugin answers the data it was handed" do
    assert Chain.run(@event, data()) == data()
    assert Chain.checked(@event, data(), &fits?/3) == {:ok, data(), []}
  end

  describe "a checked chain" do
    @secret "what the person typed"

    for optional? <- [false, true] do
      defmodule Module.concat(__MODULE__, "Fails#{optional?}") do
        @moduledoc false
        def optional?, do: unquote(optional?)

        def call(%{how: :raise, secret: secret}), do: raise("no luck with #{secret}")
        def call(%{how: :clause} = data), do: Map.fetch!(data, :nothing)
        def call(%{how: :throw, secret: secret}), do: throw(secret)
        def call(%{how: :exit, secret: secret}), do: exit(secret)
        def call(%{how: :timeout, secret: secret}), do: GenServer.call(never_answers(), secret, 0)
        def call(%{how: :error, secret: secret}), do: {:error, secret}
        def call(%{how: :nothing}), do: nil
        def call(%{how: :misfit} = data), do: {:reply, Map.delete(data, :seen)}
        def call(%{how: :improper} = data), do: {:reply, %{data | seen: [1 | 2]}}
        def call(%{how: :unmatched, secret: secret}), do: only(secret)

        defp only(:nothing), do: :nothing

        # A process that never answers: a call to it times out.
        defp never_answers, do: spawn(fn -> receive do: (:never -> :ok) end)
      end
    end

    defmodule CannotSay do
      @moduledoc false
      def optional?, do: raise("cannot say")
      def call(_data), do: raise("cannot call")
    end

    defmodule HaltsOptionally do
      @moduledoc false
      def optional?, do: true
      def call(data), do: {:reply, :halt, data}
    end

    defp fits?(_part, _given, %{seen: seen}), do: Enum.all?(seen, &is_atom/1)
    defp fits?(_part, _given, _answered), do: false

    defp installed(plugins, unready \\ []) do
      event = "automation:chain_test:#{System.unique_integer([:positive])}"
      plugins = Enum.map(plugins, &%Event{name: &1, event: event, extension: :mishka_automation})
      :ok = ModuleStateCompiler.create(plugins, event, unready)
      on_exit(fn -> ModuleStateCompiler.purge(event) end)
      event
    end

    defp fails(optional?), do: Module.concat(__MODULE__, "Fails#{optional?}")

    @ways [
      :raise,
      :clause,
      :throw,
      :exit,
      :timeout,
      :error,
      :nothing,
      :misfit,
      :improper,
      :unmatched
    ]

    test "a gate that fails in any way ends it, named, and what it was handed is never logged" do
      gate = fails(false)
      event = installed([Adds, gate, Adds])

      for how <- @ways do
        data = Map.merge(data(), %{how: how, secret: @secret})
        {result, log} = with_log(fn -> Chain.checked(event, data, &fits?/3) end)

        assert {how, result} == {how, {:raised, gate, []}}
        assert log =~ inspect(gate) and log =~ inspect(event)
        refute log =~ @secret
      end
    end

    test "an optional plugin that fails in any way is left out, and the next ones run" do
      optional = fails(true)
      event = installed([optional, Adds])

      for how <- @ways do
        data = Map.merge(data(), %{how: how, secret: @secret})
        {result, log} = with_log(fn -> Chain.checked(event, data, &fits?/3) end)

        assert {:ok, %{seen: [:adds]}, [^optional]} = result
        refute log =~ @secret
      end
    end

    test "a module that cannot say whether it is optional is a gate" do
      event = installed([CannotSay])
      {result, _log} = with_log(fn -> Chain.checked(event, data(), &fits?/3) end)
      assert result == {:raised, CannotSay, []}
    end

    test "a halt ends it, but an optional plugin never keeps a gate after it from running" do
      event = installed([Halts, Adds])
      assert {:ok, %{seen: [:halts]}, []} = Chain.checked(event, data(), &fits?/3)

      event = installed([HaltsOptionally, Adds])
      {result, _log} = with_log(fn -> Chain.checked(event, data(), &fits?/3) end)
      assert {:ok, %{seen: [:adds]}, [HaltsOptionally]} = result
    end

    test "plugins that cannot run are said, and none runs" do
      event = installed([Adds], [Adds])
      assert Chain.checked(event, data(), &fits?/3) == :cannot_run
    end
  end
end
