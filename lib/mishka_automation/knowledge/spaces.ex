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
      (`MishkaAutomation.Knowledge.Retriever.Meaning`). A space of fewer than 20 vectors has none:
      its mean says too little.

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

  @doc """
  The centre of `space` (see the moduledoc): a list of floats, or nil for a space of fewer than
  20 vectors.
  """
  @spec centre(map()) :: [float()] | nil
  def centre(%{id: space_id} = space) do
    now = System.monotonic_time(:millisecond)
    embedded = Map.get(space, :embedded) || 0
    key = {:centre, space_id}

    case :ets.lookup(@questions, key) do
      [{^key, centre, counted, at}] when now - at < @centre_ms and embedded <= counted * 1.1 ->
        centre

      _none ->
        centre = if embedded < @centre_least, do: nil, else: read_centre(space)
        :ets.insert(@questions, {key, centre, embedded, now})
        centre
    end
  end

  defp read_centre(space) do
    %{rows: [[centre]]} =
      Application.fetch_env!(:mishka_cms_core, :repo).query!(
        "SELECT avg(l2_normalize(v.embedding))::float4[] FROM (SELECT embedding FROM #{AshPostgres.DataLayer.Info.table(KnowledgeVector)} WHERE site_id = $1 AND space_id = $2 AND dimensions = $3 LIMIT $4) AS v",
        [
          Ecto.UUID.dump!(space.site_id),
          Ecto.UUID.dump!(space.id),
          space.dimensions,
          @centre_sample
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
