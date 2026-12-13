# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.SignInController do
  @moduledoc """
  A person signing in at an outside server with their own account (#183,
  `MishkaAutomation.Hub.Servers.OAuthSignIn`), two admin addresses behind the CMS's sign-in:

  | Address | What it does |
  |---|---|
  | `GET /admin/dashboard/automation/hub/servers/:id/sign_in` | sends the person to the server's authorization server, to come back below |
  | `GET /admin/dashboard/automation/hub/sign_in/back` | keeps the person's tokens (sealed, `MishkaAutomation.HubSignIn`) and sends them to the server's page |

  The server is read as the person (a server of another site, or one they may not see, is not
  found), and only a server whose sign-in is each person's own starts one. The way back carries a
  `state` only the person who started it can end; anything else goes back to the hub page with a
  sentence, never the server's own words.
  """

  use Phoenix.Controller, formats: [:html]
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Servers
  alias MishkaAutomation.Hub.Servers.OAuthSignIn
  alias MishkaAutomation.HubServer
  alias MishkaAutomationWeb.Routes

  @doc "Sends the person to sign in at the server `id`."
  def start(conn, %{"id" => id}) do
    user = conn.assigns.current_user

    with {:ok, server} <- read(user, id),
         true <- Servers.per_person?(server.auth) || {:error, :not_per_person},
         {:ok, url} <- OAuthSignIn.start(server, user, back_url(conn)) do
      redirect(conn, external: url)
    else
      {:error, reason} -> back(conn, Routes.hub_path(), sentence(reason))
    end
  end

  @doc "Ends a sign-in: keeps the person's tokens and opens the server's page."
  def back(conn, params) do
    user = conn.assigns.current_user

    case OAuthSignIn.finish(params, user) do
      {:ok, server} ->
        conn
        |> put_flash(:info, gettext("You are signed in at %{name}.", name: server.name))
        |> redirect(to: Routes.hub_server_path(server.id))

      {:error, reason} ->
        back(conn, Routes.hub_path(), sentence(reason))
    end
  end

  defp back(conn, to, sentence) do
    conn
    |> put_flash(:error, sentence)
    |> redirect(to: to)
  end

  defp read(%{site_id: nil} = user, id),
    do: Ash.get(HubServer, id, action: :master_get, actor: user)

  defp read(user, id), do: Ash.get(HubServer, id, actor: user, tenant: user.site_id)

  defp back_url(conn) do
    here = conn |> Phoenix.Controller.current_url() |> URI.parse()
    URI.to_string(%URI{here | path: Routes.hub_server_back_path(), query: nil})
  end

  defp sentence(:not_per_person),
    do: gettext("This server does not ask each person to sign in.")

  defp sentence(:unknown_state),
    do:
      gettext(
        "This sign-in was not started here, or it ended. Start it again from the server's page."
      )

  defp sentence(%Ash.Error.Invalid{}), do: gettext("This server is not here.")
  defp sentence(%Ash.Error.Forbidden{}), do: gettext("This server is not here.")
  defp sentence(reason), do: Servers.sentence(reason)
end
