# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SignIns do
  @moduledoc """
  Ends a person's agent sign-ins (`MishkaAutomation.HubClient` of the kind `:agent`) when the person
  is signed out everywhere: such a sign-in is a session the person opened in a browser, so it ends
  with the others. Their access keys (`:key`) and the agents of a paired machine (`:runner`) stay:
  each was made to work on its own, and is revoked on its own page.

  The core says when that happens, and a plugin on each event calls `end_all/2`:

  | Event | When | Plugin |
  |---|---|---|
  | `cms_core:user:after_change_password` | the person changed their password | `MishkaAutomation.Hooks.PasswordChanged` |
  | `cms_core:user:after_set_password` | they set a first one | `MishkaAutomation.Hooks.PasswordSet` |
  | `cms_core:user:after_reset_password_with_token` | they chose a new one from a reset link | `MishkaAutomation.Hooks.PasswordReset` |
  | `auth:gate:signed_out` | the site closed its sign-in and signed them out | `MishkaAutomation.Hooks.SignedOutEverywhere` |
  | `auth:account:signed_out` | any of these, or another person set or removed their password | `MishkaAutomation.Hooks.AccountSignedOut` |

  Each is revoked with a reason, which its own page, the person's Agent access and the clients list
  show, and its next call is refused at the door.

  Two events may tell of one sign-out: the first ends the sign-ins, and the second finds none.

  ## An agent that ends its own

  An agent may give its tokens back itself (`claude mcp logout`), and a refresh token used twice
  ends its sign-in: the OAuth server ends the tokens, and `ended/3` ends the client with them
  (`MishkaAutomation.Resources.Notifiers.EndAgent`). `by_agent?/1` tells a client whose agent
  signed itself out, which the pages call "Signed out by the agent", not "Revoked".
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 2]

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.HubClient

  @type why ::
          :password
          | :set_by_admin
          | :password_removed
          | :signed_out
          | :revoke_endpoint
          | :reuse_detected

  @doc """
  Revokes every live agent sign-in of the person `user_id`, on every site a master signed in to.
  One read for a person with none. A write that fails is logged once and the rest go on: the
  password has changed already.
  """
  @spec end_all(String.t(), why()) :: :ok
  def end_all(user_id, why) when is_binary(user_id) do
    HubClient
    |> Ash.Query.for_read(:engine_read)
    |> Ash.Query.filter(kind == :agent and user_id == ^user_id and is_nil(revoked_at))
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, clients} ->
        clients
        |> Enum.group_by(& &1.site_id)
        |> Enum.each(fn {site_id, on_site} -> revoke(on_site, site_id, words(why)) end)

      {:error, error} ->
        not_ended(error)
    end
  end

  @doc """
  Revokes the live client of the sign-in `sign_in` (its tokens' `chain_id`) on `site_id`, when the
  OAuth server ended its tokens for `why`: `:revoke_endpoint` (the agent signed itself out) or
  `:reuse_detected`. A sign-in that never called the hub has no client, and one that is revoked
  keeps its reason. One read, one write.
  """
  @spec ended(String.t(), String.t(), :revoke_endpoint | :reuse_detected) :: :ok
  def ended(site_id, sign_in, why) when why in [:revoke_endpoint, :reuse_detected] do
    HubClient
    |> Ash.Query.filter(kind == :agent and sign_in == ^sign_in and is_nil(revoked_at))
    |> revoke(site_id, words(why))
  end

  @doc "Whether the agent of `client` signed itself out (`ended/3`), as its reason says."
  @spec by_agent?(map()) :: boolean()
  def by_agent?(%{kind: :agent, revoked_why: why}) when is_binary(why),
    do: why == words(:revoke_endpoint)

  def by_agent?(_client), do: false

  defp revoke(clients, site_id, why) do
    clients
    |> Ash.bulk_update(:revoke, %{why: why},
      tenant: site_id,
      authorize?: false,
      strategy: [:stream],
      return_errors?: true,
      notify?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> not_ended(errors)
    end
  end

  defp words(:password),
    do: plain("default", gettext_noop("Its person has a new password. The agent signs in again."))

  defp words(:set_by_admin),
    do:
      plain(
        "default",
        gettext_noop("Somebody else set a new password for its person. The agent signs in again.")
      )

  defp words(:password_removed),
    do:
      plain(
        "default",
        gettext_noop("The password of its person was removed. The agent signs in again.")
      )

  defp words(:signed_out),
    do:
      plain(
        "default",
        gettext_noop("Its person was signed out everywhere. The agent signs in again.")
      )

  defp words(:revoke_endpoint),
    do: plain("default", gettext_noop("Signed out by the agent"))

  defp words(:reuse_detected),
    do:
      plain(
        "default",
        gettext_noop(
          "One of its tokens was used twice, so it was ended. The agent signs in again."
        )
      )

  defp not_ended(errors) do
    Logger.warning(
      "[MishkaAutomation.Hub] could not end a person's agent sign-ins: #{Raised.kinds(errors)}"
    )
  end
end
