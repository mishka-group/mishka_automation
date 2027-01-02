# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.SiteLimits do
  @moduledoc """
  The limits a site keeps for its Automation, the rows of the Limits part of the Settings page
  (#31). Each row is one value in the core's settings (`MishkaCmsCore.Settings`), for one site, or
  for every site when a master sets it on All sites; `MishkaAutomation.Settings.Defaults` reads them between
  the app config and the `automation:limits` event, so the engine keeps them.

  Automation's own rows, in the design's order:

  | Row | Setting | Shown in | Read by |
  |---|---|---|---|
  | Rounds in one AI agent step | `automation.ai.max_rounds` | rounds, 1 to 20 | an agent step before each new turn (`agent_rounds/1`); a step's own "Most rounds" may be lower |
  | Model calls one message to the assistant may make | `automation.assistant.max_calls` | calls, 1 to 20 | the assistant's run before each model call (`MishkaAutomation.AI.Assistant`, `assistant_calls/1`); "Rounds in one AI agent step" holds when it is lower |
  | Most one message to the assistant may cost | `automation.assistant.max_cost_cents` | US cents, 1 to 1,000 | the assistant's run before each model call (`MishkaAutomation.AI.Assistant`, `assistant_cost/1`) |
  | Items in one loop | `automation.groups.max_items` | items | a workflow as it is published, for a group that sets none |
  | Fix rounds after a failed check | `automation.checks.fix_rounds` | rounds | `MishkaAutomation.Engine.StepChecks` |
  | Longest run | `automation.runs.max_seconds` | hours, 0 is no limit | a run as it starts; caps a workflow's own |
  | Runs at once on this site ("on each site" on All sites) | `automation.runs.at_once` | runs | a run as it starts: over it, the run waits its turn (`held`) |
  | Steps at once on this site ("on each site" on All sites) | `automation.runs.steps_at_once` | steps | a run's or a branch's job as it starts: over it, the job snoozes a few seconds (`MishkaAutomation.Engine.Limits.room/1`). A step that waits for a model is none of them |
  | Model calls at once on this site ("on each site" on All sites) | `automation.ai.calls_at_once` | model calls, 1 to 500 | the same, for the agents and AI steps that wait for a model (`MishkaAutomation.Engine.Lane`) |
  | Model calls at once on each server (on All sites only) | `automation.calls.node_at_once` | model calls, 1 to 1,000 | the limit of the call lane's queue on each server (`MishkaAutomation.Engine.CallCap`), every site together |
  | Workflows that start each other | `automation.runs.event_depth` | workflows in a row, 0 to 10 | a CMS event a run caused (`MishkaAutomation.Engine.Origin`): deeper, it starts nothing |
  | Refused calls before runs are skipped | `automation.runs.refused_before_skip` | refusals in a row, 1 to 100 | a connection refused to a workflow's runs (`MishkaAutomation.Connection.Skips`): that many in a row, its triggers' starts are skipped; a workflow's own wins |
  | A decision card ends after | `automation.cards.ends_after` | hours | a card as it is given (`MishkaAutomation.Decisions.Settings`) |
  | Keep the journal for | `automation.journal.days` | days | the nightly trim of `MishkaAutomation.RunEvent` |
  | Keep agent receipts for | `automation.receipts.days` | days, 1 to 90 | the nightly purge of `MishkaAutomation.Receipt` |
  | Remove the evidence of agent receipts after | `automation.receipts.evidence_days` | days, 1 to 90 | the same nightly job: the summary of a receipt stays until the receipt goes |
  | Days an archived workflow with runs waits before it can be deleted | `automation.workflows.delete_after_days` | days, 0 to 730 | a site admin's Delete (`MishkaAutomation.Resources.Validations.MayDelete`); a master deletes at once |
  | Keep eval results for | `automation.evals.keep_days` | days | `MishkaAutomation.EvalResult`'s nightly purge |
  | Evals may spend at most a month | `automation.evals.month_cap` | US dollars, 1 to 1,000 | each run that pays a model, before it asks (`MishkaAutomation.Evals.Month`) |
  | Keep a removed eval case for | `automation.evals.case_keep_days` | days, 7 to 365 | the same nightly purge: until then Undo brings the case back (`MishkaAutomation.EvalCase :bring_back`) |
  | Hub calls each minute, per caller | `automation.hub.calls_per_minute` | calls | a hub call as it passes the door (`MishkaAutomation.Hub.Call`); a key's own limit may be lower |
  | Hub messages each minute, per caller | `automation.hub.messages_per_minute` | messages | every message of a signed-in agent at the hub's door (`MishkaAutomation.Hub.Call.message_room/3`); never under twice the calls above |
  | Questions of one access key that wait | `automation.hub.waiting_per_key` | cards | a hub call that asks a person first, before its card opens |
  | Questions of one person's agents that wait | `automation.hub.waiting_per_person` | cards | the same |
  | Starts in one workflow | `automation.groups.max_starts` | starts | a workflow as it is published: its triggers, each with its own line |
  | Count time waiting for a person | `automation.runs.count_waiting` | on or off | a run as it starts |
  | Always ask before mail with words from outside to people of this site | `automation.guard.ask_own_mail` | on or off; off: the workflow's level decides | a step that writes only to people of the site, before it runs (`MishkaAutomation.Guard.Floor`, `own_mail_asks?/1`) |
  | Run Lua scripts | `automation.scripts.enabled` | on or off | a Run a Lua script step as it runs (`MishkaAutomation.Script`) |
  | Longest Lua script | `automation.scripts.max_ms` | seconds, 1 to 10 | a Run a Lua script step as it runs; a step may ask for less |
  | Memory of one Lua script | `automation.scripts.max_mb` | MB, 2 to 64 | a Run a Lua script step as it runs; a step may ask for less |
  | Pieces each Knowledge search arm answers | `automation.knowledge.candidates` | pieces, 50 to 200 | a search as it runs its arms (`MishkaAutomation.Knowledge.Search`) |
  | Candidates the meaning index looks at | `automation.knowledge.ef_search` | candidates, 40 to 1,000 | the meaning arm's HNSW scan (`hnsw.ef_search`, `MishkaAutomation.Knowledge.Retriever.Meaning`) |
  | Keep the Knowledge search log for | `automation.knowledge.search_days` | days, 30 to 730 | the nightly purge of `MishkaAutomation.KnowledgeSearch` |
  | Closest a meaning hit must be | `automation.knowledge.meaning_floor` | percent, 0 to 90 | the meaning arm: a piece less close is not a hit (`MishkaAutomation.Knowledge.Retriever.Meaning`) |
  | Largest web page to read | `automation.knowledge.page_bytes` | KB, 500 to 5,000 | each page a person, a source or a step reads as HTML (`MishkaAutomation.Html`), once a run |
  | How much exact words count | `automation.knowledge.words_weight` | percent, 0 to 200 | search's fusion (`MishkaAutomation.Knowledge.Search`); three times as much for a question that names something exactly |
  | Letters of lessons a step reads | `automation.learning.letters` | letters, 500 to 20,000 | an AI step before it asks and a coding task as it is made (`MishkaAutomation.Learning.LessonReach`) |

  ## Another extension's row

  Another extension adds a row on the mishka_installer event `"automation:settings:limits"`,
  handed `%{site_id: site_id, rows: rows}`; a row is a `MishkaAutomation.Settings.SiteLimits.Row` or the map
  its builder takes, and its `key` starts with `automation.` so the same settings area gates it
  (`MishkaAutomation.Hooks.AutomationSettings`). Automation's rows come first, one per `name`:

      defmodule MyExtension.CardLimit do
        use MishkaInstaller.Event.Hook, event: "automation:settings:limits", initial: %{priority: 50}

        @impl true
        def call(%{rows: rows} = data) do
          row = %{name: "my_extension.crawl_hours", key: "automation.my_extension.crawl_hours",
                  type: :integer, label: gettext_noop("Longest crawl"),
                  unit: gettext_noop("hours"), scale: 3600, min: 1, max: 72, default: 6, order: 130}

          {:reply, %{data | rows: rows ++ [row]}}
        end
      end

  A value is shown in the row's unit and stored as `value * scale` (seconds for a time in hours);
  `default` is in the row's unit.

  ## Telemetry

    * `[:mishka_cms, :automation_settings, :saved]` when a site's limits were saved or put back to
      their defaults, with the measurement `:rows` and the metadata `:site_id`, `:actor_id` and
      `:outcome` (`:saved`, `:refused` or `:reset`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Engine.CallCap
  alias MishkaAutomation.Html
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Settings.Defaults
  alias MishkaCmsCore.Runtime.Setting
  alias MishkaCmsCore.Runtime.States.SettingsState
  alias MishkaCmsCore.Settings

  @event MishkaAutomation.Events.settings_limits()
  @saved [:mishka_cms, :automation_settings, :saved]
  @journal_days "automation.journal.days"
  @journal_shipped 90
  @receipt_days "automation.receipts.days"
  @receipt_shipped 7
  @evidence_days "automation.receipts.evidence_days"
  @evidence_shipped 30
  @agent_rounds "automation.ai.max_rounds"
  @agent_rounds_shipped 12
  @assistant_calls "automation.assistant.max_calls"
  @assistant_calls_shipped 12
  # The most an Agent step takes (`MishkaAutomation.AI.StepType.Agent.Settings`, `rounds`).
  @assistant_calls_top 20
  @assistant_cost "automation.assistant.max_cost_cents"
  @assistant_cost_shipped 30
  @fix_rounds "automation.checks.fix_rounds"
  @fix_rounds_shipped 2
  @eval_days "automation.evals.keep_days"
  @eval_shipped 365
  # Not obeyed yet (TODO.md, Settings): a removed case goes at once
  @case_days "automation.evals.case_keep_days"
  @case_shipped 90
  @eval_month "automation.evals.month_cap"
  @eval_month_shipped 5
  @hub_calls "automation.hub.calls_per_minute"
  @hub_calls_shipped 120
  @hub_messages "automation.hub.messages_per_minute"
  @hub_messages_shipped 1200
  @own_mail "automation.guard.ask_own_mail"
  @hub_waiting %{
    key: "automation.hub.waiting_per_key",
    person: "automation.hub.waiting_per_person"
  }
  @hub_waiting_shipped %{key: 20, person: 50}
  @ef_search "automation.knowledge.ef_search"
  @ef_search_shipped 100
  @candidates "automation.knowledge.candidates"
  @candidates_shipped 50
  @search_days "automation.knowledge.search_days"
  @search_days_shipped 365
  @meaning_floor "automation.knowledge.meaning_floor"
  @meaning_floor_shipped 35
  @words_weight "automation.knowledge.words_weight"
  @words_weight_shipped 50
  @lesson_letters "automation.learning.letters"
  @lesson_letters_shipped 3_000
  @lesson_letters_range 500..20_000
  @learning_month "automation.learning.month_cap"
  @learning_month_shipped 2
  @page_bytes "automation.knowledge.page_bytes"
  # What a page is fetched with at most (`MishkaAutomation.Knowledge.Source.Link`).
  @page_bytes_top 5_000_000

  defmodule Row do
    @moduledoc """
    One limit of a site, as the Settings page draws it:

      * `name` - unique among the rows; an extension's starts with its name and a dot
      * `key` - the setting it is kept under, starting with `automation.`
      * `type` - `:integer` or `:boolean`
      * `label`, `note`, `unit` - marked with `gettext_noop/1`, translated where drawn
      * `scale` - what one of `unit` is in the stored value (`3600` for hours kept as seconds)
      * `min`, `max` - the range a person may type, in `unit`
      * `default` - the value the engine ships with, in `unit`
      * `clearable` - true when the box may be left empty: empty removes the site's own value, so
        it reads every site's, or what the engine ships with, again; else empty is refused
      * `order` - where it sits, low first
    """
    use GuardedStruct

    guardedstruct do
      field(:name, String.t(), enforce: true, derives: "validate(string, not_empty)")

      field(:key, String.t(),
        enforce: true,
        derives: "validate(string, not_empty)"
      )

      field(:type, atom(), enforce: true, derives: "validate(enum=Atom[integer::boolean])")
      field(:label, String.t(), enforce: true, derives: "validate(string, not_empty)")
      field(:note, String.t())
      field(:unit, String.t())
      field(:scale, integer(), default: 1, derives: "validate(integer, min_len=1)")
      field(:min, integer())
      field(:max, integer())
      field(:default, any())
      field(:clearable, boolean(), default: false, derives: "validate(boolean)")
      field(:order, integer(), default: 100, derives: "validate(integer)")
    end
  end

  @doc "The event another extension adds a row on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The telemetry event of a save, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  @doc "The settings key of how many days the journal is kept."
  @spec journal_key() :: String.t()
  def journal_key, do: @journal_days

  @doc "How many days `site_id` keeps a run's journal and its steps' logs."
  @spec journal_days(String.t() | nil) :: pos_integer()
  def journal_days(site_id) do
    case Settings.get(@journal_days, nil, site_id) do
      days when is_integer(days) and days > 0 -> days
      _unset -> @journal_shipped
    end
  end

  @doc "The settings key of whether mail with words from outside to the site's own people always asks first."
  @spec own_mail_key() :: String.t()
  def own_mail_key, do: @own_mail

  @doc """
  Whether a step that read words from outside and writes only to people of `site_id` asks a person at every
  level. Off unless the site turned it on: its level decides. No query.
  """
  @spec own_mail_asks?(String.t() | nil) :: boolean()
  def own_mail_asks?(site_id), do: Settings.get(@own_mail, false, site_id) == true

  @doc "The settings key of how many days agent receipts are kept."
  @spec receipt_key() :: String.t()
  def receipt_key, do: @receipt_days

  @doc "How many days `site_id` keeps its saved agent receipts (`MishkaAutomation.Receipt`)."
  @spec receipt_days(String.t() | nil) :: pos_integer()
  def receipt_days(site_id) do
    case Settings.get(@receipt_days, nil, site_id) do
      days when is_integer(days) and days > 0 -> days
      _unset -> @receipt_shipped
    end
  end

  @doc "The settings key of how many days a kept receipt keeps its evidence."
  @spec receipt_evidence_key() :: String.t()
  def receipt_evidence_key, do: @evidence_days

  @doc "How many days `site_id` keeps the evidence of a saved agent receipt; its summary stays longer."
  @spec receipt_evidence_days(String.t() | nil) :: pos_integer()
  def receipt_evidence_days(site_id) do
    case Settings.get(@evidence_days, nil, site_id) do
      days when is_integer(days) and days > 0 -> days
      _unset -> @evidence_shipped
    end
  end

  @doc """
  The most rounds (model calls) one AI agent step of `site_id` may take: its own "Most rounds"
  holds only when it is lower (`MishkaAutomation.AI.StepType.Agent.Turn.cap/3`).
  """
  @spec agent_rounds(String.t() | nil) :: pos_integer()
  def agent_rounds(site_id) do
    case Settings.get(@agent_rounds, nil, site_id) do
      rounds when is_integer(rounds) and rounds > 0 -> rounds
      _unset -> @agent_rounds_shipped
    end
  end

  @doc """
  How often a step of `site_id` whose check failed is asked to fix it before a person decides
  (`MishkaAutomation.Engine.StepChecks`): 2 unless set, 0 for never.
  """
  @spec fix_rounds(String.t() | nil) :: non_neg_integer()
  def fix_rounds(site_id) do
    case Settings.get(@fix_rounds, nil, site_id) do
      rounds when is_integer(rounds) and rounds >= 0 -> rounds
      _unset -> @fix_rounds_shipped
    end
  end

  @doc """
  The most model calls one message to the assistant of `site_id` may make
  (`MishkaAutomation.AI.Assistant`): 12 unless set, never more than 20.
  """
  @spec assistant_calls(String.t() | nil) :: pos_integer()
  def assistant_calls(site_id) do
    case Settings.get(@assistant_calls, nil, site_id) do
      calls when is_integer(calls) and calls > 0 -> min(calls, @assistant_calls_top)
      _unset -> @assistant_calls_shipped
    end
  end

  @doc """
  The most one message to the assistant of `site_id` may cost, in US dollars
  (`MishkaAutomation.AI.Assistant`): 0.30 unless set.
  """
  @spec assistant_cost(String.t() | nil) :: float()
  def assistant_cost(site_id) do
    case Settings.get(@assistant_cost, nil, site_id) do
      cents when is_integer(cents) and cents > 0 -> cents / 100
      _unset -> @assistant_cost_shipped / 100
    end
  end

  @doc "How many calls a minute one caller of `site_id`'s MCP hub may make (`MishkaAutomation.Hub.Call`)."
  @spec hub_calls(String.t() | nil) :: pos_integer()
  def hub_calls(site_id) do
    case Settings.get(@hub_calls, nil, site_id) do
      calls when is_integer(calls) and calls > 0 -> calls
      _unset -> @hub_calls_shipped
    end
  end

  @doc """
  How many messages a minute one signed-in caller of `site_id`'s MCP hub may send, of any kind: a
  list of tools or a connect counts as a call does (`MishkaAutomation.Hub.Call.message_room/3`).
  Never under twice `hub_calls/1`, so a site that lets an agent call more needs no second setting.
  """
  @spec hub_messages(String.t() | nil) :: pos_integer()
  def hub_messages(site_id) do
    set =
      case Settings.get(@hub_messages, nil, site_id) do
        messages when is_integer(messages) and messages > 0 -> messages
        _unset -> @hub_messages_shipped
      end

    max(set, 2 * hub_calls(site_id))
  end

  @doc """
  How many questions of `site_id`'s MCP hub may wait for a person at once, for one key and for one
  person (`MishkaAutomation.Hub.Call`).
  """
  @spec hub_waiting(String.t() | nil) :: %{key: pos_integer(), person: pos_integer()}
  def hub_waiting(site_id) do
    Map.new(@hub_waiting, fn {of, key} ->
      case Settings.get(key, nil, site_id) do
        most when is_integer(most) and most > 0 -> {of, most}
        _unset -> {of, @hub_waiting_shipped[of]}
      end
    end)
  end

  @doc """
  How many candidates the HNSW index of `site_id`'s live embedding space looks at in one search
  (`hnsw.ef_search`, `MishkaAutomation.Knowledge.Retriever.Meaning`): more finds a closer match
  and reads more of the index. Never below the candidates each arm answers.
  """
  @spec knowledge_ef_search(String.t() | nil) :: pos_integer()
  def knowledge_ef_search(site_id) do
    case Settings.get(@ef_search, nil, site_id) do
      set when is_integer(set) and set > 0 -> max(set, knowledge_candidates(site_id))
      _unset -> max(@ef_search_shipped, knowledge_candidates(site_id))
    end
  end

  @doc """
  How many pieces each arm of a search of `site_id` answers before they are fused
  (`MishkaAutomation.Knowledge.Search`), at least the hits a search answers (50).
  """
  @spec knowledge_candidates(String.t() | nil) :: pos_integer()
  def knowledge_candidates(site_id) do
    case Settings.get(@candidates, nil, site_id) do
      set when is_integer(set) and set > 0 -> max(set, 50)
      _unset -> @candidates_shipped
    end
  end

  @doc "The settings key of how many days eval results are kept."
  @spec eval_key() :: String.t()
  def eval_key, do: @eval_days

  @doc "How many days `site_id` keeps the results of its eval runs (`MishkaAutomation.EvalResult`)."
  @spec eval_days(String.t() | nil) :: pos_integer()
  def eval_days(site_id) do
    case Settings.get(@eval_days, nil, site_id) do
      days when is_integer(days) and days > 0 -> days
      _unset -> @eval_shipped
    end
  end

  @doc "How many days `site_id` keeps a removed example of an eval suite (`MishkaAutomation.EvalCase`)."
  @spec case_days(String.t() | nil) :: pos_integer()
  def case_days(site_id) do
    case Settings.get(@case_days, nil, site_id) do
      days when is_integer(days) and days > 0 -> days
      _unset -> @case_shipped
    end
  end

  @doc "What the evals of `site_id` may spend in a month, in US dollars (`MishkaAutomation.Evals.Month`)."
  @spec eval_month(String.t() | nil) :: Decimal.t()
  def eval_month(site_id) do
    case Settings.get(@eval_month, nil, site_id) do
      dollars when is_integer(dollars) and dollars > 0 -> Decimal.new(dollars)
      _unset -> Decimal.new(@eval_month_shipped)
    end
  end

  @doc "How many days `site_id` keeps its search log (`MishkaAutomation.KnowledgeSearch`)."
  @spec knowledge_search_days(String.t() | nil) :: pos_integer()
  def knowledge_search_days(site_id) do
    case Settings.get(@search_days, nil, site_id) do
      days when is_integer(days) and days > 0 -> days
      _unset -> @search_days_shipped
    end
  end

  @doc """
  The least strength, 0 to 0.9, a piece the meaning arm of `site_id` finds must have to be a hit
  (`MishkaAutomation.Knowledge.Retriever.Meaning`): 0.35 unless set.
  """
  @spec knowledge_meaning_floor(String.t() | nil) :: float()
  def knowledge_meaning_floor(site_id) do
    case Settings.get(@meaning_floor, nil, site_id) do
      set when is_integer(set) and set >= 0 -> min(set, 90) / 100
      _unset -> @meaning_floor_shipped / 100
    end
  end

  @doc """
  The weight of the words arm beside the meaning arm's 1 in a hybrid search of `site_id`
  (`MishkaAutomation.Knowledge.Search`), 0 to 2: 0.5 unless set.
  """
  @spec knowledge_words_weight(String.t() | nil) :: float()
  def knowledge_words_weight(site_id) do
    case Settings.get(@words_weight, nil, site_id) do
      set when is_integer(set) and set >= 0 -> min(set, 200) / 100
      _unset -> @words_weight_shipped / 100
    end
  end

  @doc """
  The most letters of approved lessons one AI step or one coding task of `site_id` reads
  (`MishkaAutomation.Learning.LessonReach`): 3,000 unless set.
  """
  @spec lesson_letters(String.t() | nil) :: pos_integer()
  def lesson_letters(site_id) do
    least..most//_ = @lesson_letters_range

    case Settings.get(@lesson_letters, nil, site_id) do
      set when is_integer(set) -> set |> max(least) |> min(most)
      _unset -> @lesson_letters_shipped
    end
  end

  @doc """
  What writing lessons may spend in a month on `site_id`, in US dollars
  (`MishkaAutomation.Learning.Writer`): 2 unless set, and 0 switches it off.
  """
  @spec learning_month(String.t() | nil) :: Decimal.t()
  def learning_month(site_id) do
    case Settings.get(@learning_month, nil, site_id) do
      dollars when is_integer(dollars) and dollars >= 0 -> Decimal.new(dollars)
      _unset -> Decimal.new(@learning_month_shipped)
    end
  end

  @doc """
  How many bytes a web page or an uploaded one may have to be read for `site_id` (`MishkaAutomation.Html`): 1 MB unless
  set, never more than 5 MB. Asked once for a run or a crawl, not for each page.
  """
  @spec page_bytes(String.t() | nil) :: pos_integer()
  def page_bytes(site_id) do
    case Settings.get(@page_bytes, nil, site_id) do
      bytes when is_integer(bytes) and bytes > 0 -> min(bytes, @page_bytes_top)
      _unset -> Html.most_bytes()
    end
  end

  @doc "Every row of `site_id`'s limits: Automation's first, then each extension's, by `order`."
  @spec rows(String.t() | nil) :: [Row.t()]
  def rows(site_id \\ nil) do
    added =
      case MishkaInstaller.Event.Hook.call(@event, %{site_id: site_id, rows: []}) do
        %{rows: rows} when is_list(rows) -> rows
        _nothing -> []
      end

    (own(site_id) ++ each_server(site_id) ++ Enum.flat_map(added, &built/1))
    |> Enum.uniq_by(& &1.name)
    |> Enum.sort_by(&{&1.order, &1.name})
  end

  defp built(%Row{} = row), do: row |> Map.from_struct() |> built()

  defp built(%{} = entry) do
    case Row.builder(entry) do
      {:ok, %Row{key: "automation." <> _rest} = row} ->
        [row]

      {:ok, row} ->
        Logger.warning("dropped a limit row whose key is not Automation's: #{inspect(row.key)}")
        []

      {:error, errors} ->
        Logger.warning(
          "dropped a malformed limit row #{Raised.entry(entry)}: #{Raised.kinds(errors)}"
        )

        []
    end
  end

  defp built(_entry) do
    Logger.warning("dropped a malformed limit row that is no map")
    []
  end

  defp own(site_id) do
    shipped = Defaults.shipped()
    keys = Defaults.setting_keys()

    [
      %Row{
        name: "agent_rounds",
        key: @agent_rounds,
        type: :integer,
        label: gettext_noop("Rounds in one AI agent step"),
        note: gettext_noop("then the step stops and says why"),
        unit: gettext_noop("rounds"),
        min: 1,
        max: 20,
        default: @agent_rounds_shipped,
        order: 10
      },
      %Row{
        name: "assistant_calls",
        key: @assistant_calls,
        type: :integer,
        label: gettext_noop("Model calls one message to the assistant may make"),
        note: gettext_noop("then it stops and says so; what it changed stays"),
        unit: gettext_noop("calls"),
        min: 1,
        max: @assistant_calls_top,
        default: @assistant_calls_shipped,
        order: 14
      },
      %Row{
        name: "assistant_cost",
        key: @assistant_cost,
        type: :integer,
        label: gettext_noop("Most one message to the assistant may cost"),
        note: gettext_noop("then it stops and says so; what it changed stays"),
        unit: gettext_noop("US cents"),
        min: 1,
        max: 1000,
        default: @assistant_cost_shipped,
        order: 15
      },
      %Row{
        name: "loop_items",
        key: keys.max_items,
        type: :integer,
        label: gettext_noop("Items in one loop"),
        note: gettext_noop("every loop has a cap"),
        unit: gettext_noop("items"),
        min: 1,
        max: shipped.ceilings.max_items,
        default: shipped.groups.max_items,
        order: 20
      },
      %Row{
        name: "fix_rounds",
        key: @fix_rounds,
        type: :integer,
        label: gettext_noop("Fix rounds after a failed check"),
        note: gettext_noop("then a person takes over"),
        unit: gettext_noop("rounds"),
        min: 0,
        max: 5,
        default: @fix_rounds_shipped,
        order: 30
      },
      %Row{
        name: "longest_run",
        key: keys.max_seconds,
        type: :integer,
        label: gettext_noop("Longest run"),
        note: gettext_noop("a waiting decision does not count"),
        unit: gettext_noop("hours"),
        scale: 3600,
        min: 0,
        max: 720,
        default: div(shipped.runs.max_seconds, 3600),
        order: 40
      },
      %Row{
        name: "at_once",
        key: keys.at_once,
        type: :integer,
        label: at_once_label(site_id),
        note: gettext_noop("the automation job queue"),
        unit: gettext_noop("runs"),
        min: 1,
        max: 200,
        default: shipped.runs.at_once,
        order: 50
      },
      %Row{
        name: "steps_at_once",
        key: keys.steps_at_once,
        type: :integer,
        label: steps_at_once_label(site_id),
        note: gettext_noop("one site's slow steps never take every place of the run queue"),
        unit: gettext_noop("steps"),
        min: 1,
        max: 200,
        default: shipped.runs.steps_at_once,
        order: 55
      },
      %Row{
        name: "calls_at_once",
        key: keys.calls_at_once,
        type: :integer,
        label: calls_at_once_label(site_id),
        note:
          gettext_noop(
            "agents and AI steps that wait for a model; each still counts as a run of its workflow and of the site"
          ),
        unit: gettext_noop("model calls"),
        min: 1,
        max: 500,
        default: shipped.runs.calls_at_once,
        order: 56
      },
      %Row{
        name: "event_depth",
        key: keys.event_depth,
        type: :integer,
        label: gettext_noop("Workflows that start each other"),
        note:
          gettext_noop(
            "a change a run makes starts other workflows at most this many in a row; never its own"
          ),
        unit: gettext_noop("workflows in a row"),
        min: 0,
        max: shipped.ceilings.event_depth,
        default: shipped.runs.event_depth,
        order: 56
      },
      %Row{
        name: "refused_before_skip",
        key: keys.refused_before_skip,
        type: :integer,
        label: gettext_noop("Refused calls before runs are skipped"),
        note:
          gettext_noop(
            "a connection refused this many times in a row to a workflow's runs skips that workflow's starts until it works again; a workflow may set its own"
          ),
        unit: gettext_noop("refusals in a row"),
        min: 1,
        max: 100,
        default: shipped.runs.refused_before_skip,
        order: 57
      },
      %Row{
        name: "card_hours",
        key: MishkaAutomation.Decisions.Settings.keys().ends_after,
        type: :integer,
        label: gettext_noop("A decision card ends after"),
        note:
          gettext_noop(
            "then the step does what it is set to do for no answer; the same value as in Decisions, \"Reminders and end times\""
          ),
        unit: gettext_noop("hours"),
        min: 1,
        max: 720,
        default: MishkaAutomation.Decisions.Settings.defaults().ends_after,
        order: 60
      },
      %Row{
        name: "journal_days",
        key: @journal_days,
        type: :integer,
        label: gettext_noop("Keep the journal for"),
        note: gettext_noop("run rows stay, step details are trimmed"),
        unit: gettext_noop("days"),
        min: 7,
        max: 730,
        default: @journal_shipped,
        order: 70
      },
      %Row{
        name: "receipt_days",
        key: @receipt_days,
        type: :integer,
        label: gettext_noop("Keep agent receipts for"),
        note: gettext_noop("what the CMS verified of an operation; at most 50,000 a site"),
        unit: gettext_noop("days"),
        min: 1,
        max: 90,
        default: @receipt_shipped,
        order: 75
      },
      %Row{
        name: "receipt_evidence_days",
        key: @evidence_days,
        type: :integer,
        label: gettext_noop("Remove the evidence of agent receipts after"),
        note:
          gettext_noop(
            "the summary stays: what ran, its status, when, and the stage that stopped it"
          ),
        unit: gettext_noop("days"),
        min: 1,
        max: 90,
        default: @evidence_shipped,
        order: 76
      },
      %Row{
        name: "delete_after_days",
        key: keys.delete_after_days,
        type: :integer,
        label: gettext_noop("Days an archived workflow with runs waits before it can be deleted"),
        note:
          gettext_noop(
            "one that never ran is deleted at once; a master may delete it at once, with its runs"
          ),
        unit: gettext_noop("days"),
        min: 0,
        max: 730,
        default: shipped.workflows.delete_after_days,
        order: 77
      },
      %Row{
        name: "eval_month",
        key: @eval_month,
        type: :integer,
        label: gettext_noop("Evals may spend at most a month"),
        note:
          gettext_noop(
            "then no suite asks a model until the next month, and a publish is not checked"
          ),
        unit: gettext_noop("USD"),
        min: 1,
        max: 1000,
        default: @eval_month_shipped,
        order: 79
      },
      %Row{
        name: "eval_days",
        key: @eval_days,
        type: :integer,
        label: gettext_noop("Keep eval results for"),
        note: gettext_noop("the results of every run of a suite"),
        unit: gettext_noop("days"),
        min: 30,
        max: 730,
        default: @eval_shipped,
        order: 80
      },
      %Row{
        name: "case_days",
        key: @case_days,
        type: :integer,
        label: gettext_noop("Keep a removed eval case for"),
        note: gettext_noop("then it is gone for good"),
        unit: gettext_noop("days"),
        min: 7,
        max: 365,
        default: @case_shipped,
        order: 90
      },
      %Row{
        name: "hub_calls",
        key: @hub_calls,
        type: :integer,
        label: gettext_noop("Hub calls each minute, per caller"),
        note: gettext_noop("then a clear refusal with the time to wait"),
        unit: gettext_noop("calls"),
        min: 10,
        max: 6000,
        default: @hub_calls_shipped,
        order: 100
      },
      %Row{
        name: "hub_messages",
        key: @hub_messages,
        type: :integer,
        label: gettext_noop("Hub messages each minute, per caller"),
        note:
          gettext_noop(
            "calls, lists of tools and the rest together; never under twice the calls above"
          ),
        unit: gettext_noop("messages"),
        min: 60,
        max: 60_000,
        default: @hub_messages_shipped,
        order: 101
      },
      %Row{
        name: "hub_waiting_key",
        key: @hub_waiting.key,
        type: :integer,
        label: gettext_noop("Questions of one access key that wait"),
        note:
          gettext_noop(
            "cards its agent opened and nobody answered; one more is refused, and none is dropped"
          ),
        unit: gettext_noop("cards"),
        min: 1,
        max: 500,
        default: @hub_waiting_shipped.key,
        order: 102
      },
      %Row{
        name: "hub_waiting_person",
        key: @hub_waiting.person,
        type: :integer,
        label: gettext_noop("Questions of one person's agents that wait"),
        note: gettext_noop("over all the access keys and sign-ins that act as them"),
        unit: gettext_noop("cards"),
        min: 1,
        max: 1000,
        default: @hub_waiting_shipped.person,
        order: 104
      },
      %Row{
        name: "starts",
        key: keys.max_starts,
        type: :integer,
        label: gettext_noop("Starts in one workflow"),
        note:
          gettext_noop("each trigger starts its own line; a workflow with more is not published"),
        unit: gettext_noop("starts"),
        min: 1,
        max: shipped.ceilings.max_starts,
        default: shipped.groups.max_starts,
        order: 110
      },
      %Row{
        name: "count_waiting",
        key: keys.count_waiting,
        type: :boolean,
        label: gettext_noop("Count time waiting for a person"),
        note: gettext_noop("off: a run's time stands still while a card waits"),
        default: shipped.runs.count_waiting,
        order: 120
      },
      %Row{
        name: "own_mail",
        key: @own_mail,
        type: :boolean,
        label:
          gettext_noop("Always ask before mail with words from outside to people of this site"),
        note: gettext_noop("off: the level decides; the email says which part came from outside"),
        default: false,
        order: 125
      },
      %Row{
        name: "scripts_on",
        key: MishkaAutomation.Script.enabled_key(),
        type: :boolean,
        label: gettext_noop("Run Lua scripts"),
        note: gettext_noop("off: every Run a Lua script step fails, and says so"),
        default: true,
        order: 130
      },
      %Row{
        name: "script_seconds",
        key: keys.script_ms,
        type: :integer,
        label: gettext_noop("Longest Lua script"),
        note: gettext_noop("then the script is stopped and its step fails"),
        unit: gettext_noop("seconds"),
        scale: 1000,
        min: 1,
        max: div(shipped.ceilings.script_ms, 1000),
        default: div(shipped.scripts.max_ms, 1000),
        order: 140
      },
      %Row{
        name: "script_memory",
        key: keys.script_mb,
        type: :integer,
        label: gettext_noop("Memory of one Lua script"),
        note: gettext_noop("then the script is stopped and its step fails"),
        unit: gettext_noop("MB"),
        min: 2,
        max: shipped.ceilings.script_mb,
        default: shipped.scripts.max_mb,
        order: 150
      },
      %Row{
        name: "memory_at_once",
        key: keys.memory_at_once,
        type: :integer,
        label: memory_at_once_label(site_id),
        note:
          gettext_noop(
            "on all servers together, for the workflows that run in memory; a start past it is refused with 429, or runs durable when its workflow says so"
          ),
        unit: gettext_noop("runs"),
        min: 1,
        max: Defaults.memory_share(shipped.ceilings),
        default: min(shipped.memory.at_once, Defaults.memory_share(shipped.ceilings)),
        order: 160
      },
      %Row{
        name: "memory_per_second",
        key: keys.memory_per_second,
        type: :integer,
        label: gettext_noop("Memory runs started in a second"),
        note:
          gettext_noop(
            "on all servers together; past it a start is refused with 429, or runs durable"
          ),
        unit: gettext_noop("starts"),
        min: 1,
        max: Map.get(shipped.ceilings, :memory_per_second, 20_000),
        default: shipped.memory.per_second,
        order: 170
      },
      %Row{
        name: "answer_max_ms",
        key: keys.answer_max_ms,
        type: :integer,
        label: gettext_noop("Longest wait for a workflow's answer"),
        note:
          gettext_noop(
            "how long a save or a publish may wait for a workflow that answers it; then what its trigger says for that case happens"
          ),
        unit: gettext_noop("milliseconds"),
        min: 50,
        max: answer_ceiling(site_id, shipped),
        default: shipped.memory.answer_max_ms,
        order: 175
      },
      %Row{
        name: "knowledge_candidates",
        key: @candidates,
        type: :integer,
        label: gettext_noop("Pieces each Knowledge search arm answers"),
        note:
          gettext_noop(
            "the words arm and the meaning arm each answer this many before they are fused"
          ),
        unit: gettext_noop("pieces"),
        min: 50,
        max: 200,
        default: @candidates_shipped,
        order: 180
      },
      %Row{
        name: "knowledge_ef_search",
        key: @ef_search,
        type: :integer,
        label: gettext_noop("Candidates the meaning index looks at"),
        note:
          gettext_noop(
            "more finds closer matches on a large site and reads more of its index; never fewer than the pieces each arm answers"
          ),
        unit: gettext_noop("candidates"),
        min: 40,
        max: 1000,
        default: @ef_search_shipped,
        order: 190
      },
      %Row{
        name: "knowledge_search_days",
        key: @search_days,
        type: :integer,
        label: gettext_noop("Keep the Knowledge search log for"),
        note:
          gettext_noop(
            "then the searches are deleted; the questions go after 30 days, a note's finds of each day stay"
          ),
        unit: gettext_noop("days"),
        min: 30,
        max: 730,
        default: @search_days_shipped,
        order: 200
      },
      %Row{
        name: "knowledge_meaning_floor",
        key: @meaning_floor,
        type: :integer,
        label: gettext_noop("Closest a meaning hit must be"),
        note:
          gettext_noop(
            "how much closer than an average note a piece must be to the question; a piece less close is not a hit"
          ),
        unit: gettext_noop("percent"),
        min: 0,
        max: 90,
        default: @meaning_floor_shipped,
        order: 210
      },
      %Row{
        name: "knowledge_words_weight",
        key: @words_weight,
        type: :integer,
        label: gettext_noop("How much exact words count"),
        note:
          gettext_noop(
            "a match in meaning counts 100; a question with a quote, a code or a number counts its words three times as much"
          ),
        unit: gettext_noop("percent"),
        min: 0,
        max: 200,
        default: @words_weight_shipped,
        order: 220
      },
      %Row{
        name: "lesson_letters",
        key: @lesson_letters,
        type: :integer,
        label: gettext_noop("Letters of lessons a step reads"),
        note:
          gettext_noop(
            "of the approved lessons in its reach, the step's own first and the site's last; the ones that do not fit are named in its log"
          ),
        unit: gettext_noop("letters"),
        min: @lesson_letters_range.first,
        max: @lesson_letters_range.last,
        default: @lesson_letters_shipped,
        order: 230
      },
      %Row{
        name: "learning_month",
        key: @learning_month,
        type: :integer,
        label: gettext_noop("Writing lessons may spend at most a month"),
        note:
          gettext_noop(
            "what the lesson writer costs, which reads what was refused or repaired; 0 switches it off"
          ),
        unit: gettext_noop("USD"),
        min: 0,
        max: 1000,
        default: @learning_month_shipped,
        order: 235
      },
      %Row{
        name: "page_bytes",
        key: @page_bytes,
        type: :integer,
        label: gettext_noop("Largest web page to read"),
        note:
          gettext_noop(
            "1000 KB is 1 MB; a longer page takes more of the server's work, so raise it only for sites you know"
          ),
        unit: gettext_noop("KB"),
        scale: 1000,
        min: 500,
        max: div(@page_bytes_top, 1000),
        default: div(Html.most_bytes(), 1000),
        order: 240
      }
    ]
  end

  # A server's limit is no site's: only a master sets it, on All sites.
  defp each_server(nil) do
    [
      %Row{
        name: "calls_on_server",
        key: CallCap.key(),
        type: :integer,
        label: gettext_noop("Model calls at once on each server"),
        note:
          gettext(
            "of every site together, about 5 MB of memory each. Advised here: {$advised}, ten for each database connection; above {$most} they wait for the database",
            advised: CallCap.advised(),
            most: CallCap.most()
          ),
        unit: gettext_noop("model calls"),
        min: 1,
        max: CallCap.ceiling(),
        default: CallCap.shipped(),
        order: 56
      }
    ]
  end

  defp each_server(_site_id), do: []

  # A site raises its own up to what every site has; past that is a master's, for every site.
  defp answer_ceiling(nil, shipped), do: Map.get(shipped.ceilings, :answer_ms, 5_000)

  defp answer_ceiling(_site_id, shipped),
    do: max(shipped.memory.answer_max_ms, Defaults.answer_max_ms(nil))

  defp memory_at_once_label(nil), do: gettext_noop("Memory runs at once on each site")
  defp memory_at_once_label(_site_id), do: gettext_noop("Memory runs at once on this site")

  defp at_once_label(nil), do: gettext_noop("Runs at once on each site")
  defp at_once_label(_site_id), do: gettext_noop("Runs at once on this site")

  defp steps_at_once_label(nil), do: gettext_noop("Steps at once on each site")
  defp steps_at_once_label(_site_id), do: gettext_noop("Steps at once on this site")

  defp calls_at_once_label(nil), do: gettext_noop("Model calls at once on each site")
  defp calls_at_once_label(_site_id), do: gettext_noop("Model calls at once on this site")

  @doc "What each row holds for `site_id`, by name, in its unit: the set value, else its default."
  @spec values([Row.t()], String.t() | nil) :: %{String.t() => term()}
  def values(rows, site_id), do: Map.new(rows, &{&1.name, value(&1, site_id)})

  @doc """
  What `reset/3` leaves in force, by row name in each row's unit: every site's values for a site,
  the ones the engine ships with for every site (`nil`).
  """
  @spec back([Row.t()], String.t() | nil) :: map()
  def back(rows, nil), do: Map.new(rows, &{&1.name, shipped(&1)})
  def back(rows, _site_id), do: values(rows, nil)

  defp shipped(%Row{type: :boolean, default: default}), do: default == true
  defp shipped(%Row{default: default}), do: default

  defp value(%Row{type: :boolean} = row, site_id) do
    case Settings.get(row.key, nil, site_id) do
      set when is_boolean(set) -> set
      _unset -> row.default == true
    end
  end

  # What applies, so the page never shows a number the hub doesn't keep to.
  defp value(%Row{key: @hub_messages}, site_id), do: hub_messages(site_id)

  defp value(%Row{} = row, site_id) do
    case Settings.get(row.key, nil, site_id) do
      set when is_integer(set) -> div(set, row.scale)
      _unset -> row.default
    end
  end

  @doc """
  What `typed` (by row name) holds, checked against `rows`: `{:ok, values}` in each row's unit, or
  `{:error, refused}`, a sentence for each row that was refused, by name. A row `typed` does not
  name is left out.
  """
  @spec check([Row.t()], map()) :: {:ok, map()} | {:error, %{String.t() => String.t()}}
  def check(rows, typed) do
    checked =
      for row <- rows, Map.has_key?(typed, row.name), into: %{} do
        {row.name, checked(row, typed[row.name])}
      end

    case for({name, {:error, message}} <- checked, into: %{}, do: {name, message}) do
      refused when map_size(refused) == 0 ->
        {:ok, Map.new(checked, fn {name, {:ok, value}} -> {name, value} end)}

      refused ->
        {:error, refused}
    end
  end

  defp checked(%Row{type: :boolean}, value), do: {:ok, value in [true, "true", "on"]}
  defp checked(%Row{clearable: true}, value) when value in [nil, ""], do: {:ok, nil}

  defp checked(%Row{} = row, value) do
    with {:ok, number} <- whole(value),
         :ok <- within(row, number) do
      {:ok, number}
    end
  end

  defp whole(value) when is_integer(value), do: {:ok, value}
  defp whole(value) when is_float(value) and trunc(value) == value, do: {:ok, trunc(value)}

  defp whole(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {number, ""} -> {:ok, number}
      _not_whole -> {:error, gettext("A whole number is needed.")}
    end
  end

  defp whole(_value), do: {:error, gettext("A whole number is needed.")}

  defp within(%Row{min: min, max: max} = row, number)
       when (is_integer(min) and number < min) or (is_integer(max) and number > max),
       do:
         {:error,
          gettext("Between {$min} and {$max} {$unit}.",
            min: min,
            max: max,
            unit: text(row.unit)
          )}

  defp within(_row, _number), do: :ok

  @doc "A row's words (`label`, `note`, `unit`) in the reader's language."
  @spec text(String.t() | nil) :: String.t()
  def text(nil), do: ""
  def text(msgid), do: Gettext.gettext(MishkaCmsCore.Gettext, msgid)

  @doc """
  Saves `typed` (by row name) for `site_id` (nil: every site's) as `actor`, after `check/2`. Only
  the rows whose value changed are written; a `clearable` row left empty loses the site's own
  value, as `reset/3` removes it. Answers `{:ok, values}`, `{:error, refused}` with a
  sentence per refused row, or the settings' own error when the actor may not write them.

  Hub messages typed under twice the hub calls are refused, as `hub_messages/1` never keeps to
  them; left as they were they follow the calls.
  """
  @spec save(map(), String.t() | nil, [Row.t()], map()) ::
          {:ok, map()} | {:error, %{String.t() => String.t()} | term()}
  def save(actor, site_id, rows, typed) do
    before = values(rows, site_id)

    with {:ok, values} <- check(rows, typed),
         :ok <- twice_the_calls(values, before) do
      {cleared, written} =
        rows
        |> changed(values, before)
        |> Enum.split_with(&match?({_row, nil}, &1))

      outcome = with :ok <- clear(actor, site_id, cleared), do: write(actor, site_id, written)
      announce(site_id, actor, cleared ++ written, outcome(outcome, :saved))
      with :ok <- outcome, do: {:ok, values}
    else
      {:error, refused} ->
        announce(site_id, actor, [], :refused)
        {:error, refused}
    end
  end

  defp twice_the_calls(%{"hub_messages" => messages} = values, %{"hub_messages" => before} = held)
       when messages != before do
    calls = Map.get(values, "hub_calls", held["hub_calls"])

    case messages < 2 * calls do
      true ->
        {:error,
         %{
           "hub_messages" =>
             gettext("At least {$least} messages, twice the {$calls} calls above.",
               least: 2 * calls,
               calls: calls
             )
         }}

      false ->
        :ok
    end
  end

  defp twice_the_calls(_values, _before), do: :ok

  defp changed(rows, values, before) do
    for row <- rows,
        Map.has_key?(values, row.name),
        values[row.name] != before[row.name],
        do: {row, stored(row, values[row.name])}
  end

  @doc """
  Puts every row of `site_id` back to its default, as `actor`: the site's own values of `rows` are
  removed, so the site reads every site's limits again; on All sites (nil) every site's values
  are removed, so what the engine ships with holds. A value nobody set is left alone.

  The rows are destroyed one by one with the core's `MishkaCmsCore.Runtime.Setting` actions
  (`:destroy` for a site, `:master_destroy` for every site's, the actor and its policies on; its
  setting check reads each row, so they are not destroyed in bulk), then each key is read again
  into the core's settings cache (`SettingsState.refresh_key/2`) before it answers, so the next
  read never sees a removed value. One read, then one delete and one cache read per value set.
  """
  @spec reset(map(), String.t() | nil, [Row.t()]) :: :ok | {:error, term()}
  def reset(actor, site_id, rows) do
    keys = Enum.map(rows, & &1.key)

    {outcome, removed} =
      case forget(actor, site_id, keys) do
        {:ok, removed} -> {:ok, removed}
        {:error, _error} = error -> {error, []}
      end

    announce(site_id, actor, removed, outcome(outcome, :reset))
    outcome
  end

  defp forget(actor, site_id, keys) do
    {action, tenant} = destroy_action(site_id)

    Setting
    |> Ash.Query.filter(key in ^keys)
    |> own_rows(site_id)
    |> Ash.read(actor: actor, tenant: tenant)
    |> case do
      {:ok, []} -> {:ok, []}
      {:ok, found} -> destroy(found, action, actor, tenant)
      {:error, _error} = error -> error
    end
  end

  defp destroy_action(nil), do: {:master_destroy, nil}
  defp destroy_action(site_id), do: {:destroy, site_id}

  defp own_rows(query, nil), do: Ash.Query.filter(query, is_nil(site_id))
  defp own_rows(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp destroy(found, action, actor, tenant) do
    result =
      Enum.reduce_while(found, {:ok, []}, fn setting, {:ok, removed} ->
        case Ash.destroy(setting, action: action, actor: actor, tenant: tenant) do
          :ok -> {:cont, {:ok, [setting | removed]}}
          {:error, _error} = error -> {:halt, error}
        end
      end)

    Enum.each(found, &SettingsState.refresh_key(&1.site_id, &1.key))
    result
  end

  defp clear(_actor, _site_id, []), do: :ok

  defp clear(actor, site_id, cleared) do
    with {:ok, _removed} <-
           forget(actor, site_id, Enum.map(cleared, fn {row, nil} -> row.key end)),
         do: :ok
  end

  defp stored(_row, nil), do: nil
  defp stored(%Row{type: :boolean}, value), do: value
  defp stored(%Row{scale: scale}, value), do: value * scale

  defp write(actor, site_id, written) do
    Enum.reduce_while(written, :ok, fn {row, value}, :ok ->
      case Settings.put_as(actor, row.key, value, site_id: site_id, category: "automation") do
        {:ok, _value} -> {:cont, :ok}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp outcome(:ok, done), do: done
  defp outcome(_error, _done), do: :refused

  defp announce(site_id, actor, written, outcome) do
    :telemetry.execute(@saved, %{rows: length(written)}, %{
      site_id: site_id,
      actor_id: actor && Map.get(actor, :id),
      outcome: outcome
    })
  end
end
