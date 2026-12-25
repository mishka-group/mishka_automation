# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Material do
  @moduledoc """
  What a judge may read of one answer (#333), out of what a try left
  (`MishkaAutomation.Evals.Trial.seen/4`) or what a run a person marked left:

    * `start`: what the work started with;
    * `read`: what its steps without a model handed on, the page it fetched among them;
    * `answer`: what its steps with a model answered, only the fields their author named
      (`MishkaAutomation.Evals.OfRun.wrote/1`): never which model, its usage or its reasoning.

  A step that would change something is left out: it holds the answer again. An outcome with no steps,
  another subject's, is the answer as it is.

  Each text is held to 30,000 bytes and all of them to 60,000, the answer first, so one long page never
  prices a judge out; what is cut ends with "[cut]".
  """

  alias MishkaAutomation.Evals.OfRun
  alias MishkaAutomation.Evals.Provide

  @text 30_000
  @all 60_000
  @cut " [cut]"

  @typedoc "The texts a judge reads, each with the step it came from."
  @type t :: %{
          start: String.t(),
          read: [{String.t(), String.t()}],
          answer: [{String.t(), String.t()}]
        }

  @doc "The most bytes of one material with what fences it, for what a judge may cost."
  @spec most() :: pos_integer()
  def most, do: @all + 1_000

  @doc "The material of the outcome `data` of work that started with `start`."
  @spec of(map(), term()) :: t()
  def of(%{"steps" => %{} = steps}, start) do
    types = Provide.step_types()

    {written, others} =
      steps
      |> Enum.reject(fn {_id, step} ->
        step["output"] in [nil, %{}] or step["changes"] == true
      end)
      |> Enum.sort()
      |> Enum.split_with(fn {_id, step} -> step["type"] in types end)

    held(
      said(start),
      for({id, step} <- others, do: {id, said(step["output"])}),
      for(
        {id, step} <- written,
        do: {id, step |> OfRun.wrote() |> Map.drop(["reasoning"]) |> said()}
      )
    )
  end

  def of(data, start), do: held(said(start), [], [{"answer", said(data)}])

  @doc """
  The material of the step `step_id` of a live run, whose `data` its checks read
  (`MishkaAutomation.Engine.StepChecks`): what the step made is the answer, and what every step before it
  handed on is what it read.
  """
  @spec of_step(map(), String.t()) :: t()
  def of_step(%{"steps" => steps} = data, step_id) do
    {own, before} = Map.pop(steps, step_id)

    held(
      said(data["input"]),
      for(
        {id, %{"output" => %{} = output} = step} when output != %{} <- Enum.sort(before),
        do: {id, step |> OfRun.wrote() |> said()}
      ),
      [{step_id, own |> OfRun.wrote() |> Map.drop(["reasoning"]) |> said()}]
    )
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

  defp held(start, read, answer) do
    {answer, left} = Enum.map_reduce(answer, @all, &within/2)
    {{"start", start}, left} = within({"start", start}, left)
    {read, _left} = Enum.map_reduce(read, left, &within/2)
    %{start: start, read: read, answer: answer}
  end

  defp within({id, text}, left) do
    most = min(@text, left)

    case byte_size(text) > most do
      true -> {{id, String.byte_slice(text, 0, most) <> @cut}, left - most}
      false -> {{id, text}, left - byte_size(text)}
    end
  end

  # One value is its own text; several are a line each, so a page reads as a page and not as JSON.
  defp said(value) when is_binary(value), do: value
  defp said(value) when value in [nil, %{}, []], do: ""

  defp said(%{} = values) when not is_struct(values) do
    values
    |> Enum.reject(fn {_name, value} -> value in [nil, "", [], %{}] end)
    |> Enum.sort()
    |> Enum.map_join("\n", fn {name, value} -> "#{name}: #{one(value)}" end)
  end

  defp said(value), do: one(value)

  defp one(value) when is_binary(value), do: value
  defp one(value), do: JSON.encode!(value)

  @doc """
  Whether `words` are in the material, however their spaces and lines fall.

      iex> material = MishkaAutomation.AI.Evals.Material.of(%{"text" => "It ships\\non Friday."}, nil)
      iex> for words <- ["ships on Friday", "ships on Monday", ""],
      ...>   do: MishkaAutomation.AI.Evals.Material.holds?(material, words)
      [true, false, false]
  """
  @spec holds?(t(), String.t() | nil) :: boolean()
  def holds?(material, words) do
    case plain(words || "") do
      "" ->
        false

      words ->
        [material.start | Enum.map(material.answer ++ material.read, &elem(&1, 1))]
        |> Enum.any?(&(&1 |> plain() |> String.contains?(words)))
    end
  end

  defp plain(text), do: text |> String.split() |> Enum.join(" ")
end
