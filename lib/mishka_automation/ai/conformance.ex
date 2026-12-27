# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance do
  @moduledoc """
  The conformance test of a model provider (`docs/ai.md` "Conformance", #263): one small call per
  feature of the AI steps, made through `MishkaAutomation.AI.Call`, so each call keeps its usage
  row, follows the site's limits and the budget gate, and is told like any other call. A model
  takes a job only once it passed (`MishkaAutomation.Model`'s `conformance_at`, read by the job's
  validation); "Test it" on the Provider page runs it in the background
  (`MishkaAutomation.ModelProvider`'s `:conform` job), and a recorded run of it is part of the
  suite (`test/mishka_automation/ai/conformance_recorded_test.exs`).

      %Outcome{outcome: :passed, tested: 2, passed: 2} = Conformance.run(provider, actor_id: id)

  `run/2` takes the three steps the page shows, each told on `automation:<site>:connections`
  (`MishkaAutomation.Topics.provider_tests/1`):

    1. **Checking the key**: its plugin is installed, its address is allowed and each of its keys
       opens (`MishkaAutomation.AI.Auth`);
    2. **Listing its models**: the provider's models that are on, or only those the asked test
       names (`testing_models`, a model just added);
    3. **Running the conformance test**: every check of `checks/0`, in order, on each model. A
       check its model's abilities do not offer (`applies?/1`) is "not offered", never failed.

  Each model's results are kept on its row with `conformance_at` when it passed (`:checked`), and
  the provider's outcome on its row (`:tested`), with `conformance_at` when every model passed.
  A provider that asks to slow down, or refuses the key (401, 403), stops the test at that call:
  no other check or model is asked, and the models not finished keep what they had. A model that
  did not pass is named in the outcome with its first check that did not, and that check's
  sentence.

  The checks are a plugin kind (`MishkaAutomation.AI.Conformance.Check` on
  `"automation:ai:conformance"`): a provider plugin adds its own, and `ask/4`, `stream/3` and
  `judged/2` are the pieces a check is written with.

  ## Messages

  On `MishkaAutomation.Topics.provider_tests/1` of the provider's site, as
  `{:automation_conformance, provider_id, event}`:

    * `{:step, :key | :models | :conformance}` when a step starts;
    * `{:checked, %Result{}}` after each check of each model;
    * `{:ended, %Outcome{}}` at the end.

  ## Telemetry

    * A span `[:mishka_cms, :automation_ai, :conformance]` around a whole test: `:start` with
      `:site_id` and `:provider` (the row's slug); `:stop` adds `:outcome`, `:tested` and
      `:passed`.
    * `[:mishka_cms, :automation_ai, :conformance, :checked]` after each check: measurements
      `%{count: 1}`, metadata `:site_id`, `:provider`, `:model` (its id), `:check` (its key) and
      `:state`.

  Never a prompt, an answer or a key.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.{Auth, Call, Provider, Said}
  alias MishkaAutomation.AI.Conformance.{Outcome, Result}
  alias MishkaAutomation.{Model, ModelProvider, Plugins, Topics}

  @span [:mishka_cms, :automation_ai, :conformance]
  @checked [:mishka_cms, :automation_ai, :conformance, :checked]

  @typedoc """
  What a check's `run/1` is handed: the site, the provider and model rows, the model's abilities
  as its plugin answers them, the `request` every call of the check starts from (the model, the
  site, who asked, `max_tokens` 64 and effort low), and the `answers` earlier checks kept, by key.
  """
  @type ctx :: %{
          site_id: String.t(),
          provider: ModelProvider.t(),
          model: Model.t(),
          abilities: map(),
          request: map(),
          answers: %{String.t() => struct()}
        }

  @doc "The telemetry span of a whole test, see the moduledoc."
  @spec event() :: [atom()]
  def event, do: @span

  @doc "The telemetry event of one check, see the moduledoc."
  @spec checked_event() :: [atom()]
  def checked_event, do: @checked

  @doc """
  Every check, after the plugins on `"automation:ai:conformance"` had their say, in the order
  they run.
  """
  @spec checks() :: [module()]
  def checks,
    do: :ai_conformance |> Plugins.all() |> Enum.sort_by(&Plugins.values(&1).order)

  @doc """
  The checks of `checks/0` that apply to the model `model_id` of `provider` with `abilities`:
  the ones a test would run, in order.
  """
  @spec applying(map(), String.t(), map()) :: [module()]
  def applying(provider, model_id, abilities) do
    facts = facts(provider, model_id, abilities)
    Enum.filter(checks(), & &1.applies?(facts))
  end

  defp facts(provider, model_id, abilities),
    do: %{model_id: model_id, abilities: abilities, provider: ModelProvider.as_map(provider)}

  @doc """
  Runs the conformance test of `provider` (see the moduledoc). `opts`: `actor_id`, who asked (its
  usage rows count against them), `models` (the model rows to test instead of every one that is
  on) and `notify` (a function handed each message instead of broadcasting it).
  """
  @spec run(ModelProvider.t(), keyword()) :: Outcome.t()
  def run(%ModelProvider{} = provider, opts \\ []) do
    notify = Keyword.get(opts, :notify, &broadcast(provider, &1))
    start = %{site_id: provider.site_id, provider: provider.slug}

    :telemetry.span(@span, start, fn ->
      outcome =
        provider
        |> tested(notify, opts)
        |> kept(provider)

      notify.({:ended, outcome})

      {outcome, %{tested: outcome.tested, passed: outcome.passed},
       Map.merge(start, %{
         outcome: outcome.outcome,
         tested: outcome.tested,
         passed: outcome.passed
       })}
    end)
  end

  defp tested(provider, notify, opts) do
    notify.({:step, :key})

    with {:ok, plugin} <- plugin(provider),
         :ok <- keys_open(provider, plugin),
         _models = notify.({:step, :models}),
         {:ok, models} <- models(provider, opts) do
      notify.({:step, :conformance})
      models |> checked_models(provider, plugin, notify, opts) |> outcome()
    else
      {:error, sentence} -> failed(sentence)
    end
  end

  ## Checking the key

  defp plugin(provider) do
    case Provider.fetch(provider.kind) do
      {:ok, plugin} ->
        {:ok, plugin}

      :error ->
        {:error,
         plain("default", gettext_noop("No plugin answers for the provider \"{$name}\" now."),
           name: provider.name
         )}
    end
  end

  defp keys_open(provider, plugin) do
    %{needs: needs, base_url: base_url} = Plugins.values(plugin)

    with {:ok, base} <- Auth.address(provider.base_url || base_url) do
      provider
      |> Ash.load!([keys: [:connection_name]], authorize?: false, tenant: provider.site_id)
      |> Map.fetch!(:keys)
      |> opened(provider.site_id, needs, base[:base_url])
    end
  end

  defp opened([], _site_id, needs, _url) when needs in [:key, :both],
    do: {:error, plain("default", gettext_noop("It has no key to test."), [])}

  defp opened(keys, site_id, _needs, url) do
    Enum.reduce_while(keys, :ok, fn key, :ok ->
      case Auth.key(site_id, to_string(key.connection_name), url) do
        {:ok, _secret, _connection} -> {:cont, :ok}
        {:error, sentence} -> {:halt, {:error, sentence}}
      end
    end)
  end

  ## Listing its models

  defp models(provider, opts) do
    case Keyword.get_lazy(opts, :models, fn -> on_models(provider) end) do
      [] -> {:error, plain("default", gettext_noop("It has no model that is on to test."), [])}
      models -> {:ok, models}
    end
  end

  # Its models that are on, or the ones the asked test is limited to (a model just added).
  defp on_models(provider) do
    Model
    |> Ash.Query.filter(provider_id == ^provider.id and is_nil(off_at))
    |> limited(Map.get(provider, :testing_models))
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(authorize?: false, tenant: provider.site_id, page: false)
  end

  defp limited(query, [_ | _] = ids), do: Ash.Query.filter(query, id in ^ids)
  defp limited(query, _every), do: query

  ## Running the checks

  defp checked_models(models, provider, plugin, notify, opts) do
    Enum.reduce_while(models, %{done: [], stopped: nil}, fn model, acc ->
      case checked_model(model, provider, plugin, notify, opts) do
        {:stopped, sentence} -> {:halt, %{acc | stopped: sentence}}
        {:ok, results} -> {:cont, %{acc | done: acc.done ++ [{model, results}]}}
      end
    end)
  end

  defp checked_model(model, provider, plugin, notify, opts) do
    abilities =
      Provider.model_abilities(plugin, ModelProvider.as_map(provider), model.model_id)

    facts = facts(provider, model.model_id, abilities)

    ctx = %{
      site_id: provider.site_id,
      provider: provider,
      model: model,
      abilities: abilities,
      request: request(provider, model, opts[:actor_id]),
      answers: %{}
    }

    checks()
    |> Enum.reduce_while({ctx, []}, fn check, {ctx, results} ->
      case check(check, ctx, facts) do
        {:stopped, sentence} ->
          {:halt, {:stopped, sentence}}

        {state, sentence, answer} ->
          result = result(check, model, state, sentence)
          told(result, provider, model, notify)
          {:cont, {kept_answer(ctx, check, answer), results ++ [result]}}
      end
    end)
    |> case do
      {:stopped, sentence} -> {:stopped, sentence}
      {_ctx, results} -> {:ok, model_kept(model, results)}
    end
  end

  defp request(provider, model, actor_id),
    do: %{
      site_id: provider.site_id,
      model_id: model.id,
      actor_id: actor_id,
      conversation: "conformance:" <> model.id,
      effort: :low,
      max_tokens: 64,
      attended?: true
    }

  defp check(check, ctx, facts) do
    case check.applies?(facts) do
      false ->
        {:not_offered, plain("default", gettext_noop("Not offered by this model."), []), nil}

      true ->
        case check.run(ctx) do
          {:passed, sentence} -> {:passed, sentence, nil}
          {:passed, sentence, answer} -> {:passed, sentence, answer}
          {:failed, sentence} -> {:failed, sentence, nil}
          {:no_chat, sentence} -> {:no_chat, sentence, nil}
          {:not_run, sentence} -> {:not_run, sentence, nil}
          {:stopped, sentence} -> {:stopped, sentence}
        end
    end
  end

  defp kept_answer(ctx, _check, nil), do: ctx

  defp kept_answer(ctx, check, answer),
    do: put_in(ctx, [:answers, Plugins.key(check)], answer)

  defp result(check, model, :no_chat, sentence),
    do: %{result(check, model, :failed, sentence) | chat?: false}

  defp result(check, model, state, sentence) do
    {:ok, result} =
      Result.builder(%{
        key: Plugins.key(check),
        model: model.id,
        name: model.name,
        state: state,
        sentence: String.slice(sentence, 0, 600)
      })

    result
  end

  defp told(result, provider, model, notify) do
    :telemetry.execute(@checked, %{count: 1}, %{
      site_id: provider.site_id,
      provider: provider.slug,
      model: model.model_id,
      check: result.key,
      state: result.state
    })

    notify.({:checked, result})
  end

  # A model passed when no check failed or was left unrun, and one passed at least.
  defp passed?(results),
    do:
      Enum.all?(results, &(&1.state in [:passed, :not_offered])) and
        Enum.any?(results, &(&1.state == :passed))

  # A model removed while it was tested has no row to keep them on.
  defp model_kept(model, results) do
    model
    |> Ash.Changeset.for_update(
      :checked,
      %{checks: Enum.map(results, &Result.row/1), passed: passed?(results)},
      authorize?: false
    )
    |> Ash.update()
    |> case do
      {:ok, _model} -> results
      {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{} | _]}} -> results
    end
  end

  ## The outcome

  defp outcome(%{stopped: sentence}) when is_binary(sentence) do
    {:ok, outcome} = Outcome.builder(%{outcome: :stopped, sentence: sentence})
    outcome
  end

  defp outcome(%{done: done}) do
    results = Enum.flat_map(done, &elem(&1, 1))
    passed = Enum.count(done, fn {_model, results} -> passed?(results) end)
    tested = length(done)
    state = if passed == tested, do: :passed, else: :failed

    {:ok, outcome} =
      Outcome.builder(%{
        outcome: state,
        sentence: summary(state, passed, tested, done),
        tested: tested,
        passed: passed,
        results: results
      })

    outcome
  end

  defp failed(sentence) do
    {:ok, outcome} = Outcome.builder(%{outcome: :failed, sentence: sentence})
    outcome
  end

  defp summary(:passed, _passed, tested, _done),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{1 model answered and passed the conformance test.}}\n* {{{$count} models answered and passed the conformance test.}}"
        ),
        count: tested
      )

  defp summary(:failed, passed, tested, done) do
    {model, results} = Enum.find(done, fn {_model, results} -> not passed?(results) end)

    case Enum.find(results, &(&1.state in [:failed, :not_run])) do
      nil ->
        plain(
          "default",
          gettext_noop(
            "{$passed} of {$tested} models passed. {$model} did not. A model that did not pass cannot take a job."
          ),
          passed: passed,
          tested: tested,
          model: model.name
        )

      first ->
        plain(
          "default",
          gettext_noop(
            "{$passed} of {$tested} models passed. {$model} did not pass \"{$check}\": {$why} A model that did not pass cannot take a job."
          ),
          passed: passed,
          tested: tested,
          model: model.name,
          check: check_label(first.key),
          why: first.sentence
        )
    end
  end

  defp check_label(key) do
    case Enum.find(checks(), &(Plugins.key(&1) == key)) do
      nil -> key
      check -> check.info().label
    end
  end

  defp kept(outcome, provider) do
    provider
    |> Ash.Changeset.for_update(
      :tested,
      %{last_test: Outcome.row(outcome, DateTime.utc_now()), passed: outcome.outcome == :passed},
      authorize?: false
    )
    |> Ash.update!()

    outcome
  end

  defp broadcast(provider, event),
    do:
      Enum.each(
        Topics.provider_tests(provider.site_id),
        &Phoenix.PubSub.broadcast(
          MishkaCmsCore.PubSub,
          &1,
          {:automation_conformance, provider.id, event}
        )
      )

  ## The pieces a check is written with

  @doc """
  Asks the model of `ctx` `content` as one user message, through `MishkaAutomation.AI.Call`:
  `kind` `:text` or `:object` (`extra` then names the `schema`). `extra` is merged over the
  check's request (`tools`, `system`, `effort`, `max_tokens`…), `opts` are the call's. Answers what
  the call answers.
  """
  @spec ask(ctx(), :text | :object, String.t(), map(), keyword()) :: Call.result()
  def ask(ctx, kind, content, extra \\ %{}, opts \\ []) do
    request =
      ctx.request
      |> Map.put(:messages, [%{role: "user", content: content}])
      |> Map.merge(extra)

    case kind do
      :text -> Call.text(request, opts)
      :object -> Call.object(request, opts)
    end
  end

  @doc """
  Asks the model of `ctx` `content` as a stream (`MishkaAutomation.AI.Call.stream/2`), and answers
  what the call answers with the pieces it streamed, in order: `{result, pieces}`.
  """
  @spec stream(ctx(), String.t(), map()) :: {Call.result(), [String.t()]}
  def stream(ctx, content, extra \\ %{}) do
    ref = make_ref()
    me = self()

    request =
      ctx.request
      |> Map.put(:messages, [%{role: "user", content: content}])
      |> Map.merge(extra)

    result = Call.stream(request, on_chunk: &send(me, {ref, &1}))
    {result, pieces(ref, [])}
  end

  # Every piece is in the mailbox once the stream ended; nothing waits for a new one.
  defp pieces(ref, pieces) do
    receive do
      {^ref, piece} -> pieces(ref, [piece | pieces])
    after
      0 -> Enum.reverse(pieces)
    end
  end

  @doc """
  What a check answers for a call's `result`: the answer goes to `judge` (which answers the
  check's own result); a provider that asks to slow down, or refuses the key, stops the test; a
  refusal or another error fails the check with the call's own sentence.
  """
  @spec judged(Call.result(), (struct() -> MishkaAutomation.AI.Conformance.Check.result())) ::
          MishkaAutomation.AI.Conformance.Check.result()
  def judged({:ok, answer}, judge) when is_function(judge, 1), do: judge.(answer)

  def judged({:snooze, seconds}, _judge),
    do:
      {:stopped,
       plain(
         "default",
         gettext_noop("The provider asked to slow down. Test it again in {$seconds} seconds."),
         seconds: seconds
       )}

  def judged({:refused, sentence}, _judge), do: {:failed, sentence}

  def judged({:error, sentence}, _judge) do
    case sentence == Said.refused_key() do
      true ->
        {:stopped,
         plain(
           "default",
           gettext_noop("The provider refused the key. Replace the key, then test it again."),
           []
         )}

      false ->
        {:failed, sentence}
    end
  end
end
