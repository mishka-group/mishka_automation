# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.Parts do
  @moduledoc """
  What the pages of the bots and of a chat platform draw of the installed platforms
  (`MishkaAutomation.Channels.Platform`), and what one of those pages says when the address names
  none (`not_here/1`) or no site is picked (`pick_site/1`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaCmsCoreWeb.Live.Admin.RecordPage

  @doc "The platform an address names, `{module, its info}`, or nil when none has that key."
  @spec platform(term()) :: {module(), struct()} | nil
  def platform(key) do
    case Plugins.fetch(:platforms, key) do
      {:ok, module} -> {module, module.info()}
      :error -> nil
    end
  end

  attr(:testid, :string, default: "channels-platforms")

  @doc "The chat platforms this installation has, each a link to its page."
  def platforms(assigns) do
    assigns = assign(assigns, :platforms, Plugins.infos(:platforms))

    ~H"""
    <Components.card
      icon="hash"
      title={gettext("Chat platforms")}
      sub={gettext("Where people can reach a bot, besides this admin.")}
      body_class="px-2 pt-3 pb-2"
      testid={@testid}
    >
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
      <Components.list_row
        :for={platform <- @platforms}
        cols="grid-cols-[minmax(0,1fr)_auto]"
        navigate={Routes.channel_path(platform.key)}
        data-testid="channels-platform"
        data-platform={platform.key}
      >
        <span class="min-w-0">
          <span class="block text-[13.5px] font-bold text-[#17161a]">{platform.label}</span>
          <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">
            {platform.summary}
          </span>
        </span>
        <Components.chip>{gettext("Not connected")}</Components.chip>
      </Components.list_row>
    </Components.card>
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
          <Components.chip :for={kind <- @info.hears}>{hears(kind)}</Components.chip>
        </dd>
        <dt class="font-semibold text-[#6f6d68]">{gettext("The longest message")}</dt>
        <dd class="m-0 font-bold text-[#17161a]">
          {gettext("{$count} characters; a longer one is sent in parts", count: @info.text_limit)}
        </dd>
      </dl>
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

  @doc "What a page of one site's account says to a master who picked no site."
  def pick_site(assigns) do
    ~H"""
    <Components.banner tone={:info} testid="channel-pick-site">
      {gettext("An account on a chat platform is one site's. Pick its site in the head.")}
    </Components.banner>
    """
  end
end
