# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.RunInput do
  @moduledoc """
  The Input of the "Run now" form (`MishkaAutomation.Resources.Fragments.RunAdmin`), drawn as the
  design draws it: one row per name of the workflow's input, the name in a box on the left and its
  value on the right, both in the mono type.

  It is gervaz's `:key_map` in another look: the names come from the field's `options` (one key
  per name, read with the form state), and what is typed is read as `MishkaGervaz.Form.Types.Field.KeyMap`
  reads it, so a blank value is left out of the run's input. The names are the workflow's, so a
  row is not added or removed here. An error on one name, as `MishkaAutomation.Resources.Changes.StartRun`
  adds it, is drawn under that name's row (`key_errors?/0`).
  """

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  use Phoenix.Component

  alias MishkaGervaz.Form.Types.Field.KeyMap

  @impl true
  def render(assigns, config) do
    held = assigns.value
    key_errors = assigns[:key_errors] || %{}

    rows =
      config
      |> KeyMap.keys(assigns.state)
      |> Enum.with_index()
      |> Enum.map(fn {key, index} ->
        name = to_string(key.name)

        %{
          name: name,
          id: row_id(assigns.id, name, index),
          value: held_value(held, name),
          placeholder: key.placeholder,
          errors: Map.get(key_errors, name, [])
        }
      end)

    assigns = assign(assigns, :rows, rows)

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
            class="flex h-[38px] min-w-0 flex-1 items-center overflow-hidden rounded-[10px] border border-[#e2e0d9] bg-white px-[11px] font-mono text-xs text-[#17161a]"
          >
            <span class="truncate">{row.name}</span>
          </label>
          <input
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
        <MishkaGervaz.Helpers.dynamic_component
          :if={row.errors != []}
          module={@module}
          function={:field_error}
          errors={row.errors}
        />
      </div>
    </div>
    """
  end

  @impl true
  def parse_params(value, config), do: KeyMap.parse_params(value, config)

  @impl true
  def key_errors?, do: true

  defp row_id(id, _name, 0), do: id
  defp row_id(id, name, _index), do: "#{id}_#{name}"

  defp held_value(%{} = held, name) when not is_struct(held), do: Map.get(held, name)
  defp held_value(_held, _name), do: nil
end
