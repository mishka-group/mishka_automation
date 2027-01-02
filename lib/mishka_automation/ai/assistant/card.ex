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
  nobody answers in 12 hours, the model is told so and ends its answer, which says it too (`MishkaAutomation.Decisions.Refused`).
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
  alias MishkaAutomation.Builder.{NewComponent, OtherDocument}
  alias MishkaAutomation.Decisions.{Audience, Refused}
  alias MishkaAutomation.Decisions.People, as: Answering
  alias MishkaAutomation.Hub.Asked
  alias MishkaAutomation.Tools.Handed

  @answered [:mishka_cms, :automation_card, :answered]
  @hours 12
  @new NewComponent.tool()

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
  def asks?(run_id, site_id), do: AssistantMessage.on_a_page(run_id, site_id) != nil

  @doc """
  What the card of an agent step that asks for the tools `names`, with its `calls`, says
  otherwise when its run answers a message of the page editor: its `title`, whose message it is
  (`assistant_for`), the record it is `about`, with its editor's address, and `why` it asks. It is about
  the other page or the layout a call names, else the open one. A card that asks for new components alone
  names them, and holds each as the call gives it (`components`), for
  `MishkaAutomationWeb.Builder.NewComponent` to show. Nothing for any other run. Two reads.
  """
  @spec words(map(), [String.t()], [map()]) :: map()
  def words(%{sandbox: true, actor: person} = context, names, calls) do
    case AssistantMessage.on_a_page(context[:run_id], context[:site_id]) do
      nil ->
        %{}

      %{person_id: person_id, site_id: site_id} = message ->
        made = for %{"tool" => @new, "arguments" => arguments} <- calls, do: made(arguments)
        alone? = made != [] and length(made) == length(calls)

        %{
          title: if(alone?, do: new_title(made), else: title(names)),
          assistant_for: person_id,
          about:
            calls
            |> Enum.map(& &1["arguments"])
            |> record(message)
            |> Asked.about(actor: person, tenant: site_id),
          components: made,
          why:
            said(
              gettext_noop(
                "The assistant of the page editor asks before it does this. It hears the answer, and goes on."
              )
            )
        }
        |> Map.merge(if alone?, do: %{body: new_body(made)}, else: %{})
    end
  end

  def words(_context, _names, _calls), do: %{}

  defp made(%{"input" => %{} = input}), do: NewComponent.given(input)
  defp made(%{} = arguments), do: NewComponent.given(arguments)

  defp new_title([%{"name" => name}]),
    do:
      plain("default", gettext_noop("Make the component \"{$name}\"?"), name: Handed.clean(name))

  defp new_title(_several), do: said(gettext_noop("Make these components?"))

  # What it is for, and what a yes does not do yet; the component itself is drawn under it.
  defp new_body(made) do
    for(
      %{"description" => "" <> what} <- made,
      do: what |> Handed.clean() |> String.slice(0, 300)
    )
    |> Kernel.++([
      said(
        gettext_noop(
          "It takes its content through its attributes. A yes puts it in the site's list of components, and nobody outside sees it before a person publishes a page that holds it."
        )
      )
    ])
    |> Enum.join("\n\n")
  end

  defp record(calls, %{document_kind: kind, document_id: id} = message) do
    open = %{"source" => kind, "id" => id}

    Enum.find(Enum.map(calls, &Map.merge(open, on(&1))), open, fn named ->
      OtherDocument.other?(%{source: named["source"], id: named["id"]}, message)
    end)
  end

  defp on(%{"input" => %{} = input}), do: on(input)
  defp on(%{} = arguments), do: Map.take(arguments, ["source", "id"])
  defp on(_none), do: %{}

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
  defp given(:no),
    do: %{"answer" => "rejected", "note" => Refused.sentence(), "reason_kind" => "other"}

  defp said(sentence), do: plain("default", sentence, [])
end
