# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PipeRule do
  @moduledoc """
  A pipe's condition as one line of text, in the Pipe tab (#33): `steps.check.output.status ==
  "ok"`, `input.title is empty`, or empty for a pipe every result takes. Checked as it is typed
  and saved when it holds, as one change of the editor's history.

  `read/2` turns the line into the condition a pipe keeps (`MishkaAutomation.Workflow.Draft.Pipe`,
  whose guarded shape checks it as the engine will), or a sentence that says what is wrong. The
  operators are a Choose a path rule's (`MishkaAutomation.StepType.Condition.operators/0`), each
  written as a sign: `==`, `!=`, `>`, `>=`, `<`, `<=`, `contains`, `one of`, and `is empty`,
  `is not empty` after the path. A path starts
  with `input` (what the trigger brought), `steps`, or `trigger` (`trigger.start`, the key of the
  start the run began at, and `trigger.type`), and a step it names is one of the workflow's. `text/1` writes
  a condition back as its line. Under the line, `description/1` names each start `trigger.start`
  may hold (`starts` in the form's `defaults`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.{ConditionSetup, PipeRule, Typed}
  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaCmsBuilder.{DocumentSession, Graph}

  @operators [
    {"==", "eq"},
    {"!=", "neq"},
    {">=", "gte"},
    {"<=", "lte"},
    {">", "gt"},
    {"<", "lt"},
    {"contains", "contains"},
    {"one of", "one_of"}
  ]
  @line ~r/^\s*(?<path>[^\s=!<>]+)\s*(?<op>==|!=|>=|<=|<|>|contains\b|one of\b)\s*(?<value>.+?)\s*$/u
  @empty ~r/^\s*(?<path>[^\s]+)\s+is\s+(?<not>not\s+)?empty\s*$/u

  mishka_gervaz do
    form do
      identity do
        name :pipe_rule
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :rule, :text do
          ui do
            label fn -> dgettext("mishka_gervaz", "When") end
            placeholder fn -> ~s(steps.check.output.status == "ok") end

            description &PipeRule.description/1
          end
        end
      end

      hooks do
        on_validate &PipeRule.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:rule]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :rule, :string, public?: true
  end

  @doc """
  The DOM id of the When line of the pipe `id`'s Pipe tab, for a menu press that opens the
  Inspector with the focus there (`{:inspect, {:edge, id}, field}`).
  """
  @spec field_id(String.t()) :: String.t()
  def field_id(id), do: "pipe-rule-#{id}-form_rule"

  @doc """
  The words under the "When" line: how a condition is written, then what `trigger.start` holds
  for the starts the form's `defaults` name (`MishkaAutomation.Builder.ConditionSetup.starts_words/1`).
  """
  @spec description(map()) :: String.t()
  def description(state) do
    how =
      case state do
        %{defaults: %{loop?: true}} ->
          dgettext(
            "mishka_gervaz",
            "The run goes back while this holds. Empty: it always goes back, up to its rounds. Compare with ==, !=, >, >=, <, <=, contains, one of, or write is empty or is not empty."
          )

        _pipe ->
          dgettext(
            "mishka_gervaz",
            "Empty: every result takes this pipe. Compare with ==, !=, >, >=, <, <=, contains, one of, or write is empty or is not empty."
          )
      end

    Enum.join([how | List.wrap(ConditionSetup.starts_words(state))], " ")
  end

  @doc """
  Checks the typed line and, when it holds and differs from the pipe's, saves it on the pipe
  (`subject`) as one undo step; otherwise answers the sentence under the field. A condition makes
  the pipe a `condition` pipe and an empty line an `always` one
  (`MishkaAutomationWeb.Builder.Document.convert/5`), so its tone and badge follow what it means;
  a `loop` pipe stays a loop, the condition what sends the run round again (empty: always).
  """
  @spec changed(map(), map()) :: map() | {map(), map()}
  def changed(params, %{defaults: %{token: _token, subject: _id}} = state) do
    case Typed.writable(params, state) do
      {:ok, graph} -> ruled(params, graph, state)
      {:error, sentence} -> Typed.refused(params, sentence, state)
      :gone -> params
    end
  end

  def changed(params, _state), do: params

  @doc "What this form shows of the pipe `id`, whose mark says whether it changed elsewhere."
  @spec shown(map(), String.t()) :: map()
  def shown(document, id),
    do: (Document.pipe_of(document, id) || %{}) |> Map.take(["condition"])

  defp ruled(params, graph, %{defaults: %{subject: id} = defaults}) do
    text = get_in(params, ["form", "rule"]) || params["rule"] || ""

    with %Graph.Edge{} = edge <- Graph.get(graph, id),
         {:ok, condition} <- read(text, step_ids(graph)) do
      case save(graph, edge, condition, defaults) do
        {:error, message} when is_binary(message) -> {params, %{rule: [message]}}
        _saved -> params
      end
    else
      {:error, message} when is_binary(message) -> {params, %{rule: [message]}}
      _gone -> params
    end
  end

  defp step_ids(graph), do: Enum.map(graph.nodes, & &1.id)

  defp save(graph, edge, condition, %{token: token} = defaults) do
    kind = kept_kind((edge.data || %{})["kind"], condition)
    extra = %{actor: defaults[:actor], workflow_id: defaults[:workflow_id]}

    with false <- Shapes.to_data((edge.data || %{})["condition"]) == condition,
         {:ops, ops, _words} <-
           Document.convert(graph, edge.id, kind, %{"condition" => condition}, extra) do
      token
      |> DocumentSession.apply_ops(
        ops,
        gettext("Changed the pipe's condition"),
        Typed.opts(graph, defaults, Typed.field("condition"))
      )
      |> Document.kind_changed((edge.data || %{})["kind"] || "always", kind, extra)
    end
  end

  # A loop stays a loop, its condition what makes it go round again; any other pipe is a
  # condition with one and always without.
  defp kept_kind("loop", _condition), do: "loop"
  defp kept_kind(_kind, nil), do: "always"
  defp kept_kind(_kind, _condition), do: "condition"

  @doc """
  The condition a line stands for (`nil` for an empty line), checked against the steps of the
  workflow (`step_ids`), or a sentence that says what is wrong.
  """
  @spec read(String.t(), [String.t()]) :: {:ok, map() | nil} | {:error, String.t()}
  def read(text, step_ids) when is_binary(text) do
    with {:ok, condition} <- parse(String.trim(text)),
         :ok <- path(condition, step_ids) do
      shaped(condition)
    end
  end

  defp parse(""), do: {:ok, nil}

  defp parse(text) do
    cond do
      found = Regex.named_captures(@empty, text) ->
        {:ok, %{"value" => found["path"], "is" => emptiness(found["not"])}}

      found = Regex.named_captures(@line, text) ->
        {_sign, is} = List.keyfind(@operators, found["op"], 0)

        {:ok,
         %{"value" => found["path"], "is" => is, "compared_with" => unquoted(found["value"])}}

      true ->
        {:error,
         gettext(
           ~s(Write it as a path, a comparison and a value: steps.check.output.status == "ok", or input.title is empty.)
         )}
    end
  end

  defp emptiness(""), do: "empty"
  defp emptiness(_not), do: "not_empty"

  defp unquoted(~s(") <> rest) do
    case String.ends_with?(rest, ~s(")) do
      true -> rest |> String.slice(0..-2//1) |> String.replace(~s(\\"), ~s("))
      false -> ~s(") <> rest
    end
  end

  defp unquoted(value), do: value

  defp path(nil, _step_ids), do: :ok

  defp path(%{"value" => value}, step_ids) do
    case String.split(value, ".") do
      ["input" | _rest] ->
        :ok

      ["trigger", part] when part in ["start", "type"] ->
        :ok

      ["run", "number"] ->
        :ok

      ["steps", id | _rest] ->
        case id in step_ids do
          true -> :ok
          false -> {:error, gettext("There is no step \"{$id}\" in this workflow.", id: id)}
        end

      _other ->
        {:error,
         gettext(
           "A rule reads {$path}; a path starts with input, which holds what the trigger brought, steps, trigger (trigger.start, trigger.type), or run.number.",
           path: value
         )}
    end
  end

  defp shaped(nil), do: {:ok, nil}

  defp shaped(condition) do
    case Draft.Pipe.builder(%{"from" => "a", "to" => "b", "condition" => condition}) do
      {:ok, _pipe} ->
        {:ok, condition}

      {:error, errors} ->
        message =
          errors |> List.wrap() |> DraftChange.listed() |> Enum.map_join(" ", & &1["message"])

        {:error, message}
    end
  end

  @doc ~s(The line of a pipe's condition: `steps.check.output.status == "ok"`; empty for none.)
  @spec text(map() | nil) :: String.t()
  def text(%{"value" => value, "is" => "empty"}), do: value <> " is empty"
  def text(%{"value" => value, "is" => "not_empty"}), do: value <> " is not empty"

  def text(%{"value" => value, "is" => is} = condition) do
    {sign, _is} = List.keyfind(@operators, is, 1, {is, is})
    ~s(#{value} #{sign} "#{String.replace(condition["compared_with"] || "", ~s("), ~s(\\"))}")
  end

  def text(_none), do: ""
end
