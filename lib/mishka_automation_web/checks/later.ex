# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Later do
  @moduledoc """
  The sections of Checks and learning (#41) that are not built yet, each pale with what it will do and
  what it waits for (`MishkaAutomationWeb.Components.later/1`). The one that is built takes the
  place of its own in `MishkaAutomation.Hooks.ChecksPage`, under the same key.

  ## Test ids

  `checks-later-<packs|findings|judge|lessons|versions>`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components

  @doc "Check packs: what a kind of work is checked by."
  def packs(assigns) do
    ~H"""
    <Components.later
      icon="shield"
      title={gettext("Check packs")}
      text={gettext("The checks a kind of work passes before it goes on, and who wrote each.")}
      why={
        gettext("Not built yet. The checks of a step are in its Setup, those of a workflow on Evals.")
      }
      testid="checks-later-packs"
    />
    """
  end

  @doc "What the checks found."
  def findings(assigns) do
    ~H"""
    <Components.later
      icon="search"
      title={gettext("Findings")}
      text={gettext("What the checks found this week, the newest first.")}
      why={gettext("Not built yet. A run's page says what its checks found.")}
      testid="checks-later-findings"
    />
    """
  end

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

  @doc "The lessons made of what people rejected."
  def lessons(assigns) do
    ~H"""
    <div id="lessons">
      <Components.later
        icon="book"
        title={gettext("Lessons")}
        text={gettext("What people rejected, as lessons a person approves and later runs read.")}
        why={
          gettext(
            "Not built yet. Until then a lesson waits on Knowledge, under what asks to be shared."
          )
        }
        testid="checks-later-lessons"
      />
    </div>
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
