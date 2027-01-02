# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.AnsweredBy do
  @moduledoc """
  Which model wrote an answer, and what that took: the facts of the small line under an AI's answer
  (`MishkaAutomationWeb.AnsweredBy`), kept with the answer as it ends. A page reads them with the
  answer, and a job whose model is changed later changes nothing of it.

  | Key | What it holds |
  |---|---|
  | `models` | each model that answered, the last one last: its `name` on the site, its `id` and the slug of its `provider` |
  | `job` | the job the model was picked for |
  | `tokens_in`, `tokens_out` | the tokens of its calls, the cached ones too |
  | `calls`, `tools` | how many times a model was asked, and a tool was used |
  | `unpriced` | how many of its calls no full price is known for |
  | `ms` | how long it worked, without the time a card waited for a person |

  A fact that is not known is not there, and an answer that ended before a model was asked has none.

  The answers from before these facts were kept got theirs once, from the run and the turns they still had
  (`MishkaAutomation.Spend.AnsweredBefore`).
  """

  require Ash.Query

  alias MishkaAutomation.{AgentTurn, Model, Usage}

  @doc "The turns the agent step `step_id` of `run` took, in order: which model, its tokens, its tools and its time."
  @spec turns(map(), String.t()) :: [AgentTurn.t()]
  def turns(run, step_id) do
    AgentTurn
    |> Ash.Query.for_read(:of_step, %{run_id: run.id, step_id: step_id},
      tenant: run.site_id,
      authorize?: false
    )
    |> Ash.Query.select([
      :calls,
      :model,
      :provider,
      :tokens_in,
      :tokens_out,
      :cache_read,
      :cache_write,
      :model_ms,
      :ran_ms
    ])
    |> Ash.read!()
  end

  @doc """
  The facts of the answer `run` gave through its step `step_id`, from the `turns` that step took. `run`
  has its `model_calls` and `unpriced_calls` loaded. One read of the names of the models, and one of the
  run's usage only when no turn says which model was asked.
  """
  @spec of(map(), [map()], String.t()) :: map()
  def of(%{model_calls: 0}, [], _step_id), do: %{}

  def of(run, turns, step_id) do
    case Enum.filter(turns, & &1.model) do
      [] -> run |> usages() |> facts(run, step_id)
      answered -> answered |> facts(run, step_id) |> Map.merge(worked(turns))
    end
  end

  defp facts([], _run, _step_id), do: %{}

  defp facts(calls, run, step_id) do
    known(%{
      "models" => models(calls, run.site_id),
      "job" => job(run, step_id),
      "tokens_in" => Enum.sum_by(calls, &(&1.tokens_in + &1.cache_read + &1.cache_write)),
      "tokens_out" => Enum.sum_by(calls, & &1.tokens_out),
      "calls" => max(run.model_calls, length(calls)),
      "unpriced" => run.unpriced_calls
    })
  end

  # A turn's time holds its model's; one that was cut off has the model's alone.
  defp worked(turns) do
    %{
      "tools" => Enum.sum_by(turns, &length(&1.calls)),
      "ms" => Enum.sum_by(turns, &max(&1.ran_ms, &1.model_ms || 0))
    }
  end

  defp usages(%{model_calls: 0}), do: []

  defp usages(run) do
    Usage
    |> Ash.Query.filter(run_id == ^run.id and kind == :model)
    |> Ash.Query.select([:model, :provider, :tokens_in, :tokens_out, :cache_read, :cache_write])
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(tenant: run.site_id, authorize?: false)
    |> Enum.filter(& &1.model)
  end

  defp models(calls, site_id) do
    asked =
      calls
      |> Enum.reverse()
      |> Enum.uniq_by(&{&1.provider, &1.model})
      |> Enum.reverse()

    names = asked |> Enum.map(& &1.model) |> names(site_id)

    for %{model: id, provider: provider} <- asked do
      known(%{"id" => id, "provider" => provider, "name" => names[{provider, id}]})
    end
  end

  defp names(ids, site_id) do
    Model
    |> Ash.Query.filter(model_id in ^ids)
    |> Ash.Query.select([:model_id, :name])
    |> Ash.Query.load(provider: [:slug])
    |> Ash.read!(tenant: site_id, authorize?: false)
    |> Map.new(&{{&1.provider.slug, &1.model_id}, &1.name})
  end

  defp job(%{definition: %{"steps" => steps}}, step_id),
    do: Enum.find_value(steps, &if(&1["id"] == step_id, do: get_in(&1, ["settings", "job"])))

  defp job(_run, _step_id), do: nil

  @doc """
  The facts of one call, from what a place keeps of it: `:model`, `:name`, `:provider`, `:job`,
  `:tokens_in`, `:tokens_out`, `:calls`, `:unpriced` and `:ms`, each only when it is known.
  """
  @spec one(map()) :: map()
  def one(call) do
    known(%{
      "models" =>
        if(id = call[:model],
          do: [known(%{"id" => id, "name" => call[:name], "provider" => call[:provider]})]
        ),
      "job" => call[:job],
      "tokens_in" => call[:tokens_in],
      "tokens_out" => call[:tokens_out],
      "calls" => call[:calls],
      "unpriced" => call[:unpriced],
      "ms" => call[:ms]
    })
  end

  @doc """
  What `MishkaAutomation.ask/1` answered as the line under it takes it: the facts (`by`), the `cost` and the
  moment (`at`), which is now.
  """
  @spec asked(%{
          required(:model) => String.t() | nil,
          required(:usage) => map() | nil,
          optional(atom()) => term()
        }) :: %{by: map(), cost: Decimal.t() | nil, at: DateTime.t()}
  def asked(%{model: model, usage: usage}) do
    usage = usage || %{}

    by =
      one(%{
        model: model,
        tokens_in: usage["tokens_in"] && all_in(usage),
        tokens_out: usage["tokens_out"],
        unpriced: usage["unpriced_calls"]
      })

    %{by: by, cost: dollars(usage["cost"]), at: DateTime.utc_now()}
  end

  defp all_in(usage),
    do: usage["tokens_in"] + (usage["cache_read"] || 0) + (usage["cache_write"] || 0)

  defp dollars(nil), do: nil
  defp dollars(cost) when is_float(cost), do: Decimal.from_float(cost)
  defp dollars(cost), do: Decimal.new(cost)

  defp known(facts), do: Map.reject(facts, fn {_key, fact} -> is_nil(fact) end)
end
