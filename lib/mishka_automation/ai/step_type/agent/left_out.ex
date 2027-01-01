# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.StepType.Agent.LeftOut do
  @moduledoc """
  The words for the tools an agent step names and its model is not given (#304): which, and why.
  A person reads them in the step's log and on its Turns, else the run would look as if the work
  was done. Tools left out for one reason are said together
  (`MishkaAutomation.Hub.Catalog.kept_from/3`):

  | Why | Said as |
  |---|---|
  | no permission | the person the run acts as may not use it |
  | a rule under Never allowed, at any level | its pattern and its reason |
  | another rule, or the Library's choice, that keeps it from agents or for a person | so, with the reason a person wrote |
  | turned off in the Library | so |
  | no tool of the site now | so |
  | the run was asked for by somebody outside, and no signed-out visitor may read it | so |

  The sentences are kept in the run's rows, so they are plain text.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AgentTurn
  alias MishkaAutomation.Hub.{Catalog, Rule}

  @type left_out :: [{String.t(), Catalog.kept_from()}]

  @doc """
  The key of the log line that says them, of the step run of `context` (its `:run_id`, `:step_id`
  and `:visit`): one a visit, whichever piece writes it.
  """
  @spec key(map()) :: String.t()
  def key(context),
    do: AgentTurn.key(context.run_id, context.step_id, context[:visit] || 1, 1) <> ":left_out"

  @doc "The sentences of a step that goes on without the tools `left_out`."
  @spec some_text(left_out()) :: String.t()
  def some_text(left_out) do
    "default"
    |> plain(gettext_noop("Its model works without some of the step's tools."), [])
    |> said(left_out)
  end

  @doc "The sentences of a step that ends because all its tools are `left_out`."
  @spec none_text(left_out()) :: String.t()
  def none_text(left_out) do
    "default"
    |> plain(
      gettext_noop(
        "None of the step's tools may be used in this run, so its model was not asked."
      ),
      []
    )
    |> said(left_out)
  end

  @doc "`first`, then each reason once, in the order the step first meets it, with its tools' names."
  @spec said(String.t(), left_out()) :: String.t()
  def said(first, left_out) do
    told = Enum.map(left_out, fn {name, why} -> {told(why), name} end)
    named = Enum.group_by(told, &elem(&1, 0), &elem(&1, 1))

    told
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.map(fn {why, _name} -> reason(why, Enum.join(named[why], ", ")) end)
    |> then(&Enum.join([first | &1], " "))
  end

  defp told(%Rule{source: :blocked, tool: pattern, line: why}), do: {:blocked, pattern, why}
  defp told(%Rule{cap: :person} = rule), do: {:person, own_words(rule)}
  defp told(%Rule{} = rule), do: {:never, own_words(rule)}
  defp told(why), do: why

  # A person's own words; a rule in code says what the tool is, not why it is kept.
  defp own_words(%Rule{source: source, line: line}) when source in [:site, :master], do: line
  defp own_words(_rule), do: nil

  defp reason(:no_right, tools),
    do:
      plain("default", gettext_noop("The person this run acts as may not use {$tools}."),
        tools: tools
      )

  defp reason(:visitor, tools),
    do:
      plain(
        "default",
        gettext_noop(
          "Somebody outside the site asked for this run, and a signed-out visitor may not read with {$tools}."
        ),
        tools: tools
      )

  defp reason(:off, tools),
    do: plain("default", gettext_noop("Turned off in the Library: {$tools}."), tools: tools)

  defp reason(:gone, tools),
    do: plain("default", gettext_noop("Not on this site now: {$tools}."), tools: tools)

  defp reason({:blocked, _pattern, nil}, tools),
    do:
      plain(
        "default",
        gettext_noop("What this site never allows could not be read, which keeps back {$tools}."),
        tools: tools
      )

  defp reason({:blocked, pattern, why}, tools),
    do:
      plain(
        "default",
        gettext_noop(
          "The rule {$rule} of this site never allows a workflow to use {$tools}. Its reason: {$why}"
        ),
        rule: pattern,
        tools: tools,
        why: why
      )

  defp reason({:person, why}, tools) do
    "default"
    |> plain(gettext_noop("A rule keeps {$tools} for a person."), tools: tools)
    |> with_why(why)
  end

  defp reason({:never, why}, tools) do
    "default"
    |> plain(gettext_noop("A rule, or the Library, keeps {$tools} from every agent."),
      tools: tools
    )
    |> with_why(why)
  end

  defp with_why(said, why) when why in [nil, ""], do: said

  defp with_why(said, why),
    do: said <> " " <> plain("default", gettext_noop("Its reason: {$why}"), why: why)
end
