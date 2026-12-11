# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Message do
  @moduledoc """
  A step type for sandbox tests, shaped like an extension's chat step (Telegram): it may really
  run in the sandbox (`sandbox_runs`), going to its test chat then, gives a sample output, and
  warns when no test chat is set. Each send emits `[:mishka_automation_test, :message_sent]` with
  its `:chat` and `:text`, which a test watches.
  """
  use MishkaAutomation.StepType,
    key: "test.message",
    label: "Send a message",
    summary: "Sends a chat message.",
    kind: :tool,
    effect: :outside,
    repeat: :keyed,
    outcomes: ["sent", "blocked"],
    failures: ["blocked"],
    sandbox_runs: true,
    settings: MishkaAutomation.Test.Message.Settings

  defmodule Settings do
    @moduledoc false
    use GuardedStruct

    guardedstruct do
      field :chat, String.t(), enforce: true, derives: "validate(string, not_empty)"
      field :test_chat, String.t(), derives: "validate(optional=[string])"
      field :text, String.t(), default: "hello", derives: "validate(string)"
    end
  end

  @impl MishkaAutomation.StepType
  def preview(settings, _context), do: %{"chat" => settings.chat, "text" => settings.text}

  @impl MishkaAutomation.StepType
  def sample(settings, _context), do: %{"message_id" => 1, "chat" => settings.chat}

  @impl MishkaAutomation.StepType
  def sandbox_warnings(%{test_chat: nil}, _context), do: ["No test chat is set."]
  def sandbox_warnings(_settings, _context), do: []

  @impl Jido.Action
  def run(%{settings: settings}, context) do
    chat = if context[:sandbox], do: settings.test_chat, else: settings.chat

    :telemetry.execute([:mishka_automation_test, :message_sent], %{}, %{
      chat: chat,
      text: settings.text
    })

    {:ok, %{outcome: "sent", output: %{"message_id" => 42, "chat" => chat}}}
  end
end

defmodule MishkaAutomation.Test.Hooks.MessageSteps do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.Message]}}
end
