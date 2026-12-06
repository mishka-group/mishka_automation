# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.InstanceTest do
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Engine

  defmodule Echo do
    use Jido.Action, name: "automation_test_echo", schema: Jido.Joi.map()

    @impl true
    def run(params, _context), do: {:ok, %{echo: Map.get(params, :word)}}
  end

  test "the instance starts on first use, once, and keeps its records in the Ash-owned table" do
    assert :ok = Engine.ensure_started()
    assert :ok = Engine.ensure_started()

    flow =
      Jido.Flow.new!(%{
        name: "automation_test_echo",
        components: [
          %{kind: :step, name: "echo", action: Echo, params: %{word: Jido.Flow.Ref.input(:word)}}
        ],
        output: Jido.Flow.Ref.result("echo")
      })

    id = "instance-test-#{System.unique_integer([:positive])}"
    signal = Jido.Signal.new!("automation.test", %{word: "hello"}, source: "/test", id: id)

    assert {:ok, %{state: :completed}} =
             Jido.Durable.start(Engine.instance(), flow, signal, id: id)

    {:ok, ref} = Jido.Durable.ref(Engine.instance(), id)
    assert {:ok, %{echo: "hello"}} = Jido.Durable.result(Engine.instance(), ref)

    assert [_ | _] = Ash.read!(MishkaAutomation.DurableRecord, authorize?: false)
  end

  test "nobody reads the records through Ash" do
    master = create_user_with_permissions!(["*"])

    assert {:error, %Ash.Error.Forbidden{}} =
             Ash.read(MishkaAutomation.DurableRecord, actor: master)
  end
end
