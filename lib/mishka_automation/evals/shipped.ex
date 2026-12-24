# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Shipped do
  @moduledoc """
  Keeps the examples a suite's sources offer (`MishkaAutomation.Evals.Source`) in step with its
  cases (#328), at the start of each run.

  Each case a source brought (`origin: :plugin`) names it in `source`, so one source never touches
  another's. An example is kept by its name: a new one is added, a changed one changed (whether it
  is held back stays the person's choice), and one its source no longer offers is removed. A source
  that says `:keep`, or fails, changes nothing. An example that does not build, that the subject or
  a check refuses, or whose name a case of a person or of another source holds is dropped and told
  on `dropped_event/0` with why, never what it held.

  One read of the suite's cases, and one upsert and one delete for a source that changed something.

  ## Telemetry

    * `[:mishka_cms, :automation_evals, :example, :dropped]`: `count: 1` with `:source`,
      `:suite_id`, `:site_id` and `:why` (`:invalid` or `:name_taken`).
  """

  require Ash.Query

  alias MishkaAutomation.{EvalCase, Evals, Events, Plugins}
  alias MishkaAutomation.Evals.{Example, Expectations}
  alias MishkaAutomation.Evals.Example.Expected
  alias MishkaAutomation.Helpers.Chain

  @dropped [:mishka_cms, :automation_evals, :example, :dropped]

  @doc "The event of an example that was not kept, see the moduledoc."
  @spec dropped_event() :: [atom()]
  def dropped_event, do: @dropped

  @doc "Keeps the examples of every source of `suite` in step; one a person made keeps its own alone."
  @spec in_step(struct()) :: :ok
  def in_step(%{kind: :made}), do: :ok

  def in_step(suite) do
    offering =
      :eval_sources
      |> Evals.parts(suite.subject)
      |> Enum.filter(&function_exported?(&1, :offer, 1))

    case offering do
      [] -> :ok
      sources -> each(sources, suite)
    end
  end

  defp each(sources, suite) do
    there =
      EvalCase
      |> Ash.Query.filter(suite_id == ^suite.id)
      |> Ash.Query.select([:id, :name, :origin, :source, :input, :expect])
      |> Ash.read!(tenant: suite.site_id, authorize?: false)

    names = MapSet.new(there, & &1.name)

    _taken =
      Enum.reduce(sources, names, fn source, names ->
        case offered(source, suite) do
          {:ok, examples} -> kept(source, examples, suite, there, names)
          :keep -> names
        end
      end)

    :ok
  end

  defp offered(source, suite) do
    case Chain.attempt(Events.eval_sources(), source, fn -> source.offer(suite) end, &offer?/1) do
      {:ok, offer} -> offer
      :failed -> :keep
    end
  end

  defp offer?({:ok, examples}), do: is_list(examples)
  defp offer?(offer), do: offer == :keep

  # `names` are the names the suite holds; this source's own may be taken again by it.
  defp kept(source, examples, suite, there, names) do
    key = Plugins.key(source)
    own = Enum.filter(there, &(&1.origin == :plugin and &1.source == key))
    taken = MapSet.difference(names, MapSet.new(own, & &1.name))

    rows =
      examples
      |> Enum.flat_map(&built(&1, suite, key, taken))
      |> Enum.uniq_by(& &1.name)

    offered = MapSet.new(rows, & &1.name)
    rows |> Enum.reject(&same?(&1, own)) |> upsert(suite)
    own |> Enum.reject(&MapSet.member?(offered, &1.name)) |> remove(suite)
    MapSet.union(taken, offered)
  end

  defp built(shape, suite, key, taken) do
    with true <- is_map(shape),
         {:ok, example} <- Example.builder(shape),
         {:ok, fitting} <-
           Expectations.fit(suite.subject, example.input, example.expect, suite.site_id) do
      case MapSet.member?(taken, example.name) do
        true -> dropped(:name_taken, key, suite)
        false -> [row(example, fitting, suite, key)]
      end
    else
      _invalid -> dropped(:invalid, key, suite)
    end
  end

  defp row(example, fitting, suite, key),
    do: %{
      suite_id: suite.id,
      name: example.name,
      input: fitting.input,
      expect: Enum.map(fitting.expect, &Expected.dump/1),
      source: key,
      held: example.held
    }

  defp dropped(why, key, suite) do
    :telemetry.execute(@dropped, %{count: 1}, %{
      source: key,
      suite_id: suite.id,
      site_id: suite.site_id,
      why: why
    })

    []
  end

  defp same?(row, own) do
    Enum.any?(own, &(&1.name == row.name and &1.input == row.input and &1.expect == row.expect))
  end

  defp upsert([], _suite), do: :ok

  defp upsert(rows, suite) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_create(rows, EvalCase, :ship,
        tenant: suite.site_id,
        authorize?: false,
        upsert?: true,
        upsert_identity: :one_name,
        return_records?: false,
        return_errors?: true
      )

    :ok
  end

  defp remove([], _suite), do: :ok

  defp remove(gone, suite) do
    ids = Enum.map(gone, & &1.id)

    %Ash.BulkResult{status: :success} =
      EvalCase
      |> Ash.Query.filter(id in ^ids)
      |> Ash.bulk_destroy(:unship, %{},
        tenant: suite.site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true
      )

    :ok
  end
end
