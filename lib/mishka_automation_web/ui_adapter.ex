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
    * `step_indicator/1` with `tabs: true`: the design's tabs sit in a strip right under the
      window's head, its line across the whole window, in tighter and bolder type. The stock strip
      sits inside the body with its line as wide as the fields, and its tabs reach one pixel into
      that line, so it scrolls up and down and shows a scrollbar beside the tabs.

    * `text_input/1`, `select/1` and `textarea/1`: the design's fields are 42px boxes on white
      with a warmer border; the stock ones are 44px on the warm grey.
    * `toggle_input/1`, `segmented_control/1` and `checkbox/1` (a `:multi_select`'s boxes): the
      design draws a toggle as a card holding its label and note, a level as a row of plain cards,
      and a pick of people as chips. The stock ones are a bare switch under a label, a segmented
      bar and a column of checkboxes.
    * `alert/1` with `type: :neutral`: the design's grey info box, without the stock icon, title
      and `role="alert"`.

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
  on the right. A gervaz form in its body is laid out as the design lays one: padded 18px 24px
  20px, its rows 15px apart, a hidden field taking no row, and a tabs form's strip right under the
  head with its line across the whole window. It takes the stock assigns `:id`, `:show`, `:title`, `:icon`, `:sub`,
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
          class={[
            "min-h-0 flex-1 overflow-y-auto scroll-pt-24 scroll-pb-28 px-6 pt-[18px] pb-5 [border-bottom-left-radius:inherit] [border-bottom-right-radius:inherit]",
            "[&_[data-role=gervaz-form-steps]]:-mx-6 [&_[data-role=gervaz-form-steps]]:mb-[18px] [&_[data-role=gervaz-form-steps]]:border-b [&_[data-role=gervaz-form-steps]]:border-[#f0efea] [&_[data-role=gervaz-form-steps]]:-mt-[18px] [&_[data-role=gervaz-form-steps]]:px-6 [&_[data-role=gervaz-form-steps]]:pt-0",
            "[&_form_.grid.gap-4]:gap-y-[15px] [&_.grid>div:has(>[data-role=gervaz-hidden-field]:only-child)]:hidden"
          ]}
        >
          <span
            id={@id <> "-body-start"}
            data-role="gervaz-panel-body-start"
            tabindex="-1"
            class="-mt-[18px] mb-[18px] block h-0 outline-none"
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
  the form's dark ink 5px over its control, and the help in the body's grey. A toggle's label is
  drawn inside its card (`toggle_input/1`), so the one above it is not drawn; the
  boxes of a `:multi_select` lie in a wrapping row of chips (`checkbox/1`).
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
      |> assign_new(:class, fn ->
        [
          "flex flex-col gap-[5px] [&:has([role=switch])>label]:hidden [&:has([role=switch])_[data-role=gervaz-boolean-control]]:py-0",
          "[&_[data-role=gervaz-multi-select]]:flex-row [&_[data-role=gervaz-multi-select]]:flex-wrap [&_[data-role=gervaz-multi-select]]:gap-[7px] [&_[data-role=gervaz-multi-select]]:py-0"
        ]
      end)

    ~H"""
    <div class={@class}>
      <label
        :if={@label}
        id={@label_id}
        class="flex items-center gap-[5px] text-xs leading-[1.45] font-bold text-[#3a382f]"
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
      |> choice_assigns()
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
          <span class="block text-[12.5px] leading-[17px] font-bold text-[#17161a]">
            {option.label}
          </span>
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
  The stock tabs of a `:tabs` form in the design's strip: 12.5px tabs padded 9px 12px 10px, the
  shown one in the darkest ink and extra bold over its indigo line, the others in the body's grey.
  The line under the strip is drawn by the window across its whole width (`window/1`), so the
  tabs stand on it rather than one pixel into it, and the strip never scrolls up and down.
  """
  def step_indicator(%{tabs: true} = assigns) do
    assigns
    |> assign_new(:class, fn ->
      [
        "flex gap-1 overflow-x-auto overflow-y-hidden",
        "[&>[role=tab]]:mb-0 [&>[role=tab]]:gap-1.5 [&>[role=tab]]:leading-[17px] [&>[role=tab]]:px-3 [&>[role=tab]]:pt-[9px] [&>[role=tab]]:pb-[10px]",
        "[&>[role=tab][aria-selected=true]]:font-extrabold [&>[role=tab][aria-selected=true]]:text-[#17161a]",
        "[&>[role=tab][aria-selected=false]]:text-[#6f6d68] [&>[role=tab][aria-selected=false]:hover]:text-[#1b1a18]"
      ]
    end)
    |> super()
  end

  def step_indicator(assigns), do: super(assigns)

  @field "w-full rounded-[11px] border border-[#e2e0d9] bg-white text-[13px] text-[#17161a] outline-none transition-shadow placeholder:text-[#a8a5a0] focus:border-[#c3c1f0] focus:shadow-[0_0_0_3px_rgba(91,87,214,0.1)]"

  @doc """
  A text box in the design's field: 42px high on white, a warmer border and 13px padding. A search
  box keeps the stock look.
  """
  def text_input(%{search: true} = assigns), do: super(assigns)

  def text_input(assigns) do
    assigns
    |> assign_new(:class, fn -> @field <> " h-[42px] px-[13px] font-medium" end)
    |> super()
  end

  @doc "A select in the design's field: 42px high on white, its choice in semibold."
  def select(%{search: true} = assigns), do: super(assigns)

  def select(assigns) do
    assigns
    |> assign_new(:class, fn -> @field <> " h-[42px] ps-[10px] font-semibold" end)
    |> super()
  end

  @doc "A text area in the design's field: on white, padded 10px 13px."
  def textarea(%{extra: %{} = extra} = assigns) when map_size(extra) > 0, do: super(assigns)

  def textarea(assigns) do
    assigns
    |> assign_new(:class, fn ->
      @field <> " block px-[13px] py-[10px] leading-[1.5] font-medium"
    end)
    |> super()
  end

  @doc """
  A toggle field as the design's card: its switch, then the field's label over its `ui` note, on
  the warm grey. The whole card turns it on and off. A toggle without a label (a key of a
  `:key_map`) is the stock one.
  """
  def toggle_input(%{label: label} = assigns) when is_binary(label) and label != "" do
    assigns =
      assigns
      |> assign_new(:checked, fn -> false end)
      |> assign_new(:disabled, fn -> false end)
      |> assign_new(:id, fn -> nil end)
      |> assign_new(:note, fn -> nil end)

    ~H"""
    <label class={[
      "relative flex w-full items-center gap-3 rounded-[12px] border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-start",
      if(@disabled, do: "cursor-not-allowed opacity-60", else: "cursor-pointer")
    ]}>
      <input type="hidden" name={@name} value="false" />
      <input
        type="checkbox"
        id={@id}
        name={@name}
        value="true"
        checked={@checked}
        disabled={@disabled}
        role="switch"
        aria-checked={to_string(@checked)}
        class="peer absolute inset-0 z-[1] m-0 size-full cursor-pointer appearance-none rounded-[12px] opacity-0 disabled:cursor-not-allowed"
      />
      <span
        aria-hidden="true"
        class="relative h-[22px] w-[38px] flex-none rounded-[12px] bg-[#d6d3cb] transition-colors peer-checked:bg-[#5b57d6] peer-focus-visible:ring-2 peer-focus-visible:ring-[#c3c1f0] peer-checked:[&>span]:left-[18px]"
      >
        <span class="absolute top-0.5 left-0.5 size-[18px] rounded-full bg-white shadow-[0_1px_3px_rgba(30,28,24,0.25)] transition-[left]" />
      </span>
      <span class="min-w-0 flex-auto">
        <span class="block text-[12.5px] leading-[17px] font-bold text-[#17161a]">{@label}</span>
        <span
          :if={@note}
          data-role="gervaz-toggle-note"
          class="block text-[11.5px] leading-[15px] font-medium text-[#6f6d68]"
        >
          {@note}
        </span>
      </span>
    </label>
    """
  end

  def toggle_input(assigns), do: super(assigns)

  @doc """
  A `:neutral` notice as the design's info box: one line of help on the warm grey in a thin
  border, with no icon or title, 15px under the group above it. The template keeps 16px under every
  notice; the box takes it back, so the body's own padding ends the tab as it does without one. A
  form's notice under a group (`{:after_group, name}`) is how a choice explains itself ("You get
  an empty canvas…"). Other notices are the stock ones.
  """
  def alert(%{type: :neutral} = assigns) do
    assigns =
      assigns
      |> assign_new(:content, fn -> nil end)
      |> assign_new(:class, fn -> nil end)

    ~H"""
    <div
      data-role="automation-info"
      class={[
        "mt-[15px] -mb-4 rounded-[11px] border border-[#ecebe6] bg-[#f7f6f3] px-3 py-2.5 text-xs leading-[1.55] font-semibold text-[#5c5a54]",
        @class
      ]}
    >
      {@content}
    </div>
    """
  end

  def alert(assigns), do: super(assigns)

  @doc """
  One choice as the design's row of plain cards, all in one row (two to a row on a phone): each
  its label over its note, the chosen one with the indigo border on a faint indigo ground, and a
  closed one greyed. Unlike `choice_cards/1` there is no radio ring. The design draws a
  workflow's level so. The radios are the stock ones, so the form reads them as it reads the
  stock control.
  """
  def segmented_control(assigns) do
    assigns = choice_assigns(assigns)

    ~H"""
    <div
      id={@id}
      role="radiogroup"
      aria-labelledby={@label_id}
      data-role="gervaz-segmented-control"
      class="grid grid-cols-2 gap-2 sm:grid-flow-col sm:auto-cols-fr sm:grid-cols-none"
    >
      <label
        :for={{option, index} <- Enum.with_index(@options)}
        data-value={option.value}
        class={[
          "relative block rounded-[13px] border border-[#e2e0d9] px-[11px] py-2.5 transition-colors",
          "has-checked:border-[#5b57d6] has-checked:bg-[#faf9ff] has-focus-visible:border-[#5b57d6]",
          if(@disabled or option.disabled,
            do: "cursor-not-allowed bg-[#f7f6f3]",
            else: "cursor-pointer bg-white hover:bg-[#faf9f6]"
          )
        ]}
      >
        <input
          type="radio"
          id={"#{@id}-#{index}"}
          name={@name}
          value={option.value}
          checked={option.value == @value}
          disabled={@disabled or option.disabled}
          class="peer absolute inset-0 m-0 size-full cursor-pointer appearance-none rounded-[13px] opacity-0 disabled:cursor-not-allowed"
        />
        <span class={[
          "block text-[13.5px] leading-[17px] font-semibold",
          if(@disabled or option.disabled, do: "text-[#a8a5a0]", else: "text-[#17161a]")
        ]}>
          {option.label}
        </span>
        <span
          :if={option.description}
          data-role="gervaz-choice-description"
          class="mt-0.5 block text-[11px] leading-[15px] font-medium text-[#6f6d68]"
        >
          {option.description}
        </span>
      </label>
    </div>
    """
  end

  @doc """
  A box of a `:multi_select` (its name ends in `[]`) as the design's chip: the person's name,
  ticked with a check and an indigo border when picked. The box is the stock checkbox under the
  chip, so the form reads it as it reads the stock list. A single checkbox is the stock one.
  """
  def checkbox(%{name: name} = assigns)
      when byte_size(name) > 2 and binary_part(name, byte_size(name) - 2, 2) == "[]" do
    assigns =
      assigns
      |> assign_new(:id, fn -> nil end)
      |> assign_new(:checked, fn -> false end)
      |> assign_new(:disabled, fn -> false end)

    ~H"""
    <label class={[
      "relative inline-flex items-center gap-1 rounded-[9px] border border-[#e2e0d9] bg-white px-[11px] py-1.5 text-xs leading-[17px] font-bold text-[#3a382f] transition-colors",
      "has-checked:border-[#5b57d6] has-checked:bg-[#f2f1fc] has-checked:text-[#4f4bcc] has-focus-visible:ring-2 has-focus-visible:ring-[#c3c1f0]",
      if(@disabled, do: "cursor-not-allowed opacity-60", else: "cursor-pointer hover:bg-[#faf9f6]")
    ]}>
      <input
        type="checkbox"
        id={@id}
        name={@name}
        value={@value}
        checked={@checked}
        disabled={@disabled}
        class="peer absolute inset-0 m-0 size-full cursor-pointer appearance-none rounded-[9px] opacity-0 disabled:cursor-not-allowed"
      />
      <span aria-hidden="true" class="hidden peer-checked:inline">✓</span>
      {@label}
    </label>
    """
  end

  def checkbox(assigns), do: super(assigns)

  # The assigns a one-of-many control reads, with the stock defaults.
  defp choice_assigns(assigns) do
    assigns
    |> assign_new(:value, fn -> nil end)
    |> assign_new(:options, fn -> [] end)
    |> assign_new(:id, fn -> nil end)
    |> assign_new(:label_id, fn -> nil end)
    |> assign_new(:disabled, fn -> false end)
  end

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
