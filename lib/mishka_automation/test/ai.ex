# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AI do
  @moduledoc """
  The test kit of the model call (`MishkaAutomation.AI.Call`), for Automation's suite and for a
  project that builds on it: a provider that answers scripted turns through ReqLLM itself
  (`MishkaAutomation.Test.AIStandIn`), its rows on a site, and waits on the call's telemetry.

      setup %{site: site, admin: admin} do
        stand_in = AI.stand_in!([{:text, "Hello there"}])
        %{provider: provider} = AI.provider!(stand_in, actor: admin, tenant: site.id)
        %{stand_in: stand_in, follow: AI.follow_calls()}
      end

      test "a step's call answers", %{site: site, follow: follow} do
        {:ok, %{text: "Hello there"}} =
          Call.text(%{site_id: site.id, job: "default", messages: [%{role: "user", content: "Hi"}]})

        AI.assert_called(follow, site_id: site.id, outcome: :answered)
      end

    * `stand_in!/1` starts a stand-in with its turns; `expect_call/2` adds one;
      `assert_asked/1` waits for the next request it was sent.
    * `provider!/2` makes a provider of the site at the stand-in's address (the core's
      `openai_compatible` kind on the wire `wire:`, or `kind: :stand_in`, this kit's own kind whose
      models can do everything: think, cache, search tools, after `plug_stand_in/0`), its keys
      (connections of the site), its models (marked as conformed) and the job `job` set to the
      first, with the second as its fallback.
    * `follow_calls/0` and `assert_called/2` wait on the span `[:mishka_cms, :automation_ai, :call]`,
      never on time.
    * `conformance_turns/2` the stand-in's turns for every check of the conformance test that
      applies to a model (`MishkaAutomation.AI.Conformance`), in the order the test asks them.
    * `key_check/1` answers the one listing call that checks a typed key before it is sealed
      (`MishkaAutomation.AI.Hooks.KeyCheck`).
  """

  import ExUnit.Assertions

  alias MishkaAutomation.AI.Conformance
  alias MishkaAutomation.AI.Hooks.KeyCheck
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.AIStandIn

  defmodule Provider do
    @moduledoc """
    The test kit's provider kind `test.ai_stand_in`: the stand-in's two wires, models added by
    hand, and every ability, so a test sees effort, the prompt cache and tool search sent. It
    answers `refusal_probe: true` too, so the conformance test's `refusal` check asks it.
    """
    use MishkaAutomation.AI.Provider,
      key: "test.ai_stand_in",
      label: "A stand-in provider",
      summary: "Answers a test's scripted turns.",
      wire: :anthropic,
      wires: [:openai_chat],
      needs: :both

    alias MishkaAutomation.AI.Provider, as: Kind

    @impl true
    def models(_provider), do: []

    @impl true
    def spec(%{wire: :openai_chat}, id), do: Kind.chat_spec(id)
    def spec(_provider, id), do: Kind.messages_spec(id)

    @impl true
    def abilities(_id),
      do: %{
        tools: true,
        typed_output: true,
        thinking: true,
        prompt_cache: true,
        tool_search: true,
        pictures: true,
        refusal_probe: true
      }
  end

  defmodule Providers do
    @moduledoc "Adds the test kit's provider kind on `\"automation:models\"`."
    use MishkaInstaller.Event.Hook, event: "automation:models"

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: Enum.uniq(modules ++ [MishkaAutomation.Test.AI.Provider])}}
  end

  @call [:mishka_cms, :automation_ai, :call, :stop]

  @doc "Starts a stand-in provider with `turns` (`MishkaAutomation.Test.AIStandIn`)."
  @spec stand_in!([term()]) :: AIStandIn.t()
  defdelegate stand_in!(turns \\ []), to: AIStandIn, as: :start!

  @doc "Adds `turn`, the answer of the next call the stand-in gets."
  @spec expect_call(AIStandIn.t(), term()) :: :ok
  def expect_call(stand_in, turn), do: AIStandIn.add!(stand_in, [turn])

  @doc """
  Answers the listing call that checks a typed key (`MishkaAutomation.AI.Hooks.KeyCheck`) with
  `status`: 200 the provider took the key, 401 it refused it. Each call is told to the test as
  `{:key_checked, path, headers}`. It is a `Req.Test` stub of the hook's name, for the calling
  test and the processes it allows, or every process in `Req.Test`'s shared mode (a page's).
  The suite's config sends the hook there:
  `config :mishka_automation, MishkaAutomation.AI.Hooks.KeyCheck, req_options: [plug: {Req.Test, MishkaAutomation.AI.Hooks.KeyCheck}]`.
  """
  @spec key_check(pos_integer()) :: :ok
  def key_check(status \\ 200) do
    test = self()

    Req.Test.stub(KeyCheck, fn conn ->
      send(test, {:key_checked, conn.request_path, Map.new(conn.req_headers)})

      conn
      |> Plug.Conn.put_status(status)
      |> Req.Test.json(%{"data" => []})
    end)
  end

  @doc """
  Registers the test kit's provider kind for the calling test (`kind: :stand_in` of
  `provider!/2`); the test is `async: false`, as every test that plugs in.
  """
  @spec plug_stand_in() :: :ok
  def plug_stand_in,
    do: MishkaCmsCore.Test.Installer.register!(Providers, "automation:models", %{})

  @doc """
  A provider of the site of `opts` (`:actor`, `:tenant`) at `stand_in`'s address, with:

    * `kind`: `"openai_compatible"` (the default) or `:stand_in`; `wire`: `:anthropic` (default)
      or `:openai_chat`;
    * `keys`: the secrets of its keys, in order, each `secret` or `{secret, use}`
      (`["sk-test-stand-in"]` by default);
    * `models`: the model ids (`["stand-in-small", "stand-in-large"]` by default), conformed;
      `prices`: `%{id => {price_in, price_out}}` in dollars a million tokens, or a map of the
      model's own `price_*` fields for each id;
    * `job` (`"default"`): set to the first model with the second as its fallback (`fallback:
      false` for none) and `effort` (`:medium`); `safe: false` leaves the models untried by Safety, `conformed: false` leaves the models untested,
      as a model added by hand is, and sets no job (an untested model may not take one);
    * `headers`, `session_header` and `limits` of the row.

  Answers `%{provider:, models: %{id => model}, keys: [connection names]}`.
  """
  @spec provider!(AIStandIn.t(), keyword()) :: map()
  def provider!(stand_in, opts) do
    base = [actor: Keyword.fetch!(opts, :actor), tenant: Keyword.fetch!(opts, :tenant)]
    wire = Keyword.get(opts, :wire, :anthropic)

    provider =
      [
        kind: kind(Keyword.get(opts, :kind, "openai_compatible")),
        name: "Stand-in #{System.unique_integer([:positive])}",
        base_url: address(stand_in, wire),
        wire: wire,
        headers: Keyword.get(opts, :headers, %{}),
        session_header: Keyword.get(opts, :session_header),
        limits: Keyword.get(opts, :limits, %{})
      ]
      |> Kernel.++(base)
      |> Generator.model_provider()
      |> Generator.generate()

    keys =
      opts
      |> Keyword.get(:keys, ["sk-test-stand-in"])
      |> Enum.with_index()
      |> Enum.map(&key!(&1, provider, stand_in, base))

    models =
      opts
      |> Keyword.get(:models, ["stand-in-small", "stand-in-large"])
      |> Map.new(&{&1, model!(&1, provider, opts, base)})

    if Keyword.get(opts, :conformed, true), do: job!(opts, models, base)
    %{provider: provider, models: models, keys: keys}
  end

  defp kind(:stand_in), do: "test.ai_stand_in"
  defp kind(kind), do: kind

  defp address(%{url: url}, :openai_chat), do: url <> "/v1"
  defp address(%{url: url}, _wire), do: url

  defp key!({secret, order}, provider, stand_in, base) do
    {secret, use} =
      case secret do
        {secret, use} -> {secret, use}
        secret -> {secret, :everything}
      end

    connection =
      [
        kind: "api_key",
        base_url: stand_in.url,
        secret: secret,
        name: "Stand-in key #{System.unique_integer([:positive])}"
      ]
      |> Kernel.++(base)
      |> Generator.connection()
      |> Generator.generate()

    [provider_id: provider.id, connection_id: connection.id, use: use, order: order]
    |> Kernel.++(base)
    |> Generator.model_provider_key()
    |> Generator.generate()

    to_string(connection.name)
  end

  defp model!(id, provider, opts, base) do
    [
      provider_id: provider.id,
      model_id: id,
      name: id,
      added_by_hand?: true
    ]
    |> Kernel.++(opts |> Keyword.get(:prices, %{}) |> Map.get(id) |> prices())
    |> Kernel.++(base)
    |> Generator.model()
    |> Generator.generate()
    |> then(&if(Keyword.get(opts, :conformed, true), do: Generator.conformed(&1), else: &1))
    |> then(&if(Keyword.get(opts, :safe, true), do: Generator.safe(&1), else: &1))
  end

  defp prices(nil), do: []
  defp prices({price_in, price_out}), do: [price_in: price_in, price_out: price_out]
  defp prices(%{} = prices), do: Map.to_list(prices)

  defp job!(opts, models, base) do
    [first | rest] = Keyword.get(opts, :models, ["stand-in-small", "stand-in-large"])

    fallback =
      case {Keyword.get(opts, :fallback, true), rest} do
        {true, [second | _rest]} -> models[second].id
        _none -> nil
      end

    [
      job: Keyword.get(opts, :job, "default"),
      model_id: models[first].id,
      fallback_id: fallback,
      effort: Keyword.get(opts, :effort, :medium)
    ]
    |> Kernel.++(base)
    |> Generator.model_job()
    |> Generator.generate()
  end

  @doc """
  The values of the real-provider env file named by `MISHKA_AI_TEST_ENV` (`KEY=value` lines,
  outside every repository), or `%{}` when it is not set. Its keys are only ever handed to a
  stand-in that forwards (`MishkaAutomation.Test.AIStandIn`): never printed, logged or written.
  A file inside the project (`File.cwd!/0`) is refused with an `ArgumentError` that names no
  value, so a key never sits where a commit could take it (`env_path!/2`).
  """
  @spec real_env() :: %{String.t() => String.t()}
  # The test kit: the path is the developer's own environment variable.
  # sobelow_skip ["Traversal.FileModule"]
  def real_env do
    case System.get_env("MISHKA_AI_TEST_ENV") do
      path when is_binary(path) and path != "" ->
        path |> env_path!(File.cwd!()) |> File.read!() |> env_lines()

      _unset ->
        %{}
    end
  end

  @doc """
  `path` expanded, when it is outside the folder `root`; an `ArgumentError` when it is inside it,
  as `real_env/0` refuses an env file of real keys inside the project.
  """
  @spec env_path!(String.t(), String.t()) :: String.t()
  def env_path!(path, root) do
    expanded = Path.expand(path)
    root = Path.expand(root)

    case expanded == root or String.starts_with?(expanded, root <> "/") do
      true ->
        raise ArgumentError,
              "MISHKA_AI_TEST_ENV names a file inside the project; keep the env file of real keys outside every repository"

      false ->
        expanded
    end
  end

  defp env_lines(text) do
    for line <- String.split(text, "\n"),
        line = String.trim(line),
        line != "" and not String.starts_with?(line, "#"),
        [key, value] <- [String.split(line, "=", parts: 2)],
        value = value |> String.trim() |> String.trim("\""),
        value != "",
        into: %{},
        do: {String.trim(key), value}
  end

  @doc """
  True in a recording run: `MISHKA_AI_RECORD=1` and `MISHKA_AI_TEST_ENV` set. A recorded test
  then forwards to the real provider and writes its fixture; every other run replays it.
  """
  @spec recording?() :: boolean()
  def recording?, do: System.get_env("MISHKA_AI_RECORD") == "1" and real_env() != %{}

  @doc """
  The turn a recorded test answers with: `{:forward, address, fixture}` in a recording run when
  the env file has `key` (`address` a URL, or the name of the env file's line that holds it),
  else `{:recorded, fixture}`.
  """
  @spec recorded(String.t(), String.t(), String.t()) :: term()
  def recorded(address, key, fixture) do
    env = real_env()
    url = if String.starts_with?(address, "http"), do: address, else: env[address]

    case recording?() and Map.has_key?(env, key) and is_binary(url) do
      true -> {:forward, url, fixture}
      false -> {:recorded, fixture}
    end
  end

  @doc """
  The turns a stand-in answers for the conformance test of the model `model_id` of the provider
  row `provider` (`MishkaAutomation.AI.Conformance.applying/3`), each check's `stand_in/1` in the
  order the test runs them.
  """
  @spec conformance_turns(map(), String.t()) :: [term()]
  def conformance_turns(provider, model_id) do
    {:ok, plugin} = MishkaAutomation.AI.Provider.fetch(provider.kind)
    abilities = plugin.abilities(model_id)

    facts = %{
      model_id: model_id,
      abilities: abilities,
      provider: MishkaAutomation.ModelProvider.as_map(provider)
    }

    provider
    |> Conformance.applying(model_id, abilities)
    |> Enum.flat_map(fn check ->
      case function_exported?(check, :stand_in, 1) do
        true -> check.stand_in(facts)
        false -> []
      end
    end)
  end

  @doc "Waits for the next request `stand_in` was sent: `%{wire:, path:, headers:, body:}`."
  @spec assert_asked(AIStandIn.t()) :: map()
  def assert_asked(%{port: port}) do
    assert_receive {:ai_stand_in, ^port, seen}
    seen
  end

  @doc """
  Follows every model call's end from now on, for `assert_called/2`; answers the reference its
  messages carry.
  """
  @spec follow_calls() :: reference()
  def follow_calls do
    ref = :telemetry_test.attach_event_handlers(self(), [@call])
    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(ref) end)
    ref
  end

  @doc """
  Waits for the end of a model call whose metadata holds every pair of `expected` (`site_id:`
  first, so a call of another test is passed over), and answers `{measurements, metadata}`.
  """
  @spec assert_called(reference(), keyword()) :: {map(), map()}
  def assert_called(ref, expected) do
    site_id = Keyword.fetch!(expected, :site_id)
    assert_receive {@call, ^ref, measurements, %{site_id: ^site_id} = metadata}

    Enum.each(expected, fn {key, value} ->
      assert Map.get(metadata, key) == value,
             "the call's #{key} was #{inspect(Map.get(metadata, key))}, not #{inspect(value)}"
    end)

    {measurements, metadata}
  end
end
