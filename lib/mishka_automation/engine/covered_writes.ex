# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.CoveredWrites do
  @moduledoc """
  One yes for one write (ADR 0061): the card of an approval step lists what the steps after it would
  change, and its yes counts for their own ask too, so a person is not asked twice about the same
  values.

    1. **The card** (`put/3`). When an approval opens its card, each step after it that its yes lets
       through (`MishkaAutomation.Trust.Gate.lets/3`) and that asks by itself
       (`c:MishkaAutomation.StepType.covered/2`, a "Use a CMS tool" step) is listed with the words its
       own card would say and their mark, under `lets` of the card. Five at most; a step that is not
       listed asks for itself.
    2. **The reader** (`cut/1`, `as_read_by/2`). A listed write is read whole by somebody who could
       answer the write's own card (`MishkaAutomation.Decisions.Audience.answers_as?/3`) and may open the
       record it changes. For anyone else it names its tool and says that it asks on a card of its own.
       Every read of a card with a reader gives the names alone
       (`MishkaAutomation.Resources.Preparations.Veiled`), and a page asks for the card it shows.
    3. **The yes** (`let_by/2`). The answer carries the marks of the writes the person who said yes reads
       whole, by the same rule, asked again as they answer. A no, a request for changes and a card nobody
       answered carry none, whatever the step does then.
    4. **The write** (`keep/3`, `mark/3`). The cursor keeps each mark for the next visit of its step.
       The step compares it with what it would do now, the record it changes included, and asks on its
       own card, which says what changed, when they differ.

  Never listed, so never covered: a step of a risk class, one whose Guard asks before it, one the
  site's blocklist or its tool's rule stops, one whose tool only reads, and one whose change cannot be
  told before the approval: a value it takes from the answer itself or from a step that runs after it, or
  one its tool refuses. A sandbox run lists nothing: it writes nothing. A run started again from a step
  is another run, and takes no yes with it.
  """

  require Ash.Query

  alias MishkaAutomation.BlockRule
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Engine.{Piece, Step, Walk}
  alias MishkaAutomation.StepType.Helpers
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.Wait

  @most 5

  @doc """
  `decision`, the card the step of `piece` asks for, with what its yes lets through under `lets`;
  unchanged when that is nothing.
  """
  @spec put(map(), Walk.state(), map()) :: map()
  def put(decision, %{run: %{sandbox: true}}, _piece), do: decision

  def put(decision, state, %{step: %{"id" => id}} = piece) do
    later = Gate.lets(id, state.steps, state.edges)

    later
    |> Stream.map(&Map.fetch!(state.steps, &1))
    |> Stream.filter(&(may_cover?(state, &1) and known?(&1, piece.data, [id | later])))
    |> Stream.map(&write(state, piece, &1))
    |> Stream.reject(&is_nil/1)
    |> Enum.take(@most)
    |> case do
      [] -> decision
      writes -> Map.put(decision, :lets, writes)
    end
  end

  defp write(state, piece, %{"id" => id} = step) do
    visit = next_visit(state, id)
    data = Walk.at_visit(piece.data, state.data, id, visit)

    piece
    |> Map.drop([:let, :checkpoint])
    |> Map.merge(%{step: step, visit: visit, attempt: 1, data: data, resume: nil})
    |> Piece.params()
    |> Step.covered(state.run_actor)
    |> case do
      nil -> nil
      write -> Map.put(write, :step, id)
    end
  end

  # What no yes but its own may let run.
  defp may_cover?(state, step) do
    is_nil(Gate.of(step, state.run.site_id).risk_class) and Walk.review(step) != "before" and
      not Enum.any?(state.blocks, &BlockRule.blocks_step?(&1.pattern, step))
  end

  # Every value the step takes from another step is there, from one that does not run again before it.
  defp known?(step, data, later) do
    done = data |> Map.get("steps", %{}) |> Map.drop(later)

    step["settings"]
    |> Helpers.paths()
    |> Enum.all?(fn path ->
      case String.split(path, ".") do
        ["steps", id | _value] -> is_map_key(done, id)
        _of_the_run -> true
      end
    end)
  end

  @named ~w(step tool name)

  @doc "`decision` with each listed write named and nothing it says, for whoever reads the card."
  @spec cut(map() | nil) :: map() | nil
  def cut(%{"lets" => [_ | _] = writes} = decision),
    do: %{decision | "lets" => Enum.map(writes, &named/1)}

  def cut(decision), do: decision

  defp named(write), do: write |> Map.take(@named) |> Map.put("veiled", true)

  @doc """
  The card `card` as `person` reads it: each write it lists whole when they could answer the write's own
  card and may open its record, else its name alone. The writes are read again, since a read of the card
  gives their names only. No query for a card that lists none.
  """
  @spec as_read_by(map() | nil, map()) :: map() | nil
  def as_read_by(%{decision: %{"lets" => [_ | _]} = decision} = card, person) do
    writes =
      for {write, whole?} <- read_by(card, person), do: if(whole?, do: write, else: named(write))

    %{card | decision: %{decision | "lets" => writes}}
  end

  def as_read_by(card, _person), do: card

  @doc "The marks a yes of `person` to the card `wait` carries, by step: those of the writes they read whole."
  @spec let_by(map(), map() | nil) :: %{String.t() => String.t()}
  def let_by(%{decision: %{"lets" => [_ | _]}} = wait, %{id: _id} = person) do
    for {%{"step" => id, "handed" => mark}, true} <- read_by(wait, person),
        into: %{},
        do: {id, mark}
  end

  def let_by(_lists_nothing, _person), do: %{}

  # The card's writes as kept, each with whether the person reads it whole.
  defp read_by(%{id: id, site_id: site_id} = wait, person) do
    writes = kept(id, site_id)

    may =
      writes
      |> Enum.map(& &1["answered_by"])
      |> Enum.uniq()
      |> Map.new(&{&1, is_list(&1) and Audience.answers_as?(wait, &1, person)})

    for write <- writes,
        do: {write, may[write["answered_by"]] and opens?(write, site_id, person)}
  end

  defp kept(id, site_id) do
    Wait
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:decision])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %{decision: %{"lets" => [_ | _] = writes}}} -> writes
      _gone -> []
    end
  end

  # A write that makes something new, or one of an outside server's tool, changes no record of the site.
  defp opens?(%{"record" => "" <> id, "tool" => tool}, site_id, person) do
    with %{resource: resource} when not is_nil(resource) <- Tools.of(tool, site_id),
         {:ok, %{}} <- Ash.get(resource, id, actor: person, tenant: site_id, error?: false) do
      true
    else
      _not_theirs -> false
    end
  end

  defp opens?(_changes_none, _site_id, _person), do: true

  @doc """
  The cursor's state after the step of `piece` ended with `outcome`: a yes to its card is kept for the
  next visit of each step it carries the mark of. What an earlier answer of the same card let through
  is over.
  """
  @spec keep(Walk.state(), map(), String.t() | nil) :: Walk.state()
  def keep(state, %{step: %{"id" => from} = step, resume: resume}, outcome) do
    before = Map.get(state.data, "yes", %{})
    others = Map.reject(before, fn {_id, yes} -> yes["from"] == from end)

    kept =
      for {id, mark} <- carried(resume, Gate.approved?(step, outcome)), into: others do
        {id, %{"from" => from, "visit" => next_visit(state, id), "mark" => mark}}
      end

    if kept == before, do: state, else: %{state | data: Map.put(state.data, "yes", kept)}
  end

  defp carried(%{"answer" => "approved", "lets" => %{} = marks}, true), do: marks
  defp carried(_no_yes, _approved?), do: %{}

  @doc "The mark a yes before `step` let it run with at `visit`, or nil when no yes covers it."
  @spec mark(Walk.state(), map(), pos_integer()) :: String.t() | nil
  def mark(state, %{"id" => id} = step, visit) do
    case get_in(state.data, ["yes", id]) do
      %{"visit" => ^visit, "mark" => mark} -> if may_cover?(state, step), do: mark
      _none -> nil
    end
  end

  defp next_visit(state, id), do: (get_in(state.data, ["visits", id]) || 0) + 1
end
