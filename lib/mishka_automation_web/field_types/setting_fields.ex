# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.SettingFields do
  @moduledoc """
  The keys of `MishkaAutomation.Settings.StandInForm`, drawn as the design draws a settings form:
  gervaz's `:key_map` in another look, its keys the form's `defaults` (`keys`).

    * Keys that are all checkboxes (what a role may do, the roles that hold a permission) are one
      row of chips under the form's `label`, each ticked with a check when it is on, the label
      marked as needed when `required` is set.
    * Other keys lie in a grid of `columns` (two by default, one on a phone): a switch is the
      design's card across the whole row with its `note`; a number, a select or a text box has
      its label 5px over it, its `unit` in grey words beside a number and its `note` under it.

  A refused key has its sentence under its input (`key_errors?/0`), and the first one is marked with
  `data-refused`, so a page moves the focus to it (`focus_refused/1`). The stock label above the field is
  not drawn (`MishkaAutomationWeb.UIAdapter.field_wrapper/1`). A key is a map or a keyword list
  with `:name`, `:type` (`:toggle`, `:checkbox`, `:number`, `:select` or `:text`), `:label`, and
  any of `:note`, `:unit`, `:options` (`{label, value}` pairs), `:placeholder` and `span: 2` (the
  whole row).
  """

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.UIAdapter
  alias MishkaGervaz.Form.Types.Field.KeyMap
  alias Phoenix.LiveView.JS

  @doc "Moves the focus to the first refused key inside the element `within`, a CSS selector."
  @spec focus_refused(String.t()) :: struct()
  def focus_refused(within), do: JS.focus_first(to: within <> " [data-refused]")

  @impl true
  def render(assigns, _config) do
    defaults = assigns.state.defaults || %{}
    keys = keys(assigns, defaults)

    assigns =
      assign(assigns,
        keys: keys,
        first_refused: Enum.find_value(keys, &(&1.errors != [] && &1.name)),
        chips?: keys != [] and Enum.all?(keys, &(&1[:type] == :checkbox)),
        group_label: defaults[:label],
        required?: defaults[:required] == true,
        columns: defaults[:columns] || 2
      )

    ~H"""
    <div
      :if={@chips?}
      role="group"
      aria-labelledby={assigns[:label_id]}
      data-role="automation-setting-fields"
    >
      <div
        :if={@group_label}
        class="mb-[5px] flex items-center gap-[5px] text-xs leading-[1.45] font-bold text-[#3a382f]"
      >
        {@group_label}<span :if={@required?} class="text-[#c8546d]">*</span>
      </div>
      <div class="flex flex-wrap gap-[7px]">
        <.chip :for={key <- @keys} key={key} disabled={@disabled} />
      </div>
      <.errors :for={key <- @keys} errors={key.errors} />
    </div>

    <div
      :if={!@chips?}
      role="group"
      aria-labelledby={assigns[:label_id]}
      data-role="automation-setting-fields"
      class={[
        "grid grid-cols-1 gap-x-4",
        (@columns == 3 && "gap-y-[14px] sm:grid-cols-3") || "gap-y-[15px] sm:grid-cols-2"
      ]}
    >
      <div
        :for={key <- @keys}
        data-key={key.name}
        data-refused={key.name == @first_refused}
        class={[(key[:type] == :toggle or key[:span] == 2) && "sm:col-span-full"]}
      >
        <.control key={key} disabled={@disabled} />
        <.errors errors={key.errors} />
        <div
          :if={key[:note] && key[:type] != :toggle}
          class="mt-[5px] text-[11.5px] leading-[1.45] font-medium text-[#6f6d68]"
        >
          {key.note}
        </div>
      </div>
    </div>
    """
  end

  defp keys(assigns, defaults) do
    held = if is_map(assigns.value), do: assigns.value, else: defaults[:values] || %{}
    key_errors = assigns[:key_errors] || %{}

    for key <- defaults[:keys] || [] do
      key = Map.new(key)
      name = to_string(key.name)

      Map.merge(key, %{
        name: name,
        id: "#{assigns.id}-#{name}",
        input: "#{assigns.name}[#{name}]",
        value: Map.get(held, name, Map.get(held, key.name)),
        errors: Map.get(key_errors, name, [])
      })
    end
  end

  attr(:key, :map, required: true)
  attr(:disabled, :boolean, default: false)

  defp control(%{key: %{type: :toggle}} = assigns) do
    ~H"""
    <UIAdapter.toggle_input
      id={@key.id}
      name={@key.input}
      label={@key.label}
      note={@key[:note]}
      checked={@key.value in [true, "true", "on"]}
      disabled={@disabled}
    />
    """
  end

  defp control(assigns) do
    ~H"""
    <label for={@key.id} class="mb-[5px] block text-xs leading-[1.45] font-bold text-[#3a382f]">
      {@key.label}
    </label>
    <div class="flex items-center gap-2">
      <div class="min-w-0 flex-auto">
        <.input key={@key} disabled={@disabled} />
      </div>
      <span
        :if={@key[:unit]}
        class="flex-none text-xs leading-[1.45] font-semibold text-[#6f6d68]"
      >
        {@key.unit}
      </span>
    </div>
    """
  end

  attr(:key, :map, required: true)
  attr(:disabled, :boolean, default: false)

  defp input(%{key: %{type: :select}} = assigns) do
    ~H"""
    <UIAdapter.select
      id={@key.id}
      name={@key.input}
      value={@key.value}
      options={@key[:options] || []}
      prompt={nil}
      disabled={@disabled}
    />
    """
  end

  defp input(%{key: %{type: :number}} = assigns) do
    ~H"""
    <UIAdapter.number_input
      id={@key.id}
      name={@key.input}
      value={@key.value}
      type="text"
      placeholder={@key[:placeholder]}
      disabled={@disabled}
    />
    """
  end

  defp input(assigns) do
    ~H"""
    <UIAdapter.text_input
      id={@key.id}
      name={@key.input}
      value={@key.value}
      placeholder={@key[:placeholder]}
      disabled={@disabled}
    />
    """
  end

  attr(:key, :map, required: true)
  attr(:disabled, :boolean, default: false)

  defp chip(assigns) do
    ~H"""
    <label class={[
      "relative inline-block rounded-[9px] border border-[#e2e0d9] bg-white px-[11px] py-1.5 text-[12px] leading-[normal] font-bold text-[#3a382f] transition-colors",
      "has-checked:border-[#5b57d6] has-checked:bg-[#f2f1fc] has-checked:text-[#4f4bcc] has-focus-visible:ring-2 has-focus-visible:ring-[#c3c1f0]",
      if(@disabled, do: "cursor-not-allowed opacity-60", else: "cursor-pointer hover:bg-[#faf9f6]")
    ]}>
      <input type="hidden" name={@key.input} value="false" />
      <input
        type="checkbox"
        id={@key.id}
        name={@key.input}
        value="true"
        checked={@key.value in [true, "true", "on"]}
        disabled={@disabled}
        data-testid={"setting-chip-" <> @key.name}
        class="peer absolute inset-0 m-0 size-full cursor-pointer appearance-none rounded-[9px] opacity-0 disabled:cursor-not-allowed"
      />
      <span aria-hidden="true" class="hidden peer-checked:inline">✓ </span>{@key.label}
    </label>
    """
  end

  attr(:errors, :list, required: true)

  defp errors(assigns) do
    ~H"""
    <div
      :for={message <- @errors}
      role="alert"
      class="mt-1 text-[11.5px] leading-[1.45] font-bold text-[#a23a52]"
    >
      {message}
    </div>
    """
  end

  @impl true
  def parse_params(value, config), do: KeyMap.parse_params(value, config)

  @impl true
  def key_errors?, do: true
end
