# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Assistant do
  @moduledoc """
  The assistant of the workflow builder (#323): a person says what they want on the page of a
  workflow's draft, and one message changes that draft as that person, inside fixed limits.

      {:ok, answer} =
        Assistant.ask(
          %{kind: "automation.workflow", id: workflow.id, token: session.token},
          "Every Monday collect the new posts and send me a summary to approve.",
          user
        )

  ## What a message is

  Two rows of the talk about the document (`MishkaAutomation.AssistantMessage`), what the person
  asked and an answer that is `working`, and one run with one Agent step
  (`MishkaAutomation.AI.StepType.Agent`), so the provider, the keys, the budgets, the usage and the
  log are every AI step's. The run belongs to a hidden draft in the workflow's own project
  (`MishkaAutomation.Workflow :create_ask`), so its cost counts there; both are swept a day later and
  the talk and the usage stay. It is a sandbox run whose step runs for real, so no level asks before
  it, and it can start or publish nothing.

  The last #{6} messages of the talk go with it, each cut to 2,000 letters, and the step the person
  has chosen on the canvas, which is what "this step" means.

  ## What it may do

  Its tools are five of the MCP hub's: `workflows.read_graph`, `workflows.step_types`,
  `workflows.apply`, `workflows.check` and `workflows.try`, one try of the draft in the sandbox a
  message, after which that message changes nothing more (#326). The page's ask (`MishkaCmsBuilder.Assistant`) lets this
  run, as this person, change this one draft while the page is open, and
  `MishkaAutomation.Builder.Agent` finds it only for the run the answer names. It never publishes,
  starts a real run, raises a level or a limit, reads a secret, or makes a connection or a key: it has
  no tool for the first, and the builder refuses the rest of every agent. A site that keeps
  `workflows.apply` for a person, asks first or never allows it is answered so, and no model is asked.

  ## The limits of one message

  | | |
  |---|---|
  | model calls | the site's "Model calls one message to the assistant may make" (`MishkaAutomation.Settings.SiteLimits.assistant_calls/1`), 12 unless set and never more than 20 |
  | tool calls | 20 |
  | time | 3 minutes |
  | cost | the site's "Most one message to the assistant may cost" (`MishkaAutomation.Settings.SiteLimits.assistant_cost/1`), 0.30 US dollars unless set, checked before each model call |

  A message that reaches one ends `stopped` and says which. What landed stays in the draft as one
  undo step, and when nothing in it has to be fixed the answer says that it is ready to look at.

  ## Its answers

    * `{:ok, answer}`: the answer's row, `working`, or `failed` at once when the site's rules keep
      the draft from an agent. How it ends is told on `MishkaAutomation.Topics.assistant/1`;
    * `{:error, :not_available}`: no model is set for the job `assistant` nor for `default`, the
      Agent step is off, or the site has no workflow builder (`missing/1` says
      which in a sentence). Nothing is kept;
    * `{:error, sentence}`: the person may not edit this workflow, the page is not theirs, the
      answer before it still works, or the message is empty or too long. Nothing is kept.

  A workflow made with "Describe it" (#325) has its first message already: `ask_kept/2` answers it, for
  the person who wrote it, once.

  `stop/2` ends the answer that works, `clear/2` the talk. A page that shows the talk asks
  `standing/1` who answers there and `talk/3` for the messages, a page of them at a time.

  ## Telemetry

  `[:mishka_cms, :automation_assistant, :asked]` once a message is kept, with `:site_id`,
  `:document_kind`, `:document_id`, `:run_id` (nil when none was started) and `:actor_id`; its end is
  `MishkaAutomation.Resources.Actions.EndAnswer`'s `:answered`. Never the words.
  """

  @behaviour MishkaAutomation.Drafter

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Ask
  alias MishkaAutomation.AI.Skill.BuildingWorkflow
  alias MishkaAutomation.AI.StepType.Agent
  alias MishkaAutomation.AI.StepType.Agent.LeftOut
  alias MishkaAutomation.{AssistantMessage, People, Run, Scope, Shapes, Workflow}
  alias MishkaAutomation.Builder.Door
  alias MishkaAutomation.Hub.{Caller, Catalog}
  alias MishkaAutomation.Resources.Actions.EndAnswer
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomationWeb.Builder.WorkflowKind

  @key "automation"
  @job "assistant"
  @asked [:mishka_cms, :automation_assistant, :asked]
  @tools ~w(workflows.read_graph workflows.step_types workflows.apply workflows.check workflows.try)
  @page 20
  @talk 6
  @talk_letters 2_000
  @seconds 180

  @instructions """
  You are the assistant of a workflow builder. The person has the draft open and asks you to change it or to explain it.
  You change only this draft, and a person publishes it. You cannot publish, start a real run, raise a level or a limit, or make a connection or a key: say so when it is needed.
  Work in few calls: read the draft once, look for the step types you need, then send all the ops in one workflows.apply.
  Write your answer in the language the person's message is in, whatever language the tools and the talk before are in. The names of steps and the texts people read are in that language too, unless the person asks for another.
  Say only what the tools answered. Never say a step is there when workflows.apply did not take it.
  End in one to four short sentences for the person: what it does now, and what they still have to do. When workflows.apply says "Each run waits for a person at …", say so too, never that it all happens by itself. No ids, no JSON, no headings.
  Try the draft with workflows.try only when the person asks for a try in this message, or says yes to a fix you proposed after one: then make the fix first and try once. Never after another change. Give it an input its start asks for, made up from the workflow's own fields.
  After a try say whether it worked. "written" was written down and not done, "answered" was answered by the sandbox in a person's place. When a step failed say which and why in plain words, change nothing, and let your last sentence ask whether you shall make the one fix you name.
  When you need to know something first, change nothing and let your last sentence be the question.
  """

  @prompt """
  The workflow's id is {{input.workflow}}. The person who asks is {{input.person}}: written so where a step names who answers, who is told or who gets an email.
  The workflow's name is on the next line.
  <<<name
  {{input.name}}
  name>>>
  The step they have chosen on the canvas, which "this step" means, is on the next line, its name and then its id.
  <<<chosen
  {{input.about}}
  chosen>>>

  What was said before, the oldest first.
  <<<talk
  {{input.talk}}
  talk>>>

  The person now asks:

  {{input.text}}
  """

  @typedoc "A document a person has open: its editor kind's key, its id and the token of the page's session."
  @type document :: %{kind: String.t(), id: String.t(), token: String.t()}

  @typedoc "What the talk is about: a document by its editor kind's key and its id, whatever else it carries."
  @type subject :: %{
          required(:kind) => String.t(),
          required(:id) => String.t(),
          optional(atom()) => term()
        }

  @doc "The key the assistant is installed under in the builder (`MishkaCmsBuilder.Assistant`)."
  @spec key() :: String.t()
  def key, do: @key

  @doc "The job whose model answers (`MishkaAutomation.AI.Job`); `default` while the site set none."
  @spec job() :: String.t()
  def job, do: @job

  @doc "The hub's tools it has, and no other."
  @spec tools() :: [String.t()]
  def tools, do: @tools

  @doc "The telemetry event of a message kept."
  @spec asked_event() :: [atom()]
  def asked_event, do: @asked

  @doc "Whether the assistant can answer on `site_id`: a door, the Agent step on and a model. Two queries."
  @spec available?(String.t()) :: boolean()
  def available?(site_id), do: match?({:ok, _job}, ready(site_id))

  @impl MishkaAutomation.Drafter
  @doc "Why it cannot answer on `site_id`, for the page that would offer it; nil when it can. Two queries."
  @spec missing(String.t()) :: String.t() | nil
  def missing(site_id) do
    case ready(site_id) do
      {:ok, _job} -> nil
      {:error, why} -> why(why)
    end
  end

  @doc """
  Who answers on `site_id`: the name of the model, or why nobody does and the sentence that says so
  (`missing/1`), for the page that shows the talk. At most three queries.
  """
  @spec standing(String.t()) ::
          {:ok, String.t() | nil} | {:error, :no_door | :step_off | :no_model, String.t()}
  def standing(site_id) do
    case ready(site_id) do
      {:ok, job} -> {:ok, Ask.model_name(site_id, job)}
      {:error, why} -> {:error, why, why(why)}
    end
  end

  defp why(:no_door), do: Door.gone()

  defp why(:step_off),
    do: gettext("The assistant works with the Agent step, which is turned off on this site.")

  defp why(:no_model),
    do:
      gettext(
        "The site has no model for the assistant: set one in Settings, Models and providers."
      )

  @doc """
  A page of the talk about the document, as `person` who may edit it: its newest messages, or the
  ones older than the message `before`, newest first, 20 a page; whether older ones are there; the
  `names` of who wrote them, by id (`MishkaAutomation.People.by_id/2`); and the site they are on.
  """
  @spec talk(subject(), map(), AssistantMessage.t() | nil) ::
          {:ok,
           %{
             messages: [AssistantMessage.t()],
             more?: boolean(),
             names: %{String.t() => %{id: String.t(), name: String.t()}},
             site_id: String.t()
           }}
          | {:error, String.t()}
  def talk(%{kind: kind, id: id}, person, before \\ nil) do
    with {:ok, workflow} <- editable(kind, id, person) do
      older = if before, do: [after: before.__metadata__.keyset], else: []

      page =
        AssistantMessage
        |> Ash.Query.for_read(:of_document, %{document_kind: kind, document_id: id},
          tenant: workflow.site_id,
          actor: person
        )
        |> Ash.read!(page: [limit: @page] ++ older)

      {:ok,
       %{
         messages: page.results,
         more?: page.more?,
         names: page.results |> Enum.map(& &1.person_id) |> People.by_id(person),
         site_id: workflow.site_id
       }}
    end
  end

  defp ready(site_id) do
    with {:door, true} <- {:door, Door.there?()},
         {:step, :ok} <- {:step, Ask.on(site_id, [Agent])},
         {:model, {:ok, job}} <- {:model, Ask.job_of(site_id, @job)} do
      {:ok, job}
    else
      {:door, _none} -> {:error, :no_door}
      {:step, _off} -> {:error, :step_off}
      {:model, _none} -> {:error, :no_model}
    end
  end

  @doc """
  Keeps `text`, what `person` asks about `document`, and starts its answer. See the moduledoc.
  `about:` names the step it is about, `%{"step" => id, "name" => name}`.
  """
  @spec ask(document(), String.t(), map(), keyword()) ::
          {:ok, AssistantMessage.t()} | {:error, :not_available | String.t()}
  def ask(%{kind: kind, id: id, token: token}, text, person, opts \\ []) do
    with {:ok, text} <- AssistantMessage.words(text),
         {:ok, workflow} <- editable(kind, id, person),
         {:ok, job} <- job(workflow.site_id),
         {:ok, talk} <- free(workflow) do
      answered(
        %{
          workflow: workflow,
          person: person,
          text: text,
          talk: talk,
          job: job,
          about: opts[:about]
        },
        token
      )
    end
  end

  @doc """
  Starts the answer of the message that waits about `document`, when its newest one is `person`'s own
  and nothing answered it: the sentence they started the workflow with. `:none` when there is none, so
  a page that is loaded again sends nothing twice, and the errors of `ask/4`, after which it still
  waits.
  """
  @spec ask_kept(document(), map()) ::
          {:ok, AssistantMessage.t()} | :none | {:error, :not_available | String.t()}
  def ask_kept(%{kind: kind, id: id, token: token}, %{id: person_id} = person) do
    with {:ok, workflow} <- editable(kind, id, person),
         {:ok, [%{role: :person, person_id: ^person_id} = said | before]} <- free(workflow),
         {:ok, job} <- job(workflow.site_id) do
      answered(
        %{
          workflow: workflow,
          person: person,
          text: said.text,
          talk: before,
          job: job,
          about: said.about,
          said: said
        },
        token
      )
    else
      {:ok, _nothing_waits} -> :none
      {:error, why} -> {:error, why}
    end
  end

  defp answered(%{workflow: workflow, person: person} = asked, token) do
    case rule(workflow.site_id, person) do
      :ok -> started(asked, token)
      {:error, sentence} -> asked |> kept(%{state: :failed, note: sentence}) |> told()
    end
  end

  defp job(site_id) do
    with {:error, _why} <- ready(site_id), do: {:error, :not_available}
  end

  # The kind is one this version serves, and the workflow one the person may edit, as the builder
  # asks before it opens it.
  defp editable(kind, id, person) do
    with true <- kind == WorkflowKind.key(),
         {:ok, workflow} <- Ash.get(Workflow, id, action: :read_any, actor: person),
         true <- workflow.state != :archived and may_edit?(workflow, person) do
      {:ok, workflow}
    else
      _gone_or_refused -> {:error, gettext("This workflow is not one you may change here.")}
    end
  end

  defp may_edit?(workflow, person),
    do:
      Ash.can?({workflow, :save_draft, %{draft: workflow.draft}}, person,
        tenant: workflow.site_id
      )

  # The last messages, newest first, and whether the answer before this one ended. One whose run
  # ended while its end was not told yet is ended here.
  defp free(workflow) do
    talk = recent(workflow)

    case Enum.find(talk, &(&1.state == :working)) do
      nil ->
        {:ok, talk}

      working ->
        case EndAnswer.settle(working) do
          %{state: :working} -> {:error, busy()}
          _ended -> {:ok, recent(workflow)}
        end
    end
  end

  defp busy,
    do: gettext("The assistant still works on the message before. Wait for it, or stop it.")

  defp recent(workflow) do
    AssistantMessage
    |> Ash.Query.for_read(:of_document, %{
      document_kind: WorkflowKind.key(),
      document_id: workflow.id
    })
    |> Ash.Query.limit(@talk)
    |> Ash.read!(tenant: workflow.site_id, authorize?: false, page: false)
  end

  # What the site lets an agent do as this person, asked before a model is: a draft it may not
  # change is told now, for nothing.
  defp rule(site_id, person) do
    {:ok, caller} =
      Caller.builder(%{
        user: person,
        site_id: site_id,
        group: "all",
        read_only: false,
        origin: nil
      })

    answers = Catalog.verdicts(caller, "all", @tools)

    case {answers["workflows.apply"], Catalog.kept_from(answers, @tools, site_id)} do
      {{:ok, _tool, %{cap: :ask}}, _left_out} ->
        {:error,
         gettext(
           "This site asks a person before an agent changes a workflow's draft. So change it yourself, or have the rule of workflows.apply changed."
         )}

      {_apply, [_one | _more] = left_out} ->
        {:error, LeftOut.said(gettext("The assistant may not change this draft."), left_out)}

      {_apply, []} ->
        :ok
    end
  end

  defp started(%{person: person} = asked, token) do
    with {:ok, ask} <- Door.open(token, @key, person) do
      case kept(asked, %{state: :working, ask: ask}) do
        {:ok, message} ->
          told({:ok, message})

        {:error, error} ->
          Door.close(ask)
          {:error, refusal(error)}
      end
    end
  end

  # All of it or nothing: with the answer refused because another one works, no run is there.
  defp kept(asked, answer) do
    Ash.transact([AssistantMessage, Workflow, Run], fn ->
      with {:ok, _said} <- said_before(asked),
           {:ok, run_id} <- run(answer, asked),
           {:ok, message} <- write(:answer, Map.put(answer, :run_id, run_id), asked) do
        message
      end
    end)
  end

  defp said_before(%{said: said}), do: {:ok, said}

  defp said_before(%{workflow: workflow, person: person} = asked),
    do: AssistantMessage.said(workflow, person.id, Map.take(asked, [:text, :about]))

  defp write(action, params, %{workflow: workflow, person: person}) do
    about = %{
      document_kind: WorkflowKind.key(),
      document_id: workflow.id,
      person_id: person.id
    }

    AssistantMessage
    |> Ash.Changeset.for_create(action, Map.merge(params, about),
      tenant: workflow.site_id,
      actor: person,
      authorize?: false
    )
    |> Ash.create()
  end

  defp run(%{state: :failed}, _asked), do: {:ok, nil}

  defp run(_working, %{workflow: workflow, person: person} = asked) do
    with {:ok, hidden} <- hidden(asked) do
      input = %{
        workflow_id: hidden.id,
        sandbox: true,
        input: %{
          "workflow" => workflow.id,
          "name" => workflow.name,
          "talk" => said(asked.talk),
          "text" => asked.text,
          "about" => about(asked[:about]),
          "person" => "user:" <> person.id
        }
      }

      Run
      |> Ash.Changeset.for_create(
        Scope.action(person, :start),
        if(Scope.master?(person), do: Map.put(input, :site_id, workflow.site_id), else: input),
        [authorize?: false] ++ Scope.opts(person, workflow.site_id)
      )
      |> Ash.create()
      |> case do
        {:ok, run} -> {:ok, run.id}
        {:error, error} -> {:error, error}
      end
    end
  end

  defp about(%{"step" => step, "name" => name}), do: "#{name} (#{step})"
  defp about(_none), do: "-"

  defp hidden(%{workflow: workflow} = asked) do
    name = plain("default", gettext_noop("The assistant on {$workflow}"), workflow: workflow.name)
    name = String.slice(name, 0, 100)

    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => name, "x" => 0, "y" => 0}],
      "limits" => %{"max_run_seconds" => @seconds},
      "steps" => [
        %{
          "id" => EndAnswer.step_id(),
          "group" => "main",
          "type" => Agent.info().key,
          "name" => name,
          "settings" => settings(asked),
          "retry" => %{"max_attempts" => 1},
          "sandbox" => %{"mode" => "run"}
        }
      ]
    }

    Workflow
    |> Ash.Changeset.for_create(
      :create_ask,
      %{name: name, draft: draft, project_id: workflow.project_id},
      tenant: workflow.site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  @doc """
  The settings of the Agent step a message runs (`MishkaAutomation.AI.StepType.Agent.Settings`):
  its goal, its tools, its skill and the limits of one message on `site_id`, answered by the model of
  `job`.
  """
  @spec settings(%{
          required(:workflow) => map(),
          required(:job) => String.t(),
          optional(atom()) => term()
        }) :: map()
  def settings(%{workflow: %{site_id: site_id}, job: job}) do
    {:ok, settings} =
      Agent.Settings.builder(%{
        job: job,
        prompt: @prompt,
        instructions: @instructions,
        skills: [BuildingWorkflow.slug()],
        tools: @tools,
        # A model that thinks spends its answer on it; what a message may cost is the cap below.
        max_tokens: 16_384,
        rounds: SiteLimits.assistant_calls(site_id),
        max_tool_calls: 20,
        max_minutes: div(@seconds, 60),
        max_cost: SiteLimits.assistant_cost(site_id)
      })

    settings |> Shapes.to_data() |> Map.reject(fn {_key, value} -> is_nil(value) end)
  end

  # The talk before this message as the model reads it, oldest first: who said what, and for an
  # answer what landed.
  defp said([]), do: "-"

  defp said(talk),
    do:
      talk
      |> Enum.reverse()
      |> Enum.map_join("\n\n", &(line(&1) |> String.slice(0, @talk_letters)))

  defp line(%{role: :person, text: text}), do: "Person: #{text}"

  defp line(%{role: :assistant} = answer) do
    landed = if answer.changed != [], do: "Changed: " <> Enum.join(answer.changed, "; ")

    ["Assistant: #{answer.text || answer.note}", landed, tried_out(answer.trial)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  defp tried_out(%{"state" => state, "steps" => steps}) do
    steps =
      Enum.map_join(steps, "; ", fn step ->
        Enum.join(Enum.reject([step["name"], step["state"], step["detail"]], &is_nil/1), ": ")
      end)

    "Tried in the sandbox, #{state}: #{steps}"
  end

  defp tried_out(_none), do: nil

  defp told({:ok, message}) do
    :telemetry.execute(@asked, %{count: 1}, %{
      site_id: message.site_id,
      document_kind: message.document_kind,
      document_id: message.document_id,
      run_id: message.run_id,
      actor_id: message.person_id
    })

    {:ok, message}
  end

  defp told({:error, error}), do: {:error, refusal(error)}

  # Of two messages sent at once the database keeps one (`:one_working`).
  defp refusal(%{errors: errors} = error) do
    case Enum.any?(errors, &(Map.get(&1, :field) in [:document_kind, :document_id])) do
      true -> busy()
      false -> Ask.sentence(error)
    end
  end

  defp refusal(sentence), do: sentence

  @doc """
  Stops the answer that works on the document, as `person` who may edit it: its run is cancelled, and
  the answer ends `stopped` once the engine says so. What landed stays.
  """
  @spec stop(subject(), map()) :: :ok | {:error, String.t()}
  def stop(%{kind: kind, id: id}, person) do
    with {:ok, workflow} <- editable(kind, id, person),
         %{run_id: run_id} when is_binary(run_id) <-
           workflow |> recent() |> Enum.find(&(&1.state == :working)) do
      run_id |> stopped(workflow, person) |> ended()
    else
      {:error, sentence} -> {:error, sentence}
      _nothing_works -> :ok
    end
  end

  defp stopped(run_id, workflow, person) do
    Run
    |> Ash.get!(run_id, action: :engine_read, tenant: workflow.site_id, authorize?: false)
    |> Ash.Changeset.for_update(
      Scope.action(person, :cancel),
      %{reason: plain("default", gettext_noop("A person stopped it."), [])},
      [authorize?: false] ++ Scope.opts(person, workflow.site_id)
    )
    |> Ash.update()
  end

  defp ended({:ok, _run}), do: :ok
  defp ended({:error, error}), do: {:error, Ask.sentence(error)}

  @doc "Clears the talk about the document as `person`, but not an answer that still works."
  @spec clear(subject(), map()) :: :ok | {:error, String.t()}
  def clear(%{kind: kind, id: id}, person) do
    with {:ok, workflow} <- editable(kind, id, person) do
      AssistantMessage
      |> Ash.Query.for_read(:of_document, %{document_kind: kind, document_id: id},
        tenant: workflow.site_id
      )
      |> Ash.bulk_destroy!(:clear, %{},
        tenant: workflow.site_id,
        actor: person,
        strategy: [:atomic, :stream],
        notify?: true
      )

      :ok
    end
  end
end
