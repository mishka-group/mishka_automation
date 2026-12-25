# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.OwnAgent do
  @moduledoc """
  A one-call AI step done by a coding agent, a person's own or one on the server, instead of a model
  of the site (#40): what the model would have been sent is a coding task
  (`MishkaAutomation.Coding.Step.Job`), and what the agent hands in is the answer, which the step then
  reads and checks as a model's.

    * A step that asks for typed values gives their JSON schema among the task's values. An answer the
      step refuses is asked for once more, as from a model, in a task of its own.
    * No machine took it in time, or the one it names takes no work of it any more
      (`MishkaAutomation.Coding.Machines.Named`): the model of the step's job answers when the step's author
      (`MishkaAutomation.AI.StepType.OwnAgentFields`) and the machine it waited for
      (`MishkaAutomation.Coding.Machines.Open.model?/1`) both allow it, and its answer says why, else the
      step fails with the same words.
    * The site pays nothing for it. Its usage row counts the step for the owner of the machine.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Call.Answer
  alias MishkaAutomation.Coding.Machines.{Named, Open}
  alias MishkaAutomation.Coding.Step.Job
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Plugins

  @provider "own_agent"
  @usage %{
    tokens_in: 0,
    tokens_out: 0,
    cache_read: 0,
    cache_write: 0,
    reasoning: 0,
    cost: 0.0,
    cost_from: :provider
  }

  @doc """
  What an own agent answers a `request` (`MishkaAutomation.AI.Step.request/5`) that names one, after
  the step's answers `before` it: `{:outside, wait}` while it works, `{:model, instead_of}` when the model of
  the step is to answer instead, for whom and why as `fell_back` of its answer; nil when it did already.
  """
  @spec ask(map(), [Answer.t()]) ::
          {:ok, Answer.t()} | {:outside, map()} | {:model, map() | nil} | {:error, map()}
  def ask(%{own_agent: %{context: context} = own} = request, before) do
    case List.last(before) do
      # The model took over in this round, so it answers again too.
      %Answer{provider: provider} when provider != @provider -> {:model, nil}
      _own_or_none -> asked(request, before, own, context)
    end
  end

  @doc "What a card says of an answer an own agent gave: who, and that it cost the site nothing. nil for a model's."
  @spec proof(Answer.t()) :: [map()] | nil
  def proof(%Answer{provider: @provider, model: agent}),
    do: [
      %{"text" => gettext("Coding agent"), "value" => agent, "tone" => "ok"},
      %{"text" => gettext("Cost on the site key"), "value" => gettext("None"), "tone" => "ok"}
    ]

  def proof(_model), do: nil

  defp asked(request, before, own, context) do
    part = if before != [], do: length(before) + 1

    with {:ok, schema} <- schema(request[:schema]),
         {:ok, work} <- request |> work(schema, own) |> fits(),
         {:ok, task} <- Job.open(work, context, trusted: own.trusted, part: part) do
      case Job.stand(task, own.hours) do
        {:waits, wait} -> {:outside, wait}
        {:over, task, "late"} -> late(task, own.if_off)
        {:over, task, outcome} -> task |> Job.given() |> over(outcome, schema)
      end
    else
      {:gone, why} -> model(own.if_off == "api", nil, why)
      refused -> refused
    end
  end

  # The model may only when the step's author and the machine it waited for both allow it.
  defp late(task, if_off) do
    given = Job.given(task)
    model(if_off == "api" and Open.model?(task), given["machine"], given["why"])
  end

  defp model(false, _machine, why), do: {:error, final(why)}

  defp model(true, machine, why),
    do:
      {:model,
       %{
         from: machine || gettext("Coding agent"),
         why: :no_machine,
         said: gettext("The API model answered: {$why}", why: why)
       }}

  defp over(given, "ok", schema), do: answered(given, schema)
  defp over(given, _outcome, _schema), do: {:error, final(given["why"])}

  defp schema(nil), do: {:ok, nil}

  defp schema(schema) do
    with {:error, sentence} <- Call.json_schema(schema), do: {:error, final(sentence)}
  end

  @most 50_000

  defp work(%{messages: messages} = request, schema, own) do
    asked = Enum.map_join(messages, "\n\n", & &1.content)

    body =
      [
        request.system,
        asked,
        schema && gettext("Hand in output as the JSON schema in input says.")
      ]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join("\n\n")
      |> Lines.received_text()

    %{
      title: Job.title(asked),
      body: body,
      input: if(schema, do: %{"output_schema" => schema}, else: %{}),
      agent: own.agent,
      runs_on: own.runs_on
    }
    |> Map.merge(Named.work(own.machine))
  end

  defp fits(%{body: body} = work) do
    case String.length(body) do
      most when most <= @most ->
        {:ok, work}

      _more ->
        {:error,
         final(
           gettext(
             "What this step asks is too long for an agent: {$most :number} letters at most.",
             most: @most
           )
         )}
    end
  end

  defp answered(given, schema) do
    {:ok,
     %Answer{
       text: given["answer"],
       object: schema && given["output"],
       stop: :stop,
       usage: @usage,
       model: label(given["agent"]),
       provider: @provider,
       at: DateTime.utc_now()
     }}
  end

  defp label(key) do
    case Plugins.fetch(:coding_agents, key) do
      {:ok, agent} -> agent.info().label
      :error -> key
    end
  end

  defp final(sentence), do: %{message: sentence, retryable: false}
end
