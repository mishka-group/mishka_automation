# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Spaces do
  @moduledoc """
  This node's memory of each site's live embedding space (`MishkaAutomation.KnowledgeSpace`)
  and of the questions' vectors, so a search reads no row to know whether it may search by
  meaning, and a question asked again costs no call to the embedder.

    * `active/1` answers a site's spaces that embed (the live one and one building beside it),
      read once and kept for a minute, or until a space of the site changes: the change is
      forgotten on this node at once (`forget/1`, called by the action that changed it) and on
      the others through `"automation:knowledge_space"`. `live/1` is the live one among them.
    * `question/3` keeps a question's vector by its space (so its model) and its text. At most
      `max_questions` (5,000 unless the app env names another) are kept; past that the table is
      emptied and fills again.
    * `centre/1` keeps a space's centre: the mean of its vectors, each made of length one (of
      at most 2,000 of them), read in one query the first time a search of the space asks for
      it, and again after an hour or once the space holds a tenth more vectors. A question's similarity to it is its similarity
      to an average piece, what the meaning arm measures a hit against
      (`MishkaAutomation.Knowledge.Retriever.Meaning`). A space of fewer than 20
      vectors has none: in a space of five notes the answer itself would be a fifth of it.
    * `plain/1` answers what a small space is measured against instead: the mean of a few everyday
      sentences' vectors, what its model puts into any text. `keep_plain/2` embeds them once a space
      on this node, in a call of its own after the first question.

  The process only owns the two tables and hears the other nodes; every read and write is the
  caller's own (`read_concurrency`), so a search never waits on it.

  ## Telemetry

  `[:mishka_cms, :automation_knowledge, :question, :cached]` with `%{count: 1}` and `site_id`,
  `hit` (`true` or `false`) for each question's vector asked. Never the question.
  """

  use GenServer

  require Ash.Query

  alias MishkaAutomation.{KnowledgeSpace, KnowledgeVector}

  @spaces Module.concat(__MODULE__, Live)
  @questions Module.concat(__MODULE__, Questions)
  @topic "automation:knowledge_space"
  @pubsub MishkaCmsCore.PubSub
  @keep_ms 60_000
  @centre_ms 3_600_000
  @centre_sample 2_000
  @centre_least 20
  @sentences [
    "The river runs past the old mill and under two bridges.",
    "She plays the violin every evening after dinner.",
    "A triangle has three sides and three angles.",
    "The train to the coast was late because of the snow.",
    "Bees leave the hive as soon as the morning is warm.",
    "He painted the kitchen door green last summer.",
    "The moon was full, and the dog barked half the night.",
    "Their team lost the match in the last minute."
  ]
  @cached [:mishka_cms, :automation_knowledge, :question, :cached]

  @doc false
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@spaces, [:named_table, :public, :set, read_concurrency: true])
    :ets.new(@questions, [:named_table, :public, :set, read_concurrency: true])
    Phoenix.PubSub.subscribe(@pubsub, @topic)
    {:ok, %{}}
  end

  @impl true
  def handle_info({:knowledge_space_changed, node, site_id}, state) when node != node() do
    :ets.delete(@spaces, site_id)
    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @doc "The telemetry event of a question's vector asked."
  @spec cached_event() :: [atom()]
  def cached_event, do: @cached

  @doc """
  The spaces of `site_id` that embed (`:building` or `:live`), from this node's memory or one
  read.
  """
  @spec active(String.t()) :: [KnowledgeSpace.t()]
  def active(site_id) do
    now = System.monotonic_time(:millisecond)

    case :ets.lookup(@spaces, site_id) do
      [{^site_id, spaces, at}] when now - at < @keep_ms -> spaces
      _none -> read(site_id, now)
    end
  end

  @doc "The live space of `site_id`, or nil when the site has none (`active/1`)."
  @spec live(String.t()) :: KnowledgeSpace.t() | nil
  def live(site_id), do: site_id |> active() |> Enum.find(&(&1.state == :live))

  @doc """
  The live space of every site that has one, in one read: what a master's numbers and search of every
  site go by (`MishkaAutomation.Knowledge.Search.Everywhere`).
  """
  @spec every_live() :: [KnowledgeSpace.t()]
  def every_live do
    KnowledgeSpace
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> Ash.Query.filter(state == :live)
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.read!(page: false)
    |> Enum.uniq_by(& &1.site_id)
  end

  defp read(site_id, now) do
    spaces =
      KnowledgeSpace
      |> Ash.Query.filter(state in [:building, :live])
      |> Ash.Query.sort(inserted_at: :desc)
      |> Ash.read!(tenant: site_id, authorize?: false)

    :ets.insert(@spaces, {site_id, spaces, now})
    spaces
  end

  @doc """
  Forgets the spaces of `site_id` on this node now and on every other node, after a space
  of the site changed.
  """
  @spec forget(String.t()) :: :ok
  def forget(site_id) do
    :ets.delete(@spaces, site_id)
    Phoenix.PubSub.broadcast(@pubsub, @topic, {:knowledge_space_changed, node(), site_id})
  end

  @doc """
  The vector of `text` in `space`: kept on this node, or answered by `embed` (a function of no
  argument that answers `{:ok, vector}` or an error, which is not kept).
  """
  @spec question(KnowledgeSpace.t(), String.t(), (-> {:ok, [float()]} | term())) ::
          {:ok, [float()]} | term()
  def question(space, text, embed) do
    key = {space.id, text}

    case :ets.lookup(@questions, key) do
      [{^key, vector}] ->
        told(space, true)
        {:ok, vector}

      [] ->
        told(space, false)
        embed.() |> kept(key)
    end
  end

  @doc "The everyday sentences a small space is measured against (`plain/1`), each about something else."
  @spec sentences() :: [String.t()]
  def sentences, do: @sentences

  @doc """
  The mean of `sentences/0` as `space`'s model embeds them, each of length one, for a space of fewer
  than 20 vectors; nil for a larger one, and while this node keeps none (`keep_plain/2`).
  """
  @spec plain(map()) :: [float()] | nil
  def plain(space) do
    with true <- small?(space),
         [{_key, mean}] <- :ets.lookup(@questions, {:plain, space.id}) do
      mean
    else
      _large_or_none -> nil
    end
  end

  @doc """
  Sees to it that this node keeps `plain/1` for a small `space`: `embed` answers the vectors of
  `sentences/0` as `{:ok, vectors}`, and is asked only when none is kept yet. Any other answer keeps
  nothing, and the next question asks again.
  """
  @spec keep_plain(map(), ([String.t()] -> {:ok, [[float()]]} | term())) :: :ok
  def keep_plain(space, embed) do
    with true <- small?(space),
         [] <- :ets.lookup(@questions, {:plain, space.id}),
         {:ok, [_first | _others] = vectors} <- embed.(@sentences) do
      :ets.insert(@questions, {{:plain, space.id}, mean(vectors)})
    end

    :ok
  end

  defp mean(vectors) do
    vectors
    |> Enum.map(&unit/1)
    |> Enum.zip_with(&(Enum.sum(&1) / length(&1)))
  end

  @doc "`vector` made of length one; one of zeros stays as it is."
  @spec unit([float()]) :: [float()]
  def unit(vector) do
    norm = vector |> Enum.sum_by(&(&1 * &1)) |> :math.sqrt()
    if norm > 0, do: Enum.map(vector, &(&1 / norm)), else: vector
  end

  defp small?(space), do: (Map.get(space, :embedded) || 0) < @centre_least

  @doc """
  The centre of `space` (see the moduledoc): a list of floats, or nil for a space of fewer than
  20 vectors. Of several spaces of one model, the centre of them all: one read for all of them, as many
  vectors of each.
  """
  @spec centre(map() | [map(), ...]) :: [float()] | nil
  def centre(%{id: _id} = space), do: centre([space])

  def centre(spaces) do
    now = System.monotonic_time(:millisecond)
    embedded = Enum.sum_by(spaces, &(Map.get(&1, :embedded) || 0))
    key = {:centre, spaces |> Enum.map(& &1.id) |> Enum.sort()}

    case :ets.lookup(@questions, key) do
      [{^key, centre, counted, at}] when now - at < @centre_ms and embedded <= counted * 1.1 ->
        centre

      _none ->
        centre = if embedded < @centre_least, do: nil, else: read_centre(spaces)
        :ets.insert(@questions, {key, centre, embedded, now})
        centre
    end
  end

  defp read_centre([%{dimensions: dimensions} | _others] = spaces) do
    %{rows: [[centre]]} =
      Application.fetch_env!(:mishka_cms_core, :repo).query!(
        "SELECT avg(l2_normalize(v.embedding))::float4[] FROM unnest($1::uuid[], $2::uuid[]) AS s(site_id, id) CROSS JOIN LATERAL (SELECT embedding FROM #{AshPostgres.DataLayer.Info.table(KnowledgeVector)} WHERE site_id = s.site_id AND space_id = s.id AND dimensions = $3 LIMIT $4) AS v",
        [
          Enum.map(spaces, &Ecto.UUID.dump!(&1.site_id)),
          Enum.map(spaces, &Ecto.UUID.dump!(&1.id)),
          dimensions,
          max(1, div(@centre_sample, length(spaces)))
        ]
      )

    centre
  end

  defp kept({:ok, vector} = answer, key) do
    if :ets.info(@questions, :size) >= max_questions(), do: :ets.delete_all_objects(@questions)
    :ets.insert(@questions, {key, vector})
    answer
  end

  defp kept(other, _key), do: other

  defp told(space, hit),
    do: :telemetry.execute(@cached, %{count: 1}, %{site_id: space.site_id, hit: hit})

  defp max_questions,
    do:
      :mishka_automation
      |> Application.get_env(__MODULE__, [])
      |> Keyword.get(:max_questions, 5_000)
end
