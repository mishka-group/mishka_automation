# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Enricher.CapturedNote do
  @moduledoc """
  The model's enricher (#312): a captured note gets its summary and its tags from the model of the
  site's job `fast_cheap` (or of `default` when that job has none), in one question
  (`MishkaAutomation.ask/1`). `MishkaAutomation.AI.Hooks.KnowledgeEnrichers` adds it after the
  core's, so Knowledge names no model and works the same without one.

  It asks for a captured note alone (`via: :capture` in the context): never for a linked record, a
  note written by hand or anything indexed again. The question is a private one
  (`MishkaAutomation.AI.Ask`): the note waits in its person's notebook, so no run keeps its words.
  What it costs counts in the site's budget and in the person's.

  ## What is sent

  The first 6,000 letters of the note's own words, between fences, as data. Nothing is sent when
  the text looks private (`private`, whatever the index's `hold:` lists), nor when the capture's
  job stopped after it asked once.

  ## What is kept

  The summary in the place of the first lines, on one line and at most 400 letters; at most 5
  tags, each in small letters, its words joined by dashes, 2 to 30 letters, digits and dashes, any
  other left out. A summary or tags that a person or a plugin gave stay. When there is no answer
  the first lines stay and `why` says the reason; when there is one, `asked` names the model that
  gave it and what it cost; with no model set nothing is said and nothing
  changes.

      config :mishka_automation, MishkaAutomation.AI.Enricher.CapturedNote, timeout: 30_000

  `timeout` is how long, in milliseconds, a capture waits for the answer.
  """
  use MishkaAutomation.Knowledge.Enricher,
    key: "ai.captured_note",
    label: "Summary and tags by the model",
    summary: "Asks the site's model for a captured note's summary and tags."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Ask
  alias MishkaAutomation.Knowledge.Enricher
  alias MishkaAutomation.Knowledge.Enricher.LeadSummary
  alias MishkaAutomation.Spend.Gate

  @job "fast_cheap"
  @timeout 30_000
  @most_sent 6_000
  @most_summary 400
  @most_tags 5
  @tag ~r/\A[\p{L}\p{N}][\p{L}\p{M}\p{N}-]{0,28}[\p{L}\p{M}\p{N}]\z/u

  @prompt """
  Write the summary and the tags of this note for the library it is kept in.

  <<<note
  {{input.text}}
  note>>>
  """

  @instructions """
  Say what the text itself says, in the language it is written in. Leave out menus, cookie notices and adverts. Add nothing the text does not say.

  summary: one or two sentences, at most 400 letters, that say what the note answers, so a person knows whether to open it. Plain text, no heading and no list, and nothing that is not in the text.
  tags: one to five, the most telling first. Each is one word, or words joined by dashes (free-label), in small letters, at most 30 letters, with no # sign.
  """

  @schema [
    %{name: "summary", help: "One or two sentences, at most 400 letters: what the note answers."},
    %{
      name: "tags",
      kind: "list",
      needed: false,
      help: "One to five, in small letters, words joined by dashes."
    }
  ]

  @impl true
  def enrich(facts, pieces, %{via: :capture} = context) do
    case {wanted(facts), Enricher.text(pieces)} do
      {[], _text} -> facts
      {_wanted, ""} -> facts
      {wanted, text} -> facts |> answer(text, context) |> put(facts, wanted)
    end
  end

  def enrich(facts, _pieces, _context), do: facts

  defp wanted(facts) do
    summary = if facts.summary in [nil, ""] or facts[:summary_by] == :first_lines, do: [:summary]
    tags = if facts.tags == [], do: [:tags]
    List.wrap(summary) ++ List.wrap(tags)
  end

  defp answer(%{private: [_shape | _more]}, _text, context), do: not_asked(:private, context)
  defp answer(_facts, _text, %{again: true} = context), do: not_asked(:again, context)

  defp answer(_facts, text, context) do
    MishkaAutomation.ask(%{
      site_id: context.site_id,
      actor: context[:actor],
      private: true,
      by_itself: context[:by_itself] == true,
      job: @job,
      name: gettext("The summary and tags of a note"),
      instructions: @instructions,
      prompt: @prompt,
      values: %{text: String.slice(text, 0, @most_sent)},
      schema: @schema,
      timeout_ms: Keyword.get(config(), :timeout, @timeout)
    })
  end

  # A site with no model has nothing to say about a question it could not ask.
  defp not_asked(why, %{site_id: site_id}) do
    case Ask.available?(site_id, @job) do
      true -> {:error, why}
      false -> {:error, :not_available}
    end
  end

  defp config, do: Application.get_env(:mishka_automation, __MODULE__, [])

  defp put({:ok, %{answer: %{"summary" => summary} = answer} = said}, facts, wanted)
       when is_binary(summary),
       do: wanted |> Enum.reduce(facts, &put_one(&1, &2, answer)) |> Map.put(:asked, asked(said))

  defp put({:error, :not_available}, facts, _wanted), do: facts
  defp put({:error, :timeout}, facts, _wanted), do: Map.put(facts, :why, :late)

  defp put({:error, why}, facts, _wanted) when why in [:private, :again],
    do: Map.put(facts, :why, why)

  defp put({:error, sentence}, facts, _wanted) when is_binary(sentence),
    do: Map.put(facts, :why, reason(sentence))

  defp put(_no_answer, facts, _wanted),
    do: Map.put(facts, :why, gettext("the model gave no answer"))

  # The model that answered, what it cost and when, as the capture's steps keep them for the note's page.
  defp asked(%{model: model, usage: usage}) do
    %{
      "model" => model,
      "cost" => usage["cost"] && to_string(usage["cost"]),
      "unpriced" => usage["unpriced_calls"] || 0,
      "at" => DateTime.to_iso8601(DateTime.utc_now())
    }
  end

  defp put_one(:summary, facts, %{"summary" => summary}),
    do: Map.merge(facts, %{summary: one_line(summary), summary_by: :model})

  defp put_one(:tags, facts, answer),
    do: Map.merge(facts, %{tags: tags(answer["tags"]), tags_by: :model})

  defp one_line(summary),
    do: summary |> String.replace(~r/\p{Cc}/u, " ") |> LeadSummary.lead(@most_summary)

  @doc """
  The tags of a model's answer that a note may keep: in small letters, words joined by dashes, once
  each, at most five.

      iex> MishkaAutomation.AI.Enricher.CapturedNote.tags(["Returns", " supplier ", "a", "Free label", "#shop", "returns"])
      ["returns", "supplier", "free-label"]
      iex> MishkaAutomation.AI.Enricher.CapturedNote.tags(nil)
      []
  """
  @spec tags([String.t()] | nil) :: [String.t()]
  def tags(tags) do
    tags
    |> List.wrap()
    |> Enum.map(&(&1 |> String.downcase() |> String.split() |> Enum.join("-")))
    |> Enum.filter(&Regex.match?(@tag, &1))
    |> Enum.uniq()
    |> Enum.take(@most_tags)
  end

  # A budget's refusal says "Held: the site's budget of the month is spent."; the step's sentence
  # names the outcome itself, so only the reason is kept.
  defp reason(sentence) do
    case Gate.refusal?(sentence) do
      true -> sentence |> String.split(": ", parts: 2) |> List.last()
      false -> sentence
    end
  end
end
