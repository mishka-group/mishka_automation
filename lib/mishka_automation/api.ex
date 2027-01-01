# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.API do
  @moduledoc """
  What an extension calls to use Automation (#45): start a run, send a signal, ask a person, keep
  and search notes, read what was spent, ask a model. Everything an extension *gives* to
  Automation (step types, triggers, templates, tools) goes through the installer's events instead
  (`MishkaAutomation.Events`).

  | To | Call |
  |---|---|
  | know whether Automation may be used on a site | `available?/1` |
  | start a workflow | `start_run/5` |
  | hear what a run answers | `run_answer/4` |
  | send a named signal its triggers may listen on | `signal/4` |
  | ask a person, and hear the answer | `ask_person/1`, `answer/2`, `withdraw/3` |
  | keep a note in Knowledge, search the notes | `save_note/3`, `search_notes/4` |
  | read what a site, a workflow or a person spent | `usage/3` |
  | ask a model one question | `ask_model/1` |

  ## When Automation is not there

  Every function answers `{:error, :not_available}` while Automation is switched off on the site
  (`MishkaAutomation.Settings.Switch`), so a call without asking first is safe. An extension for
  which Automation is an optional dependency asks `Code.ensure_loaded?(MishkaAutomation.API)` too;
  `usage-rules.md` shows a feature that is there with Automation and absent without it.

  ## Who acts

  `actor` is the person the extension acts for, of the site or a master. `start_run/5`,
  `run_answer/4`, `save_note/3`, `search_notes/4` and `usage/3` ask Automation's own permissions of them. `signal/4`,
  `ask_person/1` and `ask_model/1` ask none, because the people who press an extension's button
  often have none: the extension checks that the person may do it before it calls.
  """

  alias MishkaAutomation.API.Card
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.{Knowledge, KnowledgeNote, Run, Scope, Spend}
  alias MishkaAutomation.Resources.Actions.SignalTriggers
  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Spend.Page, as: SpendPage

  @typedoc "Automation is off on the site."
  @type not_available :: {:error, :not_available}

  @typedoc "What was spent: `spent` in US dollars, `unpriced_calls` the calls no price is known for."
  @type totals :: %{
          spent: Decimal.t(),
          calls: non_neg_integer(),
          unpriced_calls: non_neg_integer(),
          tokens_in: non_neg_integer(),
          tokens_out: non_neg_integer()
        }

  @doc "Whether Automation may be used on `site_id`. No query. A model may still be missing: `MishkaAutomation.Ask.available?/2`."
  @spec available?(String.t() | nil) :: boolean()
  def available?(site_id), do: is_binary(site_id) and Switch.on?(site_id)

  @doc """
  Starts the live version of the workflow `workflow_id` as `actor`, with `input`; answers the run,
  which goes on by itself. `opts`: `:origin`, a step's `context.origin`, when a step type of yours
  starts it: the run then counts as the next in that step's chain, so a workflow never starts itself
  again and a chain stops at the site's depth (`MishkaAutomation.Engine.Origin`); the refusal is an
  error on `workflow_id`. `:words`, `:outside` or `{:outside, writer}` when a visitor wrote what `input`
  holds: the run then handles it with the care such words ask for (`MishkaAutomation.Guard.Words`).
  """
  @spec start_run(String.t(), map(), String.t(), map(), keyword()) ::
          {:ok, Run.t()} | not_available() | {:error, term()}
  def start_run(site_id, actor, workflow_id, input \\ %{}, opts \\ []) do
    on(site_id, fn ->
      Scope.create(
        Run,
        :start,
        %{workflow_id: workflow_id, input: input},
        actor,
        site_id,
        Origin.opts(%{origin: opts[:origin]},
          context: %{automation_touched: Words.handed(opts[:words], "start")}
        )
      )
    end)
  end

  @doc """
  What the run `run_id` answers, read by `actor`: what its "Answer the caller" step handed out, and
  never anything else of the run. `opts`: `:wait`, how many milliseconds to wait for it (0, at most
  30 000 unless the site's server says otherwise).

      {:ok, run} = MishkaAutomation.API.start_run(site_id, actor, workflow_id, %{"order" => 7})

      case MishkaAutomation.API.run_answer(site_id, actor, run.id, wait: 5_000) do
        {:ok, %{result: :answered, answer: answer}} -> answer["total"]
        {:ok, %{result: later}} when later in [:running, :waiting] -> :ask_again_later
        {:ok, %{result: _ended_failed_or_stopped}} -> :no_answer
      end

  The words are `MishkaAutomation.Run.Answer`'s. `{:error, :not_found}` for a run the site does not
  have or `actor` may not read. It waits in the calling process, so never inside a database
  transaction, and in `start_async/3` in a LiveView.
  """
  @spec run_answer(String.t(), map(), String.t(), keyword()) ::
          {:ok, Answer.t()} | not_available() | {:error, :not_found}
  def run_answer(site_id, actor, run_id, opts \\ []) do
    on(site_id, fn ->
      case Answer.for_actor(site_id, actor, run_id, Keyword.get(opts, :wait, 0)) do
        {:ok, _said} = told -> told
        :error -> {:error, :not_found}
      end
    end)
  end

  @doc """
  Sends the signal `name` with `payload`: every trigger of the site that listens on it starts its
  workflow, and every bot that wakes on it gets it in its mailbox. `opts`: `:event_id`, what names this one event, so the same one twice starts one run.
  `:origin`, a step's `context.origin`, when a step type of yours sends it: its own workflow does not
  hear it, and a chain stops at the site's depth. `:words`, as `start_run/5` takes it, or `:ours` when nothing a
  stranger wrote is in it: a bot it wakes asks a person before any tool that changes something without that.
  Answers how many triggers and bots heard it.
  """
  @spec signal(String.t(), String.t(), map(), keyword()) ::
          {:ok, non_neg_integer()} | not_available()
  def signal(site_id, name, payload \\ %{}, opts \\ []),
    do: on(site_id, fn -> {:ok, SignalTriggers.signal(site_id, name, payload, opts)} end)

  @doc """
  Asks a person with a card in Decisions, and the bell of whoever may answer it; answers the card.
  `request` is a map with atom keys, see `MishkaAutomation.API.Card`:

      {:ok, card} =
        MishkaAutomation.API.ask_person(%{
          site_id: site.id,
          extension: "my_shop",
          key: "refund:" <> order.id,
          title: "Refund order 1042?",
          question: "The buyer asks for $40 back.",
          asks: ["permission:admin:dashboard:my_shop:refunds"],
          link: "/admin/dashboard/my-shop/orders/1042"
        })

  It waits until a person answers or the extension withdraws it (`withdraw/3`). A key that already
  waits opens no second card, however many processes ask at once. The answer comes to a hook of the extension on
  `"automation:decision:answered"`, which reads it with `answer/2`.
  """
  @spec ask_person(map()) ::
          {:ok, MishkaAutomation.Wait.t()} | not_available() | {:error, [map()] | term()}
  def ask_person(%{} = request), do: on(request[:site_id], fn -> Card.ask(request) end)

  @doc """
  What a person answered on a card of `extension`, from the data of the event
  `"automation:decision:answered"`: `{:ok, answer}`, or `:other` for every other card.

      defmodule MyShop.RefundAnswered do
        use MishkaInstaller.Event.Hook, event: "automation:decision:answered"

        @impl true
        def call(data) do
          case MishkaAutomation.API.answer("my_shop", data) do
            {:ok, %{key: "refund:" <> order_id, answer: :approved}} ->
              MyShop.refund!(order_id, data.actor)
              {:reply, %{data | said: "The refund was sent"}}

            _other ->
              {:reply, data}
          end
        end
      end

  `answer` is `:approved`, `:rejected` (with the person's words in `note`) or, for a card with
  `fields`, `:answered` with the typed `values`.
  """
  @spec answer(String.t(), map()) ::
          {:ok,
           %{
             key: String.t(),
             answer: :approved | :rejected | :answered,
             values: map(),
             note: String.t() | nil
           }}
          | :other
  defdelegate answer(extension, data), to: Card

  @doc """
  Closes the card `key` of `extension` that still waits, with no answer: it is not needed any more.
  `why`, a sentence without its last period, stands on the ended card.
  """
  @spec withdraw(String.t(), String.t(), String.t(), String.t() | nil) :: :ok | not_available()
  def withdraw(site_id, extension, key, why \\ nil),
    do: on(site_id, fn -> Card.withdraw(site_id, extension, key, why) end)

  @doc """
  Keeps a note in the site's Knowledge as `actor`: `note` holds `:title` and `:text`, and may hold
  `:kind`, `:tags`, `:scope` (`:site` unless named), `:project_id`, `:workflow_id`, `:memory_id`
  (the site's shared memory unless named) and what else `MishkaAutomation.KnowledgeNote` `:add`
  takes. A person who may not share keeps it for themselves alone, as on the Knowledge page.
  """
  @spec save_note(String.t(), map(), map()) ::
          {:ok, KnowledgeNote.t()} | not_available() | {:error, term()}
  def save_note(site_id, actor, %{} = note) do
    on(site_id, fn ->
      with {:ok, note} <- in_memory(note, site_id),
           do: Scope.create(KnowledgeNote, :add, note, actor, site_id)
    end)
  end

  defp in_memory(%{memory_id: _id} = note, _site_id), do: {:ok, note}
  defp in_memory(%{scope: :personal} = note, _site_id), do: {:ok, note}

  defp in_memory(note, site_id) do
    with {:ok, memory} <- Knowledge.site_memory(site_id),
         do: {:ok, Map.put(note, :memory_id, memory.id)}
  end

  @doc """
  Searches the notes `actor` may read on `site_id`, best first, each hit with its citation:
  `MishkaAutomation.Knowledge.search/3`, with its options.
  """
  @spec search_notes(String.t(), map(), String.t(), keyword()) ::
          {:ok, Knowledge.Search.result()} | not_available() | {:error, term()}
  def search_notes(site_id, actor, question, opts \\ []) do
    on(site_id, fn -> Knowledge.search(question, actor, Keyword.put(opts, :site_id, site_id)) end)
  end

  @doc """
  What `site_id` spent, read by `actor`. `opts`: `:of`, `:site` (the default), `{:workflow, id}`,
  `{:project, id}` or `{:person, id}`; `:period`, `:month` (the default), `:day` or a range of days.
  `{:error, :forbidden}` for a person who may not read usage. One query.
  """
  @spec usage(String.t(), map(), keyword()) ::
          {:ok, totals()} | not_available() | {:error, :forbidden}
  def usage(site_id, actor, opts \\ []) do
    on(site_id, fn ->
      case Spend.shown?(site_id, actor) and SpendPage.reads?(actor) do
        true ->
          {:ok, Spend.totals(site_id, Keyword.get(opts, :of, :site), opts[:period] || :month)}

        false ->
          {:error, :forbidden}
      end
    end)
  end

  @doc "Asks a model one question and waits for its answer: `MishkaAutomation.ask/1`, which see."
  @spec ask_model(map()) :: {:ok, map()} | {:error, term()}
  defdelegate ask_model(request), to: MishkaAutomation, as: :ask

  defp on(site_id, fun) do
    case available?(site_id) do
      true -> fun.()
      false -> {:error, :not_available}
    end
  end
end
