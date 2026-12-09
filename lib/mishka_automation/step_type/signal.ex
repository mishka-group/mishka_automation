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
  Paths read as a condition's rules do (`MishkaAutomation.StepType.Condition.read/2`).

  Its output says which triggers heard it (`heard`, each with its trigger, title and workflow),
  how many (`count`) and how deep in a chain of signals it was (`depth`). It starts something on
  the site, so its effect is `:undoable`: a sandbox run writes the signal down and sends nothing.

  A run that a signal started keeps how many signals led to it (`MishkaAutomation.Run`'s
  `signal_depth`). A step sends one more than its run's, and a depth over the site's
  `runs.signal_depth` (`MishkaAutomation.Settings.Defaults`, 5 when not set) is refused with a
  sentence, so two workflows that signal each other stop.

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
    outcomes: ["sent"],
    settings: MishkaAutomation.StepType.Signal.Settings

  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.StepType.Condition

  @sent [:mishka_cms, :automation_signal, :sent]
  @too_deep [:mishka_cms, :automation_signal, :too_deep]
  @placeholder ~r/\{\{\s*([A-Za-z0-9_.\-]+)\s*\}\}/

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
    %{"signal" => settings.name, "data" => filled(settings.data, context[:data] || %{})}
  end

  @impl MishkaAutomation.StepType
  def sandbox_warnings(%{name: name}, _context) do
    [
      gettext(
        ~s(The workflows that listen for "%{name}" do not start in the sandbox. Try each of them on its own.),
        name: name
      )
    ]
  end

  def sandbox_warnings(_settings, _context), do: []

  @impl Jido.Action
  def run(%{settings: settings, input: data}, context) do
    with {:ok, run} <- run_of(context[:run_id]),
         depth = run.signal_depth + 1,
         :ok <- deep_enough(run, settings.name, depth) do
      payload = filled(settings.data, data)

      heard =
        MishkaAutomation.Resources.Actions.SignalTriggers.heard(
          run.site_id,
          settings.name,
          payload,
          depth: depth,
          event_id: context[:key]
        )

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
           "heard" => Enum.map(heard, &heard/1)
         }
       }}
    end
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
         gettext(
           "The signal %{name} was not sent: it would be signal %{depth} in a chain of workflows, and the site stops at %{limit}.",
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

  @doc """
  `data` with each `{{path}}` filled from the run's `given` data: a value that is only a
  placeholder takes the value as it is, one inside a text is written in, and a path the run does
  not have is empty.
  """
  @spec filled(map() | nil, map()) :: map()
  def filled(nil, _given), do: %{}

  def filled(data, given) when is_map(data),
    do: Map.new(data, fn {name, value} -> {to_string(name), fill(value, given)} end)

  defp fill(value, given) when is_binary(value) do
    case Regex.run(@placeholder, value) do
      [^value, path] ->
        Condition.read(given, path)

      _text ->
        Regex.replace(@placeholder, value, fn _whole, path ->
          text(Condition.read(given, path))
        end)
    end
  end

  defp fill(value, _given), do: value

  defp text(nil), do: ""
  defp text(value) when is_binary(value), do: value

  defp text(value) when is_number(value) or is_boolean(value) or is_atom(value),
    do: to_string(value)

  defp text(value), do: JSON.encode!(value)
end
