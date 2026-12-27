# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Decisions.Press do
  @moduledoc """
  One press answers one card: the one it was pressed on, as the person read it.

  A page that puts another card where the answered one stood (Decisions, which opens the next
  waiting card, and One run, whose next step may ask too) would let the second click of a double
  click approve a card nobody read. So:

    * a card that came **by itself** is guarded for a moment (`guard/2`): its answering buttons are
      drawn disabled (`guarded?/2`) until `{:card_guard_over, id}` comes, which the page asks for
      once the card is drawn (`over_soon/2`) and hands to `over/2`;
    * an answering button sends the card's `id` and its `version/1`, and the page answers only the
      card that is still what was read (`read?/2`).

  A form left open over a card that ended elsewhere is refused with who answered it. Nothing typed
  in it can be sent any more, so closing its window does not ask to discard it (`attach/2`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [attach_hook: 4]

  alias MishkaAutomation.Decisions.CardForm
  alias Phoenix.LiveView.Socket

  @guard_ms 1_000
  @forms ["reject-form-", "changes-form-", "give-form-"]

  @doc """
  Puts on a page the end of an answer form whose card waits no more: refused, it holds nothing to
  discard. `card` reads the card its window was opened for from the page's assigns. One read, only
  after a refusal.
  """
  @spec attach(Socket.t(), (map() -> map() | nil)) :: Socket.t()
  def attach(socket, card) when is_function(card, 1),
    do: attach_hook(socket, :automation_answer_forms, :handle_info, &failed(&1, &2, card))

  defp failed({:form_failed, form, _failure}, socket, card) when is_binary(form) do
    case String.starts_with?(form, @forms) do
      true ->
        if not CardForm.waits?(card.(socket.assigns)),
          do: send(self(), {:form_dirty, form, false})

        {:halt, socket}

      false ->
        {:cont, socket}
    end
  end

  defp failed(_message, socket, _card), do: {:cont, socket}

  @doc "Guards the card `id`, which took another's place without a press; nil guards none."
  @spec guard(Socket.t(), String.t() | nil) :: Socket.t()
  def guard(socket, id), do: assign(socket, :guarded, id)

  @doc """
  Tells `page` that the guard of the card `id` ends in a moment. The page's own read of the card
  calls it from its task, so the moment starts when there is a card to draw.
  """
  @spec over_soon(pid(), String.t()) :: reference()
  def over_soon(page, id) do
    Process.send_after(page, {:card_guard_over, id}, guard_ms())
  end

  @doc "How long what took an answered one's place is guarded, in milliseconds."
  @spec guard_ms() :: non_neg_integer()
  def guard_ms, do: Application.get_env(:mishka_automation, :decision_guard_ms, @guard_ms)

  @doc "The guard of the card `id` is over; a later card's guard stays."
  @spec over(Socket.t(), String.t()) :: Socket.t()
  def over(%{assigns: %{guarded: id}} = socket, id), do: guard(socket, nil)
  def over(socket, _id), do: socket

  @doc "Whether `card` came by itself a moment ago, so its answering buttons wait."
  @spec guarded?(String.t() | nil, map() | nil) :: boolean()
  def guarded?(id, %{id: id}) when is_binary(id), do: true
  def guarded?(_guarded, _card), do: false

  @doc """
  What a person reads of `card` before they answer, as one number: the card's state and its
  decision. A reminder, a card given to someone else or one more thing that waits for the same answer
  (`MishkaAutomation.Decisions.Card.since/1`) does not change it. A page that draws
  something read for the person on the decision compares the press with a card that has it too.
  """
  @spec version(map()) :: non_neg_integer()
  def version(%{state: state, decision: %{"waiting" => _count} = decision}),
    do: version(%{state: state, decision: Map.delete(decision, "waiting")})

  def version(%{state: state, decision: decision}), do: :erlang.phash2({state, decision})

  @doc "Whether the `version` an event sent is the one `card` has now."
  @spec read?(map(), String.t() | non_neg_integer() | nil) :: boolean()
  def read?(card, version), do: to_string(version) == to_string(version(card))

  @doc "What a person is told when the card they answered is not what they read any more."
  @spec changed_text() :: String.t()
  def changed_text,
    do: gettext("This card changed while you read it. Read it again, then answer.")
end
