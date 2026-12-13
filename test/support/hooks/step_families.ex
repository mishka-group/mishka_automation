# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StepFamily.Notices do
  @moduledoc """
  A test extension's own `messages` family, put in place of the core's by
  `MishkaAutomation.Test.Hooks.ProbeMessagesReplaced`: named "Notices", it claims only Send an
  email, so Notify people falls back to Actions.
  """
  use MishkaAutomation.StepFamily,
    key: "messages",
    label: "Notices",
    summary: "Emails the site sends.",
    tone: :message

  @impl true
  def member?(%{key: "cms.send_email"}), do: true
  def member?(_info), do: false
end

defmodule MishkaAutomation.Test.Hooks.ProbeMessagesReplaced do
  @moduledoc """
  A test extension on `"automation:step_families"` that replaces the core's `messages` family with
  its own module of the same key (`MishkaAutomation.Test.StepFamily.Notices`).
  """

  alias MishkaAutomation.Plugins

  def call(%{modules: modules} = data) do
    replaced =
      Enum.map(modules, fn module ->
        case Plugins.key(module) do
          "messages" -> MishkaAutomation.Test.StepFamily.Notices
          _other -> module
        end
      end)

    {:reply, %{data | modules: replaced}}
  end
end

defmodule MishkaAutomation.Test.Hooks.ProbeMessagesDropped do
  @moduledoc """
  A test extension on `"automation:step_families"` that drops the core's `messages` family, so the
  steps it claimed fall back to Actions.
  """

  alias MishkaAutomation.Plugins

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: Enum.reject(modules, &(Plugins.key(&1) == "messages"))}}
end
