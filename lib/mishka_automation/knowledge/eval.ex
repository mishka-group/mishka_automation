# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval do
  @moduledoc """
  Knowledge's eval suite (#242, `docs/knowledge.md`, "Accuracy"): a set of questions, each with
  the notes or records that must come back, that says how often search finds the right one. It
  needs no AI key: with no embedder its questions are searched by words; with one, each is
  searched by words and by words and meaning, and the run keeps both, so a person sees what
  meaning adds.

  The rows are the Evals boards' (#43, #69): the site's `MishkaAutomation.EvalSuite` of the part
  `knowledge` (made the first time it is asked for, `suite/1`), its `MishkaAutomation.EvalCase`s,
  and one `MishkaAutomation.EvalRun` a run with one `MishkaAutomation.EvalResult` a case.

  ## A run

  The `:run` job of the suite (queue `knowledge_eval`, this module is its change) reads as the
  suite's reader, a person (`MishkaAutomation.Knowledge.Reader`, `caller: :eval`, `personal:
  false`), so a case is found only where that person may find it, and never in a personal note:
  everyone who reads the suite reads its results (ADR 0037). It searches through the same door
  every search takes (`MishkaAutomation.Knowledge.search/3`, `log: false`, so no search is
  counted as a person's):

    1. the cases plugins ship on `"knowledge:eval:cases"` are kept in step (`ship/2`);
    2. each case's question is searched in its memory (or the memories of its linked `source`, or
       every memory the reader reads), its first ten hits read;
    3. a case passes when an expected one is among its first `within` (3); its `rank` is the
       place of the best expected hit; a case that passed in the run before and does not now
       got worse;
    4. the run keeps, for the suite and for each memory: the cases, the passing ones, the ones
       that got worse, recall at 3 and at 10 and the mean reciprocal rank (`numbers/1`), in
       a hybrid run the same numbers of the words arm alone, and on a site that picked a
       reranker (`MishkaAutomation.Knowledge.Reranker`) the same numbers without it
       (`unranked`), so a person sees what the reranker adds;
    5. it passed when its passing cases reach the suite's bar.

  A hybrid run reads the live space, or the space that builds beside it when the run was asked
  for it (`gate/1`). A run is one search a case (two when hybrid, one more with a reranker) and four writes: the run begun,
  its results in one insert, the run finished, the suite's own update.

  ## When it runs

  On Run it now (`MishkaAutomation.EvalSuite :ask`); after the memories gained the suite's
  `after_notes` notes (`noted/1`, called by the index job once a note's new pieces are kept);
  before a new embedding space goes live, on that space (`gate/1`: the swap waits for a passing
  run when the suite stops a space on a failure, and a failing run holds it); after a new model
  went live with no run on it; when the search settings changed since the last run
  (`settings_key/0`, checked as a node starts); and each night. An asked run starts after
  `debounce_seconds`, so a burst of notes is one run, and one runs at a time: one asked while
  another runs starts after it.

  ## Plugins

  `"knowledge:eval:cases"` is handed `%{site_id:, suite: %{id:, part:, name:}, cases: []}`; a
  plugin adds its cases, each a map of `name`, `question`, `expect` (a list of maps, each of
  `note_id`, `record_id`, `item_id`, `title`, `address` or `slug`), and optionally `source` (a
  linked source's key, whose memories it asks), `memory_id`, `within` and `held`. A plugin's case
  is kept by its name: a person may hold it back, never change or remove it; one a plugin no
  longer ships is removed. A case that does not build, or whose name a case written by hand
  holds, is dropped and told on `[:mishka_cms, :automation_knowledge, :plugin, :dropped]`
  (`what: :eval_case`).

  ## Telemetry

    * span `[:mishka_cms, :automation_knowledge, :eval]`: start metadata `site_id`, `suite_id`,
      `why`; stop measurements `cases`, `passing`, `recall` (at 3) and `mrr`, and metadata
      `mode` and `outcome` (`:passed`, `:below`, `:failed`). Never a question.

  ## Settings

      config :mishka_automation, MishkaAutomation.Knowledge.Eval, debounce_seconds: 30
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{
    EvalCase,
    EvalResult,
    EvalRun,
    EvalSuite,
    Events,
    KnowledgeMemory,
    KnowledgeSpace,
    Plugins
  }

  alias MishkaAutomation.Knowledge.{Embedding, Index, Parser, Reader, Reranker, Spaces}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaInstaller.Event.Hook

  @span [:mishka_cms, :automation_knowledge, :eval]
  @limit 10
  @matched ~w(note_id record_id item_id title address slug)

  @doc "The span of one run of a suite."
  @spec span_event() :: [atom()]
  def span_event, do: @span

  @doc "Where a plugin ships its cases: `\"knowledge:eval:cases\"`."
  @spec cases_event() :: String.t()
  def cases_event, do: Events.knowledge_eval_cases()

  @doc "The settings in force (see the moduledoc)."
  @spec settings() :: %{debounce_seconds: non_neg_integer()}
  def settings do
    env = Application.get_env(:mishka_automation, __MODULE__, [])
    %{debounce_seconds: Keyword.get(env, :debounce_seconds, 30)}
  end

  @doc """
  The key of the search settings in force: the chunker and its sizes
  (`MishkaAutomation.Knowledge.Index.settings/0`) and the retrievers installed. A suite whose
  last run read with another key runs again.
  """
  @spec settings_key() :: String.t()
  def settings_key do
    index = Index.settings()

    [
      index.chunker,
      Map.from_struct(index.sizes),
      Enum.map(Plugins.all(:knowledge_retrievers), &Plugins.key/1)
    ]
    |> :erlang.term_to_binary()
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
    |> binary_part(0, 32)
  end

  ## The suite and its asks

  @doc """
  The Knowledge suite of `site_id`, made the first time it is asked for, with its first settings:
  its name, what it proves, and that a failure keeps a new embedding space from going live.
  """
  @spec suite(String.t()) :: {:ok, EvalSuite.t()} | {:error, term()}
  def suite(site_id) do
    EvalSuite
    |> Ash.Changeset.for_create(
      :provide,
      %{
        part: :knowledge,
        name: gettext("Knowledge search"),
        proves:
          gettext("Search finds the right note for a question, within the first three hits."),
        stops: :space
      },
      tenant: site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  @doc """
  The Knowledge suite of `site_id` as `actor` reads it (`MishkaAutomation.EvalSuite :of_part`),
  with its reader, its cases' count, the run that runs now and its newest finished run (and who
  asked it), or nil when the site has none yet or `actor` may not read it. One read of the suite
  and one of each of those.
  """
  @spec read_suite(map(), String.t()) :: EvalSuite.t() | nil
  def read_suite(actor, site_id) do
    EvalSuite
    |> Ash.Query.for_read(:of_part, %{part: :knowledge}, actor: actor, tenant: site_id)
    |> Ash.read_one()
    |> case do
      {:ok, suite} -> suite
      {:error, _error} -> nil
    end
  end

  @doc """
  The newest finished run of `site_id`'s Knowledge suite as `actor` reads it: what Knowledge's
  "Evals: n of m pass" button says. `{:ok, nil}` before it ran, or when `actor` may not read it.
  One read.
  """
  @spec last_run(map(), String.t() | nil) :: {:ok, EvalRun.t() | nil}
  def last_run(_actor, nil), do: {:ok, nil}

  def last_run(actor, site_id) do
    EvalRun
    |> Ash.Query.filter(state == :done and suite.part == :knowledge and suite.kind == :part)
    |> Ash.Query.sort(finished_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:id, :cases, :passing, :passed, :bar, :finished_at])
    |> Ash.read_one(actor: actor, tenant: site_id)
    |> case do
      {:ok, run} -> {:ok, run}
      {:error, _error} -> {:ok, nil}
    end
  end

  @doc """
  Counts one note `site_id`'s memories gained (`MishkaAutomation.EvalSuite :noted`), and queues
  the suite's run `debounce_seconds` later once they reach its `after_notes`. One update, and
  nothing on a site with no suite.
  """
  @spec noted(String.t()) :: :ok
  def noted(site_id), do: asked(site_id, :noted, %{})

  @doc """
  Asks a run of `site_id`'s Knowledge suite for `why` (`:notes`, `:space`, `:model`,
  `:settings`, `:night`), on the embedding space `space_id` when given, and queues it
  `debounce_seconds` later. A run already asked keeps its reason. Nothing on a site with no suite.
  """
  @spec ask(String.t(), atom(), String.t() | nil) :: :ok
  def ask(site_id, why, space_id \\ nil),
    do: asked(site_id, :asked, %{why: why, space_id: space_id})

  defp asked(site_id, action, input) do
    %Ash.BulkResult{records: records} =
      EvalSuite
      |> Ash.Query.filter(part == :knowledge and kind == :part)
      |> Ash.bulk_update(action, input,
        tenant: site_id,
        authorize?: false,
        strategy: :atomic,
        notify?: true,
        return_records?: true,
        return_errors?: true
      )

    for %{asked_at: %DateTime{}} = suite <- records || [], do: queue(suite)
    :ok
  end

  @doc """
  Queues the `:run` of `suite` `debounce_seconds` from now; a run already queued keeps its turn.
  """
  @spec queue(EvalSuite.t()) :: :ok
  def queue(suite) do
    AshOban.run_trigger(suite, :run,
      tenant: suite.site_id,
      schedule_in: settings().debounce_seconds
    )

    :ok
  end

  @doc """
  Asks a run of every suite of every site for `why`: `:night` asks the suites that run on every
  change and each night; `:settings` asks those that run by themselves and whose last run read
  with other search settings (`settings_key/0`). One update; their job's scheduler starts them.
  """
  @spec ask_all(:night | :settings) :: :ok
  def ask_all(why) do
    EvalSuite
    |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
    |> all_of(why)
    |> Ash.bulk_update(:asked, %{why: why},
      authorize?: false,
      strategy: [:atomic, :stream],
      return_errors?: true,
      notify?: true
    )

    :ok
  end

  defp all_of(query, :night), do: Ash.Query.filter(query, runs_on == :always)

  defp all_of(query, :settings) do
    key = settings_key()

    Ash.Query.filter(
      query,
      runs_on != :hand and not is_nil(settings_key) and settings_key != ^key
    )
  end

  @doc """
  Whether `space`, a whole space that builds beside the live one, may go live as far as the
  site's Knowledge suite says: `:go` when the suite does not stop a space on a failure, has no
  case, or passed a run on this space; else `{:held, sentence}`, and a run on the space is
  asked when none passed (so the swap waits for it, and a failing space is tried again at the
  next sweep). Two reads.
  """
  @spec gate(KnowledgeSpace.t()) :: :go | {:held, String.t()}
  def gate(%KnowledgeSpace{} = space) do
    with %EvalSuite{stops: :space, cases_count: count} = suite when count > 0 <-
           system_suite(space.site_id),
         nil <- passed_on(suite, space) do
      ask(space.site_id, :space, space.id)

      {:held, gettext("It waits for its eval suite to run on it.")}
    else
      _go -> :go
    end
  end

  defp system_suite(site_id) do
    EvalSuite
    |> Ash.Query.filter(part == :knowledge and kind == :part)
    |> Ash.Query.load(:cases_count)
    |> Ash.read_one!(tenant: site_id, authorize?: false)
  end

  defp passed_on(suite, space) do
    EvalRun
    |> Ash.Query.filter(
      suite_id == ^suite.id and space_id == ^space.id and state == :done and passed
    )
    |> Ash.Query.select([:id])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(tenant: space.site_id, authorize?: false)
  end

  @doc """
  After `space` went live with no gate in front of it (a suite that stops nothing, or no suite):
  asks a run on the new model unless one ran on it.
  """
  @spec went_live(KnowledgeSpace.t()) :: :ok
  def went_live(space) do
    with %EvalSuite{cases_count: count} = suite when count > 0 <- system_suite(space.site_id),
         nil <- passed_on(suite, space) do
      ask(space.site_id, :model)
    else
      _ran -> :ok
    end
  end

  ## The numbers

  @doc """
  The share of `expected` ranks (each a hit's place from 1, or nil when it did not come back)
  that are within the first `k`.

      iex> MishkaAutomation.Knowledge.Eval.recall([1, 5, nil], 3)
      0.3333
      iex> MishkaAutomation.Knowledge.Eval.recall([], 3)
      0.0
  """
  @spec recall([pos_integer() | nil], pos_integer()) :: float()
  def recall([], _k), do: 0.0

  def recall(ranks, k),
    do: Float.round(Enum.count(ranks, &(is_integer(&1) and &1 <= k)) / length(ranks), 4)

  @doc """
  The reciprocal rank of the best of `ranks`: 1 for a first hit, 0.5 for a second, 0 when none
  came back.

      iex> MishkaAutomation.Knowledge.Eval.reciprocal_rank([4, 2, nil])
      0.5
      iex> MishkaAutomation.Knowledge.Eval.reciprocal_rank([nil])
      0.0
  """
  @spec reciprocal_rank([pos_integer() | nil]) :: float()
  def reciprocal_rank(ranks) do
    case best(ranks) do
      nil -> 0.0
      rank -> 1 / rank
    end
  end

  @doc "The best of `ranks`, or nil when none came back."
  @spec best([pos_integer() | nil]) :: pos_integer() | nil
  def best(ranks), do: ranks |> Enum.filter(&is_integer/1) |> Enum.min(fn -> nil end)

  @doc """
  The numbers of `cases`, each `%{ranks: [rank | nil], within: k}` with `passed` and, when it
  passed in the run before and does not now, `worse: true`: how many, how many pass and got
  worse, the mean of their recall at 3 and at 10, and the mean reciprocal rank.

      iex> MishkaAutomation.Knowledge.Eval.numbers([
      ...>   %{ranks: [1], passed: true, worse: false},
      ...>   %{ranks: [5], passed: false, worse: true}
      ...> ])
      %{cases: 2, passing: 1, worse: 1, recall_3: 0.5, recall_10: 1.0, mrr: 0.6}
  """
  @spec numbers([map()]) :: map()
  def numbers([]), do: %{cases: 0, passing: 0, worse: 0, recall_3: 0.0, recall_10: 0.0, mrr: 0.0}

  def numbers(cases) do
    n = length(cases)

    %{
      cases: n,
      passing: Enum.count(cases, & &1.passed),
      worse: Enum.count(cases, &Map.get(&1, :worse, false)),
      recall_3: mean(cases, &recall(&1.ranks, 3)),
      recall_10: mean(cases, &recall(&1.ranks, 10)),
      mrr: mean(cases, &reciprocal_rank(&1.ranks))
    }
  end

  defp mean(cases, fun), do: Float.round(Enum.sum_by(cases, fun) / length(cases), 4)

  @doc """
  The place (from 1) of each of `expect` among `hits`, or nil for one that did not come back. A
  hit is an expected one when it has the same `note_id`, `record_id`, `item_id`, `title` or
  `address`, or its address ends with the `slug`.
  """
  @spec ranks([map()], [map()]) :: [pos_integer() | nil]
  def ranks(hits, expect) do
    numbered = Enum.with_index(hits, 1)
    Enum.map(expect, &place(numbered, &1))
  end

  defp place(numbered, wanted),
    do: Enum.find_value(numbered, fn {hit, place} -> hit?(hit, wanted) && place end)

  defp hit?(hit, wanted) do
    Enum.any?(wanted, fn {key, value} -> matches?(hit, to_string(key), value) end)
  end

  defp matches?(_hit, _key, value) when value in [nil, ""], do: false
  defp matches?(hit, "slug", slug), do: slug(hit.cite[:address]) == to_string(slug)
  defp matches?(hit, "address", address), do: hit.cite[:address] == address
  defp matches?(hit, "title", title), do: hit.title == title

  defp matches?(hit, key, value) when key in @matched,
    do: Map.get(hit, String.to_existing_atom(key)) == value

  defp matches?(_hit, _key, _value), do: false

  defp slug(nil), do: nil

  defp slug(address) do
    address
    |> URI.parse()
    |> Map.get(:path)
    |> to_string()
    |> String.trim_trailing("/")
    |> String.split("/")
    |> List.last()
  end

  ## The run

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(&ran/1)
    |> Ash.Changeset.after_transaction(fn
      changeset, {:ok, suite} ->
        after_run(suite, changeset.context[:knowledge_eval])
        {:ok, suite}

      _changeset, error ->
        error
    end)
  end

  defp ran(%{data: suite} = changeset) do
    start = %{site_id: suite.site_id, suite_id: suite.id, why: suite.asked_why || :hand}

    run =
      :telemetry.span(@span, start, fn ->
        run = run(suite)

        {run,
         %{
           cases: run.cases,
           passing: run.passing,
           recall: run.recall_3 || 0.0,
           mrr: run.mrr || 0.0
         }, Map.merge(start, %{mode: run.mode, outcome: outcome(run)})}
      end)

    changeset
    |> Ash.Changeset.atomic_update(:asked_at, {:atomic, taken(suite.asked_at, :asked_at, nil)})
    |> Ash.Changeset.atomic_update(:asked_why, {:atomic, taken(suite.asked_at, :asked_why, nil)})
    |> Ash.Changeset.atomic_update(
      :asked_space_id,
      {:atomic, taken(suite.asked_at, :asked_space_id, nil)}
    )
    |> Ash.Changeset.atomic_update(:notes_since, {:atomic, seen(suite.notes_since)})
    |> Ash.Changeset.force_change_attribute(:settings_key, settings_key())
    |> Ash.Changeset.put_context(:knowledge_eval, run)
  end

  # What a run took clears what was asked, unless another ask came while it ran.
  defp taken(nil, field, _value), do: Ash.Expr.expr(^ref(field))

  defp taken(at, field, value),
    do: Ash.Expr.expr(if asked_at == ^at, do: ^value, else: ^ref(field))

  defp seen(n), do: Ash.Expr.expr(if notes_since > ^n, do: notes_since - ^n, else: 0)

  defp outcome(%{state: :failed}), do: :failed
  defp outcome(%{passed: true}), do: :passed
  defp outcome(_run), do: :below

  defp run(suite) do
    started = System.monotonic_time()

    with {:ok, reader} <- reader(suite),
         space = space(suite),
         {:ok, run} <- begin(suite, reader, space) do
      cases = suite |> ship(reader) |> then(fn _shipped -> cases(suite) end)
      finish(run, suite, reader, space, cases, started)
    else
      {:error, sentence} -> failed_run(suite, sentence, started)
    end
  end

  defp reader(%{reader_id: nil}),
    do: {:error, gettext("It reads as nobody yet. Run it once by hand to read as you.")}

  defp reader(suite) do
    with {:ok, user} <- Ash.get(MishkaCmsCore.Accounts.User, suite.reader_id, authorize?: false),
         user = AccessPermissions.with_permissions(user),
         true <-
           AdminSite.master?(user) or AccessPermissions.match?(user, %{}, permissions: readers()),
         {:ok, reader} <- Reader.new(user, site_id: suite.site_id, caller: :eval, personal: false) do
      {:ok, reader}
    else
      false -> {:error, gettext("The person it reads as may not read Knowledge any more.")}
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      _missing -> {:error, gettext("The person it reads as is not here any more.")}
    end
  end

  defp readers,
    do: [
      "admin:dashboard:automation:knowledge",
      "admin:api:automation:knowledge",
      "admin:dashboard:automation:knowledge:write",
      "admin:api:automation:knowledge:write",
      "admin:dashboard:automation:knowledge:memory",
      "admin:api:automation:knowledge:memory",
      "admin:dashboard:automation:knowledge:share",
      "admin:api:automation:knowledge:share"
    ]

  # The space a hybrid run reads: the one it was asked to try, else the live one.
  defp space(%{asked_why: :space, asked_space_id: id} = suite) when is_binary(id) do
    KnowledgeSpace
    |> Ash.Query.filter(id == ^id and state in [:building, :live] and not is_nil(dimensions))
    |> Ash.read_one!(tenant: suite.site_id, authorize?: false)
    |> Kernel.||(live(suite.site_id))
  end

  defp space(suite), do: live(suite.site_id)

  defp live(site_id) do
    case Spaces.live(site_id) do
      %{dimensions: size} = space when is_integer(size) -> space
      _none -> nil
    end
  end

  defp begin(suite, reader, space) do
    EvalRun
    |> Ash.Changeset.for_create(
      :begin,
      %{
        suite_id: suite.id,
        why: suite.asked_why || :hand,
        by_id: if(suite.asked_why in [nil, :hand], do: suite.asked_by_id),
        reader_id: reader.actor.id,
        mode: if(space, do: :hybrid, else: :words),
        space_id: space && space.id,
        model: space && space.model,
        reranker: reranker_name(suite.site_id),
        bar: suite.bar
      },
      tenant: suite.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  defp reranker_name(site_id) do
    case Reranker.site(site_id) do
      %{key: key, model: model} -> String.slice("#{key} #{model}", 0, 200)
      nil -> nil
    end
  end

  defp failed_run(suite, sentence, started) do
    EvalRun
    |> Ash.Changeset.for_create(
      :begin,
      %{
        suite_id: suite.id,
        why: suite.asked_why || :hand,
        by_id: suite.asked_by_id,
        bar: suite.bar
      },
      tenant: suite.site_id,
      authorize?: false
    )
    |> Ash.create!()
    |> stopped(sentence, started)
  end

  defp stopped(run, sentence, started) do
    run
    |> Ash.Changeset.for_update(
      :fail,
      %{failure: String.slice(sentence, 0, 500), ms: ms(started)},
      authorize?: false
    )
    |> Ash.update!()
  end

  defp ms(started),
    do: System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)

  defp cases(suite) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.Query.sort(name: :asc)
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
  end

  defp finish(run, suite, reader, space, cases, started) do
    before = previous(suite, run)
    sources = sources(cases, reader)

    grade = &graded(&1, reader, {space, run.reranker != nil}, sources, before)

    case graded_all(cases, grade) do
      {:ok, graded} -> finished(run, suite, space, graded, started)
      {:less, sentence} -> stopped(run, sentence, started)
    end
  end

  # A search that could not use the model it is judged by grades nothing: the run stops at the
  # first one and says why, rather than give a space the marks of its words.
  defp graded_all(cases, grade) do
    cases
    |> Enum.reduce_while([], fn kase, graded ->
      case grade.(kase) do
        %{said: said} when is_binary(said) -> {:halt, {:less, said}}
        kase -> {:cont, [kase | graded]}
      end
    end)
    |> case do
      {:less, sentence} -> {:less, sentence}
      graded -> {:ok, Enum.reverse(graded)}
    end
  end

  defp finished(run, suite, space, graded, started) do
    results =
      Enum.map(graded, fn graded ->
        %{
          run_id: run.id,
          case_id: graded.case.id,
          name: graded.case.name,
          memory_id: graded.case.memory_id,
          state: state(graded),
          passed: graded.passed,
          rank: best(graded.ranks),
          words_rank: graded.words && best(graded.words.ranks),
          recall_3: recall(graded.ranks, 3),
          recall_10: recall(graded.ranks, 10),
          top: graded.top
        }
      end)

    kept(results, suite)
    numbers = numbers(graded)

    run
    |> Ash.Changeset.for_update(
      :finish,
      Map.merge(numbers, %{
        words: space && graded |> Enum.map(& &1.words) |> numbers() |> Map.drop([:worse]),
        unranked:
          run.reranker && graded |> Enum.map(& &1.unranked) |> numbers() |> Map.drop([:worse]),
        memories: memories(graded),
        passed: numbers.cases > 0 and numbers.passing * 100 >= suite.bar * numbers.cases,
        ms: ms(started)
      }),
      authorize?: false
    )
    |> Ash.update!()
  end

  defp state(%{passed: true}), do: :pass
  defp state(%{worse: true}), do: :worse
  defp state(_graded), do: :fail

  defp previous(suite, run) do
    case EvalRun
         |> Ash.Query.filter(suite_id == ^suite.id and state == :done and id != ^run.id)
         |> Ash.Query.sort(finished_at: :desc)
         |> Ash.Query.limit(1)
         |> Ash.Query.select([:id])
         |> Ash.read_one!(tenant: suite.site_id, authorize?: false) do
      nil ->
        MapSet.new()

      last ->
        EvalResult
        |> Ash.Query.filter(run_id == ^last.id and passed and not is_nil(case_id))
        |> Ash.Query.select([:case_id])
        |> Ash.read!(tenant: suite.site_id, authorize?: false)
        |> MapSet.new(& &1.case_id)
    end
  end

  # The memories of each linked source the cases name, among those the reader reads: one read.
  defp sources(cases, reader) do
    case cases |> Enum.map(& &1.source) |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [] ->
        %{}

      keys ->
        KnowledgeMemory
        |> Ash.Query.filter(system in ^keys and id in ^reader.memory_ids)
        |> Ash.Query.select([:id, :system])
        |> Ash.read!(tenant: reader.site_id, authorize?: false)
        |> Enum.group_by(& &1.system, & &1.id)
    end
  end

  defp graded(kase, reader, {space, reranked?}, sources, before) do
    question = kase.input["question"] || ""
    memories = memories_of(kase, reader, sources)
    {hybrid, said} = searched(question, reader, memories, space && [space: space])

    words =
      space && question |> searched(reader, memories, arms: ["words"], rerank: false) |> elem(0)

    unranked = reranked? && unranked(question, reader, memories, space)

    ranks = ranks(hybrid, kase.expect)
    passed = passes?(ranks, kase.within)

    %{
      case: kase,
      said: said,
      ranks: ranks,
      passed: passed,
      worse: not passed and MapSet.member?(before, kase.id),
      top: top(hybrid, best(ranks)),
      words: words && graded_of(words, kase),
      unranked: unranked && graded_of(unranked, kase)
    }
  end

  # The titles of the first three hits, or of every hit down to the expected note when it came
  # lower, so its drawer names what came above it.
  defp top(hits, rank),
    do: hits |> Enum.take(max(rank || 0, 3)) |> Enum.map(&(&1.title || ""))

  defp unranked(question, reader, memories, nil),
    do: question |> searched(reader, memories, rerank: false) |> elem(0)

  defp unranked(question, reader, memories, space),
    do: question |> searched(reader, memories, rerank: false, space: space) |> elem(0)

  defp graded_of(hits, kase) do
    ranks = ranks(hits, kase.expect)
    %{ranks: ranks, passed: passes?(ranks, kase.within)}
  end

  defp passes?(ranks, within),
    do: ranks != [] and is_integer(best(ranks)) and best(ranks) <= within

  defp memories_of(%{memory_id: id}, reader, _sources) when is_binary(id),
    do: if(id in reader.memory_ids, do: [id], else: [])

  defp memories_of(%{source: key}, _reader, sources) when is_binary(key),
    do: Map.get(sources, key, [])

  defp memories_of(_kase, reader, _sources), do: reader.memory_ids

  # The hits, and why they are less than the search has to give (nil when they are not). A search
  # refused because its plugins failed has nothing to grade; one a plugin refuses finds nothing.
  defp searched(_question, _reader, [], _opts), do: {[], nil}

  defp searched(question, reader, memories, opts) do
    case MishkaAutomation.Knowledge.Search.outcome(
           question,
           reader,
           [limit: @limit, memories: memories, log: false] ++ (opts || [])
         ) do
      {:ok, found} -> {found.hits, found.said}
      {:refused, :plugin, _sentence} -> {[], nil}
      {:refused, _failed, sentence} -> {[], sentence}
    end
  end

  defp memories(graded) do
    graded
    |> Enum.group_by(&(&1.case.memory_id || "all"))
    |> Map.new(fn {memory, cases} -> {memory, numbers(cases)} end)
  end

  defp kept([], _suite), do: :ok

  defp kept(results, suite) do
    %Ash.BulkResult{status: :success} =
      Ash.bulk_create(results, EvalResult, :keep,
        tenant: suite.site_id,
        authorize?: false,
        return_records?: false,
        return_errors?: true,
        batch_size: 500
      )

    :ok
  end

  defp after_run(suite, run) do
    if suite.asked_at, do: queue(suite)
    gated(run)
  end

  # A run asked for a space that builds: a pass lets it go on to go live, a failure holds it.
  defp gated(%EvalRun{why: :space, space_id: id, state: :done} = run) when is_binary(id) do
    case Ash.get(KnowledgeSpace, id, tenant: run.site_id, authorize?: false) do
      {:ok, %{state: :building} = space} when run.passed -> Embedding.swap(space)
      {:ok, %{state: :building} = space} -> Embedding.hold(space, below(run))
      _gone -> :ok
    end
  end

  defp gated(_run), do: :ok

  # Kept on the space as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp below(run),
    do:
      MishkaCmsCore.Localized.plain(
        "default",
        gettext_noop(
          "Its eval suite passed {$passing} of {$cases} cases, under its bar of {$bar}%."
        ),
        passing: run.passing,
        cases: run.cases,
        bar: run.bar
      )

  ## Plugins' cases

  @doc """
  Keeps the cases plugins ship on `"knowledge:eval:cases"` for `suite` in step (see the
  moduledoc), as `reader` would see the suite: answers the names kept. One hook call, one read of
  the suite's cases, one upsert and one delete when something changed.
  """
  @spec ship(EvalSuite.t(), Reader.t() | nil) :: [String.t()]
  def ship(suite, _reader \\ nil) do
    data = %{site_id: suite.site_id, suite: Map.take(suite, [:id, :part, :name]), cases: []}

    shipped =
      case Hook.call(cases_event(), data) do
        %{cases: cases} when is_list(cases) -> cases
        _cannot -> nil
      end

    in_step(shipped, suite)
  end

  defp in_step(nil, _suite), do: []

  defp in_step(shipped, suite) do
    there =
      EvalCase
      |> Ash.Query.filter(suite_id == ^suite.id)
      |> Ash.Query.select([:id, :name, :origin])
      |> Ash.read!(tenant: suite.site_id, authorize?: false)

    hand =
      for %{origin: origin, name: name} <- there, origin != :plugin, into: MapSet.new(), do: name

    rows =
      shipped
      |> Enum.flat_map(&built/1)
      |> Enum.reject(&(MapSet.member?(hand, &1.name) and dropped(:name_taken)))
      |> Enum.uniq_by(& &1.name)
      |> Enum.map(&Map.put(&1, :suite_id, suite.id))

    names = Enum.map(rows, & &1.name)

    if rows != [] do
      Ash.bulk_create(rows, EvalCase, :ship,
        tenant: suite.site_id,
        authorize?: false,
        upsert?: true,
        upsert_identity: :one_name,
        return_records?: false,
        return_errors?: true
      )
    end

    gone = for %{origin: :plugin, name: name} = row <- there, name not in names, do: row.id

    if gone != [] do
      EvalCase
      |> Ash.Query.filter(id in ^gone)
      |> Ash.bulk_destroy(:unship, %{},
        tenant: suite.site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        return_errors?: true
      )
    end

    names
  end

  defp built(shape) when is_map(shape) do
    case __MODULE__.Case.builder(shape) do
      {:ok, kase} ->
        [
          %{
            name: kase.name,
            input: %{"question" => kase.question},
            expect: Enum.map(kase.expect, &expected/1),
            within: kase.within,
            memory_id: kase.memory_id,
            source: kase.source,
            held: kase.held
          }
        ]

      {:error, _errors} ->
        dropped(:invalid)
        []
    end
  end

  defp built(_shape) do
    dropped(:invalid)
    []
  end

  defp expected(wanted),
    do:
      wanted
      |> Map.new(fn {key, value} -> {to_string(key), value} end)
      |> Map.take(@matched)

  defp dropped(_reason) do
    Parser.dropped(__MODULE__, :eval_case)
    true
  end
end

defmodule MishkaAutomation.Knowledge.Eval.Case do
  @moduledoc """
  The shape of one case a plugin ships on `"knowledge:eval:cases"`
  (`MishkaAutomation.Knowledge.Eval`, "Plugins"): its `name`, its `question`, what it `expect`s
  (each a map of `note_id`, `record_id`, `item_id`, `title`, `address` or `slug`), and the linked
  `source` or the `memory_id` it asks, the places it must come `within`, and whether it starts
  `held` back.
  """

  use GuardedStruct

  guardedstruct do
    field :name, String.t(),
      enforce: true,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

    field :question, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=1000)"

    field :expect, list(map()), enforce: true, derives: "validate(list, not_empty)"
    field :source, String.t(), derives: "validate(optional=[string, not_empty, max_len=120])"
    field :memory_id, String.t(), derives: "validate(optional=[uuid])"
    field :within, integer(), default: 3, derives: "validate(integer, min_len=1, max_len=10)"
    field :held, boolean(), default: false, derives: "validate(boolean)"
  end
end

defmodule MishkaAutomation.Knowledge.Eval.Ask do
  @moduledoc """
  The `:ask` change of a `MishkaAutomation.EvalSuite` (Run it now): asks a run now, by the
  person, who becomes its reader when it reads as nobody yet, and queues its job at once. A run
  asked by the system and waiting for its turn starts now instead.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    changeset
    |> Ash.Changeset.atomic_update(
      :asked_at,
      {:atomic, Ash.Expr.expr(if is_nil(asked_at), do: now(), else: asked_at)}
    )
    |> Ash.Changeset.force_change_attribute(:asked_why, :hand)
    |> Ash.Changeset.force_change_attribute(:asked_by_id, actor && actor.id)
    |> reader(actor)
    |> Ash.Changeset.after_transaction(fn
      _changeset, {:ok, suite} ->
        AshOban.run_trigger(suite, :run,
          tenant: suite.site_id,
          replace: [scheduled: [:scheduled_at]]
        )

        {:ok, suite}

      _changeset, error ->
        error
    end)
  end

  defp reader(%{data: %{reader_id: nil}} = changeset, %{id: id}),
    do: Ash.Changeset.force_change_attribute(changeset, :reader_id, id)

  defp reader(changeset, _actor), do: changeset
end

defmodule MishkaAutomation.Knowledge.Eval.Failed do
  @moduledoc """
  The `:run_failed` change of a `MishkaAutomation.EvalSuite`: once a run's job stopped with an
  error after its tries, its run that was left running is kept as failed, and nothing more is
  asked until the next ask.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn %{data: suite} = changeset ->
      MishkaAutomation.EvalRun
      |> Ash.Query.filter(suite_id == ^suite.id and state == :running)
      |> Ash.bulk_update(:fail, %{failure: gettext("It stopped with an error. Run it again.")},
        tenant: suite.site_id,
        authorize?: false,
        strategy: [:atomic, :stream],
        notify?: true,
        return_errors?: true
      )

      Ash.Changeset.force_change_attributes(changeset, %{
        asked_at: nil,
        asked_why: nil,
        asked_space_id: nil
      })
    end)
  end
end
