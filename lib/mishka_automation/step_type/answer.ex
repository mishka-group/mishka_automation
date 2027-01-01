# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Answer do
  @moduledoc """
  Answers whoever started the run (#146): a webhook's caller, an extension through
  `MishkaAutomation.API`, an agent through the hub's `runs.answer`. The first Answer step a run
  finishes is its answer (`MishkaAutomation.Run.Answer`, `MishkaAutomation.Memory.Run`), given as soon as the step is done; the
  steps after it go on, and another Answer step changes nothing that was told.

  A run that answers a CMS event (`MishkaAutomation.Triggers.Answer`) says `allow`, and for a no the
  `reason` the person reads, or the value the event asks for.

  Its `values` are the names and values the caller gets, where `{{path}}` takes a value of the run.
  Nothing else of the run is ever told: not its input, not a step's output, not why it failed. A
  value under a name that reads like a secret is `[hidden]` before it is filled in, so it stays
  hidden under any name it is given (`MishkaAutomation.Engine.Lines.received/1`).

  It changes nothing outside the run (`effect: :none`), runs in a memory workflow too, and a sandbox
  run answers as a real one.
  """

  use MishkaAutomation.StepType,
    key: "flow.answer",
    label: "Answer the caller",
    summary: "Hands what you pick back to whoever started the run, then goes on.",
    kind: :auto,
    effect: :none,
    repeat: :harmless,
    memory: true,
    outcomes: ["ok"],
    settings: MishkaAutomation.StepType.Answer.Settings

  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.StepType.Helpers

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "respond, return, webhook response, reply"

  defmodule Settings do
    @moduledoc "The names and values the caller is answered with."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      dynamic_field :values,
        enforce: true,
        doc: "Names and values the caller gets; {{path}} takes a value of the run."
    end
  end

  defmodule Output do
    @moduledoc "What an Answer step hands on: what the caller was answered."
    use GuardedStruct

    guardedstruct do
      field :answer, map(), derives: "validate(map)", doc: "What the caller gets."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "What the caller was answered."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{values: gettext("What the caller gets")}

  @impl MishkaAutomation.StepType
  @doc "What its Setup says under its fields."
  def setup_note,
    do:
      gettext(
        "Only these values leave the run. A secret among them is hidden, and what the run read or did is never told. For a start on something that waits for a yes or no, hand out allow (yes or no) and reason, the sentence the person reads."
      )

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, _context) do
    answer = settings.values |> Helpers.filled(Lines.received(data)) |> Shapes.to_data() |> said()
    {:ok, %{outcome: "ok", output: %{"answer" => answer}}}
  end

  # A secret typed in the step itself, or written inside a text, is hidden too.
  defp said(answer), do: answer |> Lines.received() |> texts()

  defp texts(data) when is_map(data) and not is_struct(data),
    do: Map.new(data, fn {name, value} -> {name, texts(value)} end)

  defp texts(data) when is_list(data), do: Enum.map(data, &texts/1)
  defp texts(text) when is_binary(text), do: Lines.received_text(text)
  defp texts(data), do: data
end
