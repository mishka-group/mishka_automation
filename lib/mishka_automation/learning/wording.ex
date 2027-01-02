# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.Wording do
  @moduledoc """
  A model works a lesson into the instructions of the step it came from (#339), for "Make it part of the
  prompt" (`MishkaAutomation.Learning.Rewrite`). It is a proposal: the person sees what it changed, may
  change it too, and saves it into the draft or not.

  The model of the job `writing` reads the instructions, the prompt and the lesson, in a private question
  (`MishkaAutomation.ask/1`), and none of the examples that will judge what it writes. Its text is still searched
  for a piece of one, for what repeats an example passes it for the wrong reason. A held-back example is
  never named.

  A text that is much longer than the instructions with the lesson under them is not offered, for a prompt that
  grows with every lesson is read less well.

      config :mishka_automation, MishkaAutomation.Learning.Wording, longer: 25, timeout: 60_000

  `longer` is by how much it may be longer, in percent.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Ask, EvalCase}
  alias MishkaAutomation.Learning.{Prompts, Rewrite}
  alias MishkaAutomation.Spend.AnsweredBy

  @job "writing"
  @usual [longer: 25, timeout: 60_000]
  # So many words in a row are a copy, not a coincidence.
  @in_a_row 8
  @most_examples 500

  @prompt """
  A step of a workflow sends a model these instructions, then this prompt. People agreed on a lesson for it. Write the instructions again so that they say it.

  <<<instructions
  {{input.instructions}}
  instructions>>>

  <<<prompt
  {{input.prompt}}
  prompt>>>

  <<<lesson
  {{input.lesson}}
  lesson>>>
  """

  @schema [%{name: "instructions", help: "The whole instructions, as plain text."}]

  @typedoc "An offer with the model's words in it: what they change, and the sentence of what they repeat."
  @type worded :: %{
          offer: Rewrite.offer(),
          lines: [{:ins | :del, String.t()}],
          repeats: String.t() | nil,
          wrote: %{by: map(), cost: Decimal.t() | nil, at: DateTime.t()}
        }

  @doc "Whether the site has a model to ask. Two queries."
  @spec available?(String.t()) :: boolean()
  def available?(site_id), do: Ask.available?(site_id, @job)

  @doc """
  The instructions of the step the active lesson `id` came from with the lesson worked in by a model, or the
  sentence of why there are none. It waits for the model, so a page asks in `start_async/3`.
  """
  @spec propose(String.t(), map()) :: {:ok, worded()} | {:error, String.t()}
  def propose(id, actor) do
    with {:ok, offer} <- Rewrite.offer(id, actor),
         {:ok, text, wrote} <- asked(offer, actor),
         :ok <- short_enough(text, offer),
         {:ok, lines} <- changed(offer.before, text) do
      {:ok,
       %{
         offer: %{offer | instructions: text},
         lines: lines,
         repeats: repeats(text, offer, actor.site_id),
         wrote: wrote
       }}
    else
      :none -> {:error, gettext("Its workflow is gone, or it is not one you may change.")}
      {:error, sentence} -> {:error, sentence}
    end
  end

  defp asked(offer, actor) do
    %{
      site_id: actor.site_id,
      actor: actor,
      private: true,
      job: @job,
      name: gettext("A lesson as part of a prompt"),
      instructions: standing(offer),
      prompt: @prompt,
      values: %{instructions: offer.before, prompt: offer.prompt, lesson: offer.lesson},
      schema: @schema,
      max_tokens: 4096,
      timeout_ms: config(:timeout)
    }
    |> MishkaAutomation.ask()
    |> case do
      {:ok, %{answer: %{"instructions" => text}} = answer} when is_binary(text) ->
        {:ok, String.trim(text), AnsweredBy.asked(answer)}

      {:error, :timeout} ->
        {:error, gettext("The model took too long. Try again.")}

      {:error, sentence} when is_binary(sentence) ->
        {:error, sentence}

      _none ->
        {:error, gettext("The model gave no answer. Write it yourself, or try again.")}
    end
  end

  defp standing(offer) do
    """
    Keep every rule the instructions have, in their language and their order. Say the lesson once, where it fits best, and shorten what it replaces. Add nothing that neither the instructions nor the lesson says. The prompt is sent after the instructions as it stands: do not repeat it and do not answer it. With no instructions yet, the lesson alone is enough. Plain text, at most #{most(offer)} letters.
    """
  end

  defp short_enough("", _offer),
    do: {:error, gettext("The model gave no answer. Write it yourself, or try again.")}

  defp short_enough(text, offer) do
    case String.length(text) <= most(offer) do
      true ->
        :ok

      false ->
        {:error,
         gettext(
           "What the model wrote is much longer than the instructions, so it is not offered. Write it yourself, or try again."
         )}
    end
  end

  defp changed(before, text) do
    case Prompts.lines(before, text) do
      [] ->
        {:error, gettext("The model found nothing to change. Write it yourself, or try again.")}

      lines ->
        {:ok, lines}
    end
  end

  defp most(%{instructions: with_lesson}) do
    with_lesson
    |> String.length()
    |> then(&div(&1 * (100 + config(:longer)) + 99, 100))
    |> min(Rewrite.most())
  end

  ## What repeats an example

  @doc """
  The sentence that says which example of the workflow of `offer` the text repeats: eight words in a row that
  the step did not say before. Nil when it repeats none. One read.
  """
  @spec repeats(String.t(), Rewrite.offer(), String.t()) :: String.t() | nil
  def repeats(text, offer, site_id) do
    said = in_a_row([offer.before, offer.prompt, offer.lesson])
    new = [text] |> in_a_row() |> MapSet.difference(said)

    case Enum.find(examples(new, offer, site_id), &copied?(&1, new)) do
      nil ->
        nil

      %{held: true} ->
        gettext("It repeats the text of a held-back example. Say it another way.")

      %{name: name} ->
        gettext("It repeats the text of \"{$name}\". Say it another way.", name: name)
    end
  end

  defp examples(new, offer, site_id) do
    case MapSet.size(new) do
      0 ->
        []

      _some ->
        EvalCase
        |> Ash.Query.filter(suite.workflow_id == ^offer.workflow_id)
        |> Ash.Query.select([:id, :name, :input, :held])
        |> Ash.Query.sort(inserted_at: :desc)
        |> Ash.Query.limit(@most_examples)
        |> Ash.read!(tenant: site_id, authorize?: false)
    end
  end

  defp copied?(%{input: input}, new),
    do: not (input |> texts() |> in_a_row() |> MapSet.disjoint?(new))

  defp texts(%{} = map), do: map |> Map.values() |> texts()
  defp texts(list) when is_list(list), do: Enum.flat_map(list, &texts/1)
  defp texts(text) when is_binary(text), do: [text]
  defp texts(_other), do: []

  defp in_a_row(texts) do
    for text <- texts,
        words = text |> String.downcase() |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true),
        row <- Enum.chunk_every(words, @in_a_row, 1, :discard),
        into: MapSet.new(),
        do: row
  end

  defp config(key),
    do:
      @usual
      |> Keyword.merge(Application.get_env(:mishka_automation, __MODULE__, []))
      |> Keyword.fetch!(key)
end
