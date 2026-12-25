# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.Sandbox.Ready do
  @moduledoc """
  What an author should know before trying a workflow in the sandbox: one line per step the
  sandbox does not run as a real run would (`MishkaAutomation.Engine.Sandbox`), in the order of
  the steps, warnings first. The Builder's "Try the draft in the sandbox" window and a step's
  Sandbox chip show them.

  It reads a draft (`"pipes"`) or a definition (`"edges"`) as data with text keys, and the run's
  own stand-ins when there are any (Run now). For each step it says:

    * a step with an effect, or an AI step, that is only written down: nothing is sent and no
      model is called. A **warning** when a later
      step or pipe reads its output (`steps.<id>.`) and its type gives no
      `c:MishkaAutomation.StepType.sample/2`, since that step reads nothing real;
    * a step that asks a person: the sandbox answers its first outcome at once, unless the try
      asks its starter ("Answer people's steps: Ask me");
    * a step that waits on a timer: it waits for real;
    * a step an agent outside does (`kind: :agent`): it is only written down, whatever it waits for;
    * a step given an answer: which one, and a **warning** when it answers `"error"` and no pipe
      follows its error path, so the run fails there;
    * a step picked to run for real: a **warning** that it reaches outside for real;
    * a step whose connection the site does not have yet: a **warning** that a try only writes it
      down and a real run needs it;
    * what its step type asks to set up (`c:MishkaAutomation.StepType.sandbox_warnings/2`).

  A type's own words name no step, so the workflow's lines say them once with the names of every step
  they are about (`steps`), and one step's lines (`step_lines/3`) with none.

  A step whose type is not installed is left out: the draft's problems name it.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomation.Engine.Sandbox
  alias MishkaAutomation.{PipeKind, Plugins}

  @typedoc "One line: the step it is about (nil for the whole workflow), how strong, its words."
  @type line :: %{
          step: String.t() | nil,
          name: String.t() | nil,
          level: :warning | :info,
          text: String.t(),
          steps: [String.t()]
        }

  @doc """
  The lines for `workflow` (a draft or a definition as data). `opts`: `:stand_ins` (the run's,
  step id to `%{"outcome", "output"}`) and `:site_id` (for a step type's own warnings).
  """
  @spec lines(map(), keyword()) :: [line()]
  def lines(workflow, opts \\ []), do: workflow |> each(opts) |> joined()

  # One query for all the steps that name a connection (`MishkaAutomation.Connection.Missing`).
  defp unconnected(workflow, opts) do
    for %{id: id, name: name, message: message} <- Missing.steps(workflow, opts[:site_id]) do
      %{
        step: id,
        name: name || id,
        steps: [name || id],
        level: :warning,
        text: message <> " " <> gettext("A try works without it; a real run needs it.")
      }
    end
  end

  defp joined(lines) do
    names = Enum.group_by(lines, & &1.text, & &1.steps)

    {warnings, infos} =
      lines
      |> Enum.uniq_by(&((&1.steps == [] && &1) || &1.text))
      |> Enum.map(&%{&1 | steps: Enum.concat(names[&1.text])})
      |> Enum.split_with(&(&1.level == :warning))

    warnings ++ infos
  end

  defp each(workflow, opts) do
    steps = workflow["steps"] || []
    pipes = workflow["edges"] || workflow["pipes"] || []
    stand_ins = opts[:stand_ins] || %{}

    lines =
      for step <- steps,
          {:ok, module} <- [Plugins.fetch(:step_types, step["type"])],
          line <- step_lines(step, module, choice(step, stand_ins), steps, pipes, opts),
          do: line

    unconnected(workflow, opts) ++ lines
  end

  @doc "The lines of the one step `id` of `workflow`, as `lines/2` gives them."
  @spec step_lines(map(), String.t(), keyword()) :: [line()]
  def step_lines(workflow, id, opts \\ []) do
    workflow
    |> each(opts)
    |> Enum.filter(&(&1.step == id))
    |> Enum.map(&%{&1 | steps: []})
    |> Enum.sort_by(&(&1.level != :warning))
  end

  @doc """
  The steps of `workflow` a try really runs with something real to it, by what they reach
  (`MishkaAutomation.Engine.Sandbox.reaches/1`): the names of those that ask their model, and of
  those that do something else for real.
  """
  @spec for_real(map()) :: %{model: [String.t()], outside: [String.t()]}
  def for_real(workflow) do
    reached =
      for %{"sandbox" => %{"mode" => "run"}} = step <- workflow["steps"] || [],
          reach = Sandbox.reaches(step["type"]),
          do: {reach, step["name"] || step["id"]}

    Map.merge(%{model: [], outside: []}, Enum.group_by(reached, &elem(&1, 0), &elem(&1, 1)))
  end

  defp choice(%{"id" => id} = step, stand_ins) do
    case Map.get(stand_ins, id) do
      %{} = given -> Map.put(given, "mode", "answer")
      nil -> step["sandbox"] || %{"mode" => "record"}
    end
  end

  defp step_lines(step, module, choice, steps, pipes, opts) do
    info = Plugins.values(module)
    lane = lane(info, choice)

    [own(lane, step, info, choice, steps, pipes) | type_warnings(module, step, choice, opts)]
    |> List.flatten()
    |> Enum.map(&Map.merge(%{step: step["id"], name: step["name"] || step["id"], steps: []}, &1))
  end

  defp lane(info, %{"mode" => "answer"}), do: {:answer, info}
  defp lane(info, %{"mode" => "run"}), do: {:run, info}
  defp lane(%{kind: :human} = info, _choice), do: {:person, info}
  defp lane(%{kind: :ai} = info, _choice), do: {:written, info}
  defp lane(%{kind: :agent} = info, _choice), do: {:written, info}
  defp lane(%{effect: :none, waits: true} = info, _choice), do: {:timer, info}
  defp lane(%{effect: :none} = info, _choice), do: {:real, info}
  defp lane(info, _choice), do: {:written, info}

  defp own({:answer, _info}, step, _type, %{"outcome" => "error"}, _steps, pipes) do
    case Enum.any?(pipes, &error_path?(&1, step)) do
      true ->
        info(
          plain(
            "default",
            gettext_noop("{$step} answers error in the sandbox: the run takes its error path."),
            step: quoted(step)
          )
        )

      false ->
        warning(
          plain(
            "default",
            gettext_noop(
              "{$step} answers error in the sandbox, and nothing follows its error path: the run fails there."
            ),
            step: quoted(step)
          )
        )
    end
  end

  defp own({:answer, _info}, step, _type, choice, _steps, _pipes),
    do: answered(step, choice)

  # What an agent's step says of a try for real is its type's own (`sandbox_warnings/2`).
  defp own({:run, %{effect: :none}}, _step, _type, _choice, _steps, _pipes), do: []

  defp own({:run, _info}, step, _type, _choice, _steps, _pipes),
    do:
      warning(
        plain(
          "default",
          gettext_noop(
            "{$step} really runs in the sandbox: what it sends reaches outside for real."
          ),
          step: quoted(step)
        )
      )

  defp own({:person, %{outcomes: [first | _]}}, step, _type, _choice, _steps, _pipes),
    do:
      info(
        plain(
          "default",
          gettext_noop(
            "{$step} asks a person; the sandbox answers \"{$outcome}\" at once, unless you pick Ask me under Answer people's steps. Give it a sandbox answer to try another path."
          ),
          step: quoted(step),
          outcome: first
        )
      )

  defp own({:timer, _info}, step, _type, _choice, _steps, _pipes),
    do:
      info(
        plain(
          "default",
          gettext_noop(
            "{$step} waits for real in the sandbox. Give it a sandbox answer to go on at once."
          ),
          step: quoted(step)
        )
      )

  defp own({:real, _info}, _step, _type, _choice, _steps, _pipes), do: []

  defp own({:written, _info}, step, module_info, _choice, steps, pipes),
    do: written(step, module_info, steps, pipes)

  defp error_path?(pipe, step) do
    pipe["from"] in [step["id"], step["group"]] and
      (pipe["on"] in ["error", PipeKind.any_failure()] or
         (pipe["kind"] == "failure" and pipe["on"] in [nil, ""]))
  end

  defp answered(step, choice),
    do:
      info(
        plain(
          "default",
          gettext_noop(
            "{$step} answers \"{$outcome}\" in the sandbox, with the output you gave."
          ),
          step: quoted(step),
          outcome: choice["outcome"]
        )
      )

  defp written(step, module_info, steps, pipes) do
    read? = read_later?(step["id"], steps, pipes)

    case read? and not sample?(module_info) do
      true ->
        warning(
          plain(
            "default",
            gettext_noop(
              "{$step} is only written down, and a later step reads its output, which is empty in the sandbox. Give it a sandbox answer with the output they read."
            ),
            step: quoted(step)
          )
        )

      false ->
        info(written_text(module_info, quoted(step)))
    end
  end

  defp written_text(%{kind: :ai}, step),
    do:
      plain("default", gettext_noop("{$step} is only written down: no model is called."),
        step: step
      )

  defp written_text(%{kind: :agent}, step),
    do:
      plain(
        "default",
        gettext_noop(
          "{$step} is only written down: no agent is asked, and the steps after it get a sample answer. Give it a sandbox answer to try your own."
        ),
        step: step
      )

  defp written_text(_info, step),
    do:
      plain("default", gettext_noop("{$step} is only written down: nothing is sent."), step: step)

  defp sample?(%{key: key}) do
    {:ok, module} = Plugins.fetch(:step_types, key)
    function_exported?(module, :sample, 2)
  end

  defp read_later?(id, steps, pipes) do
    needle = "steps.#{id}."
    others = Enum.reject(steps, &(&1["id"] == id))

    Enum.any?(others ++ pipes, fn part ->
      part |> Map.drop(["id", "position"]) |> JSON.encode!() |> String.contains?(needle)
    end)
  end

  defp type_warnings(module, step, choice, opts) do
    with true <- function_exported?(module, :sandbox_warnings, 2),
         {:ok, settings} <- settings(Plugins.values(module).settings, step["settings"]) do
      context = %{sandbox: choice["mode"] || "record", site_id: opts[:site_id]}
      Enum.map(module.sandbox_warnings(settings, context), &type_warning(&1, step))
    else
      _none -> []
    end
  end

  defp type_warning(text, step),
    do: %{level: :warning, text: text, steps: [step["name"] || step["id"]]}

  defp settings(nil, _stored), do: {:ok, nil}
  defp settings(module, stored), do: module.builder(stored || %{})

  defp quoted(step), do: "\"#{step["name"] || step["id"]}\""
  defp info(text), do: [%{level: :info, text: text}]
  defp warning(text), do: [%{level: :warning, text: text}]
end
