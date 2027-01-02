# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.KnowledgeSearch do
  @moduledoc """
  Search Knowledge (`knowledge.search`, #241): searches the notes the run may read through the
  one door of search (`MishkaAutomation.Knowledge.search/3`), then goes on as `found` with its
  hits, or `nothing` when none came back. It needs no AI key: with no embedder it searches the
  words. With one it never waits for it: when a budget has no room or the provider is down, it
  answers by words alone and its output's `said` says why.

  It reads as the run's step (`MishkaAutomation.Knowledge.RunReaders`, `caller: :step`): the
  run's person with the run's project, workflow, run and step, so the step's own notes come
  first, and the search widens from the step out to `widest` (`"site"` unless set). It looks in
  the memories the workflow reads (`MishkaAutomation.Workflow.Definition.Knowledge`), narrowed to
  the step's own `memory_ids` when it names some (`MishkaAutomation.Knowledge.StepMemories`); the
  person's own rights hold over both. It never reads a personal note or a notebook, not even of
  the person who started the run: a run is shared work, read by its project's people (ADR 0037).
  What it read is kept with the run (`MishkaAutomation.KnowledgeRead`): the run page's
  "What it read", the note's "Used by runs".

  Each hit's `passage` is the note's best piece whole, not the few lines a page shows of it, since a
  later step answers from it (`MishkaAutomation.AI.StepType.Answer`) or sends it.

  A search a plugin refuses, or one whose plugin failed, fails the step with the sentence and is not
  tried again; one whose plugins are not ready at this moment may be (`MishkaAutomation.Knowledge.Search`).

  Its `query` may hold `{{path}}` placeholders, filled from the run
  (`MishkaAutomation.StepType.Helpers.written/2`). It changes nothing (`effect: :none`,
  `repeat: :harmless`) and runs in a memory run, where there is no run to keep its reads in.
  """

  use MishkaAutomation.StepType,
    key: "knowledge.search",
    label: "Search Knowledge",
    summary: "Searches the notes the run may read, its step's own first, and hands on the hits.",
    kind: :tool,
    effect: :none,
    repeat: :harmless,
    memory: true,
    family: "knowledge",
    outcomes: ["found", "nothing"],
    settings: MishkaAutomation.StepType.KnowledgeSearch.Settings

  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Knowledge.{RunReaders, Search, StepMemories}
  alias MishkaAutomation.StepType.Helpers

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "RAG, find, look up, documents, memory, vector"

  @widest %{
    "site" => :site,
    "project" => :project,
    "workflow" => :workflow,
    "run" => :run,
    "step" => :step
  }

  defmodule Settings do
    @moduledoc """
    What a Search Knowledge step asks: its `query` (`{{path}}` takes a value of the run), the
    widest scope it reads (`site`, `project`, `workflow`, `run` or `step`), how many hits it hands
    on, and the memories it narrows the workflow's to (none: every one the workflow reads).
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :query, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=500)"

      field :widest, String.t(),
        default: "site",
        derives:
          "sanitize(trim, downcase) validate(enum=String[site::project::workflow::run::step])"

      field :limit, integer(), default: 8, derives: "validate(integer, min_len=1, max_len=50)"

      field :memory_ids, list(String.t()),
        default: [],
        derives: "sanitize(uniq) validate(list, max_len=50, each=[uuid])"
    end
  end

  defmodule Output do
    @moduledoc "What a Search Knowledge step hands on: its hits, best first, and their text."
    use GuardedStruct

    guardedstruct do
      field :mode, String.t(),
        derives: "validate(enum=String[words::hybrid])",
        doc: "words (full text) or hybrid (words and meaning)."

      field :count, integer(), derives: "validate(integer)", doc: "How many hits came back."

      field :hits, list(),
        derives: "validate(list)",
        doc:
          "Each hit: title, passage (its best piece, whole), score, scope, note_id, from_outside (words of somebody outside the site are in it), also (the note_id and title of each other note that says the same) and cite (source, version, place, address)."

      field :text, String.t(),
        derives: "validate(string)",
        doc: "Each hit as a line, its title then its passage, for a later step to send or show."

      field :said, String.t(),
        derives: "validate(optional=[string])",
        doc:
          "Why it searched by words alone, or kept its first order (a budget with no room, or a provider that is down), and each plugin that failed and was left out. Empty otherwise."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Its hits and their text."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "Its Setup picks the memories from the ones the person may read (`MishkaAutomation.Builder.KnowledgeSetup`)."
  def setup_form, do: MishkaAutomation.Builder.KnowledgeSetup

  @impl MishkaAutomation.StepType
  @doc "Its Setup's keys: the question, how wide it reads and how many hits; the memories have their own picker."
  def setup_keys(_context) do
    Settings
    |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
    |> Enum.reject(&(&1[:name] == :memory_ids))
    |> Enum.map(&worded/1)
  end

  defp worded(key) do
    case key[:name] do
      :widest ->
        Keyword.put(key, :options, [
          {gettext("The whole site"), "site"},
          {gettext("Its project"), "project"},
          {gettext("This workflow"), "workflow"},
          {gettext("This run"), "run"},
          {gettext("This step"), "step"}
        ])

      _other ->
        key
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      query: gettext("What it searches for"),
      widest: gettext("Reads as wide as"),
      limit: gettext("Hits at most"),
      memory_ids: gettext("Memories it reads")
    }

  @impl MishkaAutomation.StepType
  @doc "A new step starts reading the whole site, eight hits at most."
  def seed, do: %{"widest" => "site", "limit" => 8}

  @impl MishkaAutomation.StepType
  @doc "An output like a real one with no hit, so the steps after it read its fields in the sandbox."
  def sample(_settings, _context),
    do: %{"mode" => "words", "count" => 0, "hits" => [], "text" => "", "said" => nil}

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl MishkaAutomation.StepType
  @doc "From outside when one of its hits is a note with such words (`from_outside`)."
  def words_of(_settings, answer),
    do: if(Words.from_outside?(answer), do: :outside, else: :passes)

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with {:ok, made} <- RunReaders.for_step(context),
         {:ok, found} <-
           settings.query
           |> Helpers.written(data)
           |> Search.outcome(made.reader,
             limit: settings.limit,
             passage: Search.whole_piece(),
             widest: Map.fetch!(@widest, settings.widest),
             memories: StepMemories.reads(settings.memory_ids, made.knowledge.reads)
           ) do
      hits = Enum.map(found.hits, &hit/1)

      {:ok,
       %{
         outcome: if(hits == [], do: "nothing", else: "found"),
         output: %{
           "mode" => to_string(found.mode),
           "count" => length(hits),
           "hits" => hits,
           "text" => Enum.map_join(hits, "\n\n", &"#{&1["title"]}: #{&1["passage"]}"),
           "said" => found.said
         }
       }}
    else
      {:refused, why, sentence} ->
        {:error, %{message: sentence, retryable: why == :not_ready}}

      {:error, sentence} ->
        {:error, %{message: sentence, retryable: false}}
    end
  end

  defp hit(hit),
    do: %{
      "title" => hit.title,
      "passage" => hit.cite.passage,
      "score" => hit.score,
      "scope" => to_string(hit.scope),
      "note_id" => hit.note_id,
      "from_outside" => hit.from_outside,
      "also" =>
        for(
          other <- Map.get(hit, :also, []),
          do: %{"note_id" => other.note_id, "title" => other.title}
        ),
      "cite" => %{
        "source" => hit.cite.source && to_string(hit.cite.source),
        "version" => hit.cite.version,
        "place" => hit.cite.piece,
        "address" => hit.cite.address,
        "date" => hit.cite[:dated_on] && Date.to_iso8601(hit.cite.dated_on)
      }
    }
end
