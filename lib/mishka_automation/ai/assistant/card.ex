# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Assistant.Card do
  @moduledoc """
  The card the assistant of the page editor waits on when a call asks a person first (#412): a rule of
  the site that asks before the tool, or a tool that always does.

  It is the Agent step's own card (`MishkaAutomation.AI.StepType.Agent.Review`), a
  `MishkaAutomation.Wait` as any other: it stands in Decisions, names the person who asked, and is
  answered by whoever may answer it there (`MishkaAutomation.Decisions.Audience`). The talk draws the
  same card with Yes and No (`read/2`, `answer/3`), so there is one card and two places to answer it.

  The answer wakes the run. After a yes the call runs once, as the person who asked. After a no, or when
  nobody answers in 12 hours, the model is told so and ends its answer, which says it too (`refused/2`).
  What a yes lets through still goes through the page's own ask: a page that was loaded again while the
  answer worked takes the answer up again (`MishkaAutomation.AI.Assistant.take_up/3`).

  The assistant of the workflow builder asks nobody, as before.

  `[:mishka_cms, :automation_card, :answered]` is sent as Decisions sends it, with `:where` `:assistant`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.Ask
  alias MishkaAutomation.{AssistantMessage, People, Scope, Wait}
  alias MishkaAutomation.Builder.Subject.Section
  alias MishkaAutomation.Decisions.Audience
  alias MishkaAutomation.Decisions.People, as: Answering
  alias MishkaAutomation.Hub.Asked

  @answered [:mishka_cms, :automation_card, :answered]
  @hours 12
  @no gettext_noop("The person said no to this.")

  @typedoc "A card as one person reads it: whether they may answer it, and who may."
  @type shown :: %{card: Wait.t(), may?: boolean(), who: String.t()}

  @doc """
  How long a card waits, in hours. The hidden draft of a message is swept with its run after a day, so a
  card ends well before.
  """
  @spec hours() :: pos_integer()
  def hours, do: @hours

  @doc "Whether a call of the run `run_id` may ask a person: the run answers a message in the page editor."
  @spec asks?(String.t() | nil, String.t() | nil) :: boolean()
  def asks?(run_id, site_id), do: answering(run_id, site_id) != nil

  defp answering(run_id, site_id) when is_binary(run_id) and is_binary(site_id) do
    with %{state: :working, document_kind: kind} = message <-
           AssistantMessage.of_run(run_id, site_id),
         true <- kind in Section.kinds() do
      message
    else
      _another_run -> nil
    end
  end

  defp answering(_run_id, _site_id), do: nil

  @doc """
  What the card of an agent step that asks for the tools `names` says otherwise when its run answers a
  message of the page editor: its `title`, whose message it is (`assistant_for`), the record it is
  `about`, with its editor's address, and `why` it asks. Nothing for any other run. Two reads.
  """
  @spec words(map(), [String.t()]) :: map()
  def words(%{sandbox: true, actor: person} = context, names) do
    case answering(context[:run_id], context[:site_id]) do
      nil ->
        %{}

      %{document_kind: kind, document_id: id, person_id: person_id, site_id: site_id} ->
        %{
          title: title(names),
          assistant_for: person_id,
          about: Asked.about(%{"source" => kind, "id" => id}, actor: person, tenant: site_id),
          why:
            said(
              gettext_noop(
                "The assistant of the page editor asks before it does this. It hears the answer, and goes on."
              )
            )
        }
    end
  end

  def words(_context, _names), do: %{}

  defp title([name]),
    do: plain("default", gettext_noop("Let the assistant use \"{$tool}\"?"), tool: name)

  defp title(_names), do: said(gettext_noop("Let the assistant use these tools?"))

  @doc "The card the answer `message` waits on, as `person` reads it, or nil. Two reads."
  @spec read(AssistantMessage.t(), map()) :: shown() | nil
  def read(%{state: :working, run_id: "" <> run_id, site_id: site_id}, person) do
    Wait
    |> Ash.Query.for_read(:open_of_run, %{run_id: run_id}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(kind == :decision)
    |> Ash.Query.load(waits_for: Audience.args(person))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
    |> shown(person)
  end

  def read(_ended, _person), do: nil

  defp shown(nil, _person), do: nil

  defp shown(%{asked: asked, waits_for: may?} = card, person) do
    ids = for "user:" <> id <- asked, do: id

    %{card: card, may?: may?, who: Answering.who(asked, People.by_id(ids, person))}
  end

  @doc """
  Answers `card` as `person`, `:yes` or `:no`, by the card's own rules (`MishkaAutomation.Wait`
  `:answer`). `{:error, sentence}` says why not, as when somebody answered it meanwhile.
  """
  @spec answer(Wait.t(), :yes | :no, map()) :: {:ok, Wait.t()} | {:error, String.t()}
  def answer(card, answer, person) do
    given = given(answer)

    case Scope.update(card, :answer, %{answer: given}, person) do
      {:ok, answered} ->
        :telemetry.execute(@answered, %{count: 1}, %{
          wait_id: answered.id,
          kind: given["answer"],
          user_id: person.id,
          where: :assistant
        })

        {:ok, answered}

      {:error, error} ->
        {:error, Ask.sentence(error)}
    end
  end

  defp given(:yes), do: %{"answer" => "approved"}

  # A refusal needs words, and the model reads them.
  defp given(:no), do: %{"answer" => "rejected", "note" => said(@no), "reason_kind" => "other"}

  @doc """
  Why a part of the answer of the run `run_id` was not done: its newest card nobody said yes to, in a
  sentence, or nil. At most two reads.
  """
  @spec refused(String.t(), String.t()) :: String.t() | nil
  def refused(run_id, site_id) do
    Wait
    |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(run_id == ^run_id and kind == :decision)
    |> Ash.Query.filter(state == :expired or answer_kind == :rejected)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!()
    |> why()
  end

  defp why(nil), do: nil

  defp why(%{state: :expired} = card),
    do:
      plain("default", gettext_noop("Nobody answered in time, so this was not done: {$what}."),
        what: what(card)
      )

  defp why(%{answered_by_id: id, answer: answer} = card) do
    said = said(@no)

    case {[id] |> People.by_id(nil) |> Map.get(id), answer["note"]} do
      {nil, _note} ->
        plain("default", gettext_noop("A person said no, so this was not done: {$what}."),
          what: what(card)
        )

      {%{name: name}, ^said} ->
        plain("default", gettext_noop("{$name} said no, so this was not done: {$what}."),
          name: name,
          what: what(card)
        )

      {%{name: name}, note} ->
        plain(
          "default",
          gettext_noop("{$name} said no, so this was not done: {$what}. The reason: {$why}"),
          name: name,
          what: what(card),
          why: note |> to_string() |> String.slice(0, 500)
        )
    end
  end

  # What a yes would have run, as the card said it.
  defp what(%{decision: decision, title: title}) do
    case for %{"text" => text} <- List.wrap(decision["next"]), do: text do
      [] -> title
      texts -> Enum.join(texts, ", ")
    end
  end

  defp said(sentence), do: plain("default", sentence, [])
end
