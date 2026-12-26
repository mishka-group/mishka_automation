# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.Parts do
  @moduledoc """
  What the pages of the bots and of a chat platform draw of the installed platforms
  (`MishkaAutomation.Channels.Platform`), and what one of those pages says when the address names
  none (`not_here/1`), a platform that is only planned (`unbuilt/1`), or no site is picked
  (`pick_site/1`).

  A planned platform is a name and a sentence (`planned/0`), never one a site could connect. The day
  an extension brings it, the extension's own row and pages stand in its place.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.{Components, Design, Routes, SidebarMenu, UIAdapter}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{RecordPage, Windows}

  @doc "The platform an address names, `{module, its info}`, or nil when none has that key."
  @spec platform(term()) :: {module(), struct()} | nil
  def platform(key) do
    case Plugins.fetch(:platforms, key) do
      {:ok, module} -> {module, module.info()}
      :error -> nil
    end
  end

  @doc "The chat platforms that are planned and that no installed extension brings yet."
  @spec planned() :: [%{key: String.t(), label: String.t(), summary: String.t()}]
  def planned do
    installed = :platforms |> Plugins.infos() |> MapSet.new(&short(&1.key))

    Enum.reject(
      [
        %{
          key: "telegram",
          label: "Telegram",
          summary: gettext("People will talk to a bot in Telegram, alone or in a group.")
        },
        %{
          key: "slack",
          label: "Slack",
          summary:
            gettext("People will talk to a bot in a Slack workspace, by its name in a channel.")
        },
        %{
          key: "discord",
          label: "Discord",
          summary: gettext("People will talk to a bot on a Discord server, by a command.")
        },
        %{
          key: "github",
          label: "GitHub",
          summary: gettext("People will ask a bot under an issue or a pull request.")
        },
        %{
          key: "x",
          label: "X",
          summary: gettext("People will ask a bot in a post that names it.")
        }
      ],
      &(&1.key in installed)
    )
  end

  @doc "The planned platform an address names, or nil."
  @spec planned(term()) :: map() | nil
  def planned(key), do: Enum.find(planned(), &(&1.key == key))

  # An extension's key carries its own name before the platform's: `mishka_telegram.telegram`.
  defp short(key), do: key |> String.split(".") |> List.last()

  attr(:label, :string, required: true)
  attr(:plugin, :string, required: true)

  @doc "Says that the site switched the plugin of a platform off, and where it is turned on."
  def switched_off(assigns) do
    ~H"""
    <Components.banner tone={:warn} testid="channel-plugin-off">
      {gettext(
        "{$name} is switched off for this site. Nothing is heard and nothing is sent. What waits is kept.",
        name: @label
      )}
      <:actions>
        <Components.action_button navigate={Routes.plugin_path(@plugin)} icon="settings">
          {gettext("Open its plugin")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    """
  end

  @doc "The state of a chat account, as a page says it."
  @spec state(atom()) :: String.t()
  def state(:connecting), do: gettext("Being connected")
  def state(:connected), do: gettext("Connected")
  def state(:paused), do: gettext("Paused")
  def state(:failing), do: gettext("Failing")
  def state(:disconnected), do: gettext("Not connected")

  @doc "The tone of that state."
  @spec tone(atom()) :: :ok | :warn | :bad | :info | :mute
  def tone(:connected), do: :ok
  def tone(:paused), do: :warn
  def tone(:failing), do: :bad
  def tone(:connecting), do: :info
  def tone(:disconnected), do: :mute

  @doc """
  What a platform with these `accounts` of one site says of itself: its worst live account, else the
  one being connected, else `:disconnected`. One that was opened and not begun counts as none.
  """
  @spec standing([MishkaAutomation.ChannelAccount.t()]) :: atom()
  def standing(accounts) do
    begun =
      accounts |> Enum.reject(&(&1.state == :connecting and &1.step == 0)) |> Enum.map(& &1.state)

    Enum.find([:failing, :paused, :connected, :connecting], :disconnected, &(&1 in begun))
  end

  attr(:accounts, :list,
    default: [],
    doc: "the site's chat accounts (`MishkaAutomation.Channels.Accounts.list/2`)"
  )

  attr(:testid, :string, default: "channels-platforms")

  attr(:user, :map,
    default: nil,
    doc: "who reads the page: the links of the head are the ones they may open"
  )

  @doc """
  The chat platforms, each a card that opens its page: the ones this installation has, with how this
  site is on each, then the planned ones, pale.
  """
  def platforms(assigns) do
    standings =
      assigns.accounts
      |> Enum.group_by(& &1.platform)
      |> Map.new(fn {key, mine} -> {key, standing(mine)} end)

    assigns =
      assign(assigns,
        platforms: Plugins.infos(:platforms),
        planned: planned(),
        standings: standings,
        connects: connects(assigns.user)
      )

    ~H"""
    <Components.card
      icon="hash"
      title={gettext("Social channels")}
      sub={
        gettext("Connect a platform once. Then people reach a bot there as well as in this admin.")
      }
      body_class="p-5 pt-3.5"
      testid={@testid}
    >
      <:tools>
        <Components.action_button
          :if={@connects}
          navigate={is_binary(@connects) && Routes.channel_connect_path(@connects)}
          disabled={@connects == :none}
          title={@connects == :none && gettext("No chat platform is installed.")}
          icon="plus"
          icon_stroke="2.2"
          data-testid="channels-connect"
        >
          {gettext("Connect a platform")}
        </Components.action_button>
        <.link
          :if={@user && SidebarMenu.opens?(@user, "automation.settings")}
          navigate={Routes.settings_path("connections")}
          class="text-xs font-bold text-[#4f4bcc] no-underline hover:underline"
          data-testid="channels-connections"
        >
          {gettext("Connections")}
        </.link>
      </:tools>
      <Components.list_state
        :if={@platforms == []}
        status={:empty}
        title={gettext("No chat platform is installed")}
        text={
          gettext(
            "A platform is an extension. One that is installed is listed here, and a site connects its own account to it."
          )
        }
        testid={@testid <> "-none"}
      />
      <div class="grid grid-cols-3 gap-2.5 max-[980px]:grid-cols-2 max-[640px]:grid-cols-1">
        <.platform_card
          :for={platform <- @platforms}
          platform={platform}
          testid="channels-platform"
          line="border-[#ecebe6] bg-white"
        >
          <.state_pill state={Map.get(@standings, platform.key, :disconnected)} />
        </.platform_card>
        <.platform_card
          :for={platform <- @planned}
          platform={platform}
          testid="channels-planned"
          line="border-dashed border-[#cfcdc6] bg-[#faf9f6]"
        >
          <.unbuilt_pill />
        </.platform_card>
      </div>
    </Components.card>
    """
  end

  # The platform "Connect a platform" begins with: the first installed one, `:none` when there is
  # none, and nil for a person who may not connect.
  defp connects(user) do
    case SidebarMenu.opens?(user, "automation.channel.connect") do
      true -> :platforms |> Plugins.infos() |> List.first(%{key: :none}) |> Map.fetch!(:key)
      false -> nil
    end
  end

  attr(:platform, :map, required: true)
  attr(:testid, :string, required: true)
  attr(:line, :string, required: true)
  slot(:inner_block, required: true)

  defp platform_card(assigns) do
    ~H"""
    <.link
      navigate={Routes.channel_path(@platform.key)}
      class={["mk-card flex min-w-0 flex-col rounded-[14px] border p-[13px] no-underline", @line]}
      data-testid={@testid}
      data-platform={@platform.key}
    >
      <span class="flex items-center gap-[9px]">
        <span
          aria-hidden="true"
          class="flex h-[34px] w-[34px] flex-none items-center justify-center rounded-[10px] bg-[#f2f1ec] text-[15px] font-semibold text-[#5c5a54]"
        >
          {String.first(@platform.label)}
        </span>
        <span class="min-w-0 truncate text-[13px] font-bold text-[#17161a]">{@platform.label}</span>
      </span>
      <span class="mt-[11px] mb-2.5 block flex-auto text-[11.5px] font-medium text-[#6f6d68]">
        {@platform.summary}
      </span>
      <span class="flex items-center justify-between gap-2">{render_slot(@inner_block)}</span>
    </.link>
    """
  end

  @doc "The pill of what is planned and not built."
  def unbuilt_pill(assigns) do
    assigns =
      assign(assigns, :entry, Map.put(Design.tone(:mute), :label, gettext("Not built yet")))

    ~H"""
    <Components.pill entry={@entry} testid="unbuilt" />
    """
  end

  attr(:state, :atom, required: true)

  @doc "The state of an account as a pill."
  def state_pill(assigns) do
    entry = assigns.state |> tone() |> Design.tone() |> Map.put(:label, state(assigns.state))
    assigns = assign(assigns, :entry, entry)

    ~H"""
    <Components.pill entry={@entry} testid="channel-state" />
    """
  end

  attr(:info, :any, required: true)

  @doc "How a platform listens and what it hears, as its module says it."
  def facts(assigns) do
    ~H"""
    <Components.card
      icon="info"
      title={gettext("About {$name}", name: @info.label)}
      sub={@info.summary}
      testid="channel-facts"
    >
      <dl class="m-0 grid grid-cols-[minmax(120px,auto)_minmax(0,1fr)] gap-x-4 gap-y-2.5 text-[12.5px] max-[640px]:grid-cols-1">
        <dt class="font-semibold text-[#6f6d68]">{gettext("How it listens")}</dt>
        <dd class="m-0 font-bold text-[#17161a]" data-testid="channel-listens">
          <span :for={way <- @info.listens} class="block">{listens(way)}</span>
        </dd>
        <dt class="font-semibold text-[#6f6d68]">{gettext("What a bot hears")}</dt>
        <dd class="m-0 flex flex-wrap gap-1.5" data-testid="channel-hears">
          <Components.chip :for={kind <- @info.hears} class="!whitespace-normal">
            {hears(kind)}
          </Components.chip>
        </dd>
        <dt class="font-semibold text-[#6f6d68]">{gettext("The longest message")}</dt>
        <dd class="m-0 font-bold text-[#17161a]">
          {gettext("{$count} characters; a longer one is sent in parts", count: @info.text_limit)}
        </dd>
      </dl>
    </Components.card>
    """
  end

  attr(:account, :map,
    required: true,
    doc: "one of `MishkaAutomation.Channels.Passed.accounts/2`"
  )

  attr(:way, :any, required: true, doc: "the way it listens, nil when its platform is not here")
  attr(:may_connect?, :boolean, required: true)

  @doc "The facts of one account: who connected it, how it listens and when it was last heard."
  def account_facts(assigns) do
    ~H"""
    <Components.card icon="hash" title={account_name(@account)} testid="channel-account-facts">
      <dl class="m-0 flex flex-col gap-2.5 text-[12.5px]">
        <div :if={@account.connected_at}>
          <dt class="font-semibold text-[#6f6d68]">{gettext("Connected")}</dt>
          <dd class="m-0 font-bold text-[#17161a]">
            <.moment at={@account.connected_at} />
            <span :if={is_binary(@account.connected_by_name)}>
              {gettext("by {$who}", who: @account.connected_by_name)}
            </span>
          </dd>
        </div>
        <div :if={@way}>
          <dt class="font-semibold text-[#6f6d68]">{gettext("It hears")}</dt>
          <dd class="m-0">
            <span class="block font-bold text-[#17161a]">{@way.title}</span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{@way.text}</span>
          </dd>
        </div>
        <div>
          <dt class="font-semibold text-[#6f6d68]">{gettext("Last heard")}</dt>
          <dd class="m-0 font-bold text-[#17161a]">
            <.moment :if={@account.heard_at} at={@account.heard_at} />
            <span :if={is_nil(@account.heard_at)}>{gettext("nothing yet")}</span>
          </dd>
        </div>
      </dl>
      <div class="mt-3.5 flex flex-col gap-1.5 text-xs font-bold">
        <.link
          :if={@may_connect?}
          navigate={Routes.channel_connect_path(@account.platform) <> "?account=" <> @account.id}
          class="text-[#4f4bcc] no-underline hover:underline"
          data-testid="channel-change-way"
        >
          {gettext("Change how it listens")}
        </.link>
        <.link navigate={Routes.bots_path()} class="text-[#4f4bcc] no-underline hover:underline">
          {gettext("The bots")}
        </.link>
      </div>
    </Components.card>
    """
  end

  defp listens(:webhook), do: gettext("It calls an address of this site")
  defp listens(:poll), do: gettext("This site asks it for news")
  defp listens(:socket), do: gettext("This site keeps a connection open")

  defp hears(:direct), do: gettext("Direct messages")
  defp hears(:mention), do: gettext("Its name in a room")
  defp hears(:reply), do: gettext("Answers to it")
  defp hears(:command), do: gettext("Commands")
  defp hears(:press), do: gettext("Its buttons")
  defp hears(:room), do: gettext("Every message of a room, when a site turns it on")
  defp hears(:added), do: gettext("Being added to a room")
  defp hears(:removed), do: gettext("Being taken out of a room")

  @doc "The name of an account, or what stands in for it before its platform told one."
  @spec account_name(map() | nil) :: String.t()
  def account_name(%{name: name}) when is_binary(name) and name != "", do: name
  def account_name(_unnamed), do: gettext("The account")

  @doc "The name of a room, or the platform's own id of one without a name."
  @spec room_name(map() | nil) :: String.t()
  def room_name(%{name: name}) when is_binary(name) and name != "", do: name
  def room_name(%{external_id: id}) when is_binary(id), do: id
  def room_name(_gone), do: gettext("a room")

  @doc "What a room is, in words."
  @spec room_kind(atom()) :: String.t()
  def room_kind(:direct), do: gettext("a private chat")
  def room_kind(:group), do: gettext("a group")
  def room_kind(:channel), do: gettext("a channel")

  @doc "A moment as how long ago it was, with the whole time as its title."
  attr(:at, :any, required: true)

  def moment(assigns) do
    ~H"""
    <time :if={@at} datetime={DateTime.to_iso8601(@at)} title={Localized.datetime(@at)}>
      {Localized.ago(@at)}
    </time>
    """
  end

  attr(:numbers, :map,
    default: nil,
    doc: "`MishkaAutomation.Channels.Passed.numbers/1`, nil while it is read"
  )

  @doc "The four numbers of a platform. Teams and linked people are pale until they are built."
  def numbers(assigns) do
    ~H"""
    <div class="grid grid-cols-4 gap-3 max-[980px]:grid-cols-2" data-testid="channel-numbers">
      <Components.stat_tile
        label={gettext("Rooms")}
        value={(@numbers && @numbers.rooms) || "-"}
        note={gettext("it is in now")}
        testid="channel-number-rooms"
      />
      <div class="opacity-60" title={gettext("Teams are not built yet.")}>
        <Components.stat_tile
          label={gettext("Teams here")}
          value="-"
          note={gettext("not built yet")}
          testid="channel-number-teams"
        />
      </div>
      <div
        class="opacity-60"
        title={gettext("Linking a person to their chat account is not built yet.")}
      >
        <Components.stat_tile
          label={gettext("Linked people")}
          value="-"
          note={gettext("not built yet")}
          testid="channel-number-people"
        />
      </div>
      <Components.stat_tile
        label={gettext("Messages today")}
        value={(@numbers && @numbers.today) || "-"}
        note={gettext("heard and sent, by the UTC day")}
        testid="channel-number-today"
      />
    </div>
    """
  end

  attr(:numbers, :map, default: nil)
  attr(:may_write?, :boolean, required: true)

  @doc "What was not delivered and why, with the way to send it again. Nothing while all of it was."
  def failed(assigns) do
    ~H"""
    <Components.banner
      :if={@numbers && @numbers.failed > 0}
      tone={:bad}
      testid="channel-failed"
    >
      <strong class="block">
        {gettext(
          ".input {$count :number}\n.match $count\none {{1 message could not be sent}}\n* {{{$count} messages could not be sent}}",
          count: @numbers.failed
        )}
      </strong>
      <span :if={@numbers.why} class="block font-medium">{@numbers.why}</span>
      <:actions :if={@may_write?}>
        <Components.action_button phx-click="send_again" data-testid="channel-failed-again">
          {gettext("Send them again")}
        </Components.action_button>
      </:actions>
    </Components.banner>
    <Components.banner
      :if={@numbers && @numbers.uncertain > 0}
      tone={:warn}
      testid="channel-uncertain"
    >
      {gettext(
        ".input {$count :number}\n.match $count\none {{1 message may have arrived: the chat never answered. Open it below before you send it again.}}\n* {{{$count} messages may have arrived: the chat never answered. Open them below before you send them again.}}",
        count: @numbers.uncertain
      )}
    </Components.banner>
    """
  end

  attr(:room, :map, required: true)
  attr(:user, :map, required: true)
  attr(:round, :integer, required: true)

  @doc ~s(The window "Room: <its name>".)
  def room_window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "channel-room-form-#{assigns.round}")
      |> assign(:resource, MishkaAutomation.ChannelRoom)

    ~H"""
    <UIAdapter.window
      id={room_window_id()}
      icon="hash"
      title={gettext("Room: {$name}", name: room_name(@room))}
      sub={room_kind(@room.kind)}
      request_close={Windows.ask_close(room_window_id())}
      class="sm:w-[min(680px,calc(100vw-48px))]"
    >
      <Components.later
        icon="users"
        title={gettext("The team that lives here, and who may give it work")}
        text={gettext("One team for a room, and the people of the room it takes work from.")}
        why={gettext("Not built yet. A workflow can wait for a message of this room today.")}
        testid="channel-room-later"
      />
      <div class="mt-4">
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={@resource}
          current_user={@user}
          record_id={@room.id}
          submit={:external}
          notify_dirty
        />
      </div>
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close(room_window_id())}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="channel-room-save"
        >
          {gettext("Save the room")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  @doc "The id of the window of a room."
  @spec room_window_id() :: String.t()
  def room_window_id, do: "channel-room-window"

  @doc "Why a change of an account was refused, in one sentence."
  @spec refusal(term()) :: String.t()
  def refusal(%Ash.Error.Invalid{errors: [%{message: message} | _more]}) when is_binary(message),
    do: message

  def refusal(_refused), do: gettext("That could not be saved. Look at the page again.")

  @doc "What a page says of a platform that is not installed."
  def not_here(assigns) do
    ~H"""
    <RecordPage.not_here
      title={gettext("This chat platform is not here")}
      text={gettext("Its extension may be turned off or removed, or the address may be wrong.")}
      back={gettext("Back to Bots")}
      navigate={Routes.bots_path()}
      testid="channel-not-here"
    />
    """
  end

  attr(:platform, :map, required: true)
  attr(:step, :string, default: nil, doc: "the page under the platform's own, in the trail")
  attr(:page, :atom, required: true)
  attr(:user, :any, required: true)
  attr(:nonce, :string, default: nil)
  attr(:counts, :map, default: nil)
  attr(:testid, :string, required: true)

  @doc "The empty page of a planned platform, or of connecting one."
  def unbuilt(assigns) do
    ~H"""
    <Components.unbuilt_page
      title={@step || @platform.label}
      text={@platform.summary}
      crumbs={trail(@platform, @step)}
      page={@page}
      user={@user}
      nonce={@nonce}
      counts={@counts}
      testid={@testid}
    />
    """
  end

  defp trail(platform, step) do
    above = [
      %{label: gettext("Automation"), navigate: Routes.overview_path()},
      %{label: gettext("Bots"), navigate: Routes.bots_path()}
    ]

    case step do
      nil ->
        above ++ [%{label: platform.label}]

      step ->
        above ++
          [%{label: platform.label, navigate: Routes.channel_path(platform.key)}, %{label: step}]
    end
  end

  @doc "What a page of one site's account says to a master who picked no site."
  def pick_site(assigns) do
    ~H"""
    <Components.banner tone={:info} testid="channel-pick-site">
      {gettext("An account on a chat platform is one site's. Pick its site in the head.")}
    </Components.banner>
    """
  end
end
