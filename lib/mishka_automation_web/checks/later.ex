# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Later do
  @moduledoc """
  The sections of Checks and learning (#41) that are not built yet, each pale with what it will do and
  what it waits for (`MishkaAutomationWeb.Components.later/1`). The one that is built takes the
  place of its own in `MishkaAutomation.Hooks.ChecksPage`, under the same key.

  ## Test ids

  `checks-later-<judge|versions>`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components

  @doc "Whether the model that judges agrees with people."
  def judge(assigns) do
    ~H"""
    <Components.later
      icon="spark"
      title={gettext("The judge")}
      text={gettext("How often the model that judges answers says what a person said.")}
      why={
        gettext("Not built yet. Until then read on Evals why a judge said yes or no to an answer.")
      }
      testid="checks-later-judge"
    />
    """
  end

  @doc "The versions of a prompt."
  def versions(assigns) do
    ~H"""
    <Components.later
      icon="clock"
      title={gettext("Prompt versions")}
      text={gettext("Each version of a step's prompt, with what its examples and its runs said.")}
      why={gettext("Not built yet. A workflow's Versions tab shows how it was before.")}
      testid="checks-later-versions"
    />
    """
  end
end
