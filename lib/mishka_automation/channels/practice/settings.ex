# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice.Settings do
  @moduledoc "What an account of the practice chat needs (`MishkaAutomation.Channels.Practice`): its token."

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  guardedstruct authorized_fields: true do
    field :token, String.t(), enforce: true, validator: {__MODULE__, :token}
  end

  @doc false
  def token(:token, value) when value in [nil, ""],
    do: {:error, :token, gettext("Paste the token first.")}

  def token(:token, "practice-" <> _rest = value), do: {:ok, :token, value}

  def token(:token, _another),
    do:
      {:error, :token,
       gettext("This does not look like a token of the practice chat. It starts with practice-.")}
end
