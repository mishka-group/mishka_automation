# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AIProviderCase do
  @moduledoc """
  The contract of a model provider (`MishkaAutomation.AI.Provider`) as one `use` line in a
  developer's own suite:

      defmodule MyExtension.GatewayTest do
        use MishkaAutomation.Test.AIProviderCase,
          module: MyExtension.AI.Gateway,
          provider: %{base_url: "https://gateway.example/v1"}
      end

  It checks that the provider names itself and a wire it speaks, that each model it lists has an
  id, a name, prices and a context that are numbers or nil, and abilities that are booleans among
  `MishkaAutomation.AI.Provider.ability_names/0`, that each one has a ReqLLM model (`spec/2`: a
  catalog string or a map with its provider and id), and that the headers of a call carry the
  user agent and the session but never a key. `provider:` is the row the callbacks are handed,
  merged over one of the kind with no address of its own. No model is called and no database is
  used.

  The conformance test (`MishkaAutomation.AI.Conformance`) is its second half, in a test that has
  a site (`MishkaAutomation.Test.Case`, `setup :automation_site`): `conformance!/2` adds a row of
  the developer's kind pointed at a stand-in provider, answers each check that applies with the
  turns it names (`stand_in/1`, a provider plugin's own checks included), runs every check and
  asserts each one passed or is not offered:

      test "my gateway passes the conformance test", ctx do
        plug_in(:models, MyExtension.Test.Gateways)
        stand_in = MishkaAutomation.Test.AI.stand_in!([])

        MishkaAutomation.Test.AIProviderCase.conformance!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          kind: "my_extension.gateway",
          models: ["small"]
        )
      end
  """

  use ExUnit.CaseTemplate

  using opts do
    module = Keyword.fetch!(opts, :module)
    provider = Keyword.get(opts, :provider, Macro.escape(%{}))

    quote do
      @ai_provider unquote(module)
      @ai_row unquote(provider)

      test "#{inspect(@ai_provider)} names itself and the wire it speaks" do
        unquote(__MODULE__).named!(@ai_provider)
      end

      test "#{inspect(@ai_provider)} lists its models with a ReqLLM model for each" do
        unquote(__MODULE__).models!(@ai_provider, @ai_row)
      end

      test "#{inspect(@ai_provider)} sends its user agent and the session, never a key" do
        unquote(__MODULE__).headers!(@ai_provider, @ai_row)
      end
    end
  end

  import ExUnit.Assertions

  alias MishkaAutomation.AI.{Conformance, Provider}
  alias MishkaAutomation.Test.{AI, AIStandIn}

  @wires [:anthropic, :openai_chat, :openai_responses, :google]

  @doc false
  def named!(module) do
    info = module.info()
    values = MishkaAutomation.Plugins.values(module)

    assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)
    assert values.wire in @wires
    assert Enum.all?(values.wires, &(&1 in @wires))
    assert values.needs in [:key, :address, :both]
  end

  @doc false
  def models!(module, row) do
    row = row(module, row)

    for model <- module.models(row) do
      assert is_binary(model.id) and model.id != ""
      assert is_binary(model.name) and model.name != ""

      for price <- [:price_in, :price_out, :price_cache_read, :price_cache_write],
          do: assert(number_or_nil?(model[price]), "#{inspect(model.id)}: #{price} is a number")

      assert context?(model[:context]), "#{inspect(model.id)}: a context is a positive integer"

      abilities = Map.get(model, :abilities, %{})

      assert Enum.all?(abilities, fn {name, on} ->
               name in Provider.ability_names() and is_boolean(on)
             end)

      spec = module.spec(row, model.id)
      assert spec?(spec), "#{inspect(model.id)} has no ReqLLM model: #{inspect(spec)}"
    end
  end

  @doc false
  def headers!(module, row) do
    headers =
      Provider.headers(module, Map.put(row(module, row), :session_header, "x-session"), %{
        session: "s-1"
      })

    names = Enum.map(headers, &elem(&1, 0))

    assert {"user-agent", Provider.user_agent()} in headers
    assert {"x-session", "s-1"} in headers
    refute Enum.any?(names, &(&1 in ~w(authorization x-api-key api-key cookie)))
  end

  @doc """
  Runs the conformance test of the provider `MishkaAutomation.Test.AI.provider!/2` adds with
  `opts` at `stand_in`, its models untested: one model in `models:`, as the stand-in answers one
  model's checks in order. Asserts every check passed or is not offered, and the model's
  `conformance_at` is set; answers the `MishkaAutomation.AI.Conformance.Outcome`.
  """
  @spec conformance!(map(), keyword()) :: struct()
  def conformance!(stand_in, opts) do
    [model_id] = Keyword.fetch!(opts, :models)
    %{provider: provider} = AI.provider!(stand_in, Keyword.put(opts, :conformed, false))
    :ok = AIStandIn.add!(stand_in, AI.conformance_turns(provider, model_id))

    outcome = Conformance.run(provider, actor_id: Keyword.fetch!(opts, :actor).id, notify: & &1)

    for result <- outcome.results do
      assert result.state in [:passed, :not_offered],
             "#{model_id} did not pass #{result.key}: #{result.sentence}"
    end

    assert outcome.outcome == :passed, outcome.sentence
    outcome
  end

  defp row(module, row) do
    values = MishkaAutomation.Plugins.values(module)

    Map.merge(
      %{
        kind: module.info().key,
        base_url: values.base_url,
        wire: values.wire,
        headers: %{},
        session_header: nil
      },
      row
    )
  end

  defp context?(nil), do: true
  defp context?(context), do: is_integer(context) and context > 0

  defp number_or_nil?(value), do: is_nil(value) or is_number(value) or is_struct(value, Decimal)

  defp spec?(spec) when is_binary(spec), do: String.contains?(spec, ":")
  defp spec?(%{provider: provider, id: id}) when is_atom(provider) and is_binary(id), do: true
  defp spec?(_spec), do: false
end
