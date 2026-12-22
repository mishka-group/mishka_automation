# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Answer do
  @moduledoc """
  A written answer from the hits of a search (#313), with no model in it: what the hits are as
  numbered sources, the shape a model is asked for, and what of its answer may be shown.

    * `sources/1` numbers the hits of a search from 1, each with its title, its passage and where
      a person opens it. It reads nothing: what a reader may not see is not in their hits
      (`MishkaAutomation.Knowledge.Search`), so it is in no answer either.
    * `schema/0` is the JSON schema of the answer: whether the sources answer the question, and
      its sentences, each with the numbers of the sources that say it.
    * `checked/2` keeps only what names a source that exists: a number that is not one is taken
      out, and so is a sentence left with none. Nothing left is no answer. It does not judge
      whether a source says what its sentence says; a person opens the source to see.
    * `text/1` and `with_sources/1` write the answer out, its numbers as `[1]`.

  The step "Answer from notes" (`ai.answer`) asks the model.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Shapes
  alias MishkaAutomationWeb.Routes

  @typedoc "One hit as a source of an answer, plain data."
  @type source :: %{String.t() => term()}

  @typedoc "What of a model's answer may be shown, as plain data."
  @type checked :: %{String.t() => term()}

  guardedstruct do
    field :answered, boolean(), enforce: true, derives: "validate(boolean)"

    sub_field :sentences, list(struct()), structs: true, default: [] do
      field :text, String.t(), enforce: true, derives: "validate(string)"
      field :sources, list(integer()), enforce: true, derives: "validate(list, each=[integer])"
    end
  end

  @doc """
  The `hits` a search step handed on (or `MishkaAutomation.Knowledge.ask/3`'s sources) as numbered
  sources, from 1 in their order: `n`, `title`, `passage`, `note_id`, `version`, `address` (where
  a person opens it: the note's page, else the linked record's own address) and `from` (the
  address the text was taken from, if any). A hit with no text is left out.

      iex> hits = [%{"title" => "Refunds", "passage" => "Within 30 days.", "note_id" => "7", "cite" => %{"version" => 2}}]
      iex> MishkaAutomation.Knowledge.Answer.sources(hits)
      [%{"n" => 1, "title" => "Refunds", "passage" => "Within 30 days.", "note_id" => "7", "version" => 2,
         "address" => "/admin/dashboard/automation/knowledge/notes/7", "from" => nil}]
  """
  @spec sources([map()]) :: [source()]
  def sources(hits) when is_list(hits) do
    hits
    |> Shapes.to_data()
    |> Enum.filter(&told?/1)
    |> Enum.with_index(1)
    |> Enum.map(&source/1)
  end

  defp told?(%{"passage" => passage}) when is_binary(passage), do: String.trim(passage) != ""
  defp told?(_hit), do: false

  defp source({hit, n}) do
    cite = hit["cite"] || %{}
    note_id = hit["note_id"] || cite["note_id"]

    %{
      "n" => n,
      "title" => hit["title"],
      "passage" => hit["passage"],
      "note_id" => note_id,
      "version" => cite["version"],
      "address" => if(note_id, do: Routes.knowledge_note_path(note_id), else: cite["address"]),
      "from" => cite["address"]
    }
  end

  @doc "The JSON schema of the answer a model is asked for (`checked/2` reads it)."
  @spec schema() :: map()
  def schema,
    do: %{
      "type" => "object",
      "properties" => %{
        "answered" => %{"type" => "boolean"},
        "sentences" => %{
          "type" => "array",
          "items" => %{
            "type" => "object",
            "properties" => %{
              "text" => %{"type" => "string"},
              "sources" => %{"type" => "array", "items" => %{"type" => "integer"}}
            },
            "required" => ["text", "sources"],
            "additionalProperties" => false
          }
        }
      },
      "required" => ["answered", "sentences"],
      "additionalProperties" => false
    }

  @doc """
  What of `object`, a model's answer, may be shown over `sources` (`sources/1`):

    * `{:ok, answer}`: its `sentences`, each with at least one number that is a source's; the
      sources they name (`cited`); and `removed`, how many things were taken out: each number that
      is no source, and each sentence that named none at all. A number the model wrote inside a
      sentence is taken out of the text too: the numbers are written by `text/1` alone;
    * `{:none, removed}`: the model said the sources do not answer, or nothing was left;
    * `{:error, sentences}`: the answer has another shape; the sentences say what was wrong.
  """
  @spec checked(term(), [source()]) ::
          {:ok, checked()} | {:none, non_neg_integer()} | {:error, [String.t()]}
  def checked(%{} = object, sources) do
    case builder(object) do
      {:ok, %{answered: true, sentences: sentences}} -> kept(sentences || [], sources)
      {:ok, _not_answered} -> {:none, 0}
      {:error, errors} -> {:error, wrong(errors)}
    end
  end

  def checked(_object, _sources), do: {:error, [gettext("The answer must be an object.")]}

  defp kept(sentences, sources) do
    known = MapSet.new(sources, & &1["n"])
    read = Enum.map(sentences, &sentence(&1, known))

    kept =
      for {%{"sources" => [_n | _more], "text" => text} = kept, _out} <- read,
          text != "",
          do: kept

    removed = Enum.sum_by(read, &elem(&1, 1))
    named = kept |> Enum.flat_map(& &1["sources"]) |> MapSet.new()

    case kept do
      [] ->
        {:none, removed}

      kept ->
        cited = for source <- sources, source["n"] in named, do: Map.delete(source, "passage")
        {:ok, %{"sentences" => kept, "cited" => cited, "removed" => removed}}
    end
  end

  # A sentence with the numbers that are sources, and how much was taken out of it.
  defp sentence(%{text: text, sources: numbers}, known) do
    numbers = Enum.uniq(numbers)
    {real, invented} = Enum.split_with(numbers, &(&1 in known))
    out = if numbers == [], do: 1, else: length(invented)
    {%{"text" => unnumbered(text), "sources" => Enum.sort(real)}, out}
  end

  defp unnumbered(text) do
    ~r/\s*[\[【]\s*\p{Nd}+(?:\s*[,،;–-]\s*\p{Nd}+)*\s*[\]】]/u
    |> Regex.replace(text, "")
    |> String.trim()
  end

  defp wrong(errors) do
    for error <- List.wrap(errors),
        do: "#{Map.get(error, :field)}: #{error |> Map.get(:message) |> said()}"
  end

  defp said(message) when is_binary(message), do: message
  defp said(message), do: inspect(message)

  @doc """
  The answer's `sentences` as one text, the numbers of each before its closing mark.

      iex> MishkaAutomation.Knowledge.Answer.text([%{"text" => "You have 30 days.", "sources" => [1, 3]}, %{"text" => "Sale mugs are exchanged", "sources" => [2]}])
      "You have 30 days [1][3]. Sale mugs are exchanged [2]"
  """
  @spec text([map()]) :: String.t()
  def text(sentences), do: Enum.map_join(sentences, " ", &numbered/1)

  defp numbered(%{"text" => text, "sources" => numbers}) do
    [words, ending] = Regex.run(~r/\A(.*?)([.!?。！？؟…]*)\z/su, text, capture: :all_but_first)
    words <> " " <> Enum.map_join(numbers, &"[#{&1}]") <> ending
  end

  @doc """
  The answer with a line under it for each source it names: its number, its title, its version, and
  the address its text was taken from when it has one. The page of a note is not in it: the text is
  for whoever a later step sends it to, and that page is for the site's own people.
  """
  @spec with_sources(checked()) :: String.t()
  def with_sources(%{"sentences" => sentences, "cited" => cited}) do
    [text(sentences), "" | Enum.map(cited, &source_line/1)] |> Enum.join("\n")
  end

  defp source_line(source) do
    [named(source), source["from"]]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(", ")
    |> then(&"[#{source["n"]}] #{&1}")
  end

  @doc "A source by its title and version, as a person reads it: \"Refund rules, version 2\"."
  @spec named(source()) :: String.t()
  def named(%{"title" => title, "version" => version}) do
    title = if title in [nil, ""], do: gettext("A note with no title"), else: title

    case version do
      nil -> title
      version -> title <> ", " <> plain("default", gettext_noop("version {$n}"), n: version)
    end
  end
end
