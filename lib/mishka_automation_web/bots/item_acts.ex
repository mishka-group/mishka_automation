# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.ItemActs do
  @moduledoc """
  What a person does with an item of a mailbox (#58), on a bot's page and on a team's: "Answer in its place", "Give to
  another bot", "Come back later", "Not the bot's job", "Open it again", "Give the talk back", and for a reply that is ready "Send the reply",
  "Change it" and "Drop it".

  The page calls `attach/2` in `mount/3`, draws `buttons/1` where the item is, and `window/1` last in its markup.
  `attach/2` answers the buttons itself; a form that was saved, or a change that was made, runs the page's
  `reload`. Each runs the item's own action as the person, so its rules decide, and a second press of
  somebody else's click says that something else happened meanwhile.

  "Not the bot's job", "Send the reply" and "Drop it" ask first, and the question's answer reaches the page's own
  `handle_event/3`, never a hook, so the page hands it on:

      def handle_event("item_do_" <> act, params, socket),
        do: {:noreply, ItemActs.confirmed(socket, act, params, &load/1)}

  ## Test ids

  `item-<answer|give|later|away|reopen|back|send|reword|drop|again>`, `item-window`, `item-window-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4, send_update: 2]

  alias Ash.Notifier.Notification
  alias MishkaAutomation.{BotItem, BotTalk, ChannelDelivery, Scope}
  alias MishkaAutomation.Bots.{Mail, Page}

  alias MishkaAutomation.Bots.Page.{
    ItemAnswerForm,
    ItemAwayForm,
    ItemGiveForm,
    ItemLaterForm,
    ItemRewordForm
  }

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomationWeb.Bots.Parts
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.Socket
  alias Phoenix.Socket.Broadcast

  @window "item-window"
  @forms %{
    "answer" => ItemAnswerForm,
    "away" => ItemAwayForm,
    "give" => ItemGiveForm,
    "later" => ItemLaterForm,
    "reword" => ItemRewordForm
  }
  @resources Map.values(@forms)

  @doc """
  Puts the item's buttons on the page. `table` is the id of its list of items, and `reload` reads the page's facts
  again after a change.
  """
  @spec attach(Socket.t(), String.t(), (Socket.t() -> Socket.t())) :: Socket.t()
  def attach(socket, table, reload) do
    relisted = &relisted(&1, table, reload)

    socket
    |> assign(item_act: nil)
    |> attach_hook(:bot_item_sent_again, :handle_event, &sent_again(&1, &2, &3, relisted))
    |> attach_hook(:bot_item_lost, :handle_info, &lost(&1, &2, relisted))
    |> attach_hook(:bot_item_acts, :handle_event, &pressed(&1, &2, &3, reload))
    |> attach_hook(:bot_item_acts_saved, :handle_info, &saved(&1, &2, reload))
  end

  ## What a person presses

  defp sent_again("item_again", %{"id" => id}, socket, reload) do
    done = gettext("It is sent again, in its turn.")

    {:halt,
     act(socket, id, reload, done, fn item, person ->
       case Page.lost(item, person) do
         nil -> :ok
         delivery -> Scope.update(delivery, :again, %{}, person)
       end
     end)}
  end

  defp sent_again(_event, _params, socket, _reload), do: {:cont, socket}

  # An answer that no chat took changes its delivery and not its item, so the list does not hear of it.
  defp lost(
         %Broadcast{
           payload: %Notification{data: %ChannelDelivery{key: "bot:" <> _item, state: state}}
         },
         socket,
         reload
       )
       when state in [:failed, :uncertain],
       do: {:halt, reload.(socket)}

  defp lost(_message, socket, _reload), do: {:cont, socket}

  defp relisted(socket, table, reload) do
    send_update(MishkaGervaz.Table.Web.Live, id: table, gervaz_refresh: true)
    reload.(socket)
  end

  defp pressed("item_send", %{"id" => id}, socket, _reload) do
    {:halt, allowed(socket, &ask_send(&1, id, Page.item(&1.assigns.reader, id)))}
  end

  defp pressed("item_drop", %{"id" => id}, socket, _reload) do
    confirm = [
      title: gettext("Drop this reply?"),
      body:
        gettext(
          "Nothing is posted. The person who asked gets no answer from the bot. This cannot be taken back."
        ),
      tone: :danger,
      confirm_label: gettext("Drop it"),
      reason: [
        label: gettext("Why, for the others"),
        placeholder: gettext("The person has the answer already")
      ]
    ]

    {:halt, allowed(socket, &Ask.ask(&1, confirm, nil, "item_do_drop", %{"id" => id}))}
  end

  defp pressed("item_reopen", %{"id" => id}, socket, reload) do
    {:halt,
     act(socket, id, reload, gettext("It is open again, and wakes its bot."), fn item, person ->
       Scope.update(item, :reopen, %{}, person)
     end)}
  end

  defp pressed("item_back", %{"id" => id}, socket, reload) do
    {:halt,
     act(socket, id, reload, gettext("The bot answers in this talk again."), fn item, person ->
       case Page.talk(item, person) do
         %BotTalk{} = talk -> Scope.destroy(talk, :give_back, person)
         nil -> :ok
       end
     end)}
  end

  defp pressed("item_" <> which, %{"id" => id}, socket, _reload)
       when is_map_key(@forms, which),
       do: {:halt, allowed(socket, &opened(&1, which, Page.item(&1.assigns.reader, id)))}

  defp pressed(_event, _params, socket, _reload), do: {:cont, socket}

  defp ask_send(socket, _id, nil), do: gone(socket)

  defp ask_send(socket, id, item) do
    confirm = [
      title: gettext("Send this reply?"),
      body:
        gettext(
          "It is posted where the question was asked, under the name of {$bot}. This cannot be taken back.",
          bot: item.bot_name
        ),
      tone: :warn,
      confirm_label: gettext("Send the reply")
    ]

    Ask.ask(socket, confirm, nil, "item_do_send", %{"id" => id})
  end

  @doc "Sends or drops the reply of the item `params` name, once the person confirmed it: the page's `\"item_do_\" <> act`."
  @spec confirmed(Socket.t(), String.t(), map(), (Socket.t() -> Socket.t())) :: Socket.t()
  def confirmed(socket, "send", %{"id" => id}, reload) do
    act(socket, id, reload, gettext("The reply was sent."), fn item, person ->
      Scope.update(item, :send, %{}, person)
    end)
  end

  def confirmed(socket, "drop", %{"id" => id} = params, reload) do
    act(socket, id, reload, gettext("The reply was dropped. Nothing was posted."), fn item,
                                                                                      person ->
      Scope.update(item, :drop, %{words: words(params["reason"])}, person)
    end)
  end

  def confirmed(socket, _act, _params, _reload), do: socket

  defp words(given) do
    case given |> to_string() |> String.trim() |> String.slice(0, 160) do
      "" -> nil
      words -> words
    end
  end

  defp allowed(%{assigns: %{may_write?: true}} = socket, fun), do: fun.(socket)
  defp allowed(socket, _fun), do: socket

  defp opened(socket, _which, nil), do: gone(socket)

  defp opened(socket, which, item) do
    socket
    |> assign(:item_act, %{form: which, item: item, round: System.unique_integer([:positive])})
    |> Windows.open(@window)
  end

  defp gone(socket), do: Toast.push(socket, :error, gettext("It is not here any more."))

  defp act(socket, id, reload, done, fun) do
    allowed(socket, fn %{assigns: %{reader: person}} = socket ->
      with %BotItem{} = item <- Page.item(person, id),
           result when result == :ok or elem(result, 0) == :ok <- fun.(item, person) do
        socket |> reload.() |> Toast.push(:ok, done)
      else
        nil ->
          gone(socket)

        {:error, error} ->
          socket |> reload.() |> Toast.push(:error, Raised.refusal(error, "a change of an item"))
      end
    end)
  end

  ## What was saved

  defp saved(message, socket, reload) do
    Parts.form_done(message, socket,
      window: @window,
      act: :item_act,
      of: @resources,
      done: &done/1,
      reload: reload
    )
  end

  defp done(ItemAnswerForm),
    do: gettext("Your answer was sent. The bot is silent in this talk until you give it back.")

  defp done(ItemAwayForm), do: gettext("It is off this mailbox.")
  defp done(ItemGiveForm), do: gettext("It has another bot now, which wakes for it.")
  defp done(ItemRewordForm), do: gettext("The reply was changed. It still waits for Send.")
  defp done(ItemLaterForm), do: gettext("It is put away, and comes back by itself.")

  ## Drawing

  attr(:item, :map, required: true)
  attr(:user, :map, required: true)

  @doc "The buttons of `item`, those it may take now."
  def buttons(assigns) do
    assigns =
      assign(assigns, :shown, for({key, _label} = act <- acts(), may?(key, assigns), do: act))

    ~H"""
    <Components.action_button
      :for={{key, label} <- @shown}
      phx-click={"item_#{key}"}
      phx-value-id={@item.id}
      data-testid={"item-#{key}"}
    >
      {label}
    </Components.action_button>
    """
  end

  defp acts,
    do: [
      {:send, gettext("Send the reply")},
      {:reword, gettext("Change it")},
      {:drop, gettext("Drop it")},
      {:answer, gettext("Answer in its place")},
      {:give, gettext("Give to another bot")},
      {:away, gettext("Not its job")},
      {:later, gettext("Come back later")},
      {:again, gettext("Send it again")},
      {:reopen, gettext("Open it again")},
      {:back, gettext("Give the talk back to the bot")}
    ]

  defp may?(:back, %{item: %{person_has_it: has?}}), do: has?
  defp may?(:give, %{item: %{team_id: nil}}), do: false
  defp may?(:away, %{item: %{state: state}}), do: state in Mail.may(:close)

  defp may?(:again, %{item: %{undelivered: lost?}, user: user}),
    do: lost? == true and Page.may_send_again?(user)

  defp may?(key, %{item: %{state: state}}), do: state in Mail.may(key)

  attr(:act, :any, required: true)
  attr(:user, :map, required: true)

  @doc "The window of the form that is open, if one is."
  def window(%{act: nil} = assigns), do: ~H""

  def window(%{act: %{form: which, item: item}} = assigns) do
    {icon, title, sub, save} = words(which, item)

    assigns =
      assign(assigns,
        icon: icon,
        title: title,
        sub: sub,
        save: save,
        resource: Map.fetch!(@forms, which),
        defaults: %{
          record_id: item.id,
          answer: if(which == "reword", do: item.answer),
          say: if(which == "away", do: Page.not_ours()),
          own_team_id: item.team_id,
          site_id: item.site_id,
          team_id: if(which != "away", do: item.team_id),
          holder_id: item.bot_id
        }
      )

    ~H"""
    <Parts.form_window
      id="item-window"
      icon={@icon}
      title={@title}
      sub={@sub}
      resource={@resource}
      round={@act.round}
      user={@user}
      defaults={@defaults}
      save={@save}
      testid="item-window-save"
    />
    """
  end

  defp words("answer", item),
    do:
      {"chat", gettext("Answer in place of {$bot}", bot: item.bot_name),
       gettext(
         "What it is doing for this stops, and it stays silent in this talk until you give it back."
       ), gettext("Send the answer")}

  defp words("reword", item),
    do:
      {"edit", gettext("Change the reply of {$bot}", bot: item.bot_name),
       gettext("It goes out in your words once you send it."), gettext("Save it")}

  defp words("give", item),
    do:
      {"swap", gettext("Give it to another bot"),
       gettext("{$bot} lets it go, and the other bot wakes for it.", bot: item.bot_name),
       gettext("Give it")}

  defp words("away", item),
    do:
      {"route", (item.team_id && gettext("Not the team's job")) || gettext("Not its job"),
       gettext("What a bot is doing for it stops."), gettext("Do it")}

  defp words("later", _item),
    do:
      {"clock", gettext("When does it come back?"),
       gettext("Until then no bot takes it. What one is doing for it stops."),
       gettext("Put it away")}
end
