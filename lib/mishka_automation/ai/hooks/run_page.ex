# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.RunPage do
  @moduledoc """
  Adds what One run says of its AI steps on `"dashboard:page_parts"`, as an extension adds parts:

    * the Turns tab (`ai.turns`, #260): a run with an agent step (`ai.agent`) shows its turns
      (`MishkaAutomationWeb.AI.Run.Turns`), after the core's Log, Input and output, Config and
      Cost;
    * the Answer tab (`ai.answer`, #313): a run with an Answer from notes step shows what it
      answered, each number a link to its note (`MishkaAutomationWeb.AI.Run.Answer`);
    * the calls of the step in the Cost tab (`ai.calls`, a panel of the area `cost`, #266), and in
      Facts the line that says a cheaper model was used and why (`ai.cheaper`), both
      `MishkaAutomationWeb.AI.Run.Calls`.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  @page MishkaAutomation.Events.run_page()
  @turns MishkaAutomationWeb.AI.Run.Turns
  @calls MishkaAutomationWeb.AI.Run.Calls
  @answer MishkaAutomationWeb.AI.Run.Answer

  @impl true
  def call(%{page: @page, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ [tab(), answer()]}}

  def call(%{page: @page, kind: :panel, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ [calls()]}}

  def call(%{page: @page, kind: :fact, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ [cheaper()]}}

  def call(data), do: {:reply, data}

  @doc "The Turns tab, in the shape `PageParts.Part` takes."
  @spec tab() :: map()
  def tab,
    do: %{
      key: "ai.turns",
      label: gettext_noop("Turns"),
      order: 50,
      component: @turns,
      shown?: {@turns, :shown?}
    }

  @doc "The Answer tab: what an Answer from notes step wrote, with its notes."
  @spec answer() :: map()
  def answer,
    do: %{
      key: "ai.answer",
      label: gettext_noop("Answer"),
      order: 45,
      render: {@answer, :answer},
      shown?: {@answer, :shown?}
    }

  @doc "The calls of the step, under the tiles of its Cost tab."
  @spec calls() :: map()
  def calls,
    do: %{
      key: "ai.calls",
      label: gettext_noop("Model calls"),
      area: "cost",
      order: 10,
      render: {@calls, :calls}
    }

  @doc "The line of Facts that says a cheaper model was used, shown when one was."
  @spec cheaper() :: map()
  def cheaper,
    do: %{
      key: "ai.cheaper",
      label: gettext_noop("The cheaper model was used"),
      order: 10,
      render: {@calls, :cheaper},
      shown?: {@calls, :cheaper?}
    }
end
