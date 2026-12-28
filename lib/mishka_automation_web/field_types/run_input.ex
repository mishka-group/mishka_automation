# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.RunInput do
  @moduledoc """
  The Input of the "Run now" form (`MishkaAutomation.Resources.Fragments.RunAdmin`), drawn as the
  design draws it: one row per name of the workflow's input, the name in a box on the left and its
  value on the right, both in the mono type. A name with a `label` says it in words before it, and one
  that may stay empty says so (`t:MishkaAutomation.Schema.input_row/0`).

  It is gervaz's `:key_map` in another look: the names come from the field's `options` (one key
  per name, read with the form state), and a blank value is left out of the run's input. "Add a
  value" (#56) shows one more row where the person types a name and its value, up to
  five more; it is `Phoenix.LiveView.JS` only (each press shows the next hidden row and the next
  button), so nothing goes to the server until the form is sent. An added row is
  `phx-update="ignore"`: the server draws it empty, so a change sent while the person types would
  wipe the box they are not in. An error on one name, as
  `MishkaAutomation.Resources.Changes.StartRun` adds it, is drawn under that name's row
  (`key_errors?/0`). A long text is typed in a box of a few lines, so a pasted page keeps its lines.

  `rows/1`, `file?/1` and `files/2` are what the two forms that ask for a run's input share: the rows
  of the Input, and the "Or a file" picker of a name that takes a file of the media library.
  """

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.RunStart
  alias MishkaGervaz.Form.Types.Field.KeyMap
  alias Phoenix.LiveView.JS

  @extra 5

  @impl true
  def render(assigns, config) do
    held = assigns.value
    asked = Map.new(asked(assigns.state), &{&1.name, &1})
    key_errors = assigns[:key_errors] || %{}

    rows =
      config
      |> KeyMap.keys(assigns.state)
      |> Enum.with_index()
      |> Enum.map(fn {key, index} ->
        name = to_string(key.name)

        %{
          name: name,
          label: asked[name][:label],
          optional?: asked[name][:optional?] == true,
          id: row_id(assigns.id, name, index),
          value: held_value(held, name),
          placeholder: key.placeholder,
          lines?: key.type == :textarea or object?(held_value(held, name)),
          fields: fields(held_value(held, name)),
          errors: Map.get(key_errors, name, [])
        }
      end)

    assigns = assign(assigns, rows: rows, extra: 0..(@extra - 1))

    ~H"""
    <div
      role="group"
      aria-labelledby={assigns[:label_id]}
      data-role="automation-run-input"
      class="flex flex-col gap-[7px]"
    >
      <div :for={row <- @rows} data-key={row.name} class="flex flex-col">
        <div class="flex gap-[7px]">
          <label
            for={row.id}
            title={row.name}
            class="flex h-[38px] min-w-0 flex-1 items-center gap-1.5 overflow-hidden rounded-[10px] border border-[#e2e0d9] bg-white px-[11px] font-mono text-xs text-[#17161a]"
          >
            <span :if={row.label} class="truncate font-sans font-semibold" data-role="label">
              {row.label}
            </span>
            <span class={["truncate", row.label && "text-[#6f6d68] max-[640px]:hidden"]}>
              {row.name}
            </span>
            <span
              :if={row.optional?}
              class="ms-auto flex-none font-sans text-[10.5px] text-[#6f6d68]"
              data-role="optional"
            >
              {gettext("optional")}
            </span>
          </label>
          <textarea
            :if={row.lines?}
            id={row.id}
            name={"#{@name}[#{row.name}]"}
            rows="6"
            placeholder={row.placeholder}
            disabled={@disabled}
            phx-debounce={@phx_debounce}
            class={[
              row.fields != [] && "hidden",
              "min-w-0 flex-[2] resize-y rounded-[10px] border border-[#e2e0d9] bg-white px-[11px] py-2 font-mono text-xs leading-relaxed text-[#17161a] outline-none transition-shadow placeholder:text-[#a8a5a0] focus:border-[#c3c1f0] focus:shadow-[0_0_0_3px_rgba(91,87,214,0.1)]"
            ]}
          >{Phoenix.HTML.Form.normalize_value("textarea", row.value)}</textarea>
          <input
            :if={!row.lines?}
            type="text"
            id={row.id}
            name={"#{@name}[#{row.name}]"}
            value={row.value}
            placeholder={row.placeholder}
            disabled={@disabled}
            phx-debounce={@phx_debounce}
            class="h-[38px] min-w-0 flex-[2] rounded-[10px] border border-[#e2e0d9] bg-white px-[11px] font-mono text-xs text-[#17161a] outline-none transition-shadow placeholder:text-[#a8a5a0] focus:border-[#c3c1f0] focus:shadow-[0_0_0_3px_rgba(91,87,214,0.1)]"
          />
        </div>
        <div :if={row.fields != []} class="mt-1.5 flex flex-col items-start gap-1.5">
          <dl
            class="m-0 grid w-full grid-cols-[minmax(0,auto)_minmax(0,1fr)] gap-x-3 gap-y-1 rounded-[10px] border border-[#ecebe6] bg-[#faf9f6] px-[11px] py-2 text-xs text-[#3a382f]"
            data-role="fields"
          >
            <div :for={{field, value} <- row.fields} class="contents">
              <dt class="font-mono text-[#6f6d68] [overflow-wrap:anywhere]">{field}</dt>
              <dd class="m-0 line-clamp-2 [overflow-wrap:anywhere]">{value}</dd>
            </div>
          </dl>
          <button
            type="button"
            phx-click={JS.toggle_class("hidden", to: "##{row.id}")}
            aria-controls={row.id}
            class="min-h-6 cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-bold text-[#4f4bcc]"
            data-role="show-json"
          >
            {gettext("Show or hide the JSON, to change it")}
          </button>
        </div>
        <MishkaGervaz.Helpers.dynamic_component
          :if={row.errors != []}
          module={@module}
          function={:field_error}
          errors={row.errors}
        />
      </div>
      <div
        :for={i <- @extra}
        id={"#{@id}-extra-#{i}"}
        class="hidden gap-[7px]"
        data-role="extra-row"
        phx-update="ignore"
      >
        <input
          type="text"
          name={"#{@name}[__extra][#{i}][name]"}
          placeholder={gettext("name")}
          aria-label={gettext("Name")}
          disabled={@disabled}
          class="h-[38px] min-w-0 flex-1 rounded-[10px] border border-[#e2e0d9] bg-white px-[11px] font-mono text-xs text-[#17161a] outline-none"
        />
        <input
          type="text"
          name={"#{@name}[__extra][#{i}][value]"}
          placeholder={gettext("value")}
          aria-label={gettext("Value")}
          disabled={@disabled}
          class="h-[38px] min-w-0 flex-[2] rounded-[10px] border border-[#e2e0d9] bg-white px-[11px] font-mono text-xs text-[#17161a] outline-none"
        />
      </div>
      <button
        :for={i <- @extra}
        type="button"
        id={"#{@id}-add-#{i}"}
        class={[
          "w-fit rounded-[9px] border border-dashed border-[#d6d3cb] bg-white px-3 py-1.5 text-xs font-bold text-[#4f4bcc]",
          i > 0 && "hidden"
        ]}
        phx-click={add(@id, i)}
        data-testid="run-input-add"
      >
        {gettext("Add a value")}
      </button>
    </div>
    """
  end

  @doc "The rows of the Input of the form `state`: its `input_rows`, but one that takes a file (`file?/1`)."
  @spec rows(map()) :: [keyword()]
  def rows(state) do
    for row <- asked(state), row[:kind] != :file do
      type = if row[:kind] == :lines, do: :textarea, else: :text
      [name: row.name, type: type, label: row.name, placeholder: row.placeholder]
    end
  end

  @doc "Whether the workflow's input takes a file of the media library (a field of the format `file`)."
  @spec file?(map()) :: boolean()
  def file?(state), do: state |> asked() |> Enum.any?(&(&1[:kind] == :file))

  defp asked(%{defaults: %{input_rows: rows}}) when is_list(rows), do: rows
  defp asked(_state), do: MishkaAutomation.Schema.input_rows(nil)

  @doc "The files the picker offers: the ones of the form's site a step can read, the newest first."
  @spec files(Ash.Query.t(), map()) :: Ash.Query.t()
  defdelegate files(query, state), to: MishkaAutomation.Knowledge.Page.CaptureForm

  # A record of the site comes as one JSON object, which is shown field by field.
  defp object?(value), do: is_binary(value) and String.starts_with?(value, "{")

  defp fields(value) do
    with true <- object?(value),
         {:ok, %{} = object} <- JSON.decode(value) do
      for {field, held} <- Enum.sort(object), do: {field, shown(held)}
    else
      _no_object -> []
    end
  end

  defp shown(value) when value in [nil, ""], do: gettext("nothing")
  defp shown(value) when is_binary(value), do: String.slice(value, 0, 300)
  defp shown(value), do: value |> JSON.encode!() |> String.slice(0, 300)

  # Show row `i` and the next button, hide this one.
  defp add(id, i) do
    JS.show(to: "##{id}-extra-#{i}", display: "flex")
    |> JS.hide(to: "##{id}-add-#{i}")
    |> JS.show(to: "##{id}-add-#{i + 1}")
  end

  @doc """
  The input as the run takes it: every named value that is not blank, and each added row whose
  name and value are given (`%{"__extra" => %{"0" => %{"name" => n, "value" => v}}}`).
  """
  @impl true
  def parse_params(%{} = value, _config) when not is_struct(value) do
    {extra, named} = Map.pop(value, "__extra", %{})

    added =
      for {_row, %{"name" => name, "value" => given}} <- extra,
          name = String.trim(to_string(name)),
          name != "",
          not blank?(given),
          into: %{},
          do: {name, given}

    named
    |> Enum.reject(fn {_name, given} -> blank?(given) end)
    |> Map.new()
    |> Map.merge(added)
  end

  def parse_params(value, config), do: KeyMap.parse_params(value, config)

  defp blank?(value), do: value in [nil, ""] or (is_binary(value) and String.trim(value) == "")

  @impl true
  def key_errors?, do: true

  defp row_id(id, _name, 0), do: id
  defp row_id(id, name, _index), do: "#{id}_#{name}"

  # A save that was refused holds what its boxes stood for, which is not always text.
  defp held_value(%{} = held, name) when not is_struct(held) do
    case held do
      %{^name => value} when not is_nil(value) -> RunStart.boxed(value)
      _empty -> nil
    end
  end

  defp held_value(_held, _name), do: nil
end
