# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Settings do
  @moduledoc """
  What an application on Discord needs (`MishkaAutomation.Channels.Discord`): its id, its public key,
  which proves that a request is Discord's, and the token of its bot. Only the token is a secret.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  guardedstruct authorized_fields: true do
    field :application, String.t(), enforce: true, validator: {__MODULE__, :application}
    field :public_key, String.t(), enforce: true, validator: {__MODULE__, :public_key}
    field :token, String.t(), enforce: true, validator: {__MODULE__, :token}
  end

  @doc false
  def application(:application, value) when value in [nil, ""],
    do: {:error, :application, gettext("Paste the application id first.")}

  def application(:application, value) when is_binary(value),
    do:
      shaped(
        :application,
        String.trim(value),
        ~r/\A[0-9]{17,20}\z/,
        gettext(
          "This does not look like an application id. It has only digits, about 19 of them."
        )
      )

  @doc false
  def public_key(:public_key, value) when value in [nil, ""],
    do: {:error, :public_key, gettext("Paste the public key first.")}

  def public_key(:public_key, value) when is_binary(value),
    do:
      shaped(
        :public_key,
        value |> String.trim() |> String.downcase(),
        ~r/\A[0-9a-f]{64}\z/,
        gettext("This does not look like a public key. It has 64 letters and digits.")
      )

  @doc false
  def token(:token, value) when value in [nil, ""],
    do: {:error, :token, gettext("Paste the bot token first.")}

  def token(:token, value) when is_binary(value),
    do:
      shaped(
        :token,
        String.trim(value),
        ~r/\A[A-Za-z0-9_-]{20,40}\.[A-Za-z0-9_-]{4,10}\.[A-Za-z0-9_-]{20,80}\z/,
        gettext(
          "This does not look like the token of a bot in Discord. It has three parts with a dot between them. The client secret is another value."
        )
      )

  defp shaped(field, value, shape, sentence),
    do: if(value =~ shape, do: {:ok, field, value}, else: {:error, field, sentence})
end
