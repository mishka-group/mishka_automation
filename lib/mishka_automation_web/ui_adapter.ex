# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.UIAdapter do
  @moduledoc """
  The mishka_gervaz UI adapter of the Automation admin pages: `ui_adapter MishkaAutomationWeb.UIAdapter`
  in the `presentation` of every Automation table and form.

  Gervaz separates two things: a **template** decides where things go (each Automation page has
  its own, under `MishkaAutomationWeb.Templates`), and an **adapter** decides how each piece looks.
  This is the adapter.

  ## Why it overrides so little

  It falls back to `MishkaCmsCoreWeb.UIAdapters.Admin`, which falls back to gervaz's Tailwind
  adapter. Both already draw the Automation design's palette, fonts and shapes (the warm greys, the
  indigo gradient, Space Grotesk), because the CMS admin and this design are one design system. So
  an override is added only where the stock piece is wrong for this design, and each one is named
  below. Every override is a piece of gervaz that stops improving on its own.

    * `icon/1`, `button/1` and `nav_link/1` (a `:link` row action): the design has its own 86 icons (`MishkaAutomationWeb.Design.Icons`).
      The stock pieces draw heroicons only, and any other name as an empty box. A design icon name
      is drawn here; a `hero-*` name still goes to the stock piece.
    * `window/1`: the design's window has a 42px icon tile with a design icon, a larger title and a
      footer bar on its own warm grey under the body. The stock window draws heroicons only, in a
      smaller head. It opens and closes as the stock one does (`show_window/2`, `hide_window/2`,
      `MishkaCmsCoreWeb.Live.Admin.Windows`), with the same ids and roles.
    * `field_group/1`, `field_wrapper/1` and `choice_cards/1`: the design's form has no box around
      a group of fields, a darker and larger field label, and cards of three to a row with a ring
      for the chosen one. The stock pieces box each group, draw a small grey label and two cards
      to a row with a glow. Every Automation form (New workflow, Run now) draws them so; the core's
      pages keep the stock ones.
    * `step_indicator/1` with `tabs: true`: the stock strip scrolls sideways, and its tabs reach one
      pixel under it onto its border, so it scrolls up and down too and shows a scrollbar beside
      the tabs. The strip here keeps a pixel of room under its tabs.

  Pages that are not gervaz tables or forms (the Run board, the Builder, Overview) are drawn with
  `MishkaAutomationWeb.Components`, which uses the same icons and vocabulary.
  """

  use MishkaGervaz.Behaviours.UIAdapter, fallback: MishkaCmsCoreWeb.UIAdapters.Admin

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaGervaz.UIAdapters.Tailwind
  alias Phoenix.LiveView.JS

  def icon(%{name: name} = assigns) when is_binary(name) do
    if Icons.path(name) do
      assigns = assign_new(assigns, :class, fn -> nil end)

      ~H"""
      <Components.glyph name={@name} class={@class} />
      """
    else
      super(assigns)
    end
  end

  def icon(assigns), do: super(assigns)

  def button(%{icon: icon} = assigns) when is_binary(icon) do
    if Icons.path(icon) do
      design_button(assigns)
    else
      super(assigns)
    end
  end

  def button(assigns), do: super(assigns)

  def nav_link(%{icon: icon} = assigns) when is_binary(icon) do
    if Icons.path(icon) && assigns[:external] != true do
      assigns = assigns |> assign_new(:class, fn -> nil end) |> assign_new(:label, fn -> nil end)

      ~H"""
      <.link navigate={@navigate} class={@class} title={@label}>
        <Components.glyph name={@icon} size={14} />
        <span :if={@label not in [nil, ""]} class="lbl">{@label}</span>
      </.link>
      """
    else
      super(assigns)
    end
  end

  def nav_link(assigns), do: super(assigns)

  @doc """
  The stock window (`MishkaGervaz.UIAdapters.Tailwind.window/1`) in the design's chrome: its head
  holds a 42px tile with the design icon `:icon` before the title and its sub line, and its
  `:footer` is a bar on the design's warm grey under the body, its note on the left and its buttons
  on the right. It takes the stock assigns `:id`, `:show`, `:title`, `:icon`, `:sub`,
  `:request_close`, `:confirm_close`, `:on_close`, `:class`, `:inner_block` and `:footer`, and
  keeps the stock ids, roles, focus and Escape handling, so `show_window/2`, `hide_window/2` and
  a gervaz form in its body work as they do in the stock one.
  """
  def window(assigns) do
    assigns =
      assigns
      |> assign_new(:show, fn -> false end)
      |> assign_new(:title, fn -> nil end)
      |> assign_new(:icon, fn -> nil end)
      |> assign_new(:sub, fn -> nil end)
      |> assign_new(:on_close, fn -> %JS{} end)
      |> assign_new(:confirm_close, fn -> nil end)
      |> assign_new(:request_close, fn -> nil end)
      |> assign_new(:footer, fn -> [] end)
      |> assign_new(:class, fn -> "sm:w-[min(560px,calc(100vw-48px))]" end)

    assigns =
      assigns
      |> assign(
        :close_js,
        assigns.request_close || Tailwind.hide_window(assigns.on_close, assigns.id)
      )
      |> assign(:hide_js, Tailwind.hide_window(assigns.id))

    ~H"""
    <div
      id={@id}
      data-role="gervaz-window"
      phx-mounted={@show && Tailwind.show_window(@id)}
      phx-remove={@hide_js}
      class="relative z-50 hidden"
    >
      <div
        id={@id <> "-backdrop"}
        data-role="gervaz-panel-backdrop"
        class="fixed inset-0 bg-[#17161a]/40 transition-opacity"
        aria-hidden="true"
        data-confirm={@confirm_close}
        phx-click={@close_js}
      />
      <.focus_wrap
        id={@id <> "-panel"}
        role="dialog"
        aria-modal="true"
        aria-labelledby={@title && @id <> "-title"}
        aria-describedby={@sub && @id <> "-sub"}
        phx-window-keydown={is_nil(@confirm_close) && @close_js}
        phx-key="escape"
        class={[
          "fixed inset-x-0 bottom-0 flex max-h-[88vh] flex-col rounded-t-[18px] bg-white shadow-[0_-12px_40px_rgba(20,18,26,.18)]",
          "sm:inset-0 sm:m-auto sm:h-fit sm:max-h-[min(88vh,820px)] sm:rounded-[20px] sm:shadow-[0_30px_80px_rgba(23,22,26,0.32)]",
          @class
        ]}
      >
        <span
          :if={is_nil(@confirm_close)}
          id={@id <> "-flush"}
          hidden
          phx-hook="MishkaGervaz.UIAdapters.Tailwind.PanelEscapeFlush"
        ></span>
        <div
          aria-hidden="true"
          class="mx-auto mt-2.5 h-1 w-10 flex-none rounded-full bg-[#dcdad2] sm:hidden"
        />
        <div
          data-role="gervaz-panel-head"
          class="flex flex-none items-start gap-[13px] px-6 pt-5 pb-3.5"
        >
          <span
            :if={@icon}
            data-role="gervaz-panel-tile"
            class="grid size-[42px] flex-none place-items-center rounded-[13px] bg-[#f2f1fc] text-[#4f4bcc]"
          >
            <Components.glyph name={@icon} size={19} />
          </span>
          <div class="min-w-0 flex-1 self-center">
            <h2
              :if={@title}
              id={@id <> "-title"}
              class="m-0 text-[19px] leading-[1.45] font-semibold text-[#17161a] [overflow-wrap:anywhere]"
            >
              {@title}
            </h2>
            <p
              :if={@sub}
              id={@id <> "-sub"}
              class="m-0 mt-0.5 text-[12.5px] font-medium text-[#6f6d68] [overflow-wrap:anywhere]"
            >
              {@sub}
            </p>
          </div>
          <button
            id={@id <> "-close"}
            type="button"
            data-role="gervaz-panel-close"
            aria-label={gettext("Close")}
            data-confirm={@confirm_close}
            phx-click={@close_js}
            class="grid size-[34px] flex-none place-items-center rounded-[10px] border border-[#ecebe6] bg-white text-[#5c5a54] transition-colors hover:bg-[#f6f5f2] hover:text-[#1b1a18] max-[640px]:size-11"
          >
            <Components.glyph name="x" size={15} />
          </button>
        </div>
        <div
          id={@id <> "-body"}
          data-role="gervaz-panel-body"
          class="min-h-0 flex-1 overflow-y-auto scroll-pt-24 scroll-pb-28 px-6 py-5 [border-bottom-left-radius:inherit] [border-bottom-right-radius:inherit]"
        >
          <span
            id={@id <> "-body-start"}
            data-role="gervaz-panel-body-start"
            tabindex="-1"
            class="-mt-5 mb-5 block h-0 outline-none"
          />
          {render_slot(@inner_block)}
        </div>
        <div
          :if={@footer != []}
          data-role="gervaz-panel-footer"
          class={[
            "flex flex-none flex-wrap items-center gap-2.5 border-t border-[#f0efea] bg-[#faf9f6] px-6 py-3.5 [border-bottom-left-radius:inherit] [border-bottom-right-radius:inherit]",
            Tailwind.working_inside_class()
          ]}
        >
          {render_slot(@footer)}
        </div>
      </.focus_wrap>
    </div>
    """
  end

  @doc """
  A group of fields without the stock box: the design lays a form's fields straight in the
  window's body. A `class` given by the group's `ui` still wins.
  """
  def field_group(assigns) do
    assigns
    |> assign_new(:class, fn -> "m-0 border-0 p-0" end)
    |> super()
  end

  @doc """
  The stock field wrapper (label, control, errors, help) in the design's type: a 12px label in
  the form's dark ink 5px over its control, and the help in the body's grey.
  """
  def field_wrapper(assigns) do
    assigns =
      assigns
      |> assign_new(:label, fn -> nil end)
      |> assign_new(:field_name, fn -> nil end)
      |> assign_new(:label_id, fn -> nil end)
      |> assign_new(:required, fn -> false end)
      |> assign_new(:errors, fn -> [] end)
      |> assign_new(:description, fn -> nil end)
      |> assign_new(:class, fn -> "flex flex-col gap-[5px]" end)

    ~H"""
    <div class={@class}>
      <label
        :if={@label}
        id={@label_id}
        class="flex items-center gap-[5px] text-xs font-bold text-[#3a382f]"
        for={@field_name}
      >
        {@label}
        <span :if={@required} class="text-[#c8546d]">*</span>
      </label>
      <div class={[@errors != [] && "rounded-[11px] ring-1 ring-[#f0dcd8]"]}>
        {render_slot(@inner_block)}
      </div>
      <.field_error :if={@errors != []} errors={@errors} />
      <p
        :if={@description}
        data-role="gervaz-field-description"
        class="m-0 text-[11.5px] leading-[1.45] font-medium text-[#6f6d68]"
      >
        {@description}
      </p>
    </div>
    """
  end

  @doc """
  One choice as the design's cards: three to a row (one to a row on a phone), each a 13px rounded
  card with a radio ring, its label and its note. The chosen card has the indigo border and a
  faint indigo ground, its ring a thick indigo one. The radios are the stock ones (`:name`,
  `:value`, `:options`, `:id`, `:label_id`, `:disabled`, `:class` for the grid), so the form reads
  them as it reads the stock cards.
  """
  def choice_cards(assigns) do
    assigns =
      assigns
      |> assign_new(:value, fn -> nil end)
      |> assign_new(:options, fn -> [] end)
      |> assign_new(:id, fn -> nil end)
      |> assign_new(:label_id, fn -> nil end)
      |> assign_new(:disabled, fn -> false end)
      |> assign_new(:class, fn -> "grid grid-cols-1 gap-[9px] sm:grid-cols-3" end)

    ~H"""
    <div
      id={@id}
      role="radiogroup"
      aria-labelledby={@label_id}
      data-role="gervaz-choice-cards"
      class={@class}
    >
      <label
        :for={{option, index} <- Enum.with_index(@options)}
        data-value={option.value}
        class={[
          "relative flex items-start gap-[9px] rounded-[13px] border border-[#e2e0d9] bg-white px-3 py-[11px] text-[#1b1a18] transition-colors",
          "has-checked:border-[#5b57d6] has-checked:bg-[#faf9ff] has-focus-visible:border-[#5b57d6]",
          if(@disabled or option[:disabled] == true,
            do: "cursor-not-allowed opacity-60",
            else: "cursor-pointer hover:bg-[#faf9f6] has-checked:hover:bg-[#faf9ff]"
          )
        ]}
      >
        <input
          type="radio"
          id={"#{@id}-#{index}"}
          name={@name}
          value={option.value}
          checked={option.value == @value}
          disabled={@disabled or option[:disabled] == true}
          class="peer absolute inset-0 z-[1] m-0 size-full cursor-pointer appearance-none rounded-[13px] opacity-0 disabled:cursor-not-allowed"
        />
        <span
          aria-hidden="true"
          data-role="gervaz-choice-dot"
          class="mt-px box-border size-4 flex-none rounded-full border-2 border-[#cfcdc6] bg-white transition-[border] peer-checked:border-[5px] peer-checked:border-[#5b57d6]"
        />
        <span class="min-w-0 flex-auto">
          <span class="block text-[12.5px] font-bold text-[#17161a]">{option.label}</span>
          <span
            :if={option.description}
            data-role="gervaz-choice-description"
            class="mt-0.5 block text-[11.5px] leading-[1.45] font-medium text-[#6f6d68]"
          >
            {option.description}
          </span>
        </span>
      </label>
    </div>
    """
  end

  @doc """
  The stock tabs of a `:tabs` form, in a strip with a pixel of room under its tabs: they reach one
  pixel down onto the strip's border, which made the stock strip scroll up and down.
  """
  def step_indicator(%{tabs: true} = assigns) do
    assigns
    |> assign_new(:class, fn -> "flex gap-1 overflow-x-auto border-b border-[#ecebe6] pb-px" end)
    |> super()
  end

  def step_indicator(assigns), do: super(assigns)

  # What a button called through gervaz's `dynamic_component` carries for the page: its `phx-*` and
  # `data-*` attributes (a row action's `phx-click`, its values, its target) and `disabled`.
  defp html_attributes(assigns) do
    for {key, value} <- assigns,
        is_atom(key),
        name = Atom.to_string(key),
        String.starts_with?(name, ["phx-", "data-"]) or key == :disabled,
        into: %{},
        do: {key, value}
  end

  # The stock button with its icon swapped for the design's. Its classes come from the stock piece's
  # own variant rule when none are given, so the button keeps its size and colour.
  defp design_button(assigns) do
    assigns =
      assigns
      |> assign_new(:label, fn -> nil end)
      |> assign_new(:type, fn -> "button" end)
      |> assign_new(:rest, fn -> html_attributes(assigns) end)
      |> assign_new(:class, fn -> nil end)

    ~H"""
    <button
      type={@type}
      class={
        @class ||
          "inline-flex items-center gap-2 rounded-[10px] border border-[#ecebe6] bg-white px-[13px] py-2 text-xs font-bold text-[#3a382f]"
      }
      title={@label}
      {@rest}
    >
      <Components.glyph name={@icon} size={16} />
      <span :if={@label not in [nil, ""]} class="lbl">{@label}</span>
    </button>
    """
  end
end
