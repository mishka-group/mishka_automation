# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.BuilderKind do
  @moduledoc """
  Adds the workflow builder (`MishkaAutomationWeb.Builder.WorkflowKind`) to mishka_cms_builder, on
  its `builder:kinds` registry. Supervised by `MishkaAutomation.Application` only when the builder
  is installed, so a host without it has no workflow builder and nothing else changes.
  """
  use MishkaInstaller.Event.Hook, event: "builder:kinds", initial: %{priority: 50}

  @impl true
  def call(%{kinds: kinds} = payload),
    do: {:reply, %{payload | kinds: kinds ++ [MishkaAutomationWeb.Builder.WorkflowKind]}}
end
