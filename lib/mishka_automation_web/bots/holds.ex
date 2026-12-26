# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.Holds do
  @moduledoc """
  Lifting a person's hold on a team (#58, #38), on the Bots page and on the team's: the button of
  `MishkaAutomationWeb.Bots.Parts.hold/1`, its question, and what comes of it. A person's own hold asks nothing but whether; another
  person's asks why, and the row keeps the answer.

  The page calls `attach/2` in `mount/3`, with its `reload`, draws `MishkaCmsCoreWeb.Live.Admin.Ask.window/1`,
  and hands the question's answer on: it reaches the page's own `handle_event/3`, never a hook.

      def handle_event("do_lift", params, socket),
        do: {:noreply, Holds.lift(socket, params, &load/1)}
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4]

  alias MishkaAutomation.{BotHold, Scope}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaCmsCoreWeb.Live.Admin.Ask
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.Socket

  @doc "Answers the holds' buttons on the page; `reload` reads its facts again after a change."
  @spec attach(Socket.t(), (Socket.t() -> Socket.t())) :: Socket.t()
  def attach(socket, reload),
    do: attach_hook(socket, :bot_holds, :handle_event, &pressed(&1, &2, &3, reload))

  defp pressed("ask_lift", %{"id" => id}, %{assigns: %{may_write?: true}} = socket, reload) do
    case Page.hold(socket.assigns.reader, id) do
      %BotHold{lifted_at: nil} = hold -> {:halt, ask(socket, hold, hold.team)}
      _lifted_or_gone -> {:halt, reload.(socket)}
    end
  end

  defp pressed(_event, _params, socket, _reload), do: {:cont, socket}

  @doc "Lifts the hold `params` name, once the person confirmed it: the page's `\"do_lift\"`."
  @spec lift(Socket.t(), map(), (Socket.t() -> Socket.t())) :: Socket.t()
  def lift(
        %{assigns: %{may_write?: true, reader: person}} = socket,
        %{"id" => id} = params,
        reload
      ) do
    with %BotHold{} = hold <- Page.hold(person, id),
         {:ok, _lifted} <- Scope.update(hold, :lift, %{lift_note: params["reason"]}, person) do
      socket |> reload.() |> Toast.push(:ok, gettext("The hold is lifted."))
    else
      nil ->
        reload.(socket)

      {:error, error} ->
        socket |> reload.() |> Toast.push(:error, Raised.refusal(error, "a hold of a team"))
    end
  end

  def lift(socket, _params, _reload), do: socket

  @doc "Asks whether `hold` on `team` is lifted, and why when it is another person's."
  @spec ask(Socket.t(), BotHold.t(), map()) :: Socket.t()
  def ask(%{assigns: %{reader: %{id: reader_id}}} = socket, hold, team) do
    confirm =
      case hold.by_id do
        ^reader_id ->
          [
            title: gettext("Lift your hold?"),
            body:
              gettext("{$name} works again, if nothing else holds it, and takes what waited.",
                name: team.name
              ),
            tone: :info,
            confirm_label: gettext("Lift the hold")
          ]

        _another ->
          [
            title:
              gettext("Lift the hold of {$name}?", name: hold.by_name || gettext("somebody")),
            body:
              gettext(
                "Lift it only if you know that its reason is gone. The team keeps that you did it, and why."
              ),
            tone: :warn,
            confirm_label: gettext("Lift the hold"),
            reason: [
              label: gettext("Why is it safe now?"),
              placeholder: gettext("The page was fixed this morning"),
              required: true
            ]
          ]
      end

    Ask.ask(socket, confirm, hold, "do_lift", %{"id" => hold.id})
  end
end
