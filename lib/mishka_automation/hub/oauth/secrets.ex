# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.OAuth.Secrets do
  @moduledoc """
  The addresses and the signing key of the hub's OAuth server (`MishkaAutomation.Hub.OAuth`), as
  `AshAuthentication.Secret` answers.

    * `[:issuer_url]`: the site's own address, `https://<site host>`, for the site the library
      names in `context.tenant` (the request's site, or the token's `tenant` claim). Built with
      `MishkaCmsCore.Helpers.site_url/2`, so a site is addressed as every other link to it is.
    * `[:resource_url]`: the hub on that site, `https://<site host>/mcp`. One resource for every
      group; the scope names the group (`mcp:<group>`).
    * `[:signing_secret]`: one key for every site, derived from the endpoint's `secret_key_base`
      with a salt of the hub's own, so no new secret is configured and it never equals a key the
      core signs with. The library verifies a token with no context, so it cannot be per site; the
      `tenant` claim and the hub's own comparison keep sites apart (ADR 0021).

  A site that is not in the site cache has no address, and the library raises on it: the
  addresses are only asked for a site a request or a token named.
  """

  use AshAuthentication.Secret

  alias MishkaCmsCore.Runtime.States.SiteState

  @salt "mishka_automation hub oauth signing v1"

  @impl true
  def secret_for([:issuer_url], MishkaAutomation.Hub.OAuth, _opts, context),
    do: address(context, "/")

  def secret_for([:resource_url], MishkaAutomation.Hub.OAuth, _opts, context),
    do: address(context, "/mcp")

  def secret_for([:signing_secret], MishkaAutomation.Hub.OAuth, _opts, _context) do
    endpoint = Application.fetch_env!(:mishka_cms_core, :endpoint)

    key =
      endpoint.config(:secret_key_base)
      |> Plug.Crypto.KeyGenerator.generate(@salt, length: 32)
      |> Base.url_encode64(padding: false)

    {:ok, key}
  end

  def secret_for(_path, _resource, _opts, _context), do: :error

  @doc "The address `path` of the site `site_id`, or `:error` when the site is not known."
  @spec address(map(), String.t()) :: {:ok, String.t()} | :error
  def address(%{tenant: site_id}, path) when is_binary(site_id) do
    case SiteState.get(site_id) do
      {:ok, %{host: host}} when is_binary(host) ->
        {:ok, MishkaCmsCore.Helpers.site_url(host, path)}

      _unknown ->
        :error
    end
  end

  def address(_context, _path), do: :error
end
