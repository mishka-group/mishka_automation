defmodule JidoSkill.Counter.Add do
  use Jido.Action,
    name: "counter_add",
    schema: Jido.Joi.object(%{amount: Jido.Joi.integer()})

  @impl Jido.Action
  def run(%{amount: amount}, %{agent_state: %{count: count}}) do
    {:ok, %{count: count + amount}}
  end
end

defmodule JidoSkill.Counter.DSL do
  use Jido.Agent, name: "counter"

  state do
    schema(Jido.Joi.object(%{count: Jido.Joi.integer() |> Jido.Joi.default(0)}))
  end

  routes do
    signal_source("/examples/counter")
    route("counter.add", JidoSkill.Counter.Add)
  end
end

defmodule JidoSkill.Counter do
  alias JidoSkill.Counter.{Add, DSL}

  def from_dsl, do: DSL.definition()

  def from_map do
    Jido.Agent.define!(%{
      module: DSL,
      name: "counter",
      schema: Jido.Joi.object(%{count: Jido.Joi.integer() |> Jido.Joi.default(0)}),
      signal_source: "/examples/counter",
      routes: [%{path: "counter.add", handler: %{kind: :action, target: Add}}]
    })
  end

  def from_json do
    "counter.json"
    |> Path.expand(__DIR__)
    |> File.read!()
    |> Jido.Codec.decode_json(codec_options(catalog()))
  end

  def catalog do
    Jido.Catalog.from_targets!(__MODULE__, :jido, %{
      {"agents/counter", 1} => DSL,
      {"schemas/counter", 1} => from_dsl().schema,
      {"actions/counter-add", 1} => Add
    })
  end

  def codec_options(catalog), do: [catalog: catalog, codec: Jido.Agent.Codec]

  def add_signal(amount) do
    Jido.Signal.new!("counter.add", %{amount: amount}, source: "/examples/counter")
  end
end
