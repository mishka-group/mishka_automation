# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Arrivals do
  @moduledoc """
  The day's limits on what people outside the site send to a door of a workflow, so nobody spends the
  site's model calls by sending much (`MishkaAutomation.Arrival`). A step that lets things in asks
  `count/3` before anything that costs.

    * One writer has so many a day, and the place, such as a repository, so many a day whoever writes.
      Only what was within both counts: one writer over their limit takes nobody else's.
    * What is over a limit is held. The first one held opens the one card: its step's outcome says so and
      the workflow asks a person there. The next ones are only held, and the open card says how many wait
      (`MishkaAutomation.Wait :count_waiting`).
    * There is one card a day for a writer and one a day for the place. While the place's card is open,
      whatever is over a limit waits for that one, and no writer's card opens.
    * The person's answer goes to `take/2`, which hands on what was held, so it is checked all the same, or
      closes it.
    * A row keeps its writer as a hash of the site (`MishkaAutomation.Guard.Limits.writer/2`). The name
      stands on the card alone.

  Runs of one workflow that come at the same moment are counted one after the other: each holds a lock of
  the workflow until its row is there. `count/3` is five queries for a new thing and one more to tell an
  open card.

  ## Telemetry

    * `[:mishka_cms, :automation_arrival, :counted]` for each thing counted, with the measurement `:count`
      and the metadata `:site_id`, `:workflow_id`, `:run_id`, `:door`, `:state` and `:held_for`.
  """

  require Ash.Query

  alias MishkaAutomation.{Arrival, SiteClock, Wait}
  alias MishkaAutomation.Guard.Limits

  @counted [:mishka_cms, :automation_arrival, :counted]
  @going [:held, :queued, :running, :waiting]
  # A for-each takes no more items than this unless the site says so.
  @most 1000

  @typedoc "The run that asks, and for `count/3` the `:step_id` of its step."
  @type place :: %{
          required(:site_id) => String.t(),
          required(:workflow_id) => String.t(),
          required(:run_id) => String.t(),
          optional(atom()) => term()
        }

  @typedoc "What came: the door, the place behind it, who wrote it and its number or key."
  @type thing :: %{door: String.t(), place: String.t(), writer: String.t(), thing: String.t()}

  @doc "The telemetry event of a thing counted, see the moduledoc."
  @spec counted_event() :: [atom()]
  def counted_event, do: @counted

  @doc """
  Counts `thing` for the step of `at`, once however often the step runs: its row, and how many are held
  with it when it is held itself. `limits` are how many a day are checked for one writer (`:writer`)
  and for the place (`:place`).
  """
  @spec count(place(), thing(), %{writer: pos_integer(), place: pos_integer()}) ::
          {:ok, {Arrival.t(), non_neg_integer()}} | {:error, term()}
  def count(at, thing, limits) do
    thing = Map.update!(thing, :writer, &Limits.writer(at.site_id, &1))

    Ash.transact(Arrival, fn ->
      lock(at.workflow_id)

      case counted(at) do
        nil -> at |> new(thing, limits) |> told(at)
        row -> {row, waiting(row)}
      end
    end)
  end

  defp lock(workflow_id) do
    AshPostgres.DataLayer.Info.repo(Arrival, :mutate).query!(
      "SELECT pg_advisory_xact_lock(hashtext($1))",
      ["mishka_automation_arrivals:" <> workflow_id]
    )
  end

  defp counted(%{run_id: run_id, step_id: step_id, site_id: site_id}) do
    Arrival
    |> Ash.Query.filter(run_id == ^run_id and step_id == ^step_id)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp new(at, thing, limits) do
    today = SiteClock.today(at.site_id)
    {state, held_for, card?} = at |> standing(thing, today) |> decided(limits)

    row =
      thing
      |> Map.merge(Map.take(at, [:workflow_id, :run_id, :step_id]))
      |> Map.merge(%{day: today, state: state, held_for: held_for, opens_card: card?})

    Arrival
    |> Ash.Changeset.for_create(:count, row, tenant: at.site_id, authorize?: false)
    |> Ash.create!()
  end

  # What the day holds already, and which cards stand: one query.
  defp standing(%{workflow_id: workflow_id, site_id: site_id}, thing, today) do
    checked = Ash.Query.filter(Arrival, state == :checked and day == ^today)
    of_place = Ash.Query.filter(Arrival, opens_card and held_for == :place)

    of_writer =
      Ash.Query.filter(Arrival, opens_card and held_for == :writer and writer == ^thing.writer)

    today? = &Ash.Query.filter(&1, day == ^today)
    going? = &Ash.Query.filter(&1, state == :held and run.state in ^@going)

    Arrival
    |> Ash.Query.filter(
      workflow_id == ^workflow_id and door == ^thing.door and place == ^thing.place
    )
    |> Ash.aggregate!(
      [
        {:place, :count, query: checked},
        {:writer, :count, query: Ash.Query.filter(checked, writer == ^thing.writer)},
        {:place_asks, :count, query: going?.(of_place)},
        {:place_asked, :count, query: today?.(of_place)},
        {:writer_asks, :count, query: going?.(of_writer)},
        {:writer_asked, :count, query: today?.(of_writer)}
      ],
      tenant: site_id,
      authorize?: false
    )
  end

  defp decided(now, limits) do
    place? = now.place >= limits.place
    writer? = now.writer >= limits.writer

    cond do
      place? -> {:held, :place, now.place_asks + now.place_asked == 0}
      writer? and now.place_asks > 0 -> {:held, :place, false}
      writer? -> {:held, :writer, now.writer_asks + now.writer_asked == 0}
      true -> {:checked, nil, false}
    end
  end

  defp told(row, at) do
    waiting = waiting(row)
    if row.state == :held and not row.opens_card, do: say(row, waiting)

    :telemetry.execute(@counted, %{count: 1}, %{
      site_id: at.site_id,
      workflow_id: at.workflow_id,
      run_id: at.run_id,
      door: row.door,
      state: row.state,
      held_for: row.held_for
    })

    {row, waiting}
  end

  defp waiting(%{state: :held} = row),
    do: row |> beside() |> Ash.count!(tenant: row.site_id, authorize?: false)

  defp waiting(_within), do: 0

  # What is held with `row`, for the same answer.
  defp beside(%{workflow_id: workflow_id, door: door, place: place, held_for: held_for} = row) do
    Arrival
    |> Ash.Query.filter(
      workflow_id == ^workflow_id and door == ^door and place == ^place and state == :held and
        held_for == ^held_for
    )
    |> of_writer(row)
  end

  defp of_writer(query, %{held_for: :writer, writer: writer}),
    do: Ash.Query.filter(query, writer == ^writer)

  defp of_writer(query, _of_the_place), do: query

  # The open card of what waits says how many it is about now.
  defp say(row, waiting) do
    asks = row |> beside() |> Ash.Query.filter(opens_card) |> Ash.Query.select([:run_id])

    with %{run_id: "" <> run_id} <-
           asks
           |> Ash.Query.sort(inserted_at: :desc)
           |> Ash.Query.limit(1)
           |> Ash.read_one!(tenant: row.site_id, authorize?: false) do
      Wait
      |> Ash.Query.filter(run_id == ^run_id and state == :open and kind == :decision)
      |> Ash.bulk_update!(:count_waiting, %{waiting: waiting},
        tenant: row.site_id,
        authorize?: false,
        strategy: [:stream],
        notify?: true
      )
    end
  end

  @doc """
  What the person of the run of `at` answered for: everything held with the thing its card is about,
  the oldest first and at most #{@most} of them, is checked all the same (`:let_go`) or left alone
  (`:left`). A step that runs again gets the same ones.
  """
  @spec take(place(), :let_go | :left) :: {:ok, [Arrival.t()]} | {:error, term()}
  def take(%{run_id: run_id, site_id: site_id, workflow_id: workflow_id}, state) do
    Ash.transact(Arrival, fn ->
      lock(workflow_id)

      case mine(run_id, site_id) do
        nil -> []
        row -> held(row, state) ++ taken(run_id, site_id)
      end
      |> Enum.uniq_by(& &1.id)
    end)
  end

  defp mine(run_id, site_id) do
    Arrival
    |> Ash.Query.filter(run_id == ^run_id and opens_card)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp taken(run_id, site_id) do
    Arrival
    |> Ash.Query.filter(taken_by_run_id == ^run_id)
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.read!(tenant: site_id, authorize?: false)
  end

  defp held(row, state) do
    row
    |> beside()
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.Query.limit(@most)
    |> Ash.bulk_update!(:take, %{state: state, taken_by_run_id: row.run_id},
      tenant: row.site_id,
      authorize?: false,
      strategy: [:atomic, :atomic_batches, :stream],
      return_records?: true
    )
    |> Map.fetch!(:records)
    |> Enum.sort_by(& &1.id)
  end

  @doc "Whether a person said that `thing` of the workflow is checked all the same."
  @spec let_go?(place(), %{door: String.t(), place: String.t(), thing: String.t()}) :: boolean()
  def let_go?(%{workflow_id: workflow_id, site_id: site_id}, thing) do
    Arrival
    |> Ash.Query.filter(
      workflow_id == ^workflow_id and door == ^thing.door and place == ^thing.place and
        thing == ^thing.thing and state == :let_go
    )
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end
end
