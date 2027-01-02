# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Wish do
  @moduledoc """
  One wish said to the real assistant in a try, and what its answer left: what the suites "Builder assistant"
  (`MishkaAutomation.AI.Evals.Builder`) and "Page assistant" (`MishkaAutomation.AI.Evals.PageEditor`) share.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Evals.{Subject, Trial}
  alias MishkaAutomation.Resources.Actions.EndAnswer
  alias MishkaAutomation.Usage

  # A message ends after three minutes by itself; a try leaves room to read it.
  @waits 200

  @doc "The model that answers wishes on `site_id`, or why none does."
  @spec model(String.t()) :: {:ok, String.t() | nil} | {:error, String.t()}
  def model(site_id) do
    with {:error, _why, sentence} <- Assistant.standing(site_id), do: {:error, sentence}
  end

  @doc "What the assistant is told and may do on `site_id`, in the editor of `kind`."
  @spec asked(String.t(), String.t()) :: map()
  def asked(site_id, kind),
    do: Assistant.settings(%{subject: %{kind: kind, site_id: site_id}, job: Assistant.job()})

  @doc "What the hidden record of a try of the suite called `name` is called."
  @spec name(String.t()) :: String.t()
  def name(name),
    do: said(gettext_noop("Trials of {$name}"), name: name) |> String.slice(0, 100)

  @doc """
  Says `text` about `document` as `reader` and waits for the answer. Its data holds `state`, `text`, `changed`
  and `open`, and what `left` reads in the document for the answer.
  """
  @spec tried(Assistant.document(), String.t(), map(), (AssistantMessage.t() -> map())) ::
          {:ok, Subject.outcome()}
          | {:no_result, String.t(), map()}
          | {:stop, String.t()}
  def tried(document, text, reader, left) do
    case Assistant.ask(document, text, reader) do
      {:ok, %{run_id: nil, note: note}} -> {:stop, note}
      {:ok, message} -> message |> ended() |> read(left)
      {:error, sentence} when is_binary(sentence) -> {:stop, sentence}
      {:error, :not_available} -> {:stop, Assistant.missing(reader.site_id)}
    end
  end

  defp ended(%{run_id: run_id, site_id: site_id} = message) do
    _run = Trial.follow(run_id, message.document_id, site_id, @waits)

    # What landed was written on the answer while it worked.
    case AssistantMessage.of_run(run_id, site_id) do
      %{state: :working} = working -> EndAnswer.settle(working)
      ended -> ended
    end
  end

  defp read(%{state: :working} = message, _left),
    do:
      {:no_result,
       said(gettext_noop("It took longer than its {$seconds} seconds."), seconds: @waits),
       message |> spent() |> Map.put(:open, true)}

  # A budget, a request turned down or a provider in trouble: nothing about the assistant's work.
  defp read(%{state: :failed, note: note} = message, _left),
    do: {:no_result, note, spent(message)}

  defp read(message, left) do
    data = %{
      "state" => to_string(message.state),
      "text" => message.text,
      "changed" => length(message.changed),
      "open" => Enum.count(message.to_do, &EndAnswer.missing?/1)
    }

    {:ok, Map.put(spent(message), :data, Map.merge(data, left.(message)))}
  end

  defp spent(%{run_id: run_id, site_id: site_id}),
    do:
      Usage
      |> Ash.Query.filter(run_id == ^run_id)
      |> Ash.Query.select([:key, :cost, :cost_from])
      |> Ash.read!(tenant: site_id, authorize?: false)
      |> Trial.spent()

  @doc """
  Whether `undo`, called once for each undo step of the answer, gave back what was there, as `as_before?`
  tells; nil when the answer has no step.
  """
  @spec undone(AssistantMessage.t(), (-> :ok | {:error, term()}), (-> boolean())) ::
          boolean() | nil
  def undone(%{step_ids: []}, _undo, _as_before?), do: nil

  def undone(%{step_ids: steps}, undo, as_before?),
    do: Enum.all?(steps, fn _step -> undo.() == :ok end) and as_before?.()

  @doc "The `input` of an example with its wish and `others`, or that it says none."
  @spec input(map(), [String.t()]) :: {:ok, map()} | {:error, String.t()}
  def input(%{"text" => text} = input, others) when is_binary(text) do
    case String.trim(text) do
      "" -> {:error, gettext("Write what you want first.")}
      _wish -> {:ok, Map.take(input, ["text" | others])}
    end
  end

  def input(_input, _others), do: {:error, gettext("Write what you want first.")}

  # Kept as data, so formatted with no bidi marks (`MishkaCmsCore.Localized.plain/3`).
  defp said(sentence, bindings), do: plain("default", sentence, bindings)
end
