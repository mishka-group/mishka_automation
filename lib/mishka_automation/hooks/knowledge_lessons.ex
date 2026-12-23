# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.KnowledgeLessons do
  @moduledoc """
  "Keep this as a lesson" on a decision card (#315): on `"automation:decision:answered"`
  (`MishkaAutomation.Decisions.Answered`), the reason a person gave becomes a note of the kind
  Lesson that waits for a person (`MishkaAutomation.Knowledge.Lesson`), and the card says so.
  Decisions knows nothing of Knowledge: stop this hook and an answer keeps its reason, no more.
  """
  use MishkaInstaller.Event.Hook,
    event: "automation:decision:answered",
    initial: %{priority: 50}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Lesson

  @impl true
  def call(%{card: card, answer: answer, actor: actor} = data) do
    case Lesson.keep(card, answer, actor) do
      {:ok, _note} -> {:reply, %{data | said: gettext("Kept as a lesson. It waits in Knowledge")}}
      :none -> {:reply, data}
    end
  end
end
