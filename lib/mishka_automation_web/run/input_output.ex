# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.InputOutput do
  @moduledoc """
  The Input and output tab of a step's record: what the attempt received and what it handed on, each
  as names and values a person reads (`MishkaAutomation.Tools.Handed`), with the whole as JSON
  behind "Show as JSON".

  What it received has a heading for each place it came from: what the run started with, the step
  before it, the answer it waited for and its settings, named as its Setup names them. What is empty is
  left out, inside a value too; the JSON holds it all. A person
  goes by their name (`named` of the record, `people/1`), and a value under a name that reads like a
  secret is hidden.

  Test ids: `run-io`, `run-io-input` and `run-io-output`, in each `run-io-row`, `<id>-all` ("show
  all") and `<id>-json`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.NamedIds
  alias MishkaAutomation.{Plugins, StepType}
  alias MishkaAutomation.Tools.Handed
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.Parts
  alias Phoenix.LiveView.JS

  @cut 1200
  @whole 200_000
  @people ~w(answered_by answered_by_id by by_id started_by started_by_id user_id owner_id actor_id to to_id)

  attr(:part, :any, default: nil)
  attr(:record, :map, required: true)
  attr(:context, :map, default: %{})

  @doc "The tab: two boxes beside each other, under each other on a phone."
  def tab(assigns) do
    %{step: %{step_run: step_run}} = record = assigns.record
    type = get_in(record.definition || %{}, ["type"])
    most = if Map.get(record, :all, false), do: @whole, else: @cut

    assigns =
      assign(assigns,
        input: step_run && step_run.input,
        output: if(step_run && step_run.state != :failed, do: step_run.output),
        received: step_run |> received(type) |> read(most, record.named),
        handed: step_run |> handed(type) |> read(most, record.named),
        nothing: nothing(step_run)
      )

    ~H"""
    <div class="grid gap-3 md:grid-cols-2" data-testid="run-io">
      <.box
        title={gettext("What it received")}
        testid="run-io-input"
        read={@received}
        json={Parts.json(@input)}
        nothing={gettext("It has not received anything yet.")}
      />
      <.box
        title={gettext("What it handed on")}
        testid="run-io-output"
        read={@handed}
        json={Parts.json(@output)}
        nothing={@nothing}
      />
    </div>
    """
  end

  defp nothing(%{state: :failed}),
    do: gettext("Nothing. The step failed before it could hand anything on.")

  defp nothing(_step_run), do: gettext("Nothing yet.")

  attr(:title, :string, required: true)
  attr(:testid, :string, required: true)
  attr(:read, :map, required: true)
  attr(:json, :string, default: nil)
  attr(:nothing, :string, required: true)

  defp box(assigns) do
    ~H"""
    <div class="min-w-0" data-testid={@testid}>
      <h4 class="m-0 mb-1.5 text-[10.5px] font-bold text-[#6f6d68]">{@title}</h4>
      <div class="flex flex-col gap-3 rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3">
        <p :if={is_nil(@json)} class="m-0 text-[12.5px] font-medium text-[#6f6d68]">{@nothing}</p>
        <section :for={{from, rows} <- @read.parts} class="min-w-0">
          <h5 :if={from} class="m-0 mb-1 text-[11.5px] font-bold text-[#4f4bcc]">{from}</h5>
          <dl class="m-0 flex flex-col gap-2">
            <div :for={row <- rows} class="min-w-0" data-testid="run-io-row">
              <dt class="text-[11px] font-bold text-[#6f6d68]">{row.name}</dt>
              <dd
                class="m-0 max-h-[320px] overflow-auto whitespace-pre-line text-[12.5px] font-medium leading-[1.55] text-[#17161a] [overflow-wrap:anywhere]"
                phx-no-format
              >{row.value}</dd>
            </div>
          </dl>
        </section>
        <button
          :if={@read.cut?}
          type="button"
          phx-click="show_all"
          class="cursor-pointer self-start border-0 bg-transparent p-0 text-[11.5px] font-bold text-[#4f4bcc]"
          data-testid={@testid <> "-all"}
        >
          {gettext("show all")}
        </button>
        <details
          :if={@json}
          id={@testid <> "-json"}
          phx-mounted={JS.ignore_attributes(["open"])}
          data-testid={@testid <> "-json"}
        >
          <summary class="cursor-pointer text-[11.5px] font-bold text-[#4f4bcc]">
            {gettext("Show as JSON")}
          </summary>
          <pre class={[
            Components.dark_block_class(),
            "m-0 mt-1.5 max-h-[420px] overflow-auto whitespace-pre-wrap break-words rounded-xl p-3 text-[11.5px] leading-[1.55] text-[#e9e7f5]",
            Components.mono_font()
          ]}>{@json}</pre>
        </details>
      </div>
    </div>
    """
  end

  # Where each value of what a step received comes from, as the engine records it.
  defp received(%{input: %{} = input}, type) do
    from = [
      {"input", gettext("What the run started with")},
      {"previous", gettext("From the step before it")},
      {"resume", gettext("What it waited for")},
      {"settings", gettext("Its settings")}
    ]

    known = for {key, title} <- from, value = input[key], do: {title, key, value}
    rest = Map.drop(input, Enum.map(from, &elem(&1, 0)))

    for {title, key, value} <- known ++ [{nil, nil, rest}],
        do: {title, value |> held() |> pairs() |> labelled(key, type)}
  end

  defp received(_no_input, _type), do: []

  # `value` without what is empty in it, at any depth.
  defp held(%_struct{} = value), do: value

  defp held(%{} = value),
    do:
      value
      |> Enum.map(fn {name, inner} -> {name, held(inner)} end)
      |> StepType.filled()
      |> Map.new()

  defp held([_one | _more] = value) do
    value |> Enum.map(&held/1) |> Enum.reject(&(&1 in [nil, "", [], %{}]))
  end

  defp held(value), do: value

  defp handed(%{state: :failed}, _type), do: []

  defp handed(%{output: %{} = output}, type) do
    shown =
      case type && Plugins.fetch(:step_types, type) do
        {:ok, module} -> StepType.card_values(module, output)
        _no_type -> []
      end

    [{nil, if(shown == [], do: pairs(output), else: shown)}]
  end

  defp handed(%{output: output}, _type) when output not in [nil, "", []],
    do: [{nil, pairs(output)}]

  defp handed(_nothing, _type), do: []

  defp pairs(%{} = values), do: values |> Handed.ordered() |> StepType.filled()
  defp pairs(value), do: StepType.filled([{gettext("Value"), value}])

  defp labelled(pairs, "settings", type) when is_binary(type) do
    with {:ok, module} <- Plugins.fetch(:step_types, type),
         true <- function_exported?(module, :labels, 0) do
      labels = Map.new(module.labels(), fn {name, label} -> {to_string(name), label} end)
      Enum.map(pairs, fn {name, value} -> {labels[to_string(name)] || name, value} end)
    else
      _no_labels -> pairs
    end
  end

  defp labelled(pairs, _from, _type), do: pairs

  # The parts as rows of text, `most` letters of the whole at most, and whether some were cut.
  defp read(parts, most, named) do
    {parts, left} =
      for({title, [_one | _more] = pairs} <- parts, do: {title, pairs})
      |> Enum.map_reduce(most, fn {title, pairs}, left ->
        rows = pairs |> Handed.listed("", @whole) |> Map.fetch!("rows")
        {rows, left} = Enum.map_reduce(rows, left, &row(&1, &2, named))
        {{title, Enum.reject(rows, &is_nil/1)}, left}
      end)

    %{parts: Enum.reject(parts, &match?({_title, []}, &1)), cut?: left < 0}
  end

  defp row(_row, left, _named) when left <= 0, do: {nil, -1}

  defp row(%{"name" => name, "value" => value}, left, named) do
    value = said(value, named)
    long? = String.length(value) > left
    shown = if long?, do: String.slice(value, 0, left) <> "…", else: value
    {%{name: name, value: shown}, left - String.length(value)}
  end

  defp said(value, named) do
    Enum.reduce(named, value, fn {id, %{name: name}}, value ->
      value |> String.replace("user:" <> id, name) |> String.replace(id, name)
    end)
  end

  @doc """
  The ids of the people that what `step_run` received and handed on names: who answered, who is
  asked or told, who started it.
  """
  @spec people(map() | nil) :: [String.t()]
  def people(%{input: input, output: output}),
    do: [input, output] |> Enum.flat_map(&found(&1, false)) |> Enum.uniq() |> Enum.sort()

  def people(_no_step_run), do: []

  defp found(%{} = values, _person?),
    do: Enum.flat_map(values, fn {name, value} -> found(value, to_string(name) in @people) end)

  defp found(values, person?) when is_list(values), do: Enum.flat_map(values, &found(&1, person?))
  defp found("user:" <> _id = value, _person?), do: value |> NamedIds.id() |> List.wrap()
  defp found(value, true) when is_binary(value), do: value |> NamedIds.id() |> List.wrap()
  defp found(_value, _person?), do: []
end
