# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.LimitRows do
  @moduledoc """
  The limits of `MishkaAutomation.Settings.LimitsForm`, drawn as the design's Limits part: two
  rows to a line (one on a phone), each with its name and its note on the left, and on the right a
  76px box in the mono type with its unit beside it, or a switch for a row that is on or off.

  It is gervaz's `:key_map` in another look: the rows are the form's `defaults` (`rows`, each a
  `MishkaAutomation.Settings.SiteLimits.Row`), the keys the field's `options`
  (`MishkaAutomation.Settings.LimitsForm.keys/1`), so a row a plugin adds is drawn and saved with
  the rest. A row that differs from what is saved has the amber edge; a refused row has the rose
  edge and its sentence under it (`key_errors?/0`). A switch posts `false` when it is off,
  which gervaz's `:key_map` drops, so a switch the form's value does not name is drawn off (a
  switch on by default, such as "Run Lua scripts", can be turned off). The
  stock label above the field is not drawn (`MishkaAutomationWeb.UIAdapter.field_wrapper/1`).
  """

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomationWeb.Components
  alias MishkaGervaz.Form.Types.Field.KeyMap

  @impl true
  def render(assigns, _config) do
    saved = assigns.state.defaults[:limits] || %{}
    key_errors = assigns[:key_errors] || %{}

    rows =
      for row <- assigns.state.defaults[:rows] || [] do
        value = held(assigns.value, row, saved)

        %{
          row: row,
          id: "#{assigns.id}-#{row.name}",
          value: value,
          changed?: to_string(value) != to_string(Map.get(saved, row.name)),
          errors: Map.get(key_errors, row.name, [])
        }
      end

    assigns = assign(assigns, :rows, rows)

    ~H"""
    <div class="@container">
      <div
        role="group"
        aria-labelledby={assigns[:label_id]}
        data-role="automation-limit-rows"
        class="grid grid-cols-1 gap-x-[22px] gap-y-3 @2xl:grid-cols-2"
      >
        <div
          :for={entry <- @rows}
          data-key={entry.row.name}
          data-testid={"settings-limit-" <> entry.row.name}
        >
          <div class="flex items-center gap-3">
            <label for={entry.id} class="min-w-0 flex-auto">
              <span class="block text-[12.5px] font-bold text-[#17161a]">
                {SiteLimits.text(entry.row.label)}
              </span>
              <span :if={entry.row.note} class="block text-[11px] font-medium text-[#6f6d68]">
                {SiteLimits.text(entry.row.note)}
              </span>
            </label>
            <div class="flex w-[150px] flex-none items-center gap-[7px]">
              <.number
                :if={entry.row.type == :integer}
                entry={entry}
                name={@name}
                disabled={@disabled}
              />
              <.switch
                :if={entry.row.type == :boolean}
                entry={entry}
                name={@name}
                disabled={@disabled}
              />
            </div>
          </div>
          <div
            :for={message <- entry.errors}
            role="alert"
            class="mt-1 text-right text-[11.5px] font-bold text-[#a23a52]"
          >
            {message}
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr(:entry, :map, required: true)
  attr(:name, :string, required: true)
  attr(:disabled, :boolean, default: false)

  defp number(assigns) do
    ~H"""
    <input
      type="number"
      id={@entry.id}
      name={"#{@name}[#{@entry.row.name}]"}
      value={@entry.value}
      min={@entry.row.min}
      max={@entry.row.max}
      disabled={@disabled}
      class={[
        "h-9 w-[76px] rounded-[10px] border bg-white px-[9px] text-[12.5px] font-semibold text-[#17161a] outline-none focus:shadow-[0_0_0_3px_rgba(91,87,214,0.1)]",
        Components.mono_font(),
        border(@entry)
      ]}
      data-testid={"settings-limit-" <> @entry.row.name <> "-input"}
    />
    <span class="text-[11px] font-semibold text-[#6f6d68]">{SiteLimits.text(@entry.row.unit)}</span>
    """
  end

  defp switch(assigns) do
    assigns = assign(assigns, :on?, assigns.entry.value in [true, "true", "on"])

    ~H"""
    <input type="hidden" name={"#{@name}[#{@entry.row.name}]"} value="false" />
    <span class="relative inline-flex h-[22px] w-[38px] flex-none">
      <input
        type="checkbox"
        id={@entry.id}
        role="switch"
        name={"#{@name}[#{@entry.row.name}]"}
        value="true"
        checked={@on?}
        disabled={@disabled}
        class="peer absolute inset-0 z-[1] m-0 cursor-pointer appearance-none rounded-[11px] opacity-0"
        data-testid={"settings-limit-" <> @entry.row.name <> "-input"}
      />
      <span class="absolute inset-0 rounded-[11px] bg-[#d6d4cd] transition-colors peer-checked:bg-[#1f9d6b]"></span>
      <span class="absolute top-[3px] left-[3px] h-4 w-4 rounded-full bg-white shadow-[0_1px_2px_rgba(0,0,0,0.2)] transition-[left] peer-checked:left-[19px]"></span>
    </span>
    <span class="text-[11px] font-semibold text-[#6f6d68]">
      {(@on? && gettext("on")) || gettext("off")}
    </span>
    """
  end

  defp held(%{} = held, %{type: :boolean, name: name}, _saved), do: Map.get(held, name, false)
  defp held(%{} = held, %{name: name}, saved), do: Map.get(held, name, Map.get(saved, name))
  defp held(_nothing, %{name: name}, saved), do: Map.get(saved, name)

  defp border(%{errors: [_ | _]}), do: "border-[#d98a9a]"
  defp border(%{changed?: true}), do: "border-[#e3cf9a]"
  defp border(_entry), do: "border-[#ecebe6]"

  @impl true
  def parse_params(value, config), do: KeyMap.parse_params(value, config)

  @impl true
  def key_errors?, do: true
end
