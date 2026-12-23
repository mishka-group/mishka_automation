# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ToolVectors do
  @moduledoc """
  The meaning half of `find_tools` (`MishkaAutomation.Hub.Catalog.search/4`): how close each tool is
  to what an agent wants to do, on a site that has an embedding model
  (`MishkaAutomation.Knowledge.Spaces.live/1`, the one Knowledge's search uses). A site with none
  finds its tools by words.

  A tool's text is its name, in words, and its summary, nothing else. Its vector is kept on this
  node by the space (so its model) and the text, so a tool is embedded once and a changed
  summary again. The first search of a space does not wait for its tools: `strengths/3` starts one
  task that embeds what is missing, answers `:words`, and the next search finds by meaning. A tool
  that came since the last one is found by its words until the task it started has embedded it.
  An embedder that fails, or that a budget holds, is asked again after a minute.

  Only the question is embedded for a search, once a space and text on this node
  (`MishkaAutomation.Knowledge.Spaces.question/3`), counted against the person's budgets as a search of
  Knowledge is. A caller with no person (`MishkaAutomation.Hub.Open`) is answered by words: no visitor spends the
  site's money.

  A tool's **strength** is how much closer it is than an average tool of the list, as a piece's
  is (`MishkaAutomation.Knowledge.Retriever.Meaning.strength/2`), and one below the site's "Closest a
  meaning hit must be" has none.

  The process owns the table and starts one task a space at a time; every read is the caller's
  own, so a search never waits on it.

  ## Telemetry

  `[:mishka_cms, :automation_hub, :tool_vectors, :embedded]` when a task ends, with
  `%{count: tools}`, `site_id` and `ok?`. Never a tool's text.
  """

  use GenServer

  alias MishkaAutomation.Hub.{Caller, Tool}
  alias MishkaAutomation.Knowledge.{Embedder, Embedding, Spaces}
  alias MishkaAutomation.Knowledge.Retriever.Meaning
  alias MishkaAutomation.Settings.SiteLimits

  @embedded [:mishka_cms, :automation_hub, :tool_vectors, :embedded]
  @again_ms 60_000
  @most 20_000
  @average_of 20

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "The event told when a space's missing tools were embedded, or could not be."
  @spec embedded_event() :: [atom()]
  def embedded_event, do: @embedded

  @doc """
  How a site's `find_tools` finds: `:meaning` on a site with an embedding model (its words count
  too), else `:words`.
  """
  @spec found_by(String.t() | nil) :: :meaning | :words
  def found_by(nil), do: :words
  def found_by(site_id), do: if(Meaning.ready?(site_id), do: :meaning, else: :words)

  @doc """
  The strength of each of `tools` for `text`, by the tool's name, those below the site's floor
  left out; or `:words` when this search is by words alone (see the moduledoc).
  """
  @spec strengths(Caller.t(), String.t(), [Tool.t()]) :: {:ok, %{String.t() => float()}} | :words
  def strengths(%Caller{open: true}, _text, _tools), do: :words
  def strengths(_caller, _text, []), do: :words

  def strengths(%Caller{site_id: site_id} = caller, text, tools) do
    with :meaning <- found_by(site_id),
         space = Spaces.live(site_id),
         [_one | _rest] = kept <- kept(space, tools),
         {:ok, question} <- Meaning.vector(space, text, who(caller)) do
      {:ok, strong(kept, unit(question), SiteLimits.knowledge_meaning_floor(site_id))}
    else
      _by_words -> :words
    end
  end

  defp who(caller) do
    case Caller.user_id(caller) do
      nil -> %{started_by_kind: :person}
      id -> %{actor_id: id, started_by_kind: :person}
    end
  end

  # The tools whose vectors this node keeps, `{name, vector}`; the others are embedded for the
  # next search.
  defp kept(space, tools) do
    {kept, missing} =
      Enum.reduce(tools, {[], []}, fn tool, {kept, missing} ->
        text = text(tool)

        case :ets.lookup(__MODULE__, {space.id, text}) do
          [{_key, vector}] -> {[{tool.name, vector} | kept], missing}
          [] -> {kept, [text | missing]}
        end
      end)

    if missing != [], do: GenServer.cast(__MODULE__, {:embed, space, Enum.uniq(missing)})
    kept
  end

  defp text(tool), do: String.replace(tool.name, ~r/[_.:]/, " ") <> "\n\n" <> (tool.summary || "")

  defp strong(kept, question, floor) do
    close = Enum.map(kept, fn {name, vector} -> {name, dot(vector, question, 0.0)} end)
    average = average(close)

    for {name, similarity} <- close,
        strength = Meaning.strength(similarity, average),
        strength >= floor and strength > 0,
        into: %{},
        do: {name, strength}
  end

  # A short list has no average tool worth the name, as a small space has no centre.
  defp average(close) when length(close) < @average_of, do: 0.0
  defp average(close), do: Enum.sum_by(close, &elem(&1, 1)) / length(close)

  defp unit(vector) do
    norm = vector |> Enum.sum_by(&(&1 * &1)) |> :math.sqrt()
    if norm > 0, do: Enum.map(vector, &(&1 / norm)), else: vector
  end

  # A kept vector is one binary of 32-bit floats: a read of it copies nothing.
  defp dot(<<a::float-32-native, rest::binary>>, [b | others], sum),
    do: dot(rest, others, sum + a * b)

  defp dot(_vector, _question, sum), do: sum

  @impl true
  def init(_opts) do
    :ets.new(__MODULE__, [:named_table, :public, :set, read_concurrency: true])
    {:ok, %{running: %{}, held: %{}}}
  end

  @impl true
  def handle_cast({:embed, space, texts}, state) do
    now = System.monotonic_time(:millisecond)

    if space.id in Map.values(state.running) or Map.get(state.held, space.id, now) > now do
      {:noreply, state}
    else
      task = Task.Supervisor.async_nolink(Tool.tasks(), fn -> embed(space, texts) end)
      {:noreply, put_in(state.running[task.ref], space.id)}
    end
  end

  @impl true
  def handle_info({ref, ok?}, state) when is_map_key(state.running, ref) do
    Process.demonitor(ref, [:flush])
    {:noreply, ended(state, ref, ok?)}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state)
      when is_map_key(state.running, ref),
      do: {:noreply, ended(state, ref, false)}

  def handle_info(_other, state), do: {:noreply, state}

  defp ended(state, ref, ok?) do
    {space_id, running} = Map.pop!(state.running, ref)
    until = System.monotonic_time(:millisecond) + @again_ms

    held =
      if ok?, do: Map.delete(state.held, space_id), else: Map.put(state.held, space_id, until)

    %{state | running: running, held: held}
  end

  # Batch by batch, each kept as it comes, until one is not answered.
  defp embed(space, texts) do
    {count, ok?} =
      case Embedding.usable(space) do
        {:ok, embedder, model} ->
          texts
          |> Enum.map(&String.slice(&1, 0, model.max_tokens * 3))
          |> Enum.zip(texts)
          |> Enum.chunk_every(model.max_batch)
          |> Enum.reduce_while({0, true}, &batch(&1, &2, {embedder, model, space}))

        {:unusable, _sentence} ->
          {0, false}
      end

    :telemetry.execute(@embedded, %{count: count}, %{site_id: space.site_id, ok?: ok?})
    ok?
  end

  defp batch(pairs, {count, true}, {embedder, model, space}) do
    asked = Enum.map(pairs, &elem(&1, 0))

    case Embedder.embed(embedder, asked, :document, space, model, %{started_by_kind: :event}) do
      {:ok, %{vectors: vectors}} ->
        if :ets.info(__MODULE__, :size) > @most, do: :ets.delete_all_objects(__MODULE__)

        for {{_asked, text}, vector} <- Enum.zip(pairs, vectors),
            do: :ets.insert(__MODULE__, {{space.id, text}, packed(vector)})

        {:cont, {count + length(pairs), true}}

      _held_or_failed ->
        {:halt, {count, false}}
    end
  end

  defp packed(vector), do: for(n <- unit(vector), into: <<>>, do: <<n::float-32-native>>)
end
