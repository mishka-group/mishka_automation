# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Practice do
  @moduledoc """
  The practice chat (`MishkaAutomation.Channels.Practice`) at
  `/admin/dashboard/automation/bots/channels/practice/chat`: a person makes a bot, plays both people
  who write to it (`MishkaAutomation.Channels.Practice.Cast`), presses the buttons of its cards, answers
  one of its messages or fills in the form a button opened, sends
  the last event again or with a wrong signature, and chooses how the bot's next messages end, so
  everything a chat platform does can be tried with no account anywhere.

  `?bot=`, `?room=` and `?as=` name the bot, the room and who writes. The bots are the ones this
  site made, in the memory of this node: a restart begins with none. A production build has no
  practice chat, and there this page is not here.

  ## Test ids

  `practice-page`, `practice-make`, `practice-bot`, `practice-token`, `practice-room`,
  `practice-person`, `practice-line`, `practice-press`, `practice-add`, `practice-answers`,
  `practice-again`, `practice-status`, `practice-make-telegram`, `practice-privacy`,
  `practice-privacy-turn`, `practice-make-slack`, `practice-signing`, `practice-test-address`,
  `practice-say`, `practice-make-discord`, `practice-public-key`, `practice-application`,
  `practice-address`, `practice-give`, `practice-answer`, `practice-answering`,
  `practice-answer-no-more`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.channel.practice")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Channels.Practice.{
    Cast,
    Discord,
    PortalForm,
    SayForm,
    Slack,
    Telegram,
    World
  }

  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaGervaz.Toast

  @answers ~w(ok wait down silent gone denied)
  @signs %{"right" => nil, "wrong" => :wrong, "none" => :none}

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("The practice chat"),
        here?: Parts.platform("practice") != nil
      )
      |> assign(
        followed: nil,
        round: 0,
        status: nil,
        answering: nil,
        bots: [],
        token: nil,
        bot: nil
      )
      |> Toast.attach()

    {:ok, new_socket}
  end

  @impl true
  def handle_params(params, _uri, %{assigns: %{here?: here?, all_sites: all?}} = socket)
      when not here? or all?,
      do: {:noreply, assign(socket, :params, params)}

  def handle_params(params, _uri, %{assigns: %{current_user: user}} = socket) do
    bots = World.bots(user.site_id)

    {token, bot} =
      Enum.find(bots, List.last(bots) || {nil, nil}, fn {_token, bot} ->
        bot.id == params["bot"]
      end)

    {:ok, room, person} = scene(params)

    new_socket =
      socket
      |> assign(
        bots: bots,
        token: token,
        bot: bot,
        room: room,
        person: person,
        status: nil,
        answering: nil
      )
      |> follow(token)

    {:noreply, new_socket}
  end

  defp scene(params) do
    with :error <- Cast.scene(params["room"], params["as"] || "41"), do: Cast.scene("p41", "41")
  end

  defp follow(%{assigns: %{followed: token}} = socket, token), do: socket

  defp follow(%{assigns: %{followed: old}} = socket, token) do
    if connected?(socket) do
      if old, do: Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, World.topic(old))
      if token, do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, World.topic(token))
      assign(socket, :followed, token)
    else
      socket
    end
  end

  @impl true
  def handle_event("make", _params, %{assigns: %{current_user: user, here?: true}} = socket)
      when is_binary(user.site_id) do
    {:ok, bot} = "Shop helper" |> World.make_bot(user.site_id) |> World.bot()
    {:noreply, push_patch(socket, to: Routes.practice_path() <> "?bot=" <> bot.id)}
  end

  def handle_event(
        "make_telegram",
        _params,
        %{assigns: %{current_user: user, here?: true}} = socket
      )
      when is_binary(user.site_id) do
    {:ok, bot} = "Shop helper" |> World.make_bot(user.site_id, Telegram) |> World.bot()
    {:noreply, push_patch(socket, to: Routes.practice_path() <> "?bot=" <> bot.id)}
  end

  def handle_event(
        "make_discord",
        _params,
        %{assigns: %{current_user: user, here?: true}} = socket
      )
      when is_binary(user.site_id) do
    {:ok, bot} = "Shop helper" |> Discord.make_app(user.site_id) |> World.bot()
    {:noreply, push_patch(socket, to: Routes.practice_path() <> "?bot=" <> bot.id)}
  end

  def handle_event("give", %{"id" => id}, %{assigns: %{bot: %{plays: Discord}} = at} = socket) do
    {_event, status} = World.give(at.token, at.room, at.person, id)
    {:noreply, assign(socket, :status, status)}
  end

  def handle_event("privacy", _params, %{assigns: %{token: token, bot: bot}} = socket)
      when is_binary(token) do
    :ok = World.privacy(token, not bot.privacy?)
    {:noreply, socket}
  end

  def handle_event("test_address", _params, %{assigns: %{token: token, bot: bot}} = socket)
      when is_binary(token) and bot.plays == Slack,
      do: {:noreply, assign(socket, :status, Slack.test_address(token))}

  def handle_event("answer", %{"id" => id}, %{assigns: %{bot: %{} = bot, room: room}} = socket) do
    line = Enum.find(lines(bot, room), &(&1.id == id))
    {:noreply, socket |> assign(:answering, line) |> update(:round, &(&1 + 1))}
  end

  def handle_event("answer_no_more", _params, %{assigns: %{token: token}} = socket)
      when is_binary(token) do
    :ok = World.given(token, %{form: nil})
    {:noreply, socket |> assign(:answering, nil) |> update(:round, &(&1 + 1))}
  end

  def handle_event("answers", %{"with" => answers}, %{assigns: %{token: token}} = socket)
      when answers in @answers and is_binary(token) do
    :ok = World.answer_with(token, answers(answers))
    {:noreply, socket}
  end

  def handle_event("press", %{"id" => id, "action" => action}, %{assigns: assigns} = socket)
      when is_binary(assigns.token) do
    {_event, status} = World.press(assigns.token, assigns.room, assigns.person, id, action)
    {:noreply, assign(socket, :status, status)}
  end

  def handle_event("again", %{"sign" => sign}, %{assigns: %{token: token}} = socket)
      when is_binary(token) and is_map_key(@signs, sign),
      do: {:noreply, assign(socket, :status, World.again(token, sign: @signs[sign]))}

  def handle_event("move", _params, %{assigns: %{token: token} = assigns} = socket)
      when is_binary(token) do
    kind = if is_map_key(assigns.bot.rooms, assigns.room.id), do: :removed, else: :added
    {_event, status} = World.move(token, kind, assigns.room, assigns.person)
    {:noreply, assign(socket, :status, status)}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp answers("wait"), do: {:wait, 30}
  defp answers(answers), do: String.to_existing_atom(answers)

  @impl true
  def handle_info({:form_saved, :create, %SayForm{} = said}, socket) do
    status = if said.kept?, do: :kept, else: said.answered || :nowhere
    {:noreply, socket |> update(:round, &(&1 + 1)) |> assign(status: status, answering: nil)}
  end

  def handle_info({:form_saved, :create, %PortalForm{bot: id}}, socket),
    do: {:noreply, push_patch(socket, to: Routes.practice_path() <> "?bot=" <> id)}

  def handle_info({:practice, _hash}, %{assigns: %{token: token}} = socket)
      when is_binary(token) do
    {:ok, bot} = World.bot(token)
    {:noreply, assign(socket, :bot, bot)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp platform(%{plays: Telegram}), do: "telegram"
  defp platform(%{plays: Slack}), do: "slack"
  defp platform(%{plays: Discord}), do: "discord"
  defp platform(_its_own), do: "practice"

  @impl true
  def render(%{here?: false} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="practice-page"><Parts.not_here /></div>
    """
  end

  def render(assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="practice-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <Components.page_head
        title={gettext("The practice chat")}
        crumbs={[
          %{label: gettext("Automation"), navigate: Routes.overview_path()},
          %{label: gettext("Bots"), navigate: Routes.bots_path()},
          %{label: gettext("The practice chat")}
        ]}
      >
        <:sub>
          {gettext(
            "A chat on this server alone. Make a bot, connect it, and play the people who write to it."
          )}
        </:sub>
        <:actions>
          <Components.action_button
            navigate={Routes.channel_connect_path(platform(@bot))}
            icon="link"
            data-testid="practice-connect"
          >
            {gettext("Connect it")}
          </Components.action_button>
        </:actions>
      </Components.page_head>

      <Parts.pick_site :if={@all_sites} />
      <div
        :if={!@all_sites}
        class="grid grid-cols-1 items-start gap-4 min-[980px]:grid-cols-[minmax(0,1fr)_minmax(0,2fr)]"
      >
        <Components.card
          icon="bot"
          title={gettext("Its bots")}
          sub={gettext("They live in the memory of this server. A restart begins with none.")}
        >
          <div class="flex flex-col gap-2">
            <.link
              :for={{_token, bot} <- @bots}
              patch={at(bot, @room, @person)}
              aria-current={bot.id == @bot.id && "true"}
              class={[
                "mk-row rounded-[11px] px-3 py-2 text-[12.5px] font-bold no-underline",
                chosen(bot.id == @bot.id)
              ]}
              data-testid="practice-bot"
            >
              {bot.name} {bot.id}
              <span class="block text-[11px] font-medium text-[#6f6d68]">
                {if Map.get(bot, :tested?, bot.address != nil),
                  do: gettext("connected"),
                  else: gettext("not connected yet")}
              </span>
            </.link>
            <Components.action_button phx-click="make" icon="plus" data-testid="practice-make">
              {gettext("Make a bot")}
            </Components.action_button>
            <Components.action_button
              phx-click="make_telegram"
              icon="plus"
              data-testid="practice-make-telegram"
            >
              {gettext("Make a bot of Telegram's")}
            </Components.action_button>
            <Components.action_button
              phx-click="make_discord"
              icon="plus"
              data-testid="practice-make-discord"
            >
              {gettext("Make an application of Discord's")}
            </Components.action_button>
            <details class="text-xs font-medium text-[#6f6d68]" data-testid="practice-make-slack">
              <summary class="cursor-pointer font-bold text-[#3a382f]">
                {gettext("Make an app of Slack's")}
              </summary>
              <p class="m-0 my-2">
                {gettext("Paste the manifest that Connect Slack shows in its first step.")}
              </p>
              <.live_component
                module={MishkaGervaz.Form.Web.Live}
                id={"practice-portal-#{length(@bots)}"}
                resource={PortalForm}
                current_user={@current_user}
              />
            </details>
          </div>
          <div :if={@token} class="mt-3">
            <Components.drawer_code id="practice-token" title={gettext("Its token")} code={@token} />
          </div>
          <div :if={@bot && @bot.plays == Slack} class="mt-3 flex flex-col gap-3">
            <Components.drawer_code
              id="practice-signing"
              title={gettext("Its signing secret")}
              code={@bot.secret}
            />
            <Components.action_button phx-click="test_address" data-testid="practice-test-address">
              {gettext("Test its address")}
            </Components.action_button>
          </div>
          <div :if={@bot && @bot.plays == Discord} class="mt-3 flex flex-col gap-3">
            <Components.drawer_code
              id="practice-application"
              title={gettext("Its application id")}
              code={Discord.keys(@token)["application"]}
            />
            <Components.drawer_code
              id="practice-public-key"
              title={gettext("Its public key")}
              code={@bot.public_key}
            />
            <div class="text-xs font-medium text-[#6f6d68]" data-testid="practice-address">
              <p class="m-0 mb-2">
                {gettext(
                  "Paste the address that Connect Discord shows in its third step. It is tested at once."
                )}
              </p>
              <.live_component
                module={MishkaGervaz.Form.Web.Live}
                id={"practice-address-#{@bot.id}"}
                resource={PortalForm}
                current_user={@current_user}
                defaults={%{bot: @bot.id}}
              />
            </div>
          </div>
          <div
            :if={@bot && @bot.plays == Telegram}
            class="mt-3 text-xs font-medium text-[#6f6d68]"
            data-testid="practice-privacy"
          >
            {if @bot.privacy?,
              do: gettext("Its privacy mode is on: what a group says to nobody is not sent to it."),
              else: gettext("Its privacy mode is off: it gets every message of its groups.")}
            <Components.action_button phx-click="privacy" data-testid="practice-privacy-turn">
              {if @bot.privacy?, do: gettext("Turn it off"), else: gettext("Turn it on")}
            </Components.action_button>
          </div>
          <div :if={@bot} class="mt-4">
            <div class="text-xs font-bold text-[#3a382f]">{gettext("How its next messages end")}</div>
            <div
              class="mt-2 flex flex-wrap gap-1.5"
              role="radiogroup"
              aria-label={gettext("How its next messages end")}
            >
              <button
                :for={{key, value, text} <- endings()}
                type="button"
                role="radio"
                aria-checked={to_string(@bot.answers == value)}
                phx-click="answers"
                phx-value-with={key}
                class={[
                  "cursor-pointer rounded-full border px-2.5 py-1 text-[11.5px] font-bold",
                  chosen(@bot.answers == value)
                ]}
                data-testid="practice-answers"
                data-with={key}
              >
                {text}
              </button>
            </div>
          </div>
        </Components.card>

        <Components.card
          :if={@bot}
          icon="chat"
          title={@room.name}
          sub={written_as(@bot, @room, @person)}
        >
          <div class="flex flex-wrap items-center gap-1.5">
            <.link
              :for={room <- Cast.rooms()}
              patch={at(@bot, room, @person)}
              aria-current={room.id == @room.id && "true"}
              class={[
                "rounded-full border px-2.5 py-1 text-[11.5px] font-bold no-underline",
                chosen(room.id == @room.id)
              ]}
              data-testid="practice-room"
              data-room={room.id}
            >
              {if room.kind == :direct,
                do: gettext("Private chat with {$name}", name: room.name),
                else: room.name}
            </.link>
            <span class="flex-auto"></span>
            <.link
              :for={person <- people(@room)}
              patch={at(@bot, @room, person)}
              class={[
                "rounded-full border px-2.5 py-1 text-[11.5px] font-bold no-underline",
                chosen(person.id == @person.id)
              ]}
              data-testid="practice-person"
              data-person={person.id}
            >
              {gettext("as {$name}", name: person.name)}
            </.link>
            <Components.action_button
              :if={@room.kind == :group}
              phx-click="move"
              data-testid="practice-add"
            >
              {if is_map_key(@bot.rooms, @room.id),
                do: gettext("Take the bot out"),
                else: gettext("Add the bot")}
            </Components.action_button>
          </div>

          <%!-- Turned round, so it stands at its newest line and stays there as one is added. --%>
          <div
            id="practice-talk"
            class="mt-3 flex max-h-[460px] min-h-[180px] flex-col-reverse overflow-y-auto rounded-[14px] bg-[#faf9f6]"
          >
            <ul
              id="practice-lines"
              class="m-0 flex grow list-none flex-col gap-2 p-3"
              aria-live="polite"
            >
              <li :if={lines(@bot, @room) == []} class="m-auto text-xs font-semibold text-[#6f6d68]">
                {gettext("Nothing was said here yet.")}
              </li>
              <li
                :for={line <- lines(@bot, @room)}
                class={[
                  "max-w-[85%] rounded-[13px] px-3 py-2 text-[12.5px] leading-[1.5]",
                  if(line.from[:bot?],
                    do: "self-start border border-[#ecebe6] bg-white",
                    else: "self-end bg-[#eeedfb]"
                  )
                ]}
                data-testid="practice-line"
              >
                <span class="block text-[11px] font-bold text-[#5c5a54]">{line.from.name}</span>
                <span class="[overflow-wrap:anywhere] whitespace-pre-line text-[#17161a]" dir="auto">{line.text}</span>
                <span :if={line.buttons != []} class="mt-2 flex flex-wrap gap-1.5">
                  <button
                    :for={button <- line.buttons}
                    type="button"
                    phx-click="press"
                    phx-value-id={line.id}
                    phx-value-action={button["action"]}
                    class="cursor-pointer rounded-[9px] border border-[#dcdad3] bg-white px-2.5 py-1 text-[11.5px] font-bold text-[#4f4bcc]"
                    data-testid="practice-press"
                  >
                    {button["label"]}
                  </button>
                </span>
                <button
                  :if={@bot.plays != Discord and line.from[:bot?]}
                  type="button"
                  phx-click="answer"
                  phx-value-id={line.id}
                  class="mt-1 block cursor-pointer border-0 bg-transparent p-0 text-[11px] font-bold text-[#4f4bcc] hover:underline"
                  data-testid="practice-answer"
                >
                  {if @bot.plays == Slack,
                    do: gettext("Answer in its thread"),
                    else: gettext("Answer it")}
                </button>
                <button
                  :if={@bot.plays == Discord}
                  type="button"
                  phx-click="give"
                  phx-value-id={line.id}
                  class="mt-1 block cursor-pointer border-0 bg-transparent p-0 text-[11px] font-bold text-[#4f4bcc] hover:underline"
                  data-testid="practice-give"
                >
                  {gettext("Give to the team")}
                </button>
              </li>
            </ul>
          </div>

          <p
            :if={@status}
            role="status"
            class="m-0 mt-2 text-[11.5px] font-semibold text-[#6f6d68]"
            data-testid="practice-status"
          >
            {status(@status, @bot)}
          </p>
          <div :if={@bot.last} class="mt-3 flex flex-wrap items-center gap-1.5">
            <span class="text-[11.5px] font-semibold text-[#6f6d68]">
              {gettext("The last request once more:")}
            </span>
            <Components.action_button
              :for={{sign, text} <- signs()}
              phx-click="again"
              phx-value-sign={sign}
              data-testid="practice-again"
              data-sign={sign}
            >
              {text}
            </Components.action_button>
          </div>
          <div
            :if={@answering || @bot[:form]}
            class="mt-3 flex items-center gap-2 rounded-[11px] border border-[#dcdad3] bg-[#faf9ff] px-3 py-2 text-[11.5px] font-semibold text-[#3a382f]"
            data-testid="practice-answering"
          >
            <span class="min-w-0 flex-auto truncate" dir="auto">
              {answering(@answering, @bot[:form])}
            </span>
            <Components.action_button phx-click="answer_no_more" data-testid="practice-answer-no-more">
              {gettext("Leave it")}
            </Components.action_button>
          </div>
          <div class="mt-3" data-testid="practice-say">
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={"practice-say-#{@bot.id}-#{@room.id}-#{@person.id}-#{@round}-#{form_of(@bot)}"}
              resource={SayForm}
              current_user={@current_user}
              defaults={
                %{
                  bot: @bot.id,
                  room: @room.id,
                  person: @person.id,
                  reply_to: @answering && @answering.id,
                  fills: @bot[:form] && @bot.form.action
                }
              }
            />
          </div>
        </Components.card>
        <Components.card :if={!@bot} body_class="p-0">
          <Components.list_state
            status={:empty}
            title={gettext("No bot yet")}
            text={gettext("Make one, copy its token, and connect it in a few steps.")}
            testid="practice-none"
          />
        </Components.card>
      </div>
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp at(bot, room, person),
    do:
      Routes.practice_path() <> "?" <> URI.encode_query(bot: bot.id, room: room.id, as: person.id)

  defp written_as(%{plays: Discord} = bot, %{kind: :group}, person) do
    roles = bot |> Discord.roles(person.id) |> Enum.map_join(", ", & &1.name)
    gettext("Written as {$name}, with the role {$roles} there", name: person.name, roles: roles)
  end

  defp written_as(_bot, _room, person), do: gettext("Written as {$name}", name: person.name)

  defp answering(_line, %{title: title, label: label}),
    do: gettext("The form that opened, {$title}: {$label}", title: title, label: label)

  defp answering(%{text: text}, _no_form), do: gettext("An answer to: {$text}", text: text)

  defp form_of(%{form: %{action: action}}), do: :erlang.phash2(action)
  defp form_of(_no_form), do: 0

  defp chosen(true), do: "border-[#5b57d6] bg-[#faf9ff] text-[#17161a]"
  defp chosen(false), do: "border-[#ecebe6] bg-white text-[#3a382f]"

  defp people(%{kind: :group}), do: Cast.people()
  defp people(_private), do: []

  defp lines(%{rooms: rooms}, %{id: id}) do
    case rooms do
      %{^id => %{lines: lines}} -> lines
      _none -> []
    end
  end

  defp endings do
    [
      {"ok", :ok, gettext("They arrive")},
      {"wait", {:wait, 30}, gettext("Wait 30 seconds")},
      {"down", :down, gettext("The chat is down")},
      {"silent", :silent, gettext("No answer comes")},
      {"gone", :gone, gettext("The room is gone")},
      {"denied", :denied, gettext("The token is not known")}
    ]
  end

  defp signs do
    [
      {"right", gettext("The same again")},
      {"wrong", gettext("With a wrong signature")},
      {"none", gettext("With no signature")}
    ]
  end

  defp status(:nowhere, _bot),
    do: gettext("The bot has no address yet, so nothing was sent to this site.")

  defp status(:kept, %{plays: Slack}),
    do:
      gettext(
        "Slack does not send this: in a channel the app gets a mention alone, and a text that begins with a slash is a command of Slack's own."
      )

  defp status(:kept, %{plays: Discord}),
    do:
      gettext(
        "Discord does not send this: over HTTP the application gets its commands and its buttons alone. Write /ask and your question, or have it listen to mentions and direct messages too, on the page of Discord."
      )

  defp status(:kept, _bot),
    do:
      gettext(
        "Telegram keeps this from the bot: its privacy mode is on. Write a command, answer the bot, or turn the mode off."
      )

  defp status(:wrong, _bot), do: gettext("This site answered the test with another text.")
  defp status(200, _bot), do: gettext("This site took it.")
  defp status(401, _bot), do: gettext("This site refused it: it could not prove who it is from.")
  defp status(429, _bot), do: gettext("This site asks to wait.")
  defp status(code, _bot), do: gettext("This site answered {$code}.", code: code)
end
