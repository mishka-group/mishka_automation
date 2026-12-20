# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.ShareForms do
  @moduledoc """
  What the share windows of Knowledge and of one note (#235) read and answer:

    * `ask_options/1`, the places "Ask to share this note wider" offers a note (wider only), and
      `approve_options/2`, the places "Share …" offers a request (up to the one asked), each as
      the cards' `[label:, value:, description:]`, read once as the window opens and handed in
      its `defaults` (`share_options`), which `options/1` gives the field;
    * `deciders/2`, the picker of the people of the form's site who may share notes;
    * `answer/3`, a person's answer of a request's card, the one way a request is decided
      (`MishkaAutomation.Knowledge.ShareCard`): Approve and Keep narrow on Knowledge answer it as
      Decisions does.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Decisions.{Audience, CardForm}
  alias MishkaAutomation.Knowledge.Share
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeShareRequest}
  alias MishkaAutomation.Resources.Changes.KnowledgeShareOpen
  alias MishkaAutomationWeb.Pickers

  @doc """
  The places a note may ask for, wider than where it is. Two reads at most: its memory (none when
  the note carries it loaded) and the site's (none when its memory is the site's).
  """
  @spec ask_options(map()) :: [keyword()]
  def ask_options(note) do
    memory = memory(note)

    note
    |> Share.targets(memory, KnowledgeShareOpen.site_memory_id(memory, note.site_id))
    |> Enum.map(
      &[
        label: Share.ask_name(&1.scope),
        value: Atom.to_string(&1.scope),
        description: Share.ask_line(&1.scope)
      ]
    )
  end

  defp memory(%{memory: %KnowledgeMemory{} = memory}), do: memory

  defp memory(note),
    do: Ash.get!(KnowledgeMemory, note.memory_id, tenant: note.site_id, authorize?: false)

  @doc """
  The places a person may approve `request` for, its note (`note`) where it is now; a project of
  whoever asked is named by its memory and moves the note there. Two reads, three when a request
  for the whole site also offers the asker's projects.
  """
  @spec approve_options(map(), map()) :: [keyword()]
  def approve_options(request, note) do
    memory = Ash.get!(KnowledgeMemory, note.memory_id, tenant: note.site_id, authorize?: false)

    request
    |> Share.options(note, memory, KnowledgeShareOpen.site_memory_id(memory, note.site_id), fn ->
      KnowledgeShareOpen.asker_projects(request, note)
    end)
    |> Enum.map(&[label: approve_name(&1), value: Share.value(&1), description: approve_line(&1)])
  end

  defp approve_name(%{name: name}) when is_binary(name), do: name
  defp approve_name(target), do: Share.approve_name(target.scope)

  defp approve_line(%{name: name}) when is_binary(name),
    do:
      gettext("Every workflow and bot of {$project}. It moves to that project's memory.",
        project: name
      )

  defp approve_line(target), do: Share.approve_line(target.scope)

  @doc "The cards of a share window's place field: the window's `share_options`."
  @spec options(map()) :: [keyword()]
  def options(state), do: (Map.get(state, :defaults) || %{}) |> Map.get(:share_options, [])

  @doc "The options of \"Look at it again\"."
  @spec look_again_options(map()) :: [{String.t(), String.t()}]
  def look_again_options(_state), do: Share.look_again_options()

  @doc """
  A picker of who decides: the people of the form's site who hold
  `admin:dashboard:automation:knowledge:share` themselves (`MishkaAutomation.Decisions.Audience.holds/2`,
  the way a card's audience is matched), by address.
  """
  @spec deciders(Ash.Query.t(), map()) :: Ash.Query.t()
  def deciders(query, state) do
    site_id = Pickers.site_id(state)
    [share | _api] = Share.sharers()
    holds = Audience.holds(Audience.row_person(), share)

    query
    |> Ash.Query.filter(site_id == ^site_id and ^holds)
    |> Ash.Query.sort(email: :asc, id: :asc)
  end

  @doc """
  Answers the card of `request` as `actor` with `answer` (`"answer"`: `"approved"` or
  `"rejected"`, and `"to"`, `"again"`, `"note"`), through the card's own `:answer` (its master
  twin for a master), whose audience decides who may. Answers the request as it is after. A
  request answered meanwhile is refused with what was decided: "Someone already answered this
  request. It is shared with the whole site."
  """
  @spec answer(map(), map(), map()) :: {:ok, map()} | {:error, term()}
  def answer(%{state: state} = request, _answer, _actor) when state != :open,
    do: {:error, answered(request)}

  def answer(request, answer, actor) do
    with {:ok, card} <- card(request),
         {:ok, _answered} <-
           MishkaAutomation.Scope.update(card, :answer, %{answer: answer}, actor) do
      Ash.get(KnowledgeShareRequest, request.id, tenant: request.site_id, authorize?: false)
    end
  end

  # A request answered meanwhile (another tab, another person): who answered is not said, what
  # they decided is, since whoever got this far may read the request.
  defp answered(%{state: :approved} = request),
    do:
      refusal(
        gettext("Someone already answered this request. It is shared with {$place}.",
          place: Share.shared_with(request.decided_scope)
        )
      )

  defp answered(%{state: :kept_narrow} = request),
    do:
      refusal(
        gettext("Someone already answered this request. It stays {$now}.",
          now: request |> MishkaAutomationWeb.Knowledge.Words.share_now() |> String.downcase()
        )
      )

  defp answered(_taken_back), do: refusal(gettext("The request was taken back."))

  defp refusal(message),
    do: Ash.Error.Changes.InvalidAttribute.exception(field: :base, message: message)

  # The request's card, read as the system: its answer checks the person against the card's
  # audience (`MishkaAutomation.Resources.Validations.MayAnswer`), so one who may share notes
  # answers it from Knowledge without Decisions' own area.
  defp card(%{card_id: id, site_id: site_id}) when is_binary(id) do
    case Ash.get(MishkaAutomation.Wait, id, tenant: site_id, authorize?: false) do
      {:ok, %{state: :open} = card} -> {:ok, card}
      _gone -> {:error, CardForm.gone()}
    end
  end

  defp card(_request), do: {:error, CardForm.gone()}
end
