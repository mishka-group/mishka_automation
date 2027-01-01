# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.Card do
  @moduledoc """
  What a decision card shows (#30, ADR 0007), kept in its wait's `decision` map: the step's own
  decision (`prompt`, `answered_by`, `form`, `expires_at`, `kind`) and what the Decisions page
  draws besides, each read from the run and its workflow's definition when the wait opens
  (`MishkaAutomation.Resources.Changes.PutCard`) unless the step type said it itself:

    * `subject`, `body`, `chips` and `look`: what it wants to do, from the step type, else the
      prompt, or on a card the level gate opened the step's name and what its type does; the whole behind the card's button (`look`) is a `text`, `code`, or `rows`, a list of
      names and values. A card of a person's step whose words name no value of the run has as `look` what
      the step before it handed on, else what the run started with, and shows it itself (`on_card`);
    * `proof`: the evidence the card shows beside it, each a check's `text`, its `value` and its
      `tone` (`ok`, `warn` or `bad`; none for a fact nobody judged);
    * `next`: what happens after an approval, each step (its `id`, its group and name) with the word of its
      effect, up to the next step that asks a person; a step that only a refusal, a request for
      changes or a failure of the card's step leads to is not one;
    * `back_to`: the steps of the run before the card it may be sent back to;
    * `why`: why a person is asked: a step the workflow put there asks at every level, so its
      card says the workflow asks here and what follows (from its class); a card the level gate
      opened names the workflow's level;
    * `on_reject`: what a rejection leads to, read once from the definition so no view queries
      for it: `stop` (the run stops), `path` (the run takes the pipe for a rejection, to the step
      named `reject_to`), `group` (the card is a branch of a together or for-each group: only
      the branch ends, and the group's join rule, its key in `reject_rule`, decides), or `fail`
      (a look's card when its step failed: the failure goes on, to its error path `reject_to`,
      or the run fails), or `told` (an agent's tool card, `MishkaAutomation.AI.StepType.Agent`:
      the agent is told no, with the reason, and goes on without the tool);
    * `on_expire`: what follows when nobody answers in time, read the same way with the step
      type's `timeout_outcome/1` (its `on_timeout`): `stop`, `path` (to the step named
      `expire_to`), `group` (only the branch ends, counted as refused), `approve` (the step goes
      on as approved) or `fail` (the step fails: once its tries are used up, each asking again, it
      takes its failure path to `expire_to`, or fails the run or its branch), or `told` (an
      agent's tool card: the agent is told nobody answered, and goes on). `expire_rule` is the key
      of the group's join rule when the card is inside one. A card the level gate opened is
      refused when it ends, as when rejected;
    * `level_gate`: true on a card the level gate opened before a step (`MishkaAutomation.Engine.Walk`):
      it covers that step only, so `next` is the step itself and its kind is read from it. With
      `handed` it is the step's own card too (#310): a no takes the step's `rejected` pipe, when it
      has one, else the run stops;
    * `review`: on a look's card (`purpose: :review`, a step's Guard "When a person looks at this
      step"), `before`, `result` or `error`, or `checks` when the step's checks did not pass
      (`MishkaAutomation.Engine.StepChecks`). A refusal of any but `error` stops the run (or
      only its branch, and the group decides); one of `error` lets the failure go on (`on_reject`
      `fail`: its error path, to `reject_to`, or the run fails). `look_name/1` names it;
    * `may_send_back`: whether the run may be sent back once more (`Engine.Walk.sent_back/2`
      against `loops.default`), so "Ask for changes" is offered only while it may ("Try again" on the card of a step's
      checks, whose `back_to` is that step itself);
    * `rounds_used`: how many rounds of changes the run had, once it may be sent back no more;
      `rounds_text/1` says it where the button was;
    * `changes`: on a card that asks again after "Ask for changes", the `note` of that answer and the
      name of who wrote it (`by`, "A master" for a master);
    * `step_name`, `step_number`, `steps_total`, `workflow_id`, `workflow_name`, `project_name`
      and `run_number`: the from line, kept so a person who may answer the card but not read the
      workflow still reads where it comes from. The steps are the ones a person made on the run's
      line (`MishkaAutomation.Workflow.Draft.own_steps/2`), as the run counts them;
    * `job_path`: the page of the coding job the card is about, which the step itself or the nearest
      step before it gave to a coding agent (`MishkaAutomation.Coding.Step.Session`);
    * `handed`: the mark of the values the step showed on the card, which it gets back with the
      answer (`MishkaAutomation.Resources.Changes.EmitWaitEnded`), so it runs only what was shown;
    * `lets`: on the card of an approval step, what its yes lets through beside the run going on: each
      step after it that would ask by itself (`step`), its `tool`, the `lines` its own card would say (`look` holds them whole),
      their mark (`handed`), the `record` it changes and who answers that card (`answered_by`), so that
      step asks no second time. Only who could answer that card and may open that record reads them
      (`MishkaAutomation.Engine.CoveredWrites`);
    * `outside`: the prefix of the outside server (`MishkaAutomation.HubServer`) whose tools a yes
      runs, when it runs no other tool: the card ends when that server is removed
      (`MishkaAutomation.Hub.AskedCard.server_removed/1`);
    * `caller`: true when somebody waits for the run's answer while the card is open: a webhook's
      caller or an agent started it, and no "Answer the caller" step of it is done yet
      (`MishkaAutomation.Run.Answer`). The deck puts it before the cards nobody waits for
      (`MishkaAutomation.Resources.Calculations.DeckGroup`);
    * `urgent`: true when the step that asks is set to Urgent
      (`MishkaAutomation.StepType.Human`), kept as the wait's own column too. An input's or a model's
      `"card"` never says it;
    * `sandbox_for`: on a card a sandbox try opened because its starter asked to answer people's
      steps themselves (`MishkaAutomation.StepType.Human.decision/4`), that person's id: the deck
      shows it to them alone and only they answer it;
    * `assistant_for` and `about`: on a card the page editor's assistant waits on
      (`MishkaAutomation.AI.Assistant.Card`), the person whose message it answers and the record that
      person has open.

  An Approval or Question step says its card's `title`, `subject`, `body`, `look`, `proof` and
  `risk` itself, in
  its Setup, filled from the run (`MishkaAutomation.StepType.Human.decision/4`). The chips, the
  evidence (`proof`), the risk and the "Look at it" are read once, here, from the output of the
  nearest step before the card that wrote a `"card"` (an AI step does, `MishkaAutomation.AI.Step`),
  else from the run's input under `"card"`, which the sample runs carry
  (`MishkaAutomation.Dev.SampleWorkflows`); the step's own words win.

  The card's kind (`MishkaAutomation.CardClass`) and the effect of each step in `next` come from
  what the steps do (`MishkaAutomation.Trust.Gate.facts/2`): their step types' effect and risk
  class, made stricter by the step itself. The effect said of a step in `next` is the widest thing
  it can change, through what it uses too (`MishkaAutomation.StepType.reach/2`): an agent's tools.
  `risk_class` is the first risk class among the steps after the card (or the step's own, on a card
  the level gate opened), which Trust counts the asks of.

  The columns the deck filters, sorts and counts on (`card_class`, `title`, `asked`, …) are the
  wait's own (`MishkaAutomation.Resources.Fragments.WaitCard`).
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.CardClass
  alias MishkaAutomation.Channels.Reply
  alias MishkaAutomation.Decisions.AskedAbout
  alias MishkaAutomation.Engine.{Needs, StepChecks, Walk}
  alias MishkaAutomation.Hub.{Asked, Seen}
  alias MishkaAutomation.Knowledge.{NoteScope, Share, ShareCard}
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.StepType
  alias MishkaAutomation.StepType.Human
  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomation.WaitReason
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaAutomationWeb.Routes

  @no_run ~w(cap share level alert extension)

  @max_next 12
  @opens ["fan_out", "for_each"]

  guardedstruct do
    field :kind, String.t(), derives: "validate(optional=[string, max_len=40])"
    field :prompt, String.t(), derives: "validate(optional=[string, max_len=2000])"
    field :answered_by, list(), default: []
    dynamic_field :form
    field :expires_at, any()
    field :title, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=160])"

    field :subject, String.t(),
      derives: "sanitize(trim) validate(optional=[string, max_len=2000])"

    field :body, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=20000])"

    field :picture, String.t(),
      derives: "validate(optional=[string, max_len=1000])",
      doc:
        "The path of a picture of the site's own media library the card shows (`MishkaAutomation.StepType.Human`)."

    field :chips, list(),
      default: [],
      derives: "validate(list, max_len=8, each=[string, max_len=60])"

    sub_field :look, struct() do
      field :label, String.t(), enforce: true, derives: "validate(string, max_len=60)"
      field :title, String.t(), derives: "validate(optional=[string, max_len=160])"
      field :text, String.t(), derives: "validate(optional=[string, max_len=20000])"
      field :code, String.t(), derives: "validate(optional=[string, max_len=20000])"

      sub_field :rows, list(struct()), structs: true do
        field :name, String.t(), enforce: true, derives: "validate(string, max_len=60)"
        field :value, String.t(), default: "", derives: "validate(string, max_len=20000)"

        field :aside, boolean(),
          derives: "validate(optional=[boolean])",
          doc:
            "Whether the card leaves it to its button, such as the id of a record it calls by its title."
      end

      field :on_card, boolean(),
        derives: "validate(optional=[boolean])",
        doc: "Whether the card shows the rows itself, not only behind its button."
    end

    field :handed, String.t(),
      derives: "validate(optional=[string, max_len=130])",
      doc:
        "A mark of the values the card showed, and of the record they change, given back to the step with the answer (`MishkaAutomation.Tools.Handed.seal/2`)."

    field :outside, String.t(),
      derives: "validate(optional=[string, max_len=80])",
      doc: "The prefix of the one outside server whose tools a yes runs."

    sub_field :calls, list(struct()), structs: true do
      field :name, String.t(), enforce: true, derives: "validate(string, max_len=200)"

      field :does, String.t(),
        derives: "validate(optional=[string, max_len=2000])",
        doc: "What an outside server says it does, as the card says it."

      field :record, String.t(),
        derives: "validate(optional=[string, max_len=80])",
        doc: "The id of the record a tool of the CMS changes."

      field :seen, map(),
        derives: "validate(optional=[map])",
        doc: "The marks of that record as the card shows it (`MishkaAutomation.Hub.Seen.of/2`)."
    end

    sub_field :lets, list(struct()), structs: true do
      field :step, String.t(), enforce: true, derives: "validate(string, max_len=40)"
      field :tool, String.t(), enforce: true, derives: "validate(string, max_len=200)"

      field :name, String.t(),
        enforce: true,
        derives: "validate(string, max_len=120)",
        doc: "The tool by the name the Library gives it."

      field :lines, String.t(), default: "", derives: "validate(string, max_len=20000)"

      sub_field :look, struct() do
        field :label, String.t(), enforce: true, derives: "validate(string, max_len=60)"

        sub_field :rows, list(struct()), structs: true do
          field :name, String.t(), enforce: true, derives: "validate(string, max_len=60)"
          field :value, String.t(), default: "", derives: "validate(string, max_len=20000)"

          field :aside, boolean(),
            derives: "validate(optional=[boolean])",
            doc:
              "Whether the write's lines leave it to the whole, as `aside` of the card's own look."
        end
      end

      field :handed, String.t(), enforce: true, derives: "validate(string, max_len=130)"

      field :record, String.t(),
        derives: "validate(optional=[string, max_len=200])",
        doc:
          "The id of the record it changes, read before somebody is shown the write; empty when it has none of its own."

      field :answered_by, list(), default: []
    end

    sub_field :next, list(struct()), structs: true do
      field :id, String.t(), derives: "validate(optional=[string, max_len=40])"
      field :group, String.t(), derives: "validate(optional=[string, max_len=40])"
      field :text, String.t(), enforce: true, derives: "validate(string, max_len=160)"

      field :effect, String.t(),
        derives: "validate(enum=String[public::outside::own::change::risky::read::model::agent])",
        doc:
          "What the step touches: `read` only reads, `model` asks a model, `agent` a coding agent, `own` none of these."

      field :later, boolean(),
        default: false,
        derives: "validate(boolean)",
        doc: "On a card with `then`: a step after the card's own, which runs only as `then` says."
    end

    field :then, String.t(),
      derives: "validate(optional=[string, max_len=160])",
      doc: "What stands over the `later` items of `next`: when they run, or why none does."

    sub_field :proof, list(struct()), structs: true do
      field :text, String.t(), enforce: true, derives: "validate(string, max_len=120)"
      field :value, String.t(), derives: "validate(optional=[string, max_len=80])"
      field :tone, String.t(), derives: "validate(optional=[enum=String[ok::warn::bad]])"
    end

    sub_field :back_to, list(struct()), structs: true do
      field :id, String.t(), enforce: true, derives: "validate(string, max_len=40)"
      field :name, String.t(), enforce: true, derives: "validate(string, max_len=120)"
    end

    field :why, String.t(), derives: "validate(optional=[string, max_len=500])"
    field :risk, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=500])"
    field :card_class, String.t(), derives: "validate(optional=[string, max_len=80])"
    field :risk_class, String.t(), derives: "validate(optional=[string, max_len=80])"
    field :step_name, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :step_number, integer(), derives: "validate(optional=[integer])"
    field :steps_total, integer(), derives: "validate(optional=[integer])"
    field :workflow_id, String.t(), derives: "validate(optional=[string, max_len=40])"
    field :workflow_name, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :project_name, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :run_number, integer(), derives: "validate(optional=[integer])"
    field :job_path, String.t(), derives: "validate(optional=[string, max_len=200])"
    field :may_send_back, boolean(), default: false, derives: "validate(boolean)"
    field :rounds_used, integer(), derives: "validate(optional=[integer])"

    sub_field :changes, struct() do
      field :note, String.t(), enforce: true, derives: "validate(string, max_len=2000)"
      field :by, String.t(), derives: "validate(optional=[string, max_len=200])"
    end

    field :level_gate, boolean(), default: false, derives: "validate(boolean)"

    field :review, String.t(),
      derives: "validate(optional=[enum=String[before::result::error::checks]])",
      doc: "On a look's card (`purpose: :review`), what its step's Guard asked for."

    field :on_reject, String.t(),
      default: "stop",
      derives: "validate(enum=String[stop::path::group::fail::told])"

    field :reject_to, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :reject_rule, String.t(), derives: "validate(optional=[string, max_len=80])"

    field :on_expire, String.t(),
      default: "stop",
      derives: "validate(enum=String[stop::path::group::approve::fail::told])"

    field :expire_to, String.t(), derives: "validate(optional=[string, max_len=120])"
    field :expire_rule, String.t(), derives: "validate(optional=[string, max_len=80])"

    field :caller, boolean(),
      derives: "validate(optional=[boolean])",
      doc: "Whether who called the run still waits for its answer."

    field :answers_chat, boolean(),
      derives: "validate(optional=[boolean])",
      doc: "Whether the yes says something in the chat whose message started the run."

    field :urgent, boolean(),
      derives: "validate(optional=[boolean])",
      doc: "Whether its step says that it is urgent."

    field :may_vouch, boolean(),
      derives: "validate(optional=[boolean])",
      doc:
        "Whether its yes may be \"I read it, go on\", which lets the rest of the run go by its level (`MishkaAutomation.Guard.Floor`)."

    field :touched, list(map()),
      derives: "validate(optional=[list])",
      doc:
        "The marks of words from outside its step read (`MishkaAutomation.Guard.Words`), for the card to say whose words it asks about."

    field :sandbox_for, String.t(),
      derives: "validate(optional=[string, max_len=40])",
      doc:
        "On a card a sandbox try opened for the person who started it: their id; only they see and answer it."

    field :assistant_for, String.t(),
      derives: "validate(optional=[string, max_len=40])",
      doc:
        "On a card the page editor's assistant asks (`MishkaAutomation.AI.Assistant.Card`): the id of the person whose message it answers."

    field :about, map(),
      derives: "validate(optional=[map])",
      doc:
        "The record such a card is about (`MishkaAutomation.Hub.Asked.about/3`), with its editor's address."
  end

  @doc """
  The card of the decision `decision` (as the step returned it) at step `step_id` of `definition`,
  for `run` (its workflow and project loaded). Its `first` (items of `next`) is what the yes runs
  itself, listed before the steps after the card, and its `then` (`"on"` and `"text"`) says how its
  step ends after that: only the steps the outcome `on` leads to are listed, under `text`. Its
  `outcome` is the one a step ended on before a person looks at its result: an approval follows it.
  `branch` is the run's branch the step waits in, nil outside one: what its own steps answered is not
  among the run's yet.
  Answers the card map and its class.
  """
  @spec build(map(), struct(), String.t(), map(), map() | nil) ::
          {:ok, map(), String.t()} | {:error, term()}
  def build(decision, definition, step_id, run, branch \\ nil) do
    near = beside(run, branch)
    step = Enum.find(definition.steps, &(&1.id == step_id))
    given = Map.new(decision, fn {key, value} -> {to_string(key), value} end)
    {first, given} = Map.pop(given, "first", [])
    {finish, given} = Map.pop(given, "then")
    {ended, given} = Map.pop(given, "outcome")
    gate? = given["level_gate"] == true or given["review"] == "error"
    allowed = ending_on(definition, step, finish["on"] || ended)
    after_steps = covers(gate?, step, allowed, run.site_id)
    input = run |> from_input() |> Map.merge(from_steps(definition, step_id, near))
    class = class_of(step, after_steps, given["card_class"], run.site_id)

    card =
      definition
      |> read(step, step_id, after_steps, run)
      |> Map.put("job_path", job_path(definition, step_id, near))
      |> Map.update!("next", &Enum.take(first ++ later(&1, finish), @max_next))
      |> Map.put("then", then_words(finish, after_steps))
      |> Map.merge(wants(given, step, run))
      |> Map.put("why", given["held_why"] || why(gate?, class, run))
      |> Map.merge(
        ends(definition, step, step_id, {gate?, given["review"], is_binary(given["handed"])})
      )
      |> Map.merge(asked_about(given, input, step, definition, {near, branch}))
      |> Map.merge(input)
      |> Map.update("chips", passed(run.data, step_id), &(passed(run.data, step_id) ++ &1))
      |> Map.merge(Map.reject(given, fn {_key, value} -> is_nil(value) end))
      |> Map.merge(%{
        "card_class" => class,
        "title" => title(given, input, step),
        "risk_class" => given["risk_class"] || risk_class(after_steps),
        "caller" => caller?(run, definition),
        "answers_chat" => answers_chat?(run, step)
      })

    case builder(card) do
      {:ok, built} -> {:ok, MishkaAutomation.Shapes.to_data(built), class}
      {:error, errors} -> {:error, errors}
    end
  end

  # The level the gate went by: the run's, or its workflow's of now when that is lower.
  defp level(%{level_at_start: own, workflow: %{level: now}}) when is_integer(now),
    do: min(own || 2, now)

  defp level(run), do: run.level_at_start || 2

  @called [:webhook, :bot]

  # A run another program started, whose "Answer the caller" steps are all still to come.
  defp caller?(%{started_by_kind: kind, data: data}, definition) when kind in @called do
    done = get_in(data || %{}, ["steps"]) || %{}
    answers = for %{type: type, id: id} <- definition.steps, type == Answer.step_type(), do: id
    answers != [] and not Enum.any?(answers, &is_map_key(done, &1))
  end

  defp caller?(_run, _definition), do: nil

  # An answer to the chat that asked, for the log of that chat (`MishkaAutomation.Channels.Held`).
  defp answers_chat?(%{started_by_kind: :chat}, %{type: type, settings: settings}),
    do: Reply.answer?(type, settings)

  defp answers_chat?(_run, _step), do: nil

  # What the steps before the card were held to and passed (`MishkaAutomation.Engine.StepChecks`),
  # said once for all of them.
  defp passed(%{"checked" => %{} = checked}, step_id) do
    counts = for {id, %{"passed" => count}} <- checked, id != step_id, do: count

    case Enum.sum(counts) do
      0 -> []
      count -> [StepChecks.passed_text(count)]
    end
  end

  defp passed(_data, _step_id), do: []

  defp later(items, nil), do: items
  defp later(items, _finish), do: Enum.map(items, &Map.put(&1, "later", true))

  # An `ok` end with no step after it has nothing to say.
  defp then_words(nil, _after_steps), do: nil
  defp then_words(%{"on" => "ok"}, []), do: nil
  defp then_words(%{"text" => text}, _after_steps), do: text

  # The definition with only the edges of the card's step an approval may take: the outcome it is
  # known to end on, else any that is no refusal, no request for changes and no failure of its type.
  defp ending_on(definition, nil, _outcome), do: definition

  defp ending_on(definition, %{id: id} = step, outcome) do
    refusals = refusals(step)

    edges =
      Enum.reject(definition.edges, fn
        %{from: ^id, on: on} -> if(outcome, do: on != outcome, else: on in refusals)
        _other -> false
      end)

    %{definition | edges: edges}
  end

  @refusals ["rejected", "timed_out", "changes"]

  defp refusals(%{type: type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> @refusals ++ StepType.failures(Plugins.values(module))
      :error -> ["error" | @refusals]
    end
  end

  @input_keys ["title", "subject", "body", "chips", "look", "proof", "risk"]

  defp from_input(%{input: %{"card" => %{} = card}}), do: card_words(card)
  defp from_input(_run), do: %{}

  # The card an AI step wrote in its output (`"card"`, `MishkaAutomation.AI.Step`): the nearest
  # step before this one, in the definition's order, that ran and wrote one.
  defp from_steps(definition, step_id, run) do
    done = get_in(run.data || %{}, ["steps"]) || %{}

    definition.steps
    |> Enum.take_while(&(&1.id != step_id))
    |> Enum.reverse()
    |> Enum.find_value(%{}, fn step ->
      case get_in(done, [step.id, "output", "card"]) do
        %{} = card -> card_words(card)
        _none -> nil
      end
    end)
  end

  defp card_words(card),
    do: card |> Map.take(@input_keys) |> Map.reject(fn {_key, value} -> is_nil(value) end)

  # Inside a branch the steps done are the run's and the branch's own, as its steps read them.
  defp beside(run, %{data: %{"steps" => %{} = own}}),
    do: %{run | data: Map.update(run.data || %{}, "steps", own, &Map.merge(&1 || %{}, own))}

  defp beside(run, _no_branch), do: run

  # What a person's step asks about, when neither its words nor a card before it shows any of it.
  defp asked_about(%{"level_gate" => true}, _input, _step, _definition, _from), do: %{}
  defp asked_about(%{"review" => _look}, _input, _step, _definition, _from), do: %{}
  defp asked_about(_given, %{"look" => _own}, _step, _definition, _from), do: %{}
  defp asked_about(_given, %{"body" => _own}, _step, _definition, _from), do: %{}

  defp asked_about(_given, _input, %{id: id, settings: %Human{} = settings}, definition, from) do
    {run, branch} = from

    case AskedAbout.look(settings, definition, id, run, branch) do
      nil -> %{}
      look -> %{"look" => look}
    end
  end

  defp asked_about(_given, _input, _step, _definition, _from), do: %{}

  defp class_of(step, after_steps, named, site_id) do
    facts = %{
      step: step && %{type: step.type},
      type: info(step, site_id),
      after: Enum.map(after_steps, &elem(&1, 1))
    }

    CardClass.classify(facts, named)
  end

  # What the card reads from the definition and the run, before the step's own words.
  defp read(definition, step, step_id, after_steps, run) do
    done = Map.keys(get_in(run.data || %{}, ["steps"]) || %{})
    project = run.workflow.project
    may_send_back? = match?({:ok, _round}, Walk.sent_back(run, run.data || %{}))
    own = Draft.own_steps(definition, run.start_key)

    %{
      "next" => Enum.map(after_steps, &next_item(&1, run.site_id)),
      "back_to" => back_to(definition, step_id, done),
      "may_send_back" => may_send_back?,
      "rounds_used" => if(may_send_back?, do: nil, else: get_in(run.data || %{}, ["sent_back"])),
      "step_name" => step && step.name,
      "step_number" => step_number(own, step_id),
      "steps_total" => length(own),
      "workflow_id" => run.workflow_id,
      "workflow_name" => run.workflow.name,
      "project_name" => project && project.name,
      "run_number" => run.number
    }
  end

  defp job_path(definition, step_id, run) do
    done = get_in(run.data || %{}, ["steps"]) || %{}
    types = Map.new(definition.steps, &{&1.id, &1.type})

    [step_id | Definition.before(definition, step_id)]
    |> Enum.find_value(&job_page(types[&1], get_in(done, [&1, "output"])))
  end

  defp job_page("agent.session", %{"task_id" => id}) when is_binary(id),
    do: Routes.coding_job_path(id)

  defp job_page(_type, _output), do: nil

  defp title(%{"title" => title}, _input, _step) when is_binary(title) and title != "", do: title
  defp title(_given, %{"title" => title}, _step) when is_binary(title) and title != "", do: title
  defp title(_given, _input, %{name: name}) when is_binary(name), do: name

  defp title(%{"prompt" => prompt}, _input, _step) when is_binary(prompt),
    do: String.slice(prompt, 0, 160)

  defp title(_given, _input, _step), do: gettext("A decision")

  # What a card says it wants to do, under "What it wants to do". A step's own card whose title
  # names what it uses already says the step here, as its author named it.
  defp wants(%{"handed" => mark, "title" => title, "prompt" => prompt}, %{name: name}, _run)
       when is_binary(mark) and is_binary(name) do
    if String.contains?(to_string(title), to_string(prompt)),
      do: %{"subject" => name},
      else: %{"subject" => prompt}
  end

  # The page says what the bot was asked (`MishkaAutomationWeb.Decisions.BotAsked`).
  defp wants(%{"level_gate" => true}, %{name: name}, %{started_by_kind: :bot})
       when is_binary(name),
       do: %{"subject" => name}

  # A card before a step that says nothing of its own says which step it is and what its type does;
  # that the step waits, and why, is said beside it.
  defp wants(%{"level_gate" => true}, %{name: name} = step, run) when is_binary(name) do
    case info(step, run.site_id) do
      %{summary: summary} -> %{"subject" => name, "body" => summary}
      nil -> %{"subject" => name}
    end
  end

  defp wants(given, _step, _run), do: %{"subject" => given["prompt"]}

  # What `step` is and does on `site_id`, as its type and what it calls say it.
  defp info(nil, _site_id), do: nil

  defp info(%{type: type} = step, site_id) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} ->
        module.info() |> Map.from_struct() |> Map.merge(Gate.of(step, site_id))

      :error ->
        nil
    end
  end

  defp risk_class(after_steps),
    do: Enum.find_value(after_steps, fn {_step, type} -> type.risk_class end)

  # What an approval covers: the steps after it; a card the level gate opened covers its own step.
  defp covers(_gate?, nil, _definition, _site_id), do: []
  defp covers(false, step, definition, site_id), do: next_steps(definition, step.id, site_id)

  defp covers(true, step, _definition, site_id) do
    case info(step, site_id) do
      nil -> []
      type -> [{step, type}]
    end
  end

  # The steps after `step_id`, in the order a run reaches them, up to the next one that asks a
  # person (not included), each with its type's info.
  defp next_steps(definition, step_id, site_id) do
    known = %{by_id: Map.new(definition.steps, &{&1.id, &1}), site_id: site_id}
    walk(definition.edges, known, [step_id], MapSet.new([step_id]), [])
  end

  defp walk(_edges, _known, [], _seen, found), do: Enum.reverse(found)

  defp walk(_edges, _known, _queue, _seen, found) when length(found) >= @max_next,
    do: Enum.reverse(found)

  defp walk(edges, %{by_id: by_id} = known, [id | queue], seen, found) do
    targets =
      for %{from: ^id, to: to} <- edges,
          not MapSet.member?(seen, to),
          Map.has_key?(by_id, to),
          do: to

    {kept, seen, found} =
      Enum.reduce(Enum.uniq(targets), {[], seen, found}, fn to, {kept, seen, found} ->
        step = Map.fetch!(by_id, to)
        type = info(step, known.site_id)

        case type do
          %{kind: :human} -> {kept, MapSet.put(seen, to), found}
          nil -> {kept, MapSet.put(seen, to), found}
          type -> {kept ++ [to], MapSet.put(seen, to), [{step, type} | found]}
        end
      end)

    walk(edges, known, queue ++ kept, seen, found)
  end

  defp next_item({step, type}, site_id) do
    effect = Gate.widest(type.effect, StepType.reach(step, site_id))

    %{
      "id" => step.id,
      "group" => step.group,
      "text" => step.name,
      "effect" => effect_word(%{type | effect: effect})
    }
  end

  defp effect_word(%{risk_class: class}) when is_binary(class), do: "risky"
  defp effect_word(%{publishes: true}), do: "public"
  defp effect_word(%{effect: :permanent}), do: "risky"
  defp effect_word(%{effect: :outside}), do: "outside"
  defp effect_word(%{effect: :undoable}), do: "change"
  defp effect_word(%{kind: :ai}), do: "model"
  defp effect_word(%{kind: :agent}), do: "agent"
  defp effect_word(%{kind: kind}) when kind in [:tool, :check], do: "read"
  defp effect_word(_type), do: "own"

  # The steps the run already went through that lead to the card, nearest first, not a person's.
  defp back_to(definition, step_id, done) do
    done = MapSet.new(done)
    by_id = Map.new(definition.steps, &{&1.id, &1})

    definition
    |> Definition.before(step_id)
    |> Enum.filter(&MapSet.member?(done, &1))
    |> Enum.map(&Map.get(by_id, &1))
    |> Enum.reject(&(is_nil(&1) or human?(&1)))
    |> Enum.map(&%{"id" => &1.id, "name" => &1.name})
  end

  defp human?(%{type: type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind == :human
      :error -> false
    end
  end

  defp step_number(own, step_id) do
    case Enum.find_index(own, &(&1 == step_id)) do
      nil -> nil
      index -> index + 1
    end
  end

  defp why(true, _class, %{started_by_kind: :chat}),
    do:
      gettext(
        "A chat message started this run, so a person looks at every step that changes something, but for an answer in the same chat."
      )

  defp why(true, _class, %{started_by_kind: :bot} = run) do
    plain(
      "default",
      gettext_noop(
        "This bot is at level {$level}, and at this level a person looks at each thing it was asked before it wakes."
      ),
      level: level(run)
    )
  end

  defp why(true, _class, run) do
    plain(
      "default",
      gettext_noop(
        "This workflow is at level {$level}, and at this level this step waits for a person before it runs."
      ),
      level: level(run)
    )
  end

  defp why(false, "tool_review", %{started_by_kind: :bot}),
    do: gettext("The bot asks before it uses this.")

  defp why(false, class, _run),
    do: gettext("The workflow asks a person at this step.") <> " " <> reason(class)

  defp reason("pub"), do: gettext("What follows makes something public.")
  defp reason("risk"), do: gettext("What follows cannot be taken back.")
  defp reason("ask"), do: gettext("It needs an answer only a person can give.")
  defp reason("out"), do: gettext("What follows reaches outside the site.")
  defp reason("approval"), do: gettext("What follows stays on the site.")
  defp reason(class), do: CardClass.fetch(class).info().summary

  # What a rejection and an expiry lead to, read with one walk to the step's join.
  # A look's card (`review`) never takes the step's own pipes for an answer: a refusal stops the
  # run, or lets the failure go on; an ended look is refused.
  # A card before a step that says what the step will do is the step's own: a no is its answer.
  defp ends(definition, step, step_id, {gate?, review, own?}) do
    by_id = Map.new(definition.steps, &{&1.id, &1})
    rule = definition.edges |> join_of(by_id, [step_id], MapSet.new([step_id])) |> rule_of()
    gate? = (gate? or review != nil) and not own?

    rejection =
      case review do
        "error" ->
          %{
            "on_reject" => "fail",
            "reject_to" => to_label(pipe(definition.edges, step_id, "error"), by_id)
          }

        _other ->
          rejection(definition.edges, by_id, step_id, gate?, rule)
      end

    ended = if(own?, do: "rejected", else: timeout_outcome(step))
    expiry = expiry(gate?, ended, {definition.edges, by_id, step_id}, rule)

    rejection
    |> Map.merge(expiry || expired_as(rejection))
    |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp rule_of(%{settings: settings}), do: Map.get(settings || %{}, :join) || "all"
  defp rule_of(nil), do: nil

  # What a rejection leads to. A refused step with a pipe for "rejected" takes it (a level gate's
  # card never does: its step is not run); else, a step in a group's branch ends only the branch
  # (`MishkaAutomation.Engine.Branches.stopped/2`) and the group's join decides; else the run stops.
  defp rejection(edges, by_id, step_id, gate?, rule) do
    case {not gate? and pipe(edges, step_id, "rejected"), rule} do
      {%{to: to}, _rule} -> %{"on_reject" => "path", "reject_to" => step_label(by_id, to)}
      {_none, nil} -> %{"on_reject" => "stop"}
      {_none, rule} -> %{"on_reject" => "group", "reject_rule" => rule}
    end
  end

  # What an expiry leads to: the outcome the step ends with when nobody answered
  # (`MishkaAutomation.Engine.Walk` follows it like an answer). A level gate's card is refused
  # (`Walk`'s `refused_to_run`), and an expiry that rejects is a rejection: both read as one (nil).
  defp expiry(true, _outcome, _where, _rule), do: nil
  defp expiry(false, "rejected", _where, _rule), do: nil

  defp expiry(false, :error, {edges, by_id, step_id}, rule),
    do: %{
      "on_expire" => "fail",
      "expire_to" => to_label(pipe(edges, step_id, "error"), by_id),
      "expire_rule" => rule
    }

  defp expiry(false, "approved", _where, rule),
    do: %{"on_expire" => "approve", "expire_rule" => rule}

  defp expiry(false, outcome, {edges, by_id, step_id}, rule) do
    case {pipe(edges, step_id, outcome), rule} do
      {%{to: to}, rule} ->
        %{"on_expire" => "path", "expire_to" => step_label(by_id, to), "expire_rule" => rule}

      {nil, nil} ->
        %{"on_expire" => "stop"}

      {nil, rule} ->
        %{"on_expire" => "group", "expire_rule" => rule}
    end
  end

  defp expired_as(rejection),
    do: %{
      "on_expire" => rejection["on_reject"],
      "expire_to" => rejection["reject_to"],
      "expire_rule" => rejection["reject_rule"]
    }

  # The outcome a step's card ends with when nobody answered: its step type says
  # (`timeout_outcome/1`), else it is a rejection.
  defp timeout_outcome(%{type: type, settings: settings}) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :timeout_outcome, 1) do
      module.timeout_outcome(settings)
    else
      _none -> "rejected"
    end
  end

  defp timeout_outcome(_step), do: "rejected"

  defp pipe(edges, step_id, outcome),
    do: Enum.find(edges, &(&1.from == step_id and &1.on == outcome))

  defp to_label(%{to: to}, by_id), do: step_label(by_id, to)
  defp to_label(nil, _by_id), do: nil

  # The join a step's branch ends at: the first one its edges reach before any step that opens
  # a group (a fan-out or a for-each), which only a step outside a branch reaches first.
  defp join_of(_edges, _by_id, [], _seen), do: nil

  defp join_of(edges, by_id, [id | queue], seen) do
    targets = for %{from: ^id, to: to} <- edges, not MapSet.member?(seen, to), uniq: true, do: to
    steps = targets |> Enum.map(&Map.get(by_id, &1)) |> Enum.reject(&is_nil/1)

    case Enum.find(steps, &(&1.type == "join")) do
      nil ->
        onward = for step <- steps, step.type not in @opens, do: step.id
        join_of(edges, by_id, queue ++ onward, Enum.into(targets, seen))

      join ->
        join
    end
  end

  defp step_label(by_id, id) do
    case Map.get(by_id, id) do
      %{name: name} when is_binary(name) and name != "" -> name
      _unnamed -> id
    end
  end

  @doc """
  Whether sending the card back runs its own step once more with the person's words ("Try again"):
  the card of a step's checks (`MishkaAutomation.Engine.StepChecks`).
  """
  @spec tries_again?(map() | nil) :: boolean()
  def tries_again?(%{decision: %{"review" => "checks"}}), do: true
  def tries_again?(_card), do: false

  @doc """
  What an approval whose run was sent back as often as it may says in place of "Ask for changes",
  or nil: a card that may still be sent back, has no step to go back to, or never could be (the
  level gate's, a look's).
  """
  @spec rounds_text(map() | nil) :: String.t() | nil
  def rounds_text(%{"level_gate" => true}), do: nil
  def rounds_text(%{"review" => review}) when review in ["before", "result", "error"], do: nil

  def rounds_text(%{"kind" => "approval", "back_to" => [_ | _], "rounds_used" => used})
      when is_integer(used) and used > 0 do
    gettext(
      ".input {$count :number}\n.match $count\none {{The one round of changes is used. Approve it, or reject it with a reason.}}\n* {{All {$count} rounds of changes are used. Approve it, or reject it with a reason.}}",
      count: used
    )
  end

  def rounds_text(_decision), do: nil

  @doc """
  What a rejection of the card `decision` will do, as its Reject window and confirm say it: the
  run stops, takes its path for a rejection, or only the branch ends and the group decides.
  """
  @spec reject_text(map() | nil) :: String.t()
  def reject_text(%{"review" => review} = decision)
      when review in ["before", "result", "checks"] do
    case {on_reject(decision), review} do
      {{"stop", _to, _rule}, "before"} ->
        gettext("The run stops with your reason. The step never runs.")

      {{"stop", _to, _rule}, _ran} ->
        gettext("The run stops with your reason. Nothing after this step runs.")

      _branch ->
        decision |> Map.delete("review") |> reject_text()
    end
  end

  def reject_text(decision) do
    case on_reject(decision) do
      {class, nil, nil} when class in @no_run ->
        no_run_reject(class)

      {"call", _to, _rule} ->
        gettext("The call does not run, and the agent is told no, with your reason.")

      {"told", _to, _rule} ->
        gettext("The agent is told no, with your reason, and goes on without this tool.")

      {"fail", to, _rule} when is_binary(to) ->
        plain(
          "default",
          gettext_noop("The failure goes on: the run takes its error path, to \"{$step}\"."),
          step: to
        )

      {"fail", nil, _rule} ->
        gettext("The failure goes on: the run fails.")

      {"path", to, _rule} ->
        plain("default", gettext_noop("The run takes its path for a rejection, to \"{$step}\"."),
          step: to
        )

      {"group", _to, rule} ->
        plain(
          "default",
          gettext_noop(
            "Only this branch ends. The group counts the rejection, and its rule, {$rule}, decides whether the run goes on."
          ),
          rule: rule
        )

      _stop ->
        gettext("The run stops here. Nothing after this step happens.")
    end
  end

  defp no_run_reject("cap"),
    do: gettext("The cap stays as it is, with your reason.")

  defp no_run_reject("share"),
    do: gettext("The note stays where it is, with your reason.")

  defp no_run_reject("level"),
    do: gettext("The workflow stays at its level, and your reason is in the ledger.")

  defp no_run_reject("alert"),
    do: gettext("The alert's card is closed, with your reason. Nothing else follows.")

  defp no_run_reject("extension"),
    do: gettext("The extension that asked is told no, with your reason.")

  @doc """
  Whether the reason given on the card `wait` may be kept as a lesson: only a run's own card, whose
  workflow would read it. Never a cap's, which no step runs by, nor a sandbox try's, which judges
  no real draft, nor the page editor's assistant's, which reads none, nor a card of no run (an MCP hub call, a share request, a level, an alert).
  """
  @spec lesson?(map()) :: boolean()
  def lesson?(%{run_id: nil}), do: false
  def lesson?(%{decision: %{"sandbox_for" => id}}) when is_binary(id), do: false
  def lesson?(%{decision: %{"assistant_for" => id}}) when is_binary(id), do: false
  def lesson?(%{decision: decision}), do: not match?({"cap", _to, _rule}, on_reject(decision))

  @doc "The Reject button of the card `decision`: it names stopping the run only when it does."
  @spec reject_label(map() | nil) :: String.t()
  def reject_label(decision) do
    case on_reject(decision) do
      {"stop", _to, _rule} -> gettext("Reject and stop the run")
      _goes_on -> gettext("Reject")
    end
  end

  @doc "What a rejection of the card `decision` did, as the page says it after the answer."
  @spec rejected_text(map() | nil) :: String.t()
  def rejected_text(decision) do
    case on_reject(decision) do
      {class, nil, nil} when class in @no_run ->
        no_run_rejected(class)

      {"call", _to, _rule} ->
        gettext("The call did not run, and the agent is told no.")

      {"told", _to, _rule} ->
        gettext("The agent was told no, with the reason, and went on without this tool.")

      {"fail", to, _rule} when is_binary(to) ->
        plain(
          "default",
          gettext_noop("The failure went on: the run took its error path, to \"{$step}\"."),
          step: to
        )

      {"fail", nil, _rule} ->
        gettext("The failure went on: the run failed.")

      {"path", to, _rule} ->
        plain("default", gettext_noop("The run took its path for a rejection, to \"{$step}\"."),
          step: to
        )

      {"group", _to, rule} ->
        plain(
          "default",
          gettext_noop(
            "The group counted the rejection. Its rule, {$rule}, decides whether the run goes on."
          ),
          rule: rule
        )

      _stop ->
        gettext("The run was stopped. Nothing after this step happened.")
    end
  end

  defp no_run_rejected("cap"),
    do: gettext("The cap stays as it is.")

  defp no_run_rejected("share"),
    do: gettext("The note stays where it is.")

  defp no_run_rejected("level"),
    do: gettext("The workflow stayed at its level, and the reason is in the ledger.")

  defp no_run_rejected("alert"),
    do: gettext("The alert's card is closed. Nothing else followed.")

  defp no_run_rejected("extension"),
    do: gettext("The extension that asked was told no, with the reason.")

  @doc """
  The toast after a person answered `card` (a `MishkaAutomation.Wait`, or `nil` when it is gone)
  with `kind` (`:approved` or `:rejected`). A level card (`purpose: :level`) says what came of
  the workflow: raised to the level it asked for, or kept at its own with the reason in the
  ledger. A share card (`purpose: :share`) says where its note reaches now: the place it asked,
  or where it was for a Keep narrow. An alert's card is closed. Any other card says what came of
  its run: it goes on, stops, takes its path for a rejection, or the group counts it.
  """
  @spec answered_text(map() | nil, :approved | :rejected) :: String.t()
  def answered_text(%{purpose: :share, decision: decision}, :approved),
    do:
      gettext("Approved. It is {$shared}.",
        shared: (decision || %{})["to"] |> share_scope() |> Share.shared()
      )

  def answered_text(%{purpose: :share}, :rejected),
    do: gettext("Kept narrow. It stays where it is.")

  def answered_text(%{purpose: :level, decision: decision}, :approved),
    do: gettext("Approved. The workflow is raised to level {$to}.", to: (decision || %{})["to"])

  def answered_text(%{purpose: :level, decision: decision}, :rejected),
    do:
      gettext("Refused. It stays at level {$level}, and the reason is in the ledger.",
        level: (decision || %{})["from"]
      )

  def answered_text(%{decision: decision} = card, kind) do
    case kind == :approved and step_tool(card) do
      %{"name" => _tool} = tool ->
        asked_of(tool, card.site_id) || answered(on_reject(decision), kind)

      _no_tool_of_a_step ->
        answered(on_reject(decision), kind)
    end
  end

  def answered_text(nil, kind), do: answered(on_reject(nil), kind)

  # The tool a step's card is about. A group only counts the answer, and an agent goes on without one.
  defp step_tool(%{decision: %{"calls" => [tool]} = decision}) do
    case {decision["card_class"], on_reject(decision)} do
      {"tool_review", _told} -> nil
      {_step, {"group", _to, _rule}} -> nil
      {_step, _goes_on} -> tool
    end
  end

  defp step_tool(_card), do: nil

  # A yes may find the tool off, or gone from its server: the run then waits for it
  # (`MishkaAutomation.Engine.Needs`). It may find the record changed: the step then asks again
  # (`MishkaAutomation.StepType.ToolCall`). nil when the run goes on.
  defp asked_of(%{"name" => name} = tool, site_id) do
    case ["tool:" <> name] |> Needs.missing(site_id) |> Map.to_list() do
      [{_need, state}] ->
        plain("default", gettext_noop("Approved. The run waits for its tool: {$why}."),
          why: WaitReason.Tool.short(name, state)
        )

      [] ->
        if Seen.other?(tool, site_id),
          do:
            gettext("Approved. The record changed since this was asked, so the step asks again.")
    end
  end

  defp answered({"group", _to, _rule}, :approved), do: gettext("Approved. The group counts it.")

  defp answered({"call", _to, _rule}, :approved),
    do: gettext("Approved. The agent may make the call it asked for.")

  defp answered({"alert", _to, _rule}, _kind),
    do: gettext("The alert's card is closed. Nothing else follows.")

  defp answered({"extension", _to, _rule}, :approved),
    do: gettext("Approved. The extension that asked was told.")

  defp answered({"extension", _to, _rule}, :rejected),
    do: gettext("Rejected. The extension that asked was told no.")

  defp answered(_on_reject, :approved), do: gettext("Approved. The run goes on.")

  defp answered({"fail", to, _rule}, :rejected) when is_binary(to),
    do:
      plain(
        "default",
        gettext_noop(
          "Rejected. The failure goes on: the run takes its error path, to \"{$step}\"."
        ),
        step: to
      )

  defp answered({"fail", nil, _rule}, :rejected),
    do: gettext("Rejected. The failure goes on: the run fails.")

  defp answered({"cap", _to, _rule}, :rejected),
    do: gettext("Rejected. The cap stays as it is.")

  defp answered({"call", _to, _rule}, :rejected),
    do: gettext("Rejected. The call does not run, and the agent is told no, with your reason.")

  defp answered({"told", _to, _rule}, :rejected),
    do: gettext("Rejected. The agent is told no and goes on without this tool.")

  defp answered({"stop", _to, _rule}, :rejected),
    do: gettext("Rejected. The run was stopped and the reason was kept.")

  defp answered({"path", to, _rule}, :rejected),
    do:
      plain(
        "default",
        gettext_noop("Rejected. The run took its path for a rejection, to \"{$step}\"."),
        step: to
      )

  defp answered({"group", _to, rule}, :rejected),
    do:
      plain(
        "default",
        gettext_noop(
          "Rejected. The group counted it, and its rule, {$rule}, decides whether the run goes on."
        ),
        rule: rule
      )

  @doc """
  What followed an answer of `kind` (`:approved` or `:rejected`) on the card `decision`, as the
  answered card's then line says it, without its last period; `said` is what a plugin did with the
  reason of a rejection ("Kept as a lesson. It waits in Knowledge"), else it was kept.
  """
  @spec then_text(map() | nil, :approved | :rejected, String.t() | nil) :: String.t()
  def then_text(decision, kind, said \\ nil) do
    {on_reject, _to, _rule} = on_reject(decision)
    then_line(on_reject, kind, said)
  end

  defp then_line("group", :approved, _said), do: gettext("Counted by the group")
  defp then_line(_on_reject, :approved, _said), do: gettext("The run went on")

  defp then_line(on_reject, :rejected, said),
    do: rejected_then(on_reject) <> " " <> (said || gettext("The reason was kept"))

  defp rejected_then("group"), do: gettext("Counted by the group.")
  defp rejected_then("fail"), do: gettext("The failure went on.")
  defp rejected_then("path"), do: gettext("The run took its path for a rejection.")
  defp rejected_then(kind) when kind in ["told", "call"], do: gettext("The agent was told no.")
  defp rejected_then(_stop), do: gettext("Stopped.")

  @doc """
  Who took the MCP hub `card` back and why, without the last period: the agent by its name and its
  own words (`MishkaAutomation.Hub.AskedCard.take_back/3`), or the window a person tried it in,
  which was closed (`MishkaAutomation.Hub.TriedCard`).
  """
  @spec taken_back_text(map()) :: String.t()
  def taken_back_text(%{decision: %{"window_closed" => true}}),
    do: gettext("The window that asked was closed, so nothing runs")

  def taken_back_text(%{decision: decision}) do
    back = (decision || %{})["taken_back"] || %{}
    took_back(agent_name(back["by"]), back["why"])
  end

  defp took_back(agent, "" <> why) do
    plain("default", gettext_noop("{$agent} took this question back: \"{$why}\""),
      agent: agent,
      why: String.trim_trailing(why, ".")
    )
  end

  defp took_back(agent, nil),
    do: plain("default", gettext_noop("{$agent} took this question back"), agent: agent)

  @doc """
  Why `card` can't be answered any more, without the last period: the outside server of its tool was
  removed (`MishkaAutomation.Hub.AskedCard.server_removed/1`), the person it acts as may use the hub
  no more (`MishkaAutomation.Hub.AskedCard.person_gone/2`), the key that asked is revoked or ran out
  (`MishkaAutomation.Hub.AskedCard.client_gone/2`), or the extension that asked needs no
  answer (`MishkaAutomation.API.withdraw/4`).
  """
  @spec gone_text(map()) :: String.t()
  def gone_text(%{decision: %{"withdrawn" => %{"why" => "" <> why}}}), do: why

  def gone_text(%{decision: %{"withdrawn" => _no_words}}),
    do: plain("default", gettext_noop("Its answer is not needed any more"), [])

  def gone_text(%{decision: %{"gone" => %{"person" => true}}}),
    do:
      plain(
        "default",
        gettext_noop("The person this agent acted for can no longer use the hub"),
        []
      )

  def gone_text(%{decision: %{"gone" => %{"key" => "revoked"}}}),
    do: plain("default", gettext_noop("The key this agent used was revoked"), [])

  def gone_text(%{decision: %{"gone" => %{"key" => "sign_in"}}}),
    do: plain("default", gettext_noop("The sign-in this agent used was ended"), [])

  def gone_text(%{decision: %{"gone" => %{"key" => _ended}}}),
    do: plain("default", gettext_noop("The key this agent used has ended"), [])

  def gone_text(%{decision: decision}) do
    plain(
      "default",
      gettext_noop("The call can't happen any more: its server \"{$server}\" was removed"),
      server: get_in(decision || %{}, ["gone", "server"]) || "—"
    )
  end

  @doc """
  What changed since `card` was asked, for whoever decides it now: the line it was drawn again with
  (`MishkaAutomation.Hub.AskedCard.look_again/1`), or how many things wait for its one answer by now
  (`MishkaAutomation.Arrivals`). Nil for a card that is as it was asked, and once it ended.
  """
  @spec since(map() | nil) :: String.t() | nil
  def since(%{state: :open, decision: %{"since" => "" <> since}}), do: since

  def since(%{state: :open, decision: %{"waiting" => count}}) when is_integer(count),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{{$count} waits for this answer now.}}\n* {{{$count} wait for this answer now.}}"
        ),
        count: count
      )

  def since(_as_asked_or_ended), do: nil

  @doc """
  The title of `card` for a reader who may not read its words, wherever it is said: an MCP hub
  card's names no record (`MishkaAutomation.Hub.Asked.title_for_anyone/1`), that of a card which asks
  to share a note no note (`MishkaAutomation.Knowledge.ShareCard.title_for_anyone/1`), and that its
  owner has not asked when that is what the card waits for; any other
  card's is its own.
  """
  @spec title_for_anyone(map()) :: String.t()
  def title_for_anyone(%{purpose: :hub, decision: decision}), do: Asked.title_for_anyone(decision)

  def title_for_anyone(%{purpose: :share, hub_lock: :owner_first}),
    do: ShareCard.title_of_unasked()

  def title_for_anyone(%{purpose: :share, decision: asked}), do: ShareCard.title_for_anyone(asked)
  def title_for_anyone(%{title: title}), do: title

  @doc """
  What stands in the place of the words of `card` for a reader who may not open its record
  (`MishkaAutomation.Resources.Preparations.Veiled`); nil for a card they read whole.
  """
  @spec veiled_text(map() | nil) :: String.t() | nil
  def veiled_text(%{purpose: :share, state: :open, decision: %{"veiled" => true}}),
    do: gettext("The people who decide read the note here, until they have decided.")

  def veiled_text(%{purpose: :share, decision: %{"veiled" => true}}),
    do: gettext("This card asked about a note you may not read, so its words are not shown.")

  def veiled_text(%{decision: %{"veiled" => true, "own" => true}}),
    do: gettext("Only the person this agent acts as may read what it is about.")

  def veiled_text(%{decision: %{"veiled" => true}}),
    do: gettext("This card is about a record you may not open, so its words are not shown.")

  def veiled_text(_read_whole), do: nil

  @doc "The lines the agent that asked added under its request, oldest first, each with its writer and time."
  @spec added_lines(map() | nil) :: [%{text: String.t(), by: String.t(), at: DateTime.t() | nil}]
  def added_lines(%{"lines" => lines}) when is_list(lines),
    do: for(%{"text" => text} = line <- lines, do: added_line(text, line))

  def added_lines(_decision), do: []

  defp added_line(text, line) do
    at =
      case DateTime.from_iso8601(line["at"] || "") do
        {:ok, at, _offset} -> at
        _bad -> nil
      end

    %{text: text, by: agent_name(line["by"]), at: at}
  end

  defp agent_name(name) when is_binary(name) and name != "", do: name
  defp agent_name(_none), do: gettext("The agent")

  @doc """
  What followed the card `decision` when nobody answered it in time, as its then line says it,
  without its last period: the run stopped, took its path for no answer, the group counted it as
  refused, the step went on as approved, or it failed as set.
  """
  @spec expired_text(map() | nil) :: String.t()
  def expired_text(%{"review" => "error"} = decision),
    do:
      gettext("Nobody answered in time, so it was not tried again.") <>
        " " <> String.trim_trailing(rejected_text(decision), ".")

  def expired_text(decision), do: decision |> on_expire() |> expired_line()

  defp expired_line({"call", _to, _rule}),
    do: gettext("The call did not run, and the agent is told no")

  defp expired_line({"path", to, _rule}),
    do:
      plain("default", gettext_noop("The run took its path for no answer, to \"{$step}\""),
        step: to
      )

  defp expired_line({"group", _to, rule}),
    do:
      plain(
        "default",
        gettext_noop(
          "Only its branch ended. The group counts it as refused, and its rule, {$rule}, decides"
        ),
        rule: rule
      )

  defp expired_line({"approve", _to, nil}),
    do: gettext("Approved, as the step is set for no answer. The run went on")

  defp expired_line({"approve", _to, _rule}),
    do: gettext("Approved, as the step is set for no answer. Counted by the group")

  defp expired_line({"fail", to, _rule}) when is_binary(to),
    do:
      plain(
        "default",
        gettext_noop(
          "Failed, as the step is set for no answer. Once its tries are used up, the run takes its failure path, to \"{$step}\""
        ),
        step: to
      )

  defp expired_line({"fail", nil, nil}),
    do:
      gettext(
        "Failed, as the step is set for no answer. Once its tries are used up, the run fails"
      )

  defp expired_line({"fail", nil, _rule}),
    do:
      gettext(
        "Failed, as the step is set for no answer. Once its tries are used up, its branch fails and the group's rule for a failed step decides"
      )

  defp expired_line({"told", _to, _rule}),
    do: gettext("Nobody answered in time, so the agent was told no and went on without this tool")

  defp expired_line(_stop), do: gettext("Stopped. An expired card is never approved")

  @doc """
  What follows when nobody answers the card `decision` in time: `{kind, step, rule}` with `kind`
  one of `stop`, `path`, `group`, `approve`, `fail` and `told` (an agent's tool card: the agent is
  told no and goes on) and `call` (an MCP hub call's card), the name of the step its path leads to,
  and the label of its group's join rule when it is inside one. A card that does not say is
  `stop`.
  """
  @spec on_expire(map() | nil) :: {String.t(), String.t() | nil, String.t() | nil}
  def on_expire(%{"on_expire" => kind} = d)
      when kind in ["stop", "path", "group", "approve", "fail", "told"],
      do: {kind, d["expire_to"], d["expire_rule"] && rule_label(d["expire_rule"])}

  def on_expire(%{"card_class" => "hub"}), do: {"call", nil, nil}
  def on_expire(_decision), do: {"stop", nil, nil}

  @doc """
  What a rejection of the card `decision` leads to: `{"stop", nil, nil}`, `{"path", step, nil}`
  with the name of the step its path for a rejection leads to, `{"group", nil, rule}` with the
  label of its group's join rule, or, on a look's card when its step failed, `{"fail", step, nil}`
  with the step its error path leads to (nil when the run fails), or `{"told", nil, nil}` on an
  agent's tool card, whose agent is told no and goes on; `cap` on a cap's card, whose cap stays;
  `call` on the card of an MCP hub call, which has no run: the call does not run; and `share`,
  `level`, `alert` or `extension` on those cards, which have no run either. A card that does not
  say is `stop`.
  """
  @spec on_reject(map() | nil) :: {String.t(), String.t() | nil, String.t() | nil}
  def on_reject(%{"on_reject" => "path", "reject_to" => to}), do: {"path", to, nil}
  def on_reject(%{"on_reject" => "group"} = d), do: {"group", nil, rule_label(d["reject_rule"])}
  def on_reject(%{"on_reject" => "fail"} = d), do: {"fail", d["reject_to"], nil}
  def on_reject(%{"on_reject" => "told"}), do: {"told", nil, nil}
  def on_reject(%{"on_reject" => "cap"}), do: {"cap", nil, nil}
  def on_reject(%{"card_class" => "hub"}), do: {"call", nil, nil}

  def on_reject(%{"card_class" => class}) when class in ["share", "level", "alert", "extension"],
    do: {class, nil, nil}

  def on_reject(_decision), do: {"stop", nil, nil}

  @doc """
  What a look's card is, named for the pages that list it (Decisions, the run page, a person's
  "Has to answer"): its step's Guard asked a person before it runs, at its result, or when it
  failed; nil for any other card.
  """
  @spec look_name(map() | nil) :: String.t() | nil
  def look_name(%{"review" => "before"}), do: gettext("Its Guard: a look before it runs")
  def look_name(%{"review" => "result"}), do: gettext("Its Guard: a look at its result")
  def look_name(%{"review" => "error"}), do: gettext("Its Guard: a look when it fails")
  def look_name(%{"review" => "checks"}), do: gettext("Its checks did not pass")
  def look_name(_decision), do: nil

  defp rule_label(key) do
    case Plugins.fetch(:join_rules, key || "all") do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end

  defp share_scope(scope) when is_binary(scope) do
    Enum.find(NoteScope.scopes(), :site, &(Atom.to_string(&1) == scope))
  end

  defp share_scope(_scope), do: :site
end
