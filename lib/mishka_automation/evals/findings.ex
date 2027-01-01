# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.Findings do
  @moduledoc """
  What the checks of a live step found, kept as `MishkaAutomation.Finding` rows (#337), and which of it
  is known. `MishkaAutomation.Engine.StepChecks` asks `note/4` before it decides whether the step goes
  on: a check whose every finding is known keeps nothing.

  A finding is told from another one by its mark (`mark/3`). The work it is about is the record of
  the CMS the check read, when the step's type says that its output holds records
  (`records_of/2` of `MishkaAutomation.StepType`, never the output's own word for it: a model
  can't make its text look old), else the run's step.

  A record that was there before the check was is not new work: what is found there the first time
  is known by itself. A check was there since it was added to its pack, or since the first version of
  the workflow that has it.

  Queries: none while the checks pass and nothing was open. Else one read of the marks that are
  there and one write; one read of the versions the first time a check meets an old record; and one
  update that says what is over, when the step had something open or its work lasts.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Evals.Page.RuleRows
  alias MishkaAutomation.{Finding, Plugins, Scope, Version, Wait}
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Resources.Changes.AskKnown

  @open [:fail, :no_result]

  @typedoc "What a list of findings is kept to; nil and what is left out keep every one."
  @type kept :: %{
          optional(:check) => String.t() | nil,
          optional(:pack) => String.t() | nil,
          optional(:workflow_id) => String.t() | nil,
          optional(:run_id) => String.t() | nil,
          optional(:q) => String.t() | nil
        }

  @typedoc "One finding before it is a row."
  @type one :: %{said: String.t(), place: String.t() | nil, record: map() | nil}

  @doc """
  Keeps what `read` (each check with its verdict) found in the output of `step`, and answers `read`
  with `"known" => true` on each check whose every finding is known.
  """
  @spec note(map(), map(), [{map(), map()}], map()) :: [{map(), map()}]
  def note(%{run: %{sandbox: true}}, _step, read, _done), do: read

  def note(state, step, read, done) do
    records = records(step, done)
    found = Enum.map(read, &found(&1, state, step, records))
    marks = for rows <- found, %{mark: mark} <- rows, do: mark

    :ok = over(state, step, read, marks, records)
    known = kept(found, marks, state, step)

    for {{check, verdict}, rows} <- Enum.zip(read, found) do
      all? = rows != [] and Enum.all?(rows, &(&1.mark in known))
      {if(all?, do: Map.put(check, "known", true), else: check), verdict}
    end
  end

  ## What was found

  defp found({check, %{status: status} = verdict}, state, step, records) when status in @open do
    verdict
    |> problems()
    |> Enum.map(&row(&1, check, verdict, state, step, records))
    |> Enum.group_by(& &1.mark)
    |> Enum.map(fn {_mark, [first | _more] = same} -> Map.put(first, :times, length(same)) end)
  end

  defp found(_passed, _state, _step, _records), do: []

  # A check that names each place it found something has one finding for each, any other one.
  defp problems(%{status: :fail, evidence: %{"problems" => [_one | _more] = problems}} = verdict) do
    case for(%{"said" => said} = problem <- problems, is_binary(said), do: problem) do
      [] -> [whole(verdict)]
      named -> named
    end
  end

  defp problems(verdict), do: [whole(verdict)]

  # What the check measured is of all it read, so it is no measure of one place among more.
  defp whole(verdict), do: %{"said" => verdict.reason, "measure" => verdict.measure}

  defp row(problem, check, verdict, state, step, records) do
    record = record(problem["record"], records)
    subject = subject(record, state, step)
    place = place(problem["where"])
    said = String.slice(problem["said"], 0, 500)

    %{
      mark: mark(subject, check["check"], {place, said}),
      subject: subject,
      record: record,
      lasting: record != nil,
      check: check["check"],
      check_name: name(check),
      kind: kind(check),
      pack: check["pack"],
      asked_in: asked_in(check),
      security: security?(check),
      when_fails: check["when_fails"] || "hold",
      verdict: verdict.status,
      said: said,
      place: place,
      about: record && record.label,
      measure: problem["measure"],
      since: check["since"]
    }
  end

  defp place(where) when is_binary(where) and where != "", do: String.slice(where, 0, 300)
  defp place(_none), do: nil

  # The record a problem names, else the one record the output is.
  defp record(nil, [only]), do: only
  defp record(nil, _records), do: nil
  defp record(id, records), do: Enum.find(records, &(&1.id == id))

  defp subject(nil, state, %{"id" => id}), do: "run:#{state.run.id}:#{id}"
  defp subject(%{id: id}, _state, _step), do: subject(id)

  defp subject(id), do: String.slice("record:" <> id, 0, 200)

  # The records the step's own type says its output holds: nil for the work of a model.
  defp records(%{"type" => type} = step, done) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :records_of, 2) do
      module.records_of(step["settings"] || %{}, done.output || %{})
    else
      _none -> []
    end
  end

  @doc """
  What makes a finding the same one the next time: `subject`, the check's key, and its place and
  text with every number and every space made equal.

      iex> alias MishkaAutomation.Evals.Findings
      iex> one = Findings.mark("record:1", "text.alt_text", {"content, image 3", "Image has no alt text"})
      iex> one == Findings.mark("record:1", "text.alt_text", {"content,  image 12", "Image has no alt text"})
      true
      iex> one == Findings.mark("record:2", "text.alt_text", {"content, image 3", "Image has no alt text"})
      false
  """
  @spec mark(String.t(), String.t(), {String.t() | nil, String.t()}) :: String.t()
  def mark(subject, check, {place, said}) do
    [subject, check, equal(place || ""), equal(said)]
    |> Enum.join("\n")
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  @doc """
  Whether every one of `found` in the records of `site_id` is known, and none of them worse than it
  was: `check` found each, `said` at `place` of the record `id`. One query; false for none.
  """
  @spec known?([%{id: String.t(), place: String.t(), said: String.t()}], String.t(), String.t()) ::
          boolean()
  def known?([], _check, _site_id), do: false

  def known?(found, check, site_id) do
    times = Enum.frequencies_by(found, &mark(subject(&1.id), check, {&1.place, &1.said}))

    known =
      Finding
      |> Ash.Query.filter(mark in ^Map.keys(times) and seen == :known)
      |> Ash.Query.select([:mark, :known_times, :known_measure])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Map.new(&{&1.mark, &1})

    Enum.all?(times, fn {mark, count} ->
      is_map_key(known, mark) and not worse?(known[mark], %{times: count, measure: nil})
    end)
  end

  defp equal(text),
    do:
      text
      |> String.replace(~r/\d+/u, "0")
      |> String.replace(~r/\s+/u, " ")
      |> String.trim()
      |> String.downcase()

  @doc """
  The name of `check` as a finding keeps it: the one its pack gives it, else the words it was picked
  by (`MishkaAutomation.Evals.Page.RuleRows.name/1`), else its label.
  """
  @spec name(map()) :: String.t()
  def name(%{"name" => name}) when is_binary(name) and name != "", do: name

  def name(%{"check" => key} = check) do
    case plugin(key) do
      {:ok, plugin} -> RuleRows.name(check) || plugin.info().label
      :error -> key
    end
  end

  @doc "Where `check` was asked (`MishkaAutomation.Evals.Packs.asked_in/2`): what an address finds its findings by."
  @spec asked_in(map()) :: [String.t()]
  def asked_in(check) do
    words = if Plugins.fetch(:checks, check["check"]) != :error, do: RuleRows.name(check)
    Packs.asked_in(check, words)
  end

  # A check of a step, or one of code (`MishkaAutomation.Coding.Check`).
  defp plugin(key) do
    with :error <- Plugins.fetch(:checks, key), do: Plugins.fetch(:coding_checks, key)
  end

  defp kind(check), do: value(check, :kind, :rule)
  defp security?(check), do: value(check, :security, false)

  defp value(%{"check" => key}, field, none) do
    case plugin(key) do
      {:ok, check} -> check |> Plugins.values() |> Map.get(field, none)
      :error -> none
    end
  end

  ## Keeping it

  defp kept(_found, [], _state, _step), do: MapSet.new()

  defp kept(found, marks, state, step) do
    there =
      Finding
      |> Ash.Query.filter(mark in ^marks)
      |> Ash.read!(state.opts)
      |> Map.new(&{&1.mark, &1})

    rows =
      found
      |> Enum.concat()
      |> Enum.uniq_by(& &1.mark)
      |> aged(there, state)
      |> Enum.map(&said(&1, there[&1.mark], state, step))

    %{status: :success} =
      Ash.bulk_create(
        rows,
        Finding,
        :note,
        [
          upsert_fields: written(),
          stop_on_error?: true,
          return_errors?: true,
          return_records?: true,
          notify?: true
        ] ++ state.opts
      )

    for %{seen: :known, mark: mark} <- rows, into: MapSet.new(), do: mark
  end

  # Every field the engine reads anew; who marked it as known and who asked stay.
  defp written,
    do:
      ~w(check_name kind pack asked_in security when_fails verdict said place about times measure seen known_times known_measure known_why last_run_id workflow_id step_id step_name state over_why over_at last_at)a

  # An old record whose finding is met for the first time.
  defp aged(rows, there, state) do
    {rows, _since} =
      Enum.map_reduce(rows, %{}, fn row, since ->
        old(row, row.record != nil and is_nil(there[row.mark]), since, state)
      end)

    rows
  end

  defp old(row, false, since, _state), do: {Map.put(row, :old?, false), since}

  defp old(row, true, since, state) do
    since = Map.put_new_lazy(since, asked(row), fn -> since(row, state) end)
    {Map.put(row, :old?, older?(row.record.made_at, since[asked(row)])), since}
  end

  defp asked(row), do: {row.pack, row.check, row.since}

  defp older?(%DateTime{} = made, %DateTime{} = since), do: DateTime.before?(made, since)
  defp older?(_made, _since), do: false

  defp since(%{since: "" <> _at = at}, _state) do
    case DateTime.from_iso8601(at) do
      {:ok, at, _offset} -> at
      {:error, _why} -> nil
    end
  end

  # When the workflow first had the check, by itself or through its pack.
  defp since(%{pack: pack, check: check}, state) do
    line = if pack, do: Packs.key(pack), else: check
    has = JSON.encode!(%{steps: [%{checks: [%{check: line}]}]})

    Version
    |> Ash.Query.filter(workflow_id == ^state.run.workflow_id)
    |> Ash.Query.filter(fragment("? @> (?::text)::jsonb", definition, ^has))
    |> Ash.Query.sort(number: :asc)
    |> Ash.Query.select([:published_at])
    |> Ash.Query.limit(1)
    |> Ash.read_one!(state.opts)
    |> case do
      nil -> nil
      version -> version.published_at
    end
  end

  defp said(row, there, state, step) do
    row
    |> Map.take(
      ~w(mark subject lasting check check_name kind pack asked_in security when_fails verdict said
      place about times measure)a
    )
    |> Map.merge(seen(there, row))
    |> Map.merge(%{
      run_id: if(row.lasting, do: nil, else: state.run.id),
      last_run_id: state.run.id,
      workflow_id: state.run.workflow_id,
      step_id: step["id"],
      step_name: step["name"] && String.slice(step["name"], 0, 160)
    })
  end

  defp seen(nil, %{old?: true} = row),
    do: %{
      seen: :known,
      known_times: row.times,
      known_measure: row.measure,
      known_why:
        plain("default", gettext_noop("It was there before this check looked at it."), [])
    }

  defp seen(nil, _row), do: %{seen: :new}

  defp seen(there, row) do
    %{
      seen: if(there.seen == :known and not worse?(there, row), do: :known, else: :new),
      known_times: there.known_times,
      known_measure: there.known_measure,
      known_why: there.known_why
    }
  end

  defp worse?(there, row),
    do: more?(row.times, there.known_times) or more?(row.measure, there.known_measure)

  defp more?(now, known) when is_number(now) and is_number(known), do: now > known
  defp more?(_now, _known), do: false

  ## What is over

  # Looked for only where something may stand: the step had something open in this run, or its work
  # lasts. A check with no answer says nothing of what it found before, and what a person marked as
  # known of a run's own work stays in the list.
  defp over(state, %{"id" => id}, read, marks, records) do
    open = get_in(state.data, ["checked", id, "open"]) || 0

    case for {check, %{status: status}} <- read, status != :no_result, do: check["check"] do
      [_one | _more] = checks when open > 0 or records != [] ->
        subjects = ["run:#{state.run.id}:#{id}" | Enum.map(records, &("record:" <> &1.id))]

        state.run.workflow_id
        |> open_of(id)
        |> Ash.Query.filter(subject in ^subjects and check in ^checks and mark not in ^marks)
        |> Ash.Query.filter(lasting or is_nil(known_at))
        |> ended(:fixed, state.opts)

      _nothing ->
        :ok
    end
  end

  defp open_of(workflow_id, step_id),
    do:
      Ash.Query.filter(
        Finding,
        state == :open and workflow_id == ^workflow_id and step_id == ^step_id
      )

  @doc """
  A person answered the card of a step's checks: what kept the step (new, and not only written down)
  is over, `:let_through` or `:stopped`. One update.
  """
  @spec answered(map(), String.t(), :let_through | :stopped) :: :ok
  def answered(state, step_id, why) do
    Finding
    |> Ash.Query.filter(
      state == :open and seen == :new and when_fails != :note and
        last_run_id == ^state.run.id and step_id == ^step_id
    )
    |> ended(why, state.opts)
  end

  defp ended(query, why, opts) do
    %{status: :success, records: over} =
      Ash.bulk_update(
        query,
        :over,
        %{over_why: why},
        [strategy: [:atomic, :stream], return_records?: true, return_errors?: true, notify?: true] ++
          opts
      )

    AskKnown.ended(over, why)
  end

  ## What a person says of one

  @doc """
  Lets the run that `finding` keeps go on, once nothing else new keeps the same step: the card of its
  checks is answered as `actor`, if they may answer it. `:waits` when it still waits. At most three
  queries beside the answer.
  """
  @spec release(Finding.t(), map() | nil) :: :released | :waits | :nothing
  def release(%{last_run_id: nil}, _actor), do: :nothing

  def release(%{last_run_id: run_id, step_id: step_id, site_id: site_id}, actor) do
    opts = [tenant: site_id, authorize?: false]

    with {:card, %Wait{} = card} <- {:card, card(run_id, step_id, opts)},
         false <- kept?(run_id, step_id, opts),
         {:ok, _answered} <- Scope.update(card, :answer, %{answer: yes()}, actor) do
      :released
    else
      {:card, nil} -> :nothing
      _another_or_not_theirs -> :waits
    end
  end

  defp kept?(run_id, step_id, opts) do
    Finding
    |> Ash.Query.filter(
      state == :open and seen == :new and when_fails != :note and last_run_id == ^run_id and
        step_id == ^step_id
    )
    |> Ash.exists?(opts)
  end

  defp card(run_id, step_id, opts) do
    Wait
    |> Ash.Query.for_read(:engine_read, %{}, opts)
    |> Ash.Query.filter(
      run_id == ^run_id and step_id == ^step_id and state == :open and
        fragment("? ->> 'review' = 'checks'", decision)
    )
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
  end

  defp yes,
    do: %{
      "answer" => "approved",
      "note" => plain("default", gettext_noop("What its checks found is known."), [])
    }

  @doc """
  Whether a check of security found something new on the step `step_id` of the run `run_id`, which one
  person can't let through. One query.
  """
  @spec guarded?(String.t(), String.t(), String.t()) :: boolean()
  def guarded?(run_id, step_id, site_id) do
    Finding
    |> Ash.Query.filter(
      state == :open and seen == :new and security == true and when_fails != :note and
        last_run_id == ^run_id and step_id == ^step_id
    )
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  ## Counted

  @doc """
  How many findings that stand `actor` reads, on `site_id` or on every site (`nil`, a master), only
  those of `kept`: the new and the known ones, the new ones that keep a run from going on, and how many
  runs they keep. One query.
  """
  @spec counts(map(), String.t() | nil, kept()) :: %{
          new: non_neg_integer(),
          known: non_neg_integer(),
          keep: non_neg_integer(),
          runs: non_neg_integer()
        }
  def counts(actor, site_id, kept \\ %{}) do
    keeps = Ash.Query.filter(Finding, keeps)
    opts = Scope.opts(actor, site_id)

    Finding
    |> Ash.Query.for_read(Scope.action(actor, :rows), kept, opts)
    |> Ash.Query.unset([:sort, :load])
    |> Ash.aggregate!(
      [
        {:new, :count, query: Ash.Query.filter(Finding, seen == :new)},
        {:known, :count, query: Ash.Query.filter(Finding, seen == :known)},
        {:keep, :count, query: keeps},
        {:runs, :count, query: keeps, field: :last_run_id, uniq?: true}
      ],
      opts
    )
  end

  @doc """
  The numbers of the views of Findings for what it is `kept` to, as `actor` reads them: `counts/3`, and
  the `fixed` ones, those that `ended` another way, and `all` of them together. One query.
  """
  @spec views(map(), String.t() | nil, kept()) :: %{
          new: non_neg_integer(),
          known: non_neg_integer(),
          fixed: non_neg_integer(),
          ended: non_neg_integer(),
          all: non_neg_integer(),
          keep: non_neg_integer(),
          runs: non_neg_integer()
        }
  def views(actor, site_id, kept \\ %{}) do
    keeps = Ash.Query.filter(Finding, keeps)
    fixed = Ash.Query.filter(Finding, state == :over and over_why == :fixed)
    opts = Scope.opts(actor, site_id)

    actor
    |> every(kept, opts)
    |> Ash.aggregate!(
      [
        {:new, :count, query: Ash.Query.filter(Finding, stands and seen == :new)},
        {:known, :count, query: Ash.Query.filter(Finding, stands and seen == :known)},
        {:fixed, :count, query: fixed},
        {:ended, :count, query: Ash.Query.filter(Finding, ended)},
        {:all, :count},
        {:keep, :count, query: keeps},
        {:runs, :count, query: keeps, field: :last_run_id, uniq?: true}
      ],
      opts
    )
  end

  @doc """
  The `most` findings of `kept` that were met last, over or not, as `actor` reads them, and how many
  there are. Two queries.
  """
  @spec newest(map(), String.t() | nil, kept(), pos_integer()) :: %{
          rows: [Finding.t()],
          count: non_neg_integer()
        }
  def newest(actor, site_id, kept, most) do
    %{results: rows, count: count} =
      actor
      |> every(kept, Scope.opts(actor, site_id))
      |> Ash.Query.sort(last_at: :desc, id: :desc)
      |> Ash.Query.load(:stands)
      |> Ash.read!(page: [limit: most, count: true])

    %{rows: rows, count: count}
  end

  @doc "How many findings of `kept` are kept, over or not, as `actor` reads them. One query."
  @spec how_many(map(), String.t() | nil, kept()) :: non_neg_integer()
  def how_many(actor, site_id, kept),
    do: actor |> every(kept, Scope.opts(actor, site_id)) |> Ash.count!()

  @doc """
  What a list of findings can be kept to, `{words, value}` by the words: the `:check`s (their entries,
  `MishkaAutomation.Evals.Packs.entry/2`), `:pack`s (their keys) or `:workflow`s something was found of,
  over or not, as `actor` reads them. One query, two for workflows.
  """
  @spec choices(:check | :pack | :workflow, map(), String.t() | nil) :: [{String.t(), String.t()}]
  def choices(:workflow, actor, site_id) do
    for %{workflow: %{id: id, name: name}} <- distinct(:workflow_id, actor, site_id, [:workflow]),
        do: {name, id}
  end

  def choices(:check, actor, site_id) do
    for %{asked_in: asked_in, check_name: name} <- distinct(:asked_in, actor, site_id, []),
        entry = Packs.first_entry(asked_in),
        uniq: true,
        do: {name, entry}
  end

  def choices(:pack, actor, site_id),
    do: for(%{pack: "" <> key} <- distinct(:pack, actor, site_id, []), do: {key, key})

  defp distinct(field, actor, site_id, loads) do
    opts = Scope.opts(actor, site_id)

    actor
    |> every(%{}, opts)
    |> Ash.Query.distinct(field)
    |> Ash.Query.distinct_sort(last_at: :desc)
    |> Ash.Query.select([:id, :site_id, :check_name, field])
    |> Ash.Query.load(loads)
    |> Ash.read!(Keyword.put(opts, :page, false))
  end

  @doc """
  How many findings that stand each of `keys` has, a pack's key or an entry of a check
  (`MishkaAutomation.Evals.Packs.entry/2`), and how many of them are new, as `actor` reads them: one
  query whatever their number, none for none.
  """
  @spec standing(map(), String.t() | nil, [String.t()]) :: %{
          String.t() => %{found: non_neg_integer(), new: non_neg_integer()}
        }
  def standing(_actor, _site_id, []), do: %{}

  def standing(actor, site_id, keys) do
    opts = Scope.opts(actor, site_id)
    keys = keys |> Enum.uniq() |> Enum.with_index()

    counts =
      Finding
      |> Ash.Query.for_read(Scope.action(actor, :rows), %{}, opts)
      |> Ash.Query.unset([:sort, :load])
      |> Ash.aggregate!(Enum.flat_map(keys, &standing/1), opts)

    for {key, n} <- keys, into: %{} do
      found = Map.fetch!(counts, Reads.key(:found, n))
      {key, %{found: found, new: Map.fetch!(counts, Reads.key(:new, n))}}
    end
  end

  defp standing({key, n}) do
    of = Ash.Query.filter(Finding, ^Packs.asked_for(key))

    [
      {Reads.key(:found, n), :count, query: of},
      {Reads.key(:new, n), :count, query: Ash.Query.filter(of, seen == :new)}
    ]
  end

  # Every finding of `kept` that is kept, with nothing read beside it.
  defp every(actor, kept, opts) do
    Finding
    |> Ash.Query.for_read(Scope.action(actor, :rows), Map.put(kept, :seen, :any), opts)
    |> Ash.Query.unset([:sort, :load])
  end
end
