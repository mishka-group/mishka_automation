# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.Channels do
  @moduledoc """
  A test extension's chat platforms on `"automation:channels"`: "Test chat", whose account is the
  connection "Test chat bot", and "Test issues", an OAuth app signed in as "Test repo app".
  """

  def call(%{channel: nil, channels: channels} = data) do
    platform = %{
      key: "test_chat.room",
      label: "Test chat",
      icon: "chat",
      connection_kind: "bearer",
      connection: "Test chat bot",
      summary: "Mentions and direct messages"
    }

    issues = %{
      key: "test_chat.issues",
      label: "Test issues",
      icon: "git",
      connection_kind: "bearer",
      connection: "Test repo app",
      service: :oauth_app
    }

    {:reply, %{data | channels: channels ++ [platform, issues]}}
  end

  def call(data), do: {:reply, data}
end
