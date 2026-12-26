# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Bots.TeamRooms do
  @moduledoc """
  The tab "Rooms" of a team's page (#58, design board Team) and what its controls do: for one chat platform, what
  people there can ask of the team, what its bots can do there, and the rooms it lives in
  (`MishkaAutomation.Bots.Rooms`). A rule is saved at once for every room of the team on that platform, with Undo. The
  platform is in the address (`chan`).

  What a platform's page alone sets, a link code among it, is one press away there. Whoever may not change the
  chats of the site reads the rules as words.

  The page calls `attach/2` in `mount/3` with its `reload`, and hands the answer of the question on (`pause/2`): it
  reaches the page's own `handle_event/3`, never a hook.

  ## Test ids

  `team-rooms`, `team-rooms-platform` (each option `-<key>`), `team-rooms-none`, `team-rooms-hidden`,
  `team-rooms-rule-<work|reply>`, `team-rooms-fixed`, `team-room` (with `data-room`), `team-rooms-linked`,
  `team-rooms-pause`, `team-rooms-paused`, `team-rooms-resume`, `team-rooms-channel`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.LiveView, only: [attach_hook: 4]

  alias MishkaAutomation.Bots.Rooms
  alias MishkaAutomation.Channels.Rules
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.Channels.Parts
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.Ask
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.Socket

  @label "text-[10.5px] font-bold uppercase tracking-[0.05em] text-[#6f6d68]"
  @writers ["admin:dashboard:automation:channels:write"]
  @rules %{"work" => :work, "reply" => :reply}

  @doc "What the tab shows for `team` to `person`, with the platform `chan` of the address picked."
  @spec facts(MishkaAutomation.BotTeam.t(), map(), String.t() | nil) :: map()
  def facts(team, person, chan) do
    rooms = Rooms.of(team, person)
    lived = Enum.frequencies_by(rooms, & &1.account.platform)
    platforms = Plugins.infos(:platforms)
    keys = Enum.map(platforms, & &1.key)

    picked =
      if chan in keys,
        do: chan,
        else: Enum.find(keys, &Map.has_key?(lived, &1)) || List.first(keys)

    %{
      platforms: platforms,
      lived: lived,
      chan: picked,
      rooms: Rooms.on(rooms, picked),
      reads?: SidebarMenu.opens?(person, "automation.channel"),
      arranges?:
        is_nil(team.archived_at) and AccessPermissions.match?(person, %{}, permissions: @writers)
    }
  end

  ## What its controls do

  @doc "Answers the tab's controls on the page; `reload` reads its facts again after a change."
  @spec attach(Socket.t(), (Socket.t() -> Socket.t())) :: Socket.t()
  def attach(socket, reload) do
    socket
    |> attach_hook(:team_rooms, :handle_event, &pressed(&1, &2, &3, reload))
    |> attach_hook(:team_rooms_undo, :handle_info, &undone(&1, &2, reload))
  end

  defp pressed(
         "room_rule",
         params,
         %{assigns: %{facts: %{arranges?: true} = facts}} = socket,
         reload
       ) do
    with [{name, value}] <- params |> Map.take(Map.keys(@rules)) |> Map.to_list(),
         rule = @rules[name],
         true <- value in Rooms.choices(facts.rooms, rule) and facts.rooms != [] do
      before = Enum.map(facts.rooms, &{&1.id, Map.fetch!(&1, rule)})
      said = gettext("The rule is saved for the rooms of the team there. It holds from now on.")

      {:halt,
       saved(socket, %{rule => value}, {said, [undo: {:team_rooms, rule, before}]}, reload)}
    else
      _nothing_to_save -> {:halt, reload.(socket)}
    end
  end

  defp pressed(
         "ask_rest",
         _params,
         %{assigns: %{facts: %{arranges?: true, rooms: [_one | _more]}}} = socket,
         _reload
       ) do
    %{team: team, facts: facts} = socket.assigns
    names = [name: team.name, platform: platform(facts)]

    {:halt,
     Ask.ask(
       socket,
       [
         title: gettext("Pause {$name} on {$platform}?", names),
         body:
           gettext(
             "It stops answering in its rooms on {$platform}. Messages are kept and answered when it is on again. Its other platforms go on.",
             names
           ),
         tone: :warn,
         confirm_label: gettext("Pause it here")
       ],
       team,
       "do_rest"
     )}
  end

  defp pressed("wake_here", _params, %{assigns: %{facts: %{arranges?: true}}} = socket, reload),
    do:
      {:halt,
       saved(
         socket,
         %{paused: false},
         {gettext("It is on again there, and takes what waited."), []},
         reload
       )}

  defp pressed(event, _params, socket, _reload)
       when event in ["room_rule", "ask_rest", "wake_here"],
       do: {:halt, socket}

  defp pressed(_event, _params, socket, _reload), do: {:cont, socket}

  @doc "Holds the rooms of the team on the platform that is open, once the person confirmed it: the page's `\"do_rest\"`."
  @spec pause(Socket.t(), (Socket.t() -> Socket.t())) :: Socket.t()
  def pause(%{assigns: %{facts: %{arranges?: true}}} = socket, reload),
    do:
      saved(
        socket,
        %{paused: true},
        {gettext("It rests there. What people write is kept."), []},
        reload
      )

  def pause(socket, _reload), do: socket

  defp saved(
         %{assigns: %{facts: %{rooms: rooms}, reader: person}} = socket,
         params,
         {said, opts},
         reload
       ) do
    case Rooms.arrange(rooms, params, person) do
      {:ok, _rooms} ->
        socket |> reload.() |> Toast.push(:ok, said, opts)

      {:error, error} ->
        socket |> reload.() |> Toast.push(:error, Raised.refusal(error, "the rooms of a team"))
    end
  end

  # Each room gets back what it had, as long as the team still lives in it.
  defp undone(
         {:toast_undo, {:team_rooms, rule, before}},
         %{assigns: %{facts: %{arranges?: true}}} = socket,
         reload
       ) do
    %{team: team, reader: person} = socket.assigns
    rooms = Map.new(Rooms.of(team, person), &{&1.id, &1})

    refused =
      for {id, value} <- before,
          room = rooms[id],
          {:error, error} <- [Rooms.arrange([room], %{rule => value}, person)],
          do: error

    new_socket = reload.(socket)

    case refused do
      [] ->
        {:halt, Toast.push(new_socket, :ok, gettext("The rule is as it was."))}

      [error | _more] ->
        {:halt, Toast.push(new_socket, :error, Raised.refusal(error, "the rooms of a team"))}
    end
  end

  defp undone(_message, socket, _reload), do: {:cont, socket}

  ## Drawing

  attr(:id, :string, required: true)
  attr(:record, :map, required: true)
  attr(:context, :map, required: true)

  def rooms(%{context: %{reads?: false}} = assigns) do
    ~H"""
    <div data-testid="team-rooms">
      <Components.card>
        <Components.list_state
          status={:empty}
          title={gettext("You may not read the chats of this site")}
          text={gettext("Somebody who may read them sees here where people reach the team.")}
          testid="team-rooms-hidden"
        />
      </Components.card>
    </div>
    """
  end

  def rooms(assigns) do
    assigns =
      assigns
      |> assign(assigns.context |> Map.take([:rooms, :chan, :lived, :platforms, :arranges?]))
      |> assign(:label, @label)

    assigns =
      assigns
      |> assign(:platform, platform(assigns))
      |> assign(:resting?, Rooms.resting?(assigns.rooms))
      |> assign(:reply, Rooms.rule(assigns.rooms, :reply))

    ~H"""
    <div data-testid="team-rooms">
      <Components.card>
        <div class="flex flex-wrap items-start justify-between gap-2.5">
          <div class="min-w-0 flex-[1_1_360px]">
            <h2 class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("{$name} in its channels: who can do what", name: @record.name)}
            </h2>
            <p class="mt-0.5 mb-0 text-xs font-medium text-[#6f6d68]">
              {gettext(
                "Set for each platform. A person in a chat counts as a person of this site only after linking their account. A change is saved at once."
              )}
            </p>
          </div>
          <Components.segmented
            :if={@platforms != []}
            options={options(@platforms, @lived, @record)}
            value={@chan}
            label={gettext("Chat platform")}
            testid="team-rooms-platform"
          />
        </div>

        <div
          :if={@resting?}
          class="mt-3 flex flex-wrap items-center gap-2.5 rounded-[11px] border border-[#f0e1b8] bg-[#fdf8ea] px-3 py-2 text-xs font-semibold text-[#6b4a00]"
          data-testid="team-rooms-paused"
        >
          <span class="min-w-0 flex-auto">
            {gettext(
              "{$name} is paused on {$platform}. Messages there are kept and answered when it is on again.",
              name: @record.name,
              platform: @platform
            )}
          </span>
          <Components.action_button
            :if={@arranges?}
            phx-click="wake_here"
            data-testid="team-rooms-resume"
          >
            {gettext("Turn it on here")}
          </Components.action_button>
        </div>

        <div
          :if={@rooms != []}
          class="mt-3.5 grid grid-cols-[minmax(0,1fr)_minmax(0,1fr)_minmax(0,0.9fr)] items-start gap-4 max-[980px]:grid-cols-1"
        >
          <div>
            <div class={@label}>{gettext("People there can")}</div>
            <.fixed text={gettext("Ask it a question")} value={asks(@reply, @rooms)} />
            <.rule name="work" text={gettext("Give it work")} rooms={@rooms} arranges?={@arranges?} />
            <.fixed text={gettext("Answer a decision card")} value={answers(@rooms)} />
            <p class="mt-2 mb-0 text-[11px] font-medium text-[#6f6d68]">
              {gettext(
                "The rule for work is the room's, so it holds for its workflows too. An editor here is somebody who may change bots."
              )}
            </p>
          </div>
          <div>
            <div class={@label}>{gettext("The bots can")}</div>
            <.rule
              name="reply"
              text={gettext("Reply in the chat that asked")}
              rooms={@rooms}
              arranges?={@arranges?}
            />
            <.fixed
              text={gettext("Change something for a linked person")}
              value={Rules.label("ask")}
            />
            <.fixed text={gettext("Change something for a guest")} value={Rules.label("never")} />
            <p class="mt-2 mb-0 text-[11px] font-medium text-[#6f6d68]">
              {gettext(
                "A grey answer is fixed. The limits of an answer that goes out by itself are set on the page of the channel."
              )}
            </p>
          </div>
          <div>
            <div class={@label}>{gettext("Rooms the team lives in")}</div>
            <div class="mt-[7px] flex flex-wrap gap-1.5">
              <.link
                :for={room <- @rooms}
                navigate={Routes.channel_path(@chan)}
                class="no-underline"
                data-testid="team-room"
                data-room={room.id}
              >
                <Components.chip>{Parts.room_name(room)}{limit(room)}</Components.chip>
              </.link>
            </div>
            <div class={["mt-3", @label]}>{gettext("Linked people")}</div>
            <p
              class="mt-1.5 mb-0 text-[11.5px] font-medium text-[#6f6d68]"
              data-testid="team-rooms-linked"
            >
              {gettext("{$count} people linked their account there. Everybody else is a guest.",
                count: linked(@rooms)
              )}
              {gettext("A link code is made on the page of the channel.")}
            </p>
            <div class="mt-3 flex flex-wrap gap-2">
              <Components.action_button
                :if={@arranges? and not @resting?}
                phx-click="ask_rest"
                data-testid="team-rooms-pause"
              >
                {gettext("Pause the team here")}
              </Components.action_button>
              <.channel chan={@chan} />
            </div>
          </div>
        </div>

        <Components.list_state
          :if={@rooms == []}
          status={:empty}
          title={nowhere(@record, @chan && @platform)}
          text={
            gettext(
              "Open the channel and give one of its rooms to this team. People there can then write to it."
            )
          }
          testid="team-rooms-none"
        >
          <:action :if={@chan}><.channel chan={@chan} /></:action>
        </Components.list_state>
      </Components.card>
    </div>
    """
  end

  attr(:chan, :string, required: true)

  defp channel(assigns) do
    ~H"""
    <Components.action_button
      navigate={Routes.channel_path(@chan)}
      data-testid="team-rooms-channel"
    >
      {gettext("Open the channel")}
    </Components.action_button>
    """
  end

  attr(:text, :string, required: true)
  attr(:value, :string, required: true)

  defp fixed(assigns) do
    ~H"""
    <Components.soft
      class="mt-1.5 flex min-h-[40px] items-center justify-between gap-2 py-1.5 ps-2.5 pe-2"
      testid="team-rooms-fixed"
    >
      <span class="text-xs font-semibold text-[#17161a]">{@text}</span>
      <span class="flex-none rounded-full bg-[#eceae4] px-[9px] py-0.5 text-[11px] font-bold text-[#5c5a54]">
        {@value}
      </span>
    </Components.soft>
    """
  end

  attr(:name, :string, required: true)
  attr(:text, :string, required: true)
  attr(:rooms, :list, required: true)
  attr(:arranges?, :boolean, required: true)

  defp rule(%{arranges?: false} = assigns) do
    ~H"""
    <.fixed text={@text} value={stands(@rooms, @name) || gettext("Differs by room")} />
    """
  end

  defp rule(assigns) do
    rule = @rules[assigns.name]

    assigns =
      assigns
      |> assign(:value, Rooms.rule(assigns.rooms, rule))
      |> assign(:choices, Rooms.choices(assigns.rooms, rule))

    ~H"""
    <Components.soft class="mt-1.5 py-1.5 ps-2.5 pe-2">
      <form
        id={"team-rooms-rule-" <> @name}
        phx-change="room_rule"
        class="m-0 flex flex-wrap items-center justify-between gap-2"
        data-testid={"team-rooms-rule-" <> @name}
      >
        <span class="text-xs font-semibold text-[#17161a]">{@text}</span>
        <select
          name={@name}
          aria-label={@text}
          class="mk-field h-7 max-w-[190px] cursor-pointer rounded-lg border border-[#ecebe6] bg-white px-1.5 text-[11px] font-bold text-[#3a382f] outline-none max-[640px]:h-11"
        >
          <option :if={is_nil(@value)} value="" selected>{gettext("Differs by room")}</option>
          <option :for={choice <- @choices} value={choice} selected={choice == @value}>
            {Rules.label(choice)}
          </option>
        </select>
      </form>
    </Components.soft>
    """
  end

  defp options(platforms, lived, record) do
    for %{key: key, label: label} <- platforms do
      %{
        value: key,
        label: label,
        count: lived[key],
        patch: Routes.team_path(record.id, "rooms") <> "&" <> URI.encode_query(chan: key)
      }
    end
  end

  defp platform(%{platforms: platforms, chan: chan}),
    do: Enum.find_value(platforms, "", &(&1.key == chan && &1.label))

  defp stands(rooms, name) do
    case Rooms.rule(rooms, @rules[name]) do
      nil -> nil
      value -> Rules.label(value)
    end
  end

  defp asks("never", _rooms), do: Rules.label("never")

  defp asks(_an_answer_may_go_out, rooms) do
    case Rooms.ask(rooms) do
      nil -> gettext("Differs by room")
      one -> Rules.label(one)
    end
  end

  defp answers(rooms) do
    case rooms |> Enum.map(&Rules.of(&1.account).answer) |> Enum.uniq() do
      [one] -> Rules.label(one)
      _they_differ -> gettext("Differs by room")
    end
  end

  defp limit(%{paused_at: %DateTime{}}), do: " (" <> gettext("paused") <> ")"
  defp limit(%{mentions_only?: true}), do: " (" <> gettext("reads only mentions") <> ")"
  defp limit(_hears_all), do: ""

  defp linked(rooms),
    do: rooms |> Enum.uniq_by(& &1.account_id) |> Enum.sum_by(& &1.account.linked)

  defp nowhere(record, nil), do: gettext("{$name} lives in no room of a chat", name: record.name)

  defp nowhere(record, platform),
    do: gettext("{$name} lives in no room on {$platform}", name: record.name, platform: platform)
end
