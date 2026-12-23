# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.SecretFields do
  @moduledoc """
  The values a chat platform gives a person to paste (#61), drawn as the design draws them: a mono box
  with a key at its start and what becomes of it at its end, "sealed when saved" or "not a secret".
  The keys are the form's `defaults` (`keys`), each a map with `:name`, `:label`, `:placeholder` and
  `:secret?`.

  A secret is typed into a password box, which a browser neither suggests nor keeps. A refused value
  has its sentence under it (`key_errors?/0`).
  """

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components
  alias MishkaGervaz.Form.Types.Field.KeyMap

  @impl true
  def render(assigns, _config) do
    held = if is_map(assigns.value), do: assigns.value, else: %{}

    assigns =
      assign(assigns,
        keys: (assigns.state.defaults || %{})[:keys] || [],
        held: held,
        key_errors: assigns[:key_errors] || %{}
      )

    ~H"""
    <div
      role="group"
      aria-labelledby={assigns[:label_id]}
      data-role="automation-setting-fields"
      class="flex flex-col gap-2.5"
    >
      <div :for={key <- @keys} data-key={key.name}>
        <label
          for={"#{@id}-#{key.name}"}
          class="block text-[11.5px] leading-[1.45] font-bold text-[#5c5a54]"
        >
          {key.label}
        </label>
        <div class="relative mt-1">
          <input
            type={if key.secret?, do: "password", else: "text"}
            id={"#{@id}-#{key.name}"}
            name={"#{@name}[#{key.name}]"}
            value={Phoenix.HTML.Form.normalize_value("text", @held[key.name])}
            placeholder={key.placeholder}
            autocomplete={if key.secret?, do: "new-password", else: "off"}
            spellcheck="false"
            disabled={@disabled}
            aria-invalid={@key_errors[key.name] && "true"}
            aria-describedby={@key_errors[key.name] && "#{@id}-#{key.name}-error"}
            data-testid={"chat-key-" <> key.name}
            class={[
              "h-10 w-full rounded-[11px] border bg-white ps-9 pe-32 text-xs text-[#17161a] outline-none focus:border-[#5b57d6] disabled:opacity-60 max-[640px]:pe-3",
              Components.mono_font(),
              if(@key_errors[key.name], do: "border-[#d98a9a]", else: "border-[#e2e0d9]")
            ]}
          />
          <span class="pointer-events-none absolute start-3 top-[13px] flex text-[#6f6d68]">
            <Components.glyph name="key" size={14} />
          </span>
          <Components.chip class="pointer-events-none absolute end-[9px] top-[9px] px-[7px]! py-px! text-[10px]! max-[640px]:hidden">
            {sealed(key.secret?)}
          </Components.chip>
        </div>
        <div
          :for={message <- @key_errors[key.name] || []}
          id={"#{@id}-#{key.name}-error"}
          role="alert"
          class="mk-in mt-[5px] text-[11.5px] leading-[1.45] font-bold text-[#a23a52]"
        >
          {message}
        </div>
      </div>
    </div>
    """
  end

  @doc "What becomes of a typed value, as its chip says it."
  @spec sealed(boolean()) :: String.t()
  def sealed(true), do: gettext("sealed when saved")
  def sealed(false), do: gettext("not a secret")

  @impl true
  def parse_params(value, config), do: KeyMap.parse_params(value, config)

  @impl true
  def key_errors?, do: true
end
