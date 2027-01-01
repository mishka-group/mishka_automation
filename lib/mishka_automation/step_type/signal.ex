# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.Signal do
  @moduledoc """
  Sends a named signal on the run's site (`MishkaAutomation.signal/4`): every workflow with a
  trigger "A signal" on that name starts, with the step's `data` as its input. One workflow
  hands its work on to another this way.

  `data` holds names and values. A value that is only `{{path}}` takes the value of the run at
  that path as it is (`{{steps.check.output.status}}` is a number), and `{{path}}` inside a longer
  text is written in (`"Site {{input.address}} is down"`); a path the run does not have is empty.
  Paths read as a condition's rules do (`MishkaAutomation.StepType.Helpers.filled/2`).

  Its output says which triggers heard it (`heard`, each with its trigger, title and workflow),
  how many (`count`) and how deep in a chain of signals it was (`depth`). It starts something on
  the site, so its effect is `:undoable`: a sandbox run writes the signal down and sends nothing.

  The step itself queues nothing (`repeat: :ours`): it reads which triggers listen and answers one
  effect (`MishkaAutomation.Effect`), which the engine writes once with the step's settle and
  delivers once (`deliver/2`): each trigger's `:hear` job, with the step's key as the event id, and
  `once`, so a step run again after a crash or a retry starts no workflow twice, whatever the
  trigger's own `dedupe`.

  A run keeps its place in a chain of workflows that start each other (`MishkaAutomation.Run`'s
  `signal_depth`), counted by signals and by CMS events a run caused alike
  (`MishkaAutomation.Engine.Origin`). A step sends one more than its run's, and a depth over the
  site's `runs.signal_depth` (`MishkaAutomation.Settings.Defaults`, 5 when not set) is refused
  with a sentence, so two workflows that signal each other stop; an event hop of the same chain
  stops at `runs.event_depth`.

  ## Telemetry

  `[:mishka_cms, :automation_signal, :sent]` with `%{count: n}` and `:site_id`, `:run_id`,
  `:name`, `:depth`; `[:mishka_cms, :automation_signal, :too_deep]` with `:site_id`, `:run_id`,
  `:name`, `:depth` and `:limit` when the loop guard refused it.
  """

  use MishkaAutomation.StepType,
    key: "signal",
    label: "Send a signal",
    summary: "Sends a named signal, so the workflows that listen for it start.",
    kind: :auto,
    effect: :undoable,
    repeat: :ours,
    outcomes: ["sent"],
    settings: MishkaAutomation.StepType.Signal.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.Words
  alias MishkaAutomation.Resources.Actions.SignalTriggers
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepType.Helpers

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "event, emit, trigger, publish"

  @sent [:mishka_cms, :automation_signal, :sent]
  @too_deep [:mishka_cms, :automation_signal, :too_deep]

  defmodule Settings do
    @moduledoc """
    The signal's name, as a trigger "A signal" listens for it (`order.paid`), and the data its
    workflows start with.
    """
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :name, String.t(),
        enforce: true,
        derives:
          "sanitize(trim, downcase) validate(string, max_len=120, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$)"

      dynamic_field :data, doc: "Names and values; {{path}} takes a value of the run."
    end
  end

  defmodule Output do
    @moduledoc "What a signal step hands on: who heard it."
    use GuardedStruct

    guardedstruct do
      field :name, String.t(), derives: "validate(string)", doc: "The signal it sent."
      field :count, integer(), derives: "validate(integer)", doc: "How many triggers heard it."

      field :heard, list(),
        derives: "validate(list)",
        doc: "Each trigger that heard it: trigger_id, title, workflow_id."

      field :depth, integer(),
        derives: "validate(integer)",
        doc: "Its place in a chain of signals."
    end
  end

  @impl MishkaAutomation.StepType
  @doc "Who heard the signal."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels, do: %{name: gettext("Signal name"), data: gettext("Data it sends")}

  @impl MishkaAutomation.StepType
  @doc "What a sandbox run writes down: the signal's name and its data, filled from the run."
  @spec preview(struct(), map()) :: map()
  def preview(settings, context) do
    %{"signal" => settings.name, "data" => Helpers.filled(settings.data, context[:data] || %{})}
  end

  @impl MishkaAutomation.StepType
  def sandbox_warnings(%{name: name}, _context) do
    [
      plain(
        "default",
        gettext_noop(
          "The workflows that listen for \"{$name}\" do not start in the sandbox. Try each of them on its own."
        ),
        name: name
      )
    ]
  end

  def sandbox_warnings(_settings, _context), do: []

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with {:ok, run} <- run_of(context[:run_id]),
         depth = run.signal_depth + 1,
         :ok <- deep_enough(run, settings.name, depth) do
      payload = Helpers.filled(settings.data, data)

      heard =
        SignalTriggers.listening(run.site_id, settings.name, payload, event_id: context[:key])

      :telemetry.execute(@sent, %{count: length(heard)}, %{
        site_id: run.site_id,
        run_id: run.id,
        name: settings.name,
        depth: depth
      })

      {:ok,
       %{
         outcome: "sent",
         output: %{
           "name" => settings.name,
           "count" => length(heard),
           "depth" => depth,
           "heard" => Enum.map(heard, &heard/1),
           "made" => [
             MishkaAutomation.StepType.Made.line(
               plain("default", gettext_noop("The signal {$name} was sent"), name: settings.name),
               plain(
                 "default",
                 gettext_noop(
                   ".input {$count :number}\n.match $count\none {{{$count} workflow heard it}}\n* {{{$count} workflows heard it}}"
                 ),
                 count: length(heard)
               )
             )
           ]
         },
         effects:
           effects(heard, payload, depth, context[:origin] |> Origin.from() |> Origin.touched())
       }}
    end
  end

  defp effects([], _payload, _depth, _touched), do: []

  defp effects(heard, payload, depth, touched),
    do: [
      %{
        payload: %{
          "trigger_ids" => Enum.map(heard, & &1.id),
          "data" => payload,
          "depth" => depth,
          "touched" => touched
        }
      }
    ]

  @impl MishkaAutomation.StepType
  @doc """
  Delivers the signal a step answered (`MishkaAutomation.Effect`): queues the `:hear` job of each
  trigger that heard it and still listens, with the step's key as the event id and `once`.
  """
  @spec deliver(map(), map()) :: :ok
  def deliver(%{"trigger_ids" => ids} = payload, %{site_id: site_id, key: key}) do
    _queued =
      SignalTriggers.hear(site_id, ids, %{
        event_id: key,
        payload: payload["data"] || %{},
        depth: payload["depth"],
        touched: Words.from(payload["touched"]),
        once: true
      })

    :ok
  end

  defp run_of(id) when is_binary(id) do
    case Ash.get(MishkaAutomation.Run, id, action: :read_any, authorize?: false) do
      {:ok, run} -> {:ok, run}
      {:error, _gone} -> {:error, gettext("The run of this step is gone.")}
    end
  end

  defp run_of(_id), do: {:error, gettext("A signal is sent only from a run.")}

  defp deep_enough(run, name, depth) do
    limit = Defaults.get(run.site_id).runs.signal_depth

    case depth > limit do
      false ->
        :ok

      true ->
        :telemetry.execute(@too_deep, %{}, %{
          site_id: run.site_id,
          run_id: run.id,
          name: name,
          depth: depth,
          limit: limit
        })

        {:error,
         plain(
           "default",
           gettext_noop(
             "The signal {$name} was not sent: it would be signal {$depth} in a chain of workflows, and the site stops at {$limit}."
           ),
           name: name,
           depth: depth,
           limit: limit
         )}
    end
  end

  defp heard(trigger),
    do: %{
      "trigger_id" => trigger.id,
      "title" => trigger.title,
      "workflow_id" => trigger.workflow_id
    }
end
