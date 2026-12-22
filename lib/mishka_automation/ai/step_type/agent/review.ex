# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.Review do
  @moduledoc """
  The card an agent step waits on when its model asks for a tool a person approves first (#260):
  one card for the calls of one turn that ask, of the class Tool review
  (`MishkaAutomation.AI.CardClass.ToolReview`). It names each tool and shows the arguments as
  the model sent them, a value under a name that reads like a secret hidden; who answers it is the
  step's `answered_by`, else the person who started the run. A rejection does not stop the run: the agent is told no, with the reason, and goes on
  without the tool (`on_reject: "told"`); a card nobody answered in time tells it the same.

  `approvals/2` reads the answer the step woke with as the loop's decisions, by call id:
  approved runs every call of the card, rejected or ended refuses each.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Engine.Lines

  @most_look 20_000

  @doc """
  The decision of the `pending` calls (`%{"id", "tool", "arguments"}`) of turn `turn`, for a step
  with `settings` and the engine's `context`.
  """
  @spec decision([map()], pos_integer(), struct(), map()) :: map()
  def decision(pending, turn, settings, context) do
    tools = pending |> Enum.map(& &1["tool"]) |> Enum.uniq()

    %{
      kind: "approval",
      prompt: prompt(tools),
      title: title(tools),
      body: Enum.map_join(pending, "\n", &line/1) |> String.slice(0, 20_000),
      chips: tools |> Enum.map(&String.slice(&1, 0, 60)) |> Enum.take(8),
      look: %{
        "label" => gettext("The calls"),
        "code" => pending |> Enum.map(&Map.take(&1, ["tool", "arguments"])) |> pretty()
      },
      proof: [
        %{"text" => gettext("Turn"), "value" => Integer.to_string(turn), "tone" => "ok"},
        %{
          "text" => gettext("Tool calls"),
          "value" => Integer.to_string(length(pending)),
          "tone" => "warn"
        }
      ],
      card_class: "tool_review",
      on_reject: "told",
      on_expire: "told",
      answered_by: answered_by(settings.answered_by, context[:actor]),
      expires_at: expires_at(context, settings.timeout_hours)
    }
  end

  defp prompt([tool]),
    do: gettext("The agent asks to use the tool {$tool} as you.", tool: tool)

  defp prompt(tools),
    do: gettext("The agent asks to use {$count} tools as you.", count: length(tools))

  defp title([tool]),
    do: gettext("Let the agent use {$tool}?", tool: tool) |> String.slice(0, 160)

  defp title(_tools), do: gettext("Let the agent use these tools?")

  defp line(%{"tool" => tool, "arguments" => arguments}),
    do: tool <> " " <> (arguments |> Lines.received() |> JSON.encode!() |> String.slice(0, 2000))

  defp pretty(calls) do
    calls
    |> Lines.received()
    |> JSON.encode!()
    |> String.slice(0, @most_look)
  end

  defp answered_by([_one | _more] = names, _actor), do: names
  defp answered_by(_none, %{id: id}), do: ["user:" <> id]
  defp answered_by(_none, _nobody), do: ["permission:admin:dashboard:automation:decision"]

  defp expires_at(_context, nil), do: nil

  defp expires_at(context, hours),
    do: DateTime.add(context[:now] || DateTime.utc_now(), hours * 3600, :second)

  @doc """
  The loop's decisions for the `pending` calls, from the answer the step woke with (`resume`):
  `%{id => :approve}` when approved, `%{id => {:deny, reason}}` when rejected (the person's
  note, else a sentence) or when nobody answered in time.
  """
  @spec approvals([map()], map()) :: %{String.t() => :approve | {:deny, String.t()}}
  def approvals(pending, resume) do
    decision = decided(resume)
    Map.new(pending, &{&1["id"], decision})
  end

  defp decided(%{"answer" => "approved"}), do: :approve

  defp decided(%{"answer" => "rejected", "note" => note}) when is_binary(note) and note != "",
    do: {:deny, note}

  defp decided(%{"timeout" => true}), do: {:deny, gettext("Nobody answered in time.")}
  defp decided(_rejected), do: {:deny, gettext("A person said no.")}
end
