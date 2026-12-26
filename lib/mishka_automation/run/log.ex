# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.Log do
  @moduledoc """
  The log of the Control room (#27, board "Control room"): every line the runs of a site wrote in
  their journals and their steps' logs (`MishkaAutomation.RunEvent`), newest first, read through
  `MishkaAutomation.RunEvent`'s `:log` (one site) and `:master_log` (every site, a master on All
  sites).

  A line's **level** and **source** come from its `kind` (`level_of/1`, `source_of/1`), as the
  resource's `level` and `source` calculations say them in the database:

  | Level | Kinds |
  |---|---|
  | error | `run_failed`, `step_failed`, `log_error`, `tool_failed`, `agent_failed`, `connection_refused`, `channel_refused`, `channel_failing` |
  | warn | `step_retried`, `step_late`, `run_cancelled`, `wait_opened`, `card_passed`, `log_warn`, `check_warn`, `starts_turned_away`, `starts_waiting`, `tool_slow`, `tool_refused`, `agent_stopped`, `connection_failed`, `connection_slow`, `level_dropped`, `budget_held`, `budget_near`, `channel_uncertain` |
  | debug | `step_started`, `step_done`, `step_kept`, `chunk_step`, `gate_opened`, `log_debug` |
  | info | every other kind |

  | Source | Kinds |
  |---|---|
  | run | `run_*` |
  | model | `model_*`: an AI step's line for each model call (`model_call`: its model, tokens and cost) |
  | tool | `tool_*`: a tool a step called, when it answered (`MishkaAutomation.Engine.Lines.tool_called/3`) |
  | agent | `agent_*`: a coding agent whose task is over (`MishkaAutomation.Run.SiteLines`) |
  | check | `check_*`: what the checks of a step said (`MishkaAutomation.Engine.StepChecks`) |
  | decision | `wait_opened`, `card_passed`, `card_answered` |
  | channel | `channel_*`: what a chat did not take, and an account it refuses (`MishkaAutomation.Run.SiteLines`) |
  | step | `step_*`, `gate_*`, `chunk_step`, `log`, `log_*` |
  | system | `connection_*`, `level_*`, `budget_*` (`MishkaAutomation.Run.SiteLines`), and an extension's kind (`name.kind`) |
  | an extension's own | its kinds, once it names the source (`MishkaAutomation.Run.LogSources`) |

  What a chat heard and took is on the page of its platform alone, or a busy one would fill the log.

  Who wrote a line (`by_of/1`): a person, whose answer to a card is their act too, a coding agent, the
  engine for a run's line, or the system for a line of no run.

  `filter/2` keeps the lines the read's arguments name; each adds up: `since` and `until` (the
  window), `level` (this level and up), `levels` (only these levels, an export's choice), `source` (one or more), `q` (the message, the workflow's name, the run's number
  with or without `#` and its thousands comma, or a trace id, `tr-` and the end of the run's id),
  `by` (`"engine"`, `"person"`, `"agent"` or `"system"`), `site_id` (one site of a master's All sites), and the entity a
  box of the map names: `run_id`, `workflow_id`, `project_id` or `started_by` (a run's
  `started_by_kind`).
  """

  require Ash.Expr
  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Helpers.Value
  alias MishkaAutomation.Run.Helpers
  alias MishkaAutomation.Run.LogSources

  @errors ~w(run_failed step_failed log_error tool_failed agent_failed connection_refused
             channel_refused channel_failing)
  @warns ~w(step_retried step_late run_cancelled wait_opened card_passed log_warn check_warn starts_turned_away starts_waiting
            tool_slow tool_refused agent_stopped connection_failed connection_slow level_dropped budget_held budget_near server_stopped
            channel_uncertain)
  @debugs ~w(step_started step_done step_kept chunk_step gate_opened log_debug)
  @decision_kinds ~w(wait_opened card_passed card_answered)
  @step_kinds ~w(step_started step_done step_retried step_failed step_late step_kept step_waiting gate_opened gate_closed chunk_step log log_debug log_info log_warn log_error)
  @system_kinds ~w(connection_refused connection_failed connection_slow level_dropped budget_held budget_near server_stopped)
  @person_kinds ~w(run_resumed run_restarted)
  @answer_kinds ~w(card_answered step_done)
  @started_by [:person, :bot, :schedule, :event, :webhook, :chat, :signal, :source]

  @levels [:debug, :info, :warn, :error]
  @sources [:run, :step, :model, :tool, :check, :decision, :channel, :agent, :system]
  @writers ["engine", "person", "agent", "system"]
  @windows [{"hour", 60 * 60}, {"day", 24 * 60 * 60}, {"week", 7 * 24 * 60 * 60}]

  @doc "The kinds of error lines."
  @spec errors() :: [String.t()]
  def errors, do: @errors

  @doc "The kinds of warning lines."
  @spec warns() :: [String.t()]
  def warns, do: @warns

  @doc "The kinds of debug lines."
  @spec debugs() :: [String.t()]
  def debugs, do: @debugs

  @doc "The kinds a decision card writes."
  @spec decision_kinds() :: [String.t()]
  def decision_kinds, do: @decision_kinds

  @doc "The kinds a step writes."
  @spec step_kinds() :: [String.t()]
  def step_kinds, do: @step_kinds

  @doc "The kinds a site's log says of what happens outside its runs (`MishkaAutomation.Run.SiteLines`)."
  @spec system_kinds() :: [String.t()]
  def system_kinds, do: @system_kinds

  @doc "The kinds a person's act writes, beside a run they started by hand."
  @spec person_kinds() :: [String.t()]
  def person_kinds, do: @person_kinds

  @doc "The levels, lowest first."
  @spec levels() :: [atom()]
  def levels, do: @levels

  @doc "The sources of the runs' lines, in the order the page draws their chips."
  @spec sources() :: [atom()]
  def sources, do: @sources

  @doc """
  Every source of the log, in the order the page draws their chips: the runs' own and the ones
  plugins add (`MishkaAutomation.Run.LogSources`), `:receipt` among them.
  """
  @spec log_sources() :: [atom()]
  def log_sources, do: @sources ++ LogSources.keys()

  @doc "Who may have written a line (`by_of/1`), as the words `filter/2` takes in `by`."
  @spec writers() :: [String.t()]
  def writers, do: @writers

  @doc "The windows of the log, shortest first, each `{word, seconds}`."
  @spec windows() :: [{String.t(), pos_integer()}]
  def windows, do: @windows

  @doc "The seconds of the window `word` names, the shortest for any other."
  @spec window(term()) :: pos_integer()
  def window(word) do
    case List.keyfind(@windows, word, 0) do
      {_word, seconds} -> seconds
      nil -> @windows |> hd() |> elem(1)
    end
  end

  @doc "The shortest window that reaches back to `at`, nil when none does."
  @spec reaching(DateTime.t()) :: String.t() | nil
  def reaching(at) do
    age = DateTime.diff(DateTime.utc_now(), at)
    Enum.find_value(@windows, fn {word, seconds} -> if age < seconds, do: word end)
  end

  @doc "The window after `word`, or nil for the longest."
  @spec older(String.t()) :: String.t() | nil
  def older(word) do
    words = Enum.map(@windows, &elem(&1, 0))

    case Enum.drop_while(words, &(&1 != word)) do
      [_this, next | _rest] -> next
      _last -> nil
    end
  end

  @doc "The level of a line of `kind`."
  @spec level_of(String.t()) :: atom()
  def level_of(kind) when kind in @errors, do: :error
  def level_of(kind) when kind in @warns, do: :warn
  def level_of(kind) when kind in @debugs, do: :debug
  def level_of(_kind), do: :info

  @doc "The source of a line of `kind`."
  @spec source_of(String.t()) :: atom()
  def source_of("run_" <> _rest), do: :run
  def source_of("model_" <> _rest), do: :model
  def source_of("tool_" <> _rest), do: :tool
  def source_of("agent_" <> _rest), do: :agent
  def source_of("check_" <> _rest), do: :check
  def source_of("channel_" <> _rest), do: :channel
  def source_of(kind) when kind in @system_kinds, do: :system
  def source_of(kind) when kind in @decision_kinds, do: :decision
  def source_of(kind) when kind in @step_kinds, do: :step

  def source_of(kind) when is_binary(kind) do
    case String.split(kind, ".", parts: 2) do
      [name, _kind] -> Enum.find(LogSources.keys(), :system, &(to_string(&1) == name))
      [_kind] -> :step
    end
  end

  @doc "The kinds that say how a card was answered, a person's act when they keep who (`answered_by`)."
  @spec answer_kinds() :: [String.t()]
  def answer_kinds, do: @answer_kinds

  @doc "Who wrote `line`, its `by_person` read: `:person`, `:agent`, `:engine` or `:system` (see the moduledoc)."
  @spec by_of(map()) :: :person | :agent | :engine | :system
  def by_of(%{by_person: true}), do: :person
  def by_of(%{kind: "agent_" <> _rest}), do: :agent
  def by_of(%{run_id: nil}), do: :system
  def by_of(_line), do: :engine

  @doc "The levels a pick of `level` keeps: it and every one above it."
  @spec from_level(atom() | String.t() | nil) :: [atom()]
  def from_level(level) when is_binary(level), do: from_level(level_atom(level))
  def from_level(level) when level in @levels, do: Enum.drop_while(@levels, &(&1 != level))
  def from_level(_level), do: @levels

  @doc "The level a word names, nil for any other."
  @spec level_atom(term()) :: atom() | nil
  def level_atom(word), do: Enum.find(@levels, &(to_string(&1) == to_string(word)))

  @doc "The source a word names, nil for any other."
  @spec source_atom(term()) :: atom() | nil
  def source_atom(word), do: Enum.find(log_sources(), &(to_string(&1) == to_string(word)))

  @doc "The trace id of a run: `tr-` and the last eight characters of its id."
  @spec trace_id(String.t() | nil) :: String.t() | nil
  def trace_id(run_id) when is_binary(run_id), do: "tr-" <> String.slice(run_id, -8, 8)
  def trace_id(_run_id), do: nil

  @doc "Keeps the lines every argument in `args` names (see the moduledoc)."
  @spec filter(Ash.Query.t(), map()) :: Ash.Query.t()
  def filter(query, args) do
    query
    |> Reads.within(:at, args[:since], args[:until])
    |> keep_levels(args[:level])
    |> only_levels(args[:levels])
    |> keep_source(args[:source])
    |> search(args[:q])
    |> by(args[:by])
    |> one_site(args[:site_id])
    |> entity(:run_id, args[:run_id])
    |> entity(:workflow_id, args[:workflow_id])
    |> entity(:project_id, args[:project_id])
    |> entity(:started_by, args[:started_by])
  end

  defp only_levels(query, [_level | _more] = levels),
    do: Ash.Query.filter(query, level in ^Enum.map(levels, &level_atom/1))

  defp only_levels(query, _every_level), do: query

  @doc "Keeps the lines of `level` and up."
  @spec keep_levels(Ash.Query.t(), atom() | String.t() | nil) :: Ash.Query.t()
  def keep_levels(query, level) when level in [nil, "", :debug, "debug"], do: query

  def keep_levels(query, level) do
    levels = from_level(level)
    Ash.Query.filter(query, level in ^levels)
  end

  @doc """
  Keeps the lines of `sources`: one source, a list of them, or their words joined by commas
  (`"run,step"`). nil, or no source it knows, keeps every source. A source a plugin added keeps the
  lines whose kind starts with its key and a dot, and "System" none of those; `receipt` alone keeps
  no run's line (a receipt is not one).
  """
  @spec keep_source(Ash.Query.t(), atom() | String.t() | [atom() | String.t()] | nil) ::
          Ash.Query.t()
  def keep_source(query, sources) do
    case source_list(sources) do
      [] -> query
      picked -> Ash.Query.filter(query, ^any_source(picked))
    end
  end

  defp any_source(picked) do
    added = LogSources.keys()

    picked
    |> Enum.map(&of_source(&1, added))
    |> Enum.reduce(fn one, others -> Ash.Expr.expr(^others or ^one) end)
  end

  defp of_source(:system, added) do
    Enum.reduce(added, Ash.Expr.expr(source == :system), fn key, kept ->
      Ash.Expr.expr(^kept and not string_starts_with(kind, ^LogSources.prefix(key)))
    end)
  end

  defp of_source(key, added) do
    case key in added do
      true -> Ash.Expr.expr(string_starts_with(kind, ^LogSources.prefix(key)))
      false -> Ash.Expr.expr(source == ^key)
    end
  end

  @doc "The sources `sources` names, as `keep_source/2` reads them."
  @spec source_list(term()) :: [atom()]
  def source_list(sources) when is_list(sources),
    do: sources |> Enum.map(&source_atom/1) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  def source_list(sources) when is_binary(sources),
    do: sources |> String.split(",", trim: true) |> source_list()

  def source_list(source) when is_atom(source) and not is_nil(source), do: source_list([source])
  def source_list(_none), do: []

  @doc "Keeps the lines every word of `text` finds (see the moduledoc)."
  @spec search(Ash.Query.t(), String.t() | nil) :: Ash.Query.t()
  def search(query, text), do: Reads.words(query, text, &word/2)

  defp word("tr-" <> tail, query) when byte_size(tail) >= 4 do
    like = "%" <> Value.escape_like(String.downcase(tail))
    Ash.Query.filter(query, like(fragment("(?)::text", run_id), ^like))
  end

  defp word(word, query) do
    like = "%" <> Value.escape_like(word) <> "%"
    text = Ash.Expr.expr(ilike(message, ^like) or ilike(workflow_name, ^like))

    case Helpers.run_number(word) do
      nil -> Ash.Query.filter(query, ^text)
      number -> Ash.Query.filter(query, run_number == ^number or ^text)
    end
  end

  defp by(query, "person"), do: Ash.Query.filter(query, by_person)
  defp by(query, "agent"), do: Ash.Query.filter(query, source == :agent)

  defp by(query, "system"),
    do: Ash.Query.filter(query, is_nil(run_id) and source != :agent)

  defp by(query, "engine"),
    do: Ash.Query.filter(query, not by_person and not is_nil(run_id) and source != :agent)

  defp by(query, _anyone), do: query

  defp one_site(query, site_id) when is_binary(site_id) and site_id != "",
    do: Ash.Query.filter(query, site_id == ^site_id)

  defp one_site(query, _site_id), do: query

  defp entity(query, _name, value) when value in [nil, ""], do: query
  defp entity(query, :run_id, id), do: Ash.Query.filter(query, run_id == ^id)
  defp entity(query, :workflow_id, id), do: Ash.Query.filter(query, workflow_id == ^id)
  defp entity(query, :project_id, id), do: Ash.Query.filter(query, project_id == ^id)

  defp entity(query, :started_by, kind) do
    case Enum.find(@started_by, &(to_string(&1) == to_string(kind))) do
      nil -> query
      kind -> Ash.Query.filter(query, started_by_kind == ^kind)
    end
  end
end
