# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Ask do
  @moduledoc """
  What an agent asks a person before it does it (`tasks.ask`, #40): a card in Decisions
  (`MishkaAutomation.API.ask_person/1`), opened by the plugin Coding agents and so by nobody's own
  call. Who may change the coding agents of the site answers it, and who made the task
  (`MishkaAutomation.Decisions.Audience`).

  It asks for a yes, which the card answers with Approve or Reject, or for words, such as which
  currency a list is in, which a person types in the card.

  The agent waits for the answer inside its call, at most #{25} seconds, then asks again with the
  same words. The same words that still wait are the same request and the same card, and an answer
  is given once: whoever wants to do it a second time asks a second time.

  A task of the suite "Coding agents" on Evals asks nobody: its agent is told to decide itself, since a try
  that waits for a person would test the person.

  `MishkaAutomation.Hooks.CodingAnswered` brings the answer (`answered/3`). Answers wait in the
  request itself (`MishkaAutomation.CodingMessage`), so an agent that was away finds it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.{API, Coding, CodingMessage, CodingTask, Scope, Topics, Wait}
  alias MishkaAutomation.Coding.Tasks
  alias MishkaAutomation.Coding.Tasks.Stage
  alias MishkaAutomationWeb.Routes

  @asking [:mishka_cms, :automation_coding, :asking]
  @lead "ask:"
  @most_words 2000
  @answerer "permission:admin:dashboard:automation:agents:write"

  @doc "The telemetry event of an agent that starts to wait for an answer."
  @spec asking_event() :: [atom()]
  def asking_event, do: @asking

  @doc """
  Asks a person for the agent of `task` and waits up to `ms` milliseconds: the request, its `answer`
  nil while nobody answered. `asked` holds `what` it wants to do or know, `why`, and what it
  `wants`: `:yes` or `:words`.
  """
  @spec ask(CodingTask.t(), map(), non_neg_integer()) ::
          {:ok, CodingMessage.t()} | {:error, String.t()}
  def ask(%{kind: :eval}, _asked, _ms) do
    {:error,
     gettext(
       "This task is a try, and nobody answers. Decide yourself what the task asks for, stay inside the repository, and go on."
     )}
  end

  def ask(task, asked, ms) do
    with {:ok, request} <- request(task, asked),
         {:ok, request} <- open(task, request) do
      request |> wait(ms) |> told()
    end
  end

  defp request(task, %{what: what, why: why, wants: wants}) do
    given = %{task_id: task.id, text: what, why: why, wants: wants, digest: digest(wants, what)}

    CodingMessage
    |> Changeset.for_create(:ask, given, tenant: task.site_id, authorize?: false)
    |> Ash.create()
    |> case do
      {:ok, request} -> {:ok, request}
      {:error, _refused} -> {:error, gettext("Say in a few words what you want to do.")}
    end
  end

  defp digest(wants, what) do
    "#{wants} #{what}"
    |> String.downcase()
    |> String.split()
    |> Enum.join(" ")
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp open(_task, %{answer: answer} = request) when not is_nil(answer), do: {:ok, request}

  defp open(task, request) do
    with {:ok, _card} <- API.ask_person(card(task, request)),
         {:ok, _task} <- waits(task, request) do
      {:ok, request}
    else
      {:error, sentence} when is_binary(sentence) -> {:error, sentence}
      {:error, _refused} -> {:error, gettext("Nobody can be asked on this site now.")}
    end
  end

  defp waits(%{state: :waiting} = task, _request), do: {:ok, task}
  defp waits(task, request), do: Tasks.act(task, :ask, %{text: request.text})

  defp card(task, request) do
    %{
      site_id: task.site_id,
      extension: Coding.plugin(),
      key: @lead <> request.id,
      title: gettext("An agent asks: {$task}", task: task.title) |> String.slice(0, 160),
      question: request.text,
      text: request.why || "",
      asks: [@answerer | List.wrap(task.made_by_id && "user:" <> task.made_by_id)],
      fields: fields(request.wants),
      link: Routes.coding_job_path(task.id, "approvals"),
      workflow: workflow(task)
    }
  end

  # A step's task keeps the name of its workflow as its source; any other task has none.
  defp workflow(%{kind: :step, source: name}) when is_binary(name), do: String.slice(name, 0, 120)
  defp workflow(_task), do: nil

  defp fields(:yes), do: []

  defp fields(:words) do
    [
      %{
        name: "words",
        type: "text",
        label: gettext("Your answer"),
        help: gettext("In your words, at most {$count} characters.", count: @most_words),
        required: true,
        max: @most_words
      }
    ]
  end

  ## The wait

  defp wait(%{answer: nil} = request, ms) when ms > 0 do
    # In a process of its own, so the messages of the site never reach the caller's.
    fn -> listen(request, System.monotonic_time(:millisecond) + ms) end
    |> Task.async()
    |> Task.await(:infinity)
  end

  defp wait(request, _no_time), do: request

  # It listens before it reads, so an answer in between is not missed.
  defp listen(request, until) do
    Enum.each(
      Topics.coding(request.site_id),
      &Application.fetch_env!(:mishka_cms_core, :endpoint).subscribe(&1)
    )

    :telemetry.execute(@asking, %{count: 1}, %{
      site_id: request.site_id,
      task_id: request.task_id
    })

    case Ash.get!(CodingMessage, request.id, tenant: request.site_id, authorize?: false) do
      %{answer: nil} = request -> news(request, until)
      answered -> answered
    end
  end

  defp news(%{id: id} = request, until) do
    receive do
      %{event: "message", payload: %{data: %CodingMessage{id: ^id, answer: answer} = answered}}
      when not is_nil(answer) ->
        answered

      _another ->
        news(request, until)
    after
      max(until - System.monotonic_time(:millisecond), 0) -> request
    end
  end

  # An answer is told once: two calls that wait for one answer do not both get a yes.
  defp told(%{answer: answer} = request) when answer in [:approved, :rejected, :answered] do
    request
    |> Changeset.for_update(:told, %{}, tenant: request.site_id, authorize?: false)
    |> Ash.update()
    |> case do
      {:ok, told} -> {:ok, told}
      {:error, _told_before} -> {:ok, %{request | answer: nil, note: nil}}
    end
  end

  defp told(%{answer: :closed}), do: {:error, gettext("This task is not yours any more.")}
  defp told(request), do: {:ok, request}

  ## The answer

  @doc """
  Keeps what a person answered on the card `key` of `site_id` (`MishkaAutomation.API.answer/2`), and
  lets the task go on once nothing else of it waits: `:ok`, or `:none` for a request that is gone.
  """
  @spec answered(String.t(), map(), map() | nil) :: :ok | :none
  def answered(site_id, %{key: @lead <> id, answer: answer} = given, actor) do
    kept = %{
      answer: answer,
      note: given.values["words"] || given.note,
      person_id: actor && actor.id
    }

    with %CodingMessage{answer: nil} = request <- request_of(site_id, id),
         {:ok, request} <-
           request
           |> Changeset.for_update(:answer, kept, tenant: site_id, authorize?: false)
           |> Ash.update() do
      go_on(request)
    else
      _gone -> :none
    end
  end

  def answered(_site_id, _another, _actor), do: :none

  defp request_of(site_id, id),
    do: Ash.get!(CodingMessage, id, tenant: site_id, authorize?: false, not_found_error?: false)

  defp go_on(%{task_id: task_id, site_id: site_id, answer: answer}) do
    others? =
      CodingMessage
      |> Ash.Query.filter(task_id == ^task_id and from == :agent and is_nil(answer))
      |> Ash.exists?(tenant: site_id, authorize?: false)

    with false <- others?,
         %{state: :waiting} = task <-
           Ash.get!(CodingTask, task_id, tenant: site_id, authorize?: false) do
      Tasks.act(task, :answered, %{answer: answer, state: Stage.state(task.stage)})
    end

    :ok
  end

  @doc "The cards of `requests` that wait for `user`'s own answer, by the request's id. One query, none for no request."
  @spec cards([CodingMessage.t() | %{id: String.t()}], map()) :: %{
          String.t() => MishkaAutomation.Wait.t()
        }
  def cards([], _user), do: %{}

  def cards(requests, user) do
    keys = Enum.map(requests, &(@lead <> &1.id))
    plugin = Coding.plugin()

    Wait
    |> Ash.Query.for_read(:deck_waiting, %{}, actor: user, tenant: user.site_id)
    |> Ash.Query.filter(
      purpose == :extension and fragment("? ->> 'extension'", decision) == ^plugin and
        fragment("? ->> 'key' = ANY(?)", decision, ^keys)
    )
    |> Ash.read(page: false)
    |> case do
      {:ok, cards} -> Map.new(cards, &{String.replace_prefix(&1.decision["key"], @lead, ""), &1})
      {:error, _may_answer_no_card} -> %{}
    end
  end

  @doc """
  Answers the request `id` as `user`, on its card and so by the same rules as in Decisions: `:none`
  when it does not wait for them, or wants their words, which only its card in Decisions takes.
  """
  @spec decide(String.t(), :approved | {:rejected, String.t()}, map()) :: :ok | :none
  def decide(id, answer, user) do
    with %{^id => %{decision: %{"kind" => "approval"}} = card} <- cards([%{id: id}], user),
         {:ok, _answered} <- Scope.update(card, :answer, %{answer: given(answer)}, user) do
      :ok
    else
      _not_theirs -> :none
    end
  end

  defp given(:approved), do: %{"answer" => "approved"}
  defp given({:rejected, why}), do: %{"answer" => "rejected", "note" => why}

  @doc "Closes a request nobody needs an answer to, with its card."
  @spec close(CodingMessage.t()) :: CodingMessage.t()
  def close(request) do
    API.withdraw(request.site_id, Coding.plugin(), @lead <> request.id)

    request
    |> Changeset.for_update(:close, %{}, tenant: request.site_id, authorize?: false)
    |> Ash.update!()
  end
end
