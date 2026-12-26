# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Accounts do
  @moduledoc """
  A site's accounts on its chat platforms (`MishkaAutomation.ChannelAccount`): reading them for a
  page, the plain value a platform's callbacks are handed, and the guide of one.

  The platform calls `address/2`, one address for each account:

      https://shop.example.com/webhooks/automation_telegram/<token>
  """

  alias MishkaAutomation.ChannelAccount
  alias MishkaAutomation.Channels.Platform.{Account, Guide}
  alias MishkaAutomation.Channels.Secrets
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Settings.Installed

  @doc "The accounts of the site `site_id` that `actor` may read, the oldest first. One query."
  @spec list(String.t(), map()) :: [ChannelAccount.t()]
  def list(site_id, actor) do
    ChannelAccount
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: site_id)
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.read!(page: false)
  end

  @doc "The address the platform of `account` calls, on the site's `host`."
  @spec address(ChannelAccount.t(), String.t() | nil) :: String.t()
  def address(account, host),
    do:
      MishkaCmsCore.Helpers.site_url(
        host || "<site host>",
        "/webhooks/automation_#{account.platform}/#{account.token}"
      )

  @doc "The host of the site `site_id`; nil when it has none."
  @spec host(String.t() | nil) :: String.t() | nil
  def host(nil), do: nil

  def host(site_id) do
    case Ash.get(MishkaCmsCore.Runtime.Site, site_id, action: :read_any, authorize?: false) do
      {:ok, %{host: host}} when is_binary(host) -> host
      _none -> nil
    end
  end

  @doc """
  The full address of `path` on the site `site_id`, for a button in a chat, which opens `https` alone:
  nil for a site with no host or on plain http.
  """
  @spec page_url(String.t(), String.t()) :: String.t() | nil
  def page_url(site_id, path) do
    with host when is_binary(host) <- host(site_id),
         "https://" <> _rest = url <- MishkaCmsCore.Helpers.site_url(host, path) do
      url
    else
      _none -> nil
    end
  end

  @doc """
  `account` as the callbacks of `platform` are handed it, its secrets opened: for one call, never to
  be kept.
  """
  @spec value(ChannelAccount.t(), module(), String.t() | nil) :: Account.t()
  def value(account, platform, host) do
    info = platform.info()

    build(account, platform, %{
      address: address(account, host),
      secrets: Secrets.open(account.sealed_secrets, info.secrets ++ info.makes)
    })
  end

  @doc "Whether the platform of `account` tells who has which role (`c:MishkaAutomation.Channels.Platform.roles/1`)."
  @spec roles?(ChannelAccount.t()) :: boolean()
  def roles?(account) do
    case platform(account) do
      {:ok, platform} -> function_exported?(platform, :roles, 1)
      _not_here -> false
    end
  end

  @doc "The roles people have where `account` is, asked of its platform now."
  @spec roles(ChannelAccount.t()) ::
          {:ok, [%{id: String.t(), name: String.t()}]} | {:error, String.t()}
  def roles(account) do
    {:ok, platform} = platform(account)
    platform.roles(value(account, platform, nil))
  end

  defp build(account, platform, opened) do
    {:ok, value} =
      %{
        id: account.id,
        site_id: account.site_id,
        platform: account.platform,
        name: account.name,
        external_id: account.external_id,
        way: account.way,
        settings: settings(platform.info().settings, account.settings)
      }
      |> Map.merge(opened)
      |> Account.builder()

    %{value | listening: listening(value, platform)}
  end

  defp listening(value, platform) do
    {:ok, guide} = platform.guide(value)
    Guide.way(guide, value.way).listens
  end

  defp settings(nil, _kept), do: nil

  defp settings(module, kept) do
    fields = module |> struct() |> Map.from_struct() |> Map.keys()

    struct(
      module,
      for(
        field <- fields,
        {:ok, value} <- [Map.fetch(kept, to_string(field))],
        do: {field, value}
      )
    )
  end

  @doc """
  What a person does to connect `account`, a row or, before there is one, the site and the key of
  the platform. No secret is opened for it.
  """
  @spec guide(ChannelAccount.t(), module(), String.t() | nil) :: Guide.t()
  def guide(account, platform, host) do
    {:ok, guide} =
      account
      |> build(platform, %{address: address(account, host), secrets: %{}})
      |> platform.guide()

    guide
  end

  @doc """
  The guide of `platform` with no account of the site yet: its words on a card. `address` is where
  an account would be called.
  """
  @spec words(module(), String.t()) :: Guide.t()
  def words(platform, site_id) do
    {:ok, blank} =
      Account.builder(%{
        id: Ash.UUIDv7.generate(),
        site_id: site_id,
        platform: Plugins.key(platform)
      })

    {:ok, guide} = platform.guide(blank)
    guide
  end

  @doc "The module of the account's platform, or `:error` when its extension is not here."
  @spec platform(ChannelAccount.t()) :: {:ok, module()} | :error
  def platform(account), do: Plugins.fetch(:platforms, account.platform)

  @doc """
  Whether the site `site_id` has `platform`: the plugin it comes with is not switched off there
  (`MishkaAutomation.Settings.Installed`). From memory, no query.
  """
  @spec on?(module(), String.t() | nil) :: boolean()
  def on?(platform, site_id) do
    plugin = platform.info().plugin || platform |> Application.get_application() |> to_string()
    not MapSet.member?(Installed.off(site_id), plugin)
  end
end
