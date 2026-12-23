# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Prices do
  @moduledoc """
  The price list of the models, and its refresh (#37). `llm_db` carries the prices of the day it
  was released; once a day (`MishkaAutomation.PriceList`), and when a person presses **Try again**
  in Trust and budgets, `refresh/0` reads the public list of models.dev and keeps the prices that
  changed since. `listed/1` puts them over a model of `llm_db`, and every reader of the list goes
  through it: what a call cost (`MishkaAutomation.Spend`), its worst case before it runs, and the
  models a provider offers (`MishkaAutomation.AI.Provider`).

    * **A price a person typed stays.** Theirs are on the site's model row
      (`MishkaAutomation.Model`), which this never reads or writes, and a row's own price comes
      before the list's.
    * **Nothing of the site goes out.** The request is one GET of the whole list, the same for
      every install: no key, no site, not which models are used. It passes
      `MishkaAutomation.StepType.Net`, as every request of a step does.
    * **A refresh that fails changes no price.** `state/0` says when it failed; the prices of the
      last good one hold. A list that calls a priced model free, or a price that is no number, is
      not taken for that model, so a mistake there lifts no budget.
    * A usage row already written keeps its cost.

  The list is every site's, kept in one of the core's settings (`key/0`) and read from memory. An
  install that reaches no outside address, or keeps a list of its own in the same shape, says so:

      config :mishka_automation, MishkaAutomation.Spend.Prices, url: false

  ## Telemetry

    * `[:mishka_cms, :automation_prices, :refreshed]` (`refreshed_event/0`) when a refresh ended,
      with the measurement `:changed` (how many models have a newer price) and the metadata
      `:outcome` (`:ok` or `:failed`).
  """

  require Logger

  alias MishkaAutomation.Settings.Store
  alias MishkaAutomation.StepType.Net

  @key "automation.prices"
  @url "https://models.dev/api.json"
  @refreshed [:mishka_cms, :automation_prices, :refreshed]
  @most 40_000_000
  @timeout :timer.minutes(1)
  @again_after 60
  @highest 100_000
  @kinds %{
    "input" => :input,
    "output" => :output,
    "cache_read" => :cache_read,
    "cache_write" => :cache_write
  }

  @typedoc "When the list was last refreshed, and when the refresh failed since, or nil."
  @type state :: %{at: DateTime.t() | nil, failed_at: DateTime.t() | nil}

  @doc "The settings key the changed prices are kept under."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The telemetry event of a refresh, see the moduledoc."
  @spec refreshed_event() :: [atom()]
  def refreshed_event, do: @refreshed

  @doc "The model of `llm_db` (or each of a list) with the prices refreshed since it was released. No query."
  @spec listed(model | [model]) :: model | [model] when model: map()
  def listed(models) when is_list(models) do
    changed = changed()
    Enum.map(models, &priced(&1, changed))
  end

  def listed(model), do: priced(model, changed())

  defp changed, do: Map.get(kept(), "changed", %{})
  defp kept, do: Store.map(@key, nil)

  defp priced(%{provider: provider, id: id, cost: _any} = model, changed) do
    case changed["#{provider}:#{id}"] do
      %{} = prices ->
        newer = for {kind, price} <- prices, into: %{}, do: {@kinds[kind], price}
        %{model | cost: Map.merge(model.cost || %{}, newer)}

      _same ->
        model
    end
  end

  @doc "When the list was last refreshed and when it failed since. No query."
  @spec state() :: state()
  def state do
    kept = kept()
    %{at: moment(kept["at"]), failed_at: moment(kept["failed_at"])}
  end

  defp moment(text) when is_binary(text) do
    case DateTime.from_iso8601(text) do
      {:ok, at, _offset} -> at
      _not_a_time -> nil
    end
  end

  defp moment(_none), do: nil

  @doc """
  Reads the public list and keeps the prices that differ from `llm_db`'s, or that it failed; see
  the moduledoc. One that ended less than a minute ago is answered again, so a button pressed
  twice asks once. Answers `state/0`, or `:off` when the install has no list to read.
  """
  @spec refresh() :: state() | :off
  def refresh do
    case {url(), just_now?(state())} do
      {url, _any} when url in [nil, false] -> :off
      {_url, true} -> state()
      {url, false} -> url |> fetched() |> keep()
    end
  end

  defp url,
    do: :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(:url, @url)

  defp just_now?(%{at: at, failed_at: failed_at}) do
    [at, failed_at]
    |> Enum.reject(&is_nil/1)
    |> Enum.any?(&(DateTime.diff(DateTime.utc_now(), &1) < @again_after))
  end

  defp fetched(url) do
    case Net.request(%{method: "GET", url: url, timeout_ms: @timeout, most: @most}) do
      {:ok, %{status: 200, body: %{} = list}} when map_size(list) > 0 -> read(list)
      {:ok, %{status: status}} -> {:error, "it answered #{status} with no list"}
      {_refused_or_error, sentence} -> {:error, sentence}
    end
  end

  # A list that names none of the models is another file: its prices would all read unchanged.
  defp read(list) do
    found =
      for %{id: provider} <- LLMDB.providers(),
          %{"models" => %{} = models} <- [list[slug(provider)]],
          %{id: id, cost: %{} = cost} <- LLMDB.models(provider),
          %{"cost" => %{} = theirs} <- [models[id]],
          do: {"#{provider}:#{id}", newer(theirs, cost)}

    case found do
      [] ->
        {:error, "it names no model this install knows"}

      found ->
        {:ok, for({model, %{} = prices} <- found, prices != %{}, into: %{}, do: {model, prices})}
    end
  end

  defp slug(provider), do: provider |> Atom.to_string() |> String.replace("_", "-")

  defp newer(theirs, ours) do
    for {name, kind} <- @kinds,
        price = theirs[name],
        price?(price),
        price != ours[kind],
        not freed?(price, ours[kind]),
        into: %{},
        do: {name, price}
  end

  defp price?(price), do: is_number(price) and price >= 0 and price <= @highest
  defp freed?(price, ours), do: price == 0 and is_number(ours) and ours > 0

  defp keep({:ok, changed}) do
    put(%{"at" => now(), "failed_at" => nil, "changed" => changed})
    told(:ok, map_size(changed))
  end

  defp keep({:error, why}) do
    Logger.warning("[MishkaAutomation.Spend.Prices] the price list was not refreshed: #{why}")
    kept = kept()
    put(Map.put(kept, "failed_at", now()))
    told(:failed, map_size(Map.get(kept, "changed", %{})))
  end

  defp put(value), do: {:ok, _value} = Store.keep(@key, value)

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  defp told(outcome, changed) do
    :telemetry.execute(@refreshed, %{changed: changed}, %{outcome: outcome})
    state()
  end
end
