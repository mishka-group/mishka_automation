# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.OfRun do
  @moduledoc """
  What a run is as an eval example (#331), read from its rows and kept nowhere: what it was started
  with, what each step answered in the shape a check reads
  (`t:MishkaAutomation.Evals.Trial.tried/0`), what the person said on its card, and all of it without
  private details (`MishkaAutomation.Evals.Clean`).

    * `read/1`: one candidate as its drawer shows it;
    * `many/1`: the outcomes of several, for what their answers have in common
      (`MishkaAutomation.Evals.Proposals`);
    * `example/2`: the fields of the example made of one, its outside pages kept, so its tries read what
      the run read and nothing outside is asked.

  A run a card's answer brought is read as it stood when the card opened: after "Ask for changes" the
  same step answers again, and what the person said is about the answer they saw.

  An example is held back when its source falls in the one in four that are (`held?/1`): the web page
  it starts with, or all it starts with when that names none. Two runs of one page are both held back
  or both not, and one whose reason became a lesson never is.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.EvalCandidate
  alias MishkaAutomation.Evals.{Clean, Provide, Trial}
  alias MishkaAutomation.People
  alias MishkaAutomation.Workflow.{Definition, Draft}

  @one_in 4
  # What an AI step says of its own call, beside its answer.
  @of_call ~w(card fell_back model usage)

  @typedoc "A run as its drawer shows it, without private details."
  @type t :: %{
          candidate: EvalCandidate.t(),
          input: map(),
          data: map(),
          said: String.t() | nil,
          answer: map() | nil,
          people: [String.t()],
          definition: Definition.t() | nil
        }

  @doc "What `candidate` shows, or the label of the cleaner that could not run. Its run's rows in three reads."
  @spec read(EvalCandidate.t()) :: {:ok, t()} | {:error, String.t()}
  def read(candidate) do
    %{run: run} = read = loaded([candidate])[candidate.id]
    context = context(run, candidate.site_id)
    answer = read.card && read.card.answer

    with {:ok, input} <- Clean.value(run.input || %{}, context),
         {:ok, data} <- Clean.value(data(read), context),
         {:ok, said} <- Clean.value(answer && answer["note"], context) do
      {:ok,
       %{
         candidate: Map.put(candidate, :run, run),
         input: %{"start" => input, "start_key" => run.start_key},
         data: data,
         said: said,
         answer: answer,
         people: context.people,
         definition: definition(run)
       }}
    end
  end

  @doc "What each of `candidates` answered, by its id, as it was: for the checks alone, never shown."
  @spec many([EvalCandidate.t()]) :: %{String.t() => map()}
  def many([]), do: %{}

  def many(candidates),
    do: candidates |> loaded() |> Map.new(fn {id, read} -> {id, data(read)} end)

  defp loaded([first | _others] = candidates) do
    ids = Enum.map(candidates, & &1.id)

    EvalCandidate
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.load(
      card: [:answer, :inserted_at],
      run: [
        :number,
        :step_runs,
        :started_by,
        version: [:definition],
        workflow: [:step_retries],
        waits: [:answered_by]
      ]
    )
    |> Ash.read!(tenant: first.site_id, authorize?: false)
    |> Map.new(&{&1.id, &1})
  end

  defp context(run, site_id) do
    seen =
      Enum.reject([run.started_by | Enum.map(run.waits, & &1.answered_by)], &is_nil/1)

    # A master has no site, so the run's own relationships find none of them.
    masters =
      [run.started_by_id | Enum.map(run.waits, & &1.answered_by_id)]
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Kernel.--(Enum.map(seen, & &1.id))
      |> People.masters()
      |> Map.values()

    people =
      (seen ++ masters)
      |> Enum.map(&to_string(&1.name))
      |> Enum.reject(&(&1 == ""))
      |> Enum.uniq()

    %{site_id: site_id, people: people}
  end

  defp data(%{run: run, card: card}) do
    steps =
      run.step_runs
      |> Enum.filter(&(is_nil(card) or DateTime.compare(&1.inserted_at, card.inserted_at) != :gt))
      |> Enum.sort_by(& &1.inserted_at, DateTime)

    Trial.seen(run, steps, written(run), Enum.find(steps, &(&1.state == :failed)))
  end

  defp written(%{definition: %{"steps" => steps}}), do: steps
  defp written(%{version: %{definition: %{"steps" => steps}}}), do: steps
  defp written(_run), do: []

  defp definition(run) do
    written = run.definition || (run.version && run.version.definition) || %{}

    case Draft.definition(Draft.of(written), run.site_id, step_retries: run.workflow.step_retries) do
      {:ok, definition} -> definition
      {:error, _errors} -> nil
    end
  end

  @doc """
  The fields of the example made of `read`, with `input`, what the person left of what it starts with:
  its name, what it starts with, what its outside steps read, and whether it is held back. The person's
  own words of `input` are cleaned once more.
  """
  @spec example(t(), map() | nil) :: {:ok, map()} | {:error, String.t()}
  def example(read, start) do
    context = %{site_id: read.candidate.site_id, people: read.people}

    with {:ok, start} <- Clean.value(start || read.input["start"], context) do
      input = %{"start" => start, "start_key" => read.input["start_key"], "given" => %{}}
      held? = not read.candidate.lesson and held?(start)

      {:ok, %{input: input, kept: kept(read, input), held: held?}}
    end
  end

  # What its outside steps read then, under the marks its tries look for (`Trial.marks/2`).
  defp kept(%{definition: nil}, _input), do: %{}

  defp kept(read, input) do
    marks = read.definition |> Trial.reads(read.candidate.site_id) |> Trial.marks(input)
    at = DateTime.to_iso8601(read.candidate.run.finished_at || DateTime.utc_now())

    for {id, mark} <- marks,
        not Trial.told?(mark),
        %{"outcome" => outcome, "output" => output} when is_binary(outcome) <- [
          read.data["steps"][id]
        ],
        into: %{},
        do: {id, %{"mark" => mark, "outcome" => outcome, "output" => output, "at" => at}}
  end

  @doc """
  Whether an example that starts with `start` is held back: one source in four, always the same ones.

      iex> page = "https://example.com/release-notes"
      iex> MishkaAutomation.Evals.OfRun.held?(%{"url" => page}) ==
      ...>   MishkaAutomation.Evals.OfRun.held?(%{"url" => page <> "?from=mail", "tone" => "short"})
      true
  """
  @spec held?(map()) :: boolean()
  def held?(start), do: start |> source() |> :erlang.phash2(@one_in) == 0

  defp source(start) do
    start
    |> Enum.sort()
    |> Enum.find_value(start, fn {_name, value} -> page(value) end)
  end

  defp page(value) when is_binary(value) do
    case URI.new(String.trim(value)) do
      {:ok, %{scheme: scheme, host: host, path: path}}
      when scheme in ["http", "https"] and is_binary(host) ->
        {String.downcase(host), String.trim_trailing(path || "", "/")}

      _text ->
        nil
    end
  end

  defp page(_other), do: nil

  @doc """
  What the model of `step` answered: the fields its author named, else all but what the step says of
  its call; an empty one is left out.

      iex> MishkaAutomation.Evals.OfRun.wrote(%{"output" => %{"title" => "Mugs", "model" => "small", "why" => nil}})
      %{"title" => "Mugs"}
  """
  @spec wrote(map()) :: map()
  def wrote(%{"output" => output} = step) do
    case step["shape"] do
      [_field | _more] = shape -> Map.take(output, Enum.map(shape, & &1["name"]))
      _none -> Map.drop(output, @of_call)
    end
    |> Map.reject(fn {_field, value} -> value in [nil, "", []] end)
  end

  @doc "The ids of the models that answered the steps of `data`, each once."
  @spec writers(map()) :: [String.t()]
  def writers(%{"steps" => steps}) do
    for {_id, %{"output" => %{"model" => model}}} <- steps,
        id <- List.wrap(model),
        is_binary(id),
        uniq: true,
        do: id
  end

  @doc "The steps of `data` a model answered, in the order they are written: `{id, step}`."
  @spec answered(map(), Definition.t() | nil) :: [{String.t(), map()}]
  def answered(data, definition) do
    types = Provide.step_types()

    order =
      if(definition, do: Enum.map(Definition.dump(definition)["steps"], & &1["id"]), else: [])

    (data["steps"] || %{})
    |> Enum.filter(fn {_id, step} -> step["type"] in types end)
    |> Enum.sort_by(fn {id, _step} -> {Enum.find_index(order, &(&1 == id)) || 0, id} end)
  end
end
