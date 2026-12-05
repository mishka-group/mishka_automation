# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.PipeKinds do
  @moduledoc """
  The core pipe kinds (`MishkaAutomation.PipeKind`) and what they share: the words of an outcome
  on a badge (`words/2`), the good and the failing outcomes of a pipe's place (`good/1`,
  `failing/1`), and the kind a stored pipe without one is read as (`read_kind/2`).

  | Kind | Writes | Tone | Badge with no name |
  |---|---|---|---|
  | `always` | nothing | `plain` | none |
  | `condition` | `condition` | `ok` | the condition's line, at most 28 letters |
  | `success` | `on`, a good outcome (the first by default) | `ok` | "If approved", "If it works" |
  | `failure` | `on`, a failing outcome (the step type's own first, else `error`) | `no` | "If rejected", "If it fails" |
  | `loop` | `max_visits`, `at_cap` | `loop` | "Go back, max 2" |

  Every kind's pipe is one the engine already runs: `on`, `condition` and `max_visits` are what
  `MishkaAutomation.Workflow.Draft` compiles.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @badge 28

  @doc """
  The words of an outcome on a pipe's badge: "If approved", "If it fails" for `error`, "If it
  works" for `ok`; an outcome named nowhere reads from its name ("If out of stock"). `labels`
  (the `:labels` of a kind's ctx) wins when it names the outcome.
  """
  @spec words(String.t() | nil, map()) :: String.t()
  def words(outcome, labels \\ %{})

  def words(outcome, labels) when is_map_key(labels, outcome), do: Map.fetch!(labels, outcome)
  def words("error", _labels), do: gettext("If it fails")
  def words("ok", _labels), do: gettext("If it works")
  def words("approved", _labels), do: gettext("If approved")
  def words("rejected", _labels), do: gettext("If rejected")
  def words("changes", _labels), do: gettext("If changes are asked")
  def words("answered", _labels), do: gettext("If answered")
  def words("timed_out", _labels), do: gettext("If it times out")
  def words("healthy", _labels), do: gettext("If healthy")
  def words("unhealthy", _labels), do: gettext("If unhealthy")
  def words("true", _labels), do: gettext("If true")
  def words("false", _labels), do: gettext("If false")
  def words(nil, _labels), do: gettext("If it works")

  def words(outcome, _labels),
    do: gettext("If %{outcome}", outcome: String.replace(outcome, "_", " "))

  @doc "The outcomes of a pipe's place that mean its step went well, in the step type's order."
  @spec good(map()) :: [String.t()]
  def good(ctx), do: Map.get(ctx, :outcomes, []) -- failing(ctx)

  @doc """
  The outcomes of a pipe's place that mean its step did not go well: the step type's own
  failures first (`rejected`), then `error`. None when the place has no step yet.
  """
  @spec failing(map()) :: [String.t()]
  def failing(ctx) do
    outcomes = Map.get(ctx, :outcomes, [])
    failures = Map.get(ctx, :failures, ["error"])

    case outcomes do
      [] -> []
      _some -> Enum.filter(outcomes, &(&1 in failures and &1 != "error")) ++ ["error"]
    end
  end

  @doc """
  The kind a stored pipe stands for when it names none (a draft written in code or a template):
  a cap is a `loop`, a condition a `condition`, an `on` among `failures` (or `error`) a
  `failure`, any other `on` a `success`, and nothing at all `always`.
  """
  @spec read_kind(map(), [String.t()]) :: String.t()
  def read_kind(%{"kind" => kind}, _failures) when is_binary(kind) and kind != "", do: kind
  def read_kind(%{"max_visits" => cap}, _failures) when is_integer(cap), do: "loop"

  def read_kind(%{"condition" => %{} = condition}, _failures) when condition != %{},
    do: "condition"

  def read_kind(%{"on" => on}, failures) when is_binary(on) and on != "" do
    case on in ["error" | failures] do
      true -> "failure"
      false -> "success"
    end
  end

  def read_kind(_pipe, _failures), do: "always"

  @doc "A badge's words cut to fit: at most 28 letters, the last an ellipsis when cut."
  @spec fit(String.t()) :: String.t()
  def fit(text) do
    case String.length(text) <= @badge do
      true -> text
      false -> String.slice(text, 0, @badge - 1) <> "…"
    end
  end

  @doc """
  The outcome a pipe takes: `params["on"]`, else the one it has, among `allowed`, else the first
  of `allowed`; a chosen outcome that is not allowed is the sentence that says so.
  """
  @spec pick(map(), map(), [String.t()]) :: {:ok, String.t()} | {:error, String.t()}
  def pick(_pipe, _params, []),
    do: {:error, gettext("The step before this pipe has no outcome for it to follow.")}

  def pick(_pipe, %{"on" => on}, allowed) when is_binary(on) and on != "" do
    case on in allowed do
      true ->
        {:ok, on}

      false ->
        {:error, gettext("Choose one of: %{outcomes}.", outcomes: Enum.join(allowed, ", "))}
    end
  end

  def pick(pipe, _params, [first | _rest] = allowed) do
    case pipe["on"] in allowed do
      true -> {:ok, pipe["on"]}
      false -> {:ok, first}
    end
  end
end

defmodule MishkaAutomation.PipeKinds.Always do
  @moduledoc "The core pipe kind `always` (the default): a run always takes it."
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "always"
  @impl true
  def make_words, do: gettext("Make it always")
  @impl true
  def made_words, do: gettext("Made it always")
  @impl true
  def label, do: gettext("Always")
  @impl true
  def summary, do: gettext("A run always takes it.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "plain"
  @impl true
  def icon, do: "chevr"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true
  @impl true
  def apply(_pipe, _params, _ctx), do: {:ok, %{}}
  @impl true
  def badge(_pipe, _ctx), do: nil
end

defmodule MishkaAutomation.PipeKinds.Condition do
  @moduledoc """
  The core pipe kind `condition`: a run takes it when its condition holds. It keeps the
  condition the pipe already had, or takes `params["condition"]` (a condition map, or `nil` to
  write it later); its badge is the condition's line.
  """
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.PipeRule
  alias MishkaAutomation.PipeKinds

  @impl true
  def key, do: "condition"
  @impl true
  def make_words, do: gettext("Make it a condition")
  @impl true
  def made_words, do: gettext("Made it a condition")
  @impl true
  def label, do: gettext("Condition")
  @impl true
  def summary, do: gettext("A run takes it when its condition holds.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "ok"
  @impl true
  def icon, do: "split"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true

  @impl true
  def apply(_pipe, %{"condition" => condition}, _ctx)
      when is_map(condition) or is_nil(condition),
      do: {:ok, %{condition: condition}}

  def apply(pipe, _params, _ctx), do: {:ok, %{condition: pipe["condition"]}}

  @impl true
  def badge(%{"condition" => %{} = condition}, _ctx) do
    case PipeRule.text(condition) do
      "" -> gettext("No condition yet")
      line -> PipeKinds.fit(line)
    end
  end

  def badge(_pipe, _ctx), do: gettext("No condition yet")
end

defmodule MishkaAutomation.PipeKinds.Success do
  @moduledoc """
  The core pipe kind `success`: a run takes it when its group's last step ends with one of its
  good outcomes (any outcome that is not one of its step type's failures), the first one unless
  `params["on"]` names another.
  """
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.PipeKinds

  @impl true
  def key, do: "success"
  @impl true
  def make_words, do: gettext("Make it the success path")
  @impl true
  def made_words, do: gettext("Made it the success path")
  @impl true
  def outcomes(ctx), do: PipeKinds.good(ctx)
  @impl true
  def label, do: gettext("Success path")
  @impl true
  def summary, do: gettext("A run takes it when the step before it went well.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "ok"
  @impl true
  def icon, do: "check"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and PipeKinds.good(ctx) != []

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, on} <- PipeKinds.pick(pipe, params, PipeKinds.good(ctx)), do: {:ok, %{on: on}}
  end

  @impl true
  def badge(pipe, ctx), do: PipeKinds.words(pipe["on"], Map.get(ctx, :labels, %{}))
end

defmodule MishkaAutomation.PipeKinds.Failure do
  @moduledoc """
  The core pipe kind `failure`: a run takes it when its group's last step fails (`error`) or ends
  with one of its step type's failures (`rejected`, `timed_out`); the step type's own first one
  unless `params["on"]` names another, else `error`.
  """
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.PipeKinds

  @impl true
  def key, do: "failure"
  @impl true
  def make_words, do: gettext("Make it the failure path")
  @impl true
  def made_words, do: gettext("Made it the failure path")
  @impl true
  def outcomes(ctx), do: PipeKinds.failing(ctx)
  @impl true
  def label, do: gettext("Failure path")
  @impl true
  def summary, do: gettext("A run takes it when the step before it did not go well.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "no"
  @impl true
  def icon, do: "x"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] != true and Map.get(ctx, :outcomes, []) != []

  @impl true
  def apply(pipe, params, ctx) do
    with {:ok, on} <- PipeKinds.pick(pipe, params, PipeKinds.failing(ctx)), do: {:ok, %{on: on}}
  end

  @impl true
  def badge(pipe, ctx), do: PipeKinds.words(pipe["on"] || "error", Map.get(ctx, :labels, %{}))
end

defmodule MishkaAutomation.PipeKinds.Loop do
  @moduledoc """
  The core pipe kind `loop`: a pipe back to a group a run already passed, taken at most
  `max_visits` times (`params["max_visits"]`, else the pipe's, else the app's default); when its
  rounds are used up the run takes the next pipe or fails (`at_cap`, `pipe` or `fail`).
  """
  @behaviour MishkaAutomation.PipeKind
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Defaults

  @impl true
  def key, do: "loop"
  @impl true
  def make_words, do: gettext("Make it a loop")
  @impl true
  def made_words, do: gettext("Made it a loop")
  @impl true
  def back?, do: true
  @impl true
  def label, do: gettext("Loop")
  @impl true
  def summary, do: gettext("A run goes back, at most a few rounds.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: "loop"
  @impl true
  def icon, do: "loop"
  @impl true
  def offered?(_pipe, ctx), do: ctx[:back?] == true

  @impl true
  def apply(pipe, params, _ctx) do
    cap = first([rounds(params["max_visits"]), pipe["max_visits"], Defaults.get().loops.default])
    at_cap = first([params["at_cap"], pipe["at_cap"], "pipe"])

    with :ok <- capped(cap, Defaults.loop_ceiling()), :ok <- after_cap(at_cap) do
      {:ok, %{max_visits: cap, at_cap: at_cap}}
    end
  end

  defp first(values), do: Enum.find(values, &(not is_nil(&1)))

  defp capped(cap, ceiling) when is_integer(cap) and cap >= 1 and cap <= ceiling, do: :ok

  defp capped(_cap, ceiling),
    do: {:error, gettext("A loop goes round from 1 to %{max} times.", max: ceiling)}

  defp after_cap(at_cap) when at_cap in ["pipe", "fail"], do: :ok

  defp after_cap(_at_cap),
    do: {:error, gettext("When the rounds are used up, take the next pipe or fail the run.")}

  @impl true
  def badge(%{"max_visits" => cap}, _ctx) when is_integer(cap),
    do: gettext("Go back, max %{cap}", cap: cap)

  def badge(_pipe, _ctx), do: gettext("Go back")

  defp rounds(cap) when is_integer(cap), do: cap

  defp rounds(cap) when is_binary(cap) do
    case Integer.parse(String.trim(cap)) do
      {number, ""} -> number
      _not_a_number -> if String.trim(cap) == "", do: nil, else: :wrong
    end
  end

  defp rounds(_none), do: nil
end
