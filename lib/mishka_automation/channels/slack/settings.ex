# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Slack.Settings do
  @moduledoc """
  What an account on Slack needs (`MishkaAutomation.Channels.Slack`): the token of its bot, and the
  signing secret of its app, which proves that a request is Slack's.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  guardedstruct authorized_fields: true do
    field :token, String.t(), enforce: true, validator: {__MODULE__, :token}
    field :signing, String.t(), enforce: true, validator: {__MODULE__, :signing}
  end

  @doc false
  def token(:token, value) when value in [nil, ""],
    do: {:error, :token, gettext("Paste the bot token first.")}

  def token(:token, value) when is_binary(value) do
    trimmed = String.trim(value)

    cond do
      trimmed =~ ~r/\Axoxb-[A-Za-z0-9-]{20,250}\z/ ->
        {:ok, :token, trimmed}

      String.starts_with?(trimmed, "xoxp-") ->
        {:error, :token,
         gettext(
           "This token belongs to a person. Copy the Bot User OAuth Token: it starts with xoxb-."
         )}

      true ->
        {:error, :token,
         gettext("This does not look like the token of a bot in Slack. It starts with xoxb-.")}
    end
  end

  @doc false
  def signing(:signing, value) when value in [nil, ""],
    do: {:error, :signing, gettext("Paste the signing secret first.")}

  def signing(:signing, value) when is_binary(value) do
    trimmed = String.trim(value)

    case trimmed =~ ~r/\A[0-9a-f]{32}\z/ do
      true ->
        {:ok, :signing, trimmed}

      false ->
        {:error, :signing,
         gettext("This does not look like a signing secret. It has 32 letters and digits.")}
    end
  end
end
