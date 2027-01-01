# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.Kept do
  @moduledoc """
  What a person typed in a template's questions and did not send yet (#34), so a reload of the
  Templates page opens the setup or the "Use" window with it: the answers, the workflow's name and
  its project, per person and template.

  It lives in this node's memory only, for an hour after the last change, and is never written to a
  row: the answers of a template hold no secret (a connection is named, never typed there). A
  person's typing is dropped when the workflow is made (`drop/2`), when it is thrown away
  with "Discard" and when another card is chosen. What is larger than #{100} KB is not kept, and past
  #{5_000} kept forms no new one is, until old ones end. With no table (a test that runs without the
  application) nothing is kept.
  """

  use GenServer

  alias MishkaAutomation.Template

  @table __MODULE__
  @ttl_ms to_timeout(hour: 1)
  @most 5_000
  @most_bytes 100_000

  @typedoc "What was typed: `answers` by the question's name, `meta` with `name`, `project_id` and `instead`."
  @type typed :: %{answers: map(), meta: %{optional(String.t()) => String.t() | map()}}

  @nothing %{answers: %{}, meta: %{}}

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :public, write_concurrency: true])
    {:ok, %{}}
  end

  @doc """
  What was typed over `first`, the answers the template starts with on its site
  (`MishkaAutomation.Template.default_answers/2`). A connection nobody picked follows the site: the template's own
  name of it, or none, is no pick.
  """
  @spec answers(typed(), MishkaAutomation.Template.Page.Entry.t(), map()) :: map()
  def answers(%{answers: typed}, entry, first) do
    own = Template.default_answers(entry)["connection"]
    Map.merge(first, Map.reject(typed, &(&1 in [{"connection", ""}, {"connection", own}])))
  end

  @doc "`answers` once the site or its connections changed: a connection that is still the one of `was` is now that of `first`."
  @spec moved(map(), map(), map()) :: map()
  def moved(%{"connection" => name} = answers, %{"connection" => name}, first),
    do: Map.merge(answers, Map.take(first, ["connection"]))

  def moved(answers, _was, _first), do: answers

  @doc "What `user_id` typed in the questions of `template`, empty when nothing is kept."
  @spec get(String.t(), String.t()) :: typed()
  def get(user_id, template) do
    now = now()

    case table?() && :ets.lookup(@table, {user_id, template}) do
      [{_key, typed, until}] when until > now -> typed
      _nothing_kept -> @nothing
    end
  end

  @doc "Keeps what `user_id` typed in `template`, over what was kept before."
  @spec put(String.t(), String.t(), typed()) :: :ok
  def put(user_id, template, %{answers: answers, meta: meta}) do
    if table?() do
      kept = get(user_id, template)
      typed = %{answers: Map.merge(kept.answers, answers), meta: Map.merge(kept.meta, meta)}
      if fits?(typed), do: :ets.insert(@table, {{user_id, template}, typed, now() + @ttl_ms})
    end

    :ok
  end

  @doc "Forgets what `user_id` typed in `template`."
  @spec drop(String.t(), String.t()) :: :ok
  def drop(user_id, template) do
    if table?(), do: :ets.delete(@table, {user_id, template})
    :ok
  end

  @doc "What `get/2` answers when nothing is kept."
  @spec nothing() :: typed()
  def nothing, do: @nothing

  defp fits?(typed) do
    :ets.select_delete(@table, [{{:_, :_, :"$1"}, [{:<, :"$1", now()}], [true]}])
    :ets.info(@table, :size) < @most and :erlang.external_size(typed) <= @most_bytes
  end

  defp table?, do: :ets.whereis(@table) != :undefined
  defp now, do: System.monotonic_time(:millisecond)
end
