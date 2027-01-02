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
      is drawn here; a `hero-*` name still goes to the stock piece. A row link into the builder loads
      the page (`MishkaAutomationWeb.Routes.link_to/1`), since the stock link navigates live only.
    * `window/1`: the design's window has a 42px icon tile, a larger title, a bordered close
      button, 20px corners and a footer bar on its own warm grey, and a tabs form's strip runs
      across its whole width. It is the stock window with its class options and its `tone`; the
      stock one draws the design icons through `icon/1`.
    * `drawer/1`, for a page that asks for it: the design's drawer is 540px wide with square
      corners, a Space Grotesk title, round chips, a bordered close button and a footer bar on the
      warm grey. It is the stock drawer with its class options.
    * `step_indicator/1` with `tabs: true`: the design's tabs are tighter and bolder; the stock
      strip with its `:tab_class`, and no line of its own (the window draws it).
    * `field_group/1`, `field_wrapper/1` and `choice_cards/1`: the design's form has no box around
      a group of fields, a darker and larger field label, and cards of three to a row with a ring
      for the chosen one. The stock pieces box each group, draw a small grey label and two cards
      to a row with a glow. Every Automation form (New workflow, Run now) draws them so; the core's
      pages keep the stock ones. The group and the wrapper are the stock ones with their classes.
    * `text_input/1`, `select/1`, `search_select/1` and `textarea/1`: the design's fields are
      42px boxes on white with a warmer border; the stock ones are 44px on the warm grey.
    * `toggle_input/1`, `segmented_control/1` and `checkbox/1` (a `:multi_select`'s boxes): the
      design draws a toggle as a card holding its label and note, a level as a row of plain cards,
      and a pick of people as chips. The stock ones are a bare switch under a label, a segmented
      bar and a column of checkboxes.
    * `multi_select/1` when read-only: the picks as plain chips; the stock picker keeps its search
      box and its remove buttons even when it is disabled.
    * `textarea/1` of code when read-only (a Lua script for a person without the script
      permission): the code as text in the code box, with no editor; the stock code box starts an
      editor that still takes typing. A Lua box naming its place in `completions` is handed what
      that place may call, which a field's compile-time `extra` cannot hold.
    * `template_switcher/1`: the design switches a list's views with a segmented control of
      their names (Lanes, Board); the stock one is a tray of icons. The press is the stock one.
    * `empty_state/1` with a design icon: the stock piece draws heroicons only, so its tile was
      empty; the same markup with the design's icon.
    * `alert/1` with `type: :neutral`: the design's grey info box, without the stock icon, title
      and `role="alert"`.
    * `alert/1` of a refused save (a form's sentences that no field shows): the stock one is a
      16px padded box with 14px text and a 20px icon that touches the field over it; here it is a
      small box 15px under the field, its icon on the first line, still `role="alert"`.
    * `upload_file_input/1`: the stock one also lists the raw file endings and MIME types it takes;
      an upload here says them in words, in its description.
    * `question/1` with nothing to type: the design's confirm is 484px wide with a Space Grotesk
      title, a bolder Cancel and a button only as wide as its words. A question that asks for a
      word to type is the stock one.

  Pages that are not gervaz tables or forms (the Run board, the Builder, Overview) are drawn with
  `MishkaAutomationWeb.Components`, which uses the same icons and vocabulary.
  """

  use MishkaGervaz.Behaviours.UIAdapter, fallback: MishkaCmsCoreWeb.UIAdapters.Admin

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.EditorHelp
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Design.Icons
  alias MishkaAutomationWeb.FormState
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
      <.link {MishkaAutomationWeb.Routes.link_to(@navigate)} class={@class} title={@label}>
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
  The stock window (`MishkaGervaz.UIAdapters.Tailwind.window/1`) in the design's chrome, through its
  class options: a head with a 42px tile and a larger Space Grotesk title, a 34px close button with
  a border and the design's `x`, a footer bar on the warm grey whose children keep their own
  layout on a phone, and corners of 20px. On a phone (below 640px) it fills the screen, square,
  with its body scrolling between the head and the footer, so Save sits at the bottom under the
  thumb (#77, #78), without the stock sheet's handle (its focus guards stay). Its icons are design
  icons, drawn by `icon/1`. A gervaz form in its body is laid out as the design lays one: padded
  18px 24px 20px, its rows 15px apart, a hidden field taking no row, and a tabs form's strip right
  under the head, its line across the whole window. A `:class` still sets the width.

  `steady` keeps the body one height whatever it holds (it scrolls when a tab holds more), so a
  window whose form has tabs does not grow, shrink or move as the tabs change: its head, its tab
  strip and its footer stay where the pointer left them.

  `tone` colours the icon tile as the answer the window gives: `:info` (the default, the indigo
  primary), `:ok`, `:warn`, `:danger` (the rose of a rejection) or `:mute`, the stock window's
  tones, read back from the tile's `data-tone`. Its submit button picks the matching variant of
  `MishkaAutomationWeb.Components.action_button/1` (`:danger` for a rose window).
  """
  def window(assigns) do
    assigns
    |> assign_new(:tone, fn -> :info end)
    |> assign(:class, [
      assigns[:class] || "sm:w-[min(560px,calc(100vw-48px))]",
      "max-sm:inset-0 max-sm:h-dvh max-sm:max-h-dvh max-sm:w-full max-sm:[&>div[aria-hidden=true]:not([tabindex])]:hidden"
    ])
    |> assign_new(:radius_class, fn -> "sm:rounded-[20px]" end)
    |> assign_new(:head_class, fn -> "flex flex-none items-start gap-[13px] px-6 pt-5 pb-3.5" end)
    |> assign_new(:tile_class, fn ->
      "grid size-[42px] flex-none place-items-center rounded-[13px]"
    end)
    |> assign_new(:icon_class, fn -> "size-[19px]" end)
    |> assign_new(:title_class, fn ->
      [
        Components.space_font(),
        "m-0 text-[19px] leading-[1.45] font-semibold tracking-[-0.01em] text-[#17161a]"
      ]
    end)
    |> assign_new(:sub_class, fn -> "m-0 mt-0.5 text-[12.5px] font-medium text-[#6f6d68]" end)
    |> assign_new(:close_class, fn ->
      "grid size-[34px] flex-none place-items-center rounded-[10px] border border-[#ecebe6] bg-white text-[#5c5a54] transition-colors hover:bg-[#f6f5f2] hover:text-[#1b1a18]"
    end)
    |> assign_new(:close_icon, fn -> "x" end)
    |> assign_new(:close_icon_class, fn -> "size-[14px] [stroke-width:2]" end)
    |> assign_new(:body_class, fn ->
      [
        "px-6 pt-[18px] pb-5",
        "[&_[data-role=gervaz-form-steps]]:-mx-6 [&_[data-role=gervaz-form-steps]]:mb-[18px] [&_[data-role=gervaz-form-steps]]:border-b [&_[data-role=gervaz-form-steps]]:border-[#f0efea] [&_[data-role=gervaz-form-steps]]:-mt-[18px] [&_[data-role=gervaz-form-steps]]:px-6 [&_[data-role=gervaz-form-steps]]:pt-0",
        "[&_form_.grid.gap-4]:gap-y-[15px] [&_.grid>div:has(>[data-role=gervaz-hidden-field]:only-child)]:hidden",
        "[&_[id$=-form-errors]:not(:has(~div))]:mb-0",
        assigns[:steady] == true &&
          "sm:h-[min(460px,calc(100dvh-240px))] sm:flex-none overflow-y-auto"
      ]
    end)
    |> assign_new(:footer_class, fn ->
      "flex flex-wrap items-center gap-2.5 border-t border-[#f0efea] bg-[#faf9f6] px-6 py-3.5"
    end)
    |> assign_new(:footer_fill, fn -> false end)
    |> super()
  end

  @doc """
  The stock drawer (`MishkaGervaz.UIAdapters.Tailwind.drawer/1`) in the design's chrome, through its
  class options: 540px wide with square corners, a head padded 20px 22px 16px (24px at the bottom
  without chips, where the design keeps their row's margin) with a Space Grotesk title, round
  chips and a 32px close button with a border and the design's `x`, a body padded 18px 22px
  in which a gervaz form's hidden field takes no place (as in `window/1`), and a footer bar on the
  warm grey that keeps its children's own layout on a phone.
  A page asks for it with `ui={MishkaAutomationWeb.UIAdapter}` on `Windows.drawer`; a `:class`
  still sets the width.
  """
  def drawer(assigns) do
    assigns
    |> assign(:class, [
      assigns[:class] || "sm:w-[min(540px,100vw)]",
      "sm:shadow-[-18px_0_44px_rgba(30,28,24,0.18)]!"
    ])
    |> assign_new(:radius_class, fn -> "rounded-t-[18px] sm:rounded-none" end)
    |> assign_new(:head_class, fn ->
      [
        "flex flex-none items-start gap-3 border-b border-[#f0efea] px-[22px] pt-5",
        if(assigns[:chips] in [nil, []], do: "pb-6", else: "pb-4"),
        "[&_[data-role=gervaz-panel-chip]]:rounded-[20px] [&_[data-role=gervaz-panel-chip]]:px-2.5 [&_[data-role=gervaz-panel-chip]]:leading-[1.45]"
      ]
    end)
    |> assign_new(:title_class, fn ->
      [
        Components.space_font(),
        "m-0 text-[17px] leading-[1.45] font-semibold tracking-[-0.01em] text-[#17161a]"
      ]
    end)
    |> assign_new(:sub_class, fn ->
      "m-0 mt-0.5 text-[12px] leading-[1.45] font-medium text-[#6f6d68]"
    end)
    |> assign_new(:close_class, fn ->
      "grid size-8 flex-none place-items-center rounded-[9px] border border-[#ecebe6] bg-white text-[#5c5a54] transition-colors hover:bg-[#f6f5f2] hover:text-[#1b1a18]"
    end)
    |> assign_new(:close_icon, fn -> "x" end)
    |> assign_new(:close_icon_class, fn -> "size-[14px] [stroke-width:2]" end)
    |> assign_new(:body_class, fn ->
      "px-[22px] py-[18px] text-[13px] leading-[1.45] [&_.grid>div:has(>[data-role=gervaz-hidden-field]:only-child)]:hidden"
    end)
    |> assign_new(:footer_class, fn ->
      "flex flex-wrap items-center justify-end gap-2 border-t border-[#f0efea] bg-[#faf9f6] px-[22px] py-3.5"
    end)
    |> assign_new(:footer_fill, fn -> false end)
    |> super()
  end

  @doc """
  A group of fields without the stock box: the design lays a form's fields straight in the
  window's body. A `class` given by the group's `ui` still wins. A hidden field takes no cell of its
  columns, on a page as in a window.
  """
  def field_group(assigns) do
    assigns
    |> assign(:class, [
      assigns[:class] || "m-0 border-0 p-0",
      "[&_.grid>div:has(>[data-role=gervaz-hidden-field]:only-child)]:hidden"
    ])
    |> super()
  end

  @doc """
  The stock field wrapper (label, control, errors, help) in the design's type: a 12px label in
  the form's dark ink 5px over its control, and the help in the body's grey. A toggle's label is
  drawn inside its card (`toggle_input/1`), and the template cards of "New workflow" draw their
  own heading (`MishkaAutomationWeb.FieldTypes.TemplateCards`), as do the Settings page's limits
  and jobs (`MishkaAutomationWeb.FieldTypes.LimitRows`, `MishkaAutomationWeb.FieldTypes.JobRows`),
  so the one above them is not drawn; the boxes of a `:multi_select` lie in a wrapping row of chips (`checkbox/1`).
  Any other field type hides it with `data-role="automation-own-label"`, as an AI step's do.
  The tall tools picker draws its field's errors at its own top
  (`MishkaAutomationWeb.Templates.ToolsPick`), so the stock copy under it is hidden.
  A unit of an input (its `ui` `prefix` or `suffix`) is gervaz's addon joined to it in one white
  box with one border, the whole box red while the field is in error.
  A refused field of more than one control (`:group`, such as the rules of an eval case) says why
  between its label and its first control, not under the last one: a refused save puts the focus on
  that first control, and the reason is then in view beside it.
  """
  def field_wrapper(assigns) do
    assigns
    |> assign_new(:class, fn ->
      [
        "flex flex-col gap-[5px] [&:has([role=switch])>label]:hidden [&:has([role=switch])_[data-role=gervaz-boolean-control]]:py-0 [&:has([data-role=automation-template-cards])>label]:hidden [&:has([data-role=automation-limit-rows])>label]:hidden [&:has([data-role=automation-job-rows])>label]:hidden [&:has([data-role=automation-setting-fields])>label]:hidden [&:has([data-role=automation-tools-pick])>[data-invalid]~div]:hidden [&:has([data-role=automation-own-label])>label]:hidden",
        "[&_[data-role=gervaz-multi-select]]:flex-row [&_[data-role=gervaz-multi-select]]:flex-wrap [&_[data-role=gervaz-multi-select]]:gap-[7px] [&_[data-role=gervaz-multi-select]]:py-0",
        "[&_[data-role=gervaz-input-units]]:bg-white [&_[data-role=gervaz-input-prefix]]:text-xs [&_[data-role=gervaz-input-prefix]]:text-[#6f6d68] [&_[data-role=gervaz-input-suffix]]:text-xs [&_[data-role=gervaz-input-suffix]]:text-[#6f6d68]",
        assigns[:group] && assigns[:errors] not in [nil, []] &&
          "[&>[data-invalid]]:order-1 [&>[data-role=gervaz-field-description]]:order-2 [&_:is(input,select,textarea,button)]:scroll-mt-24"
      ]
    end)
    |> assign_new(:label_class, fn ->
      "flex items-center gap-[5px] text-xs leading-[1.45] font-bold text-[#3a382f] [&>span]:ms-0 [&>span]:text-[#c8546d]"
    end)
    |> assign_new(:description_class, fn ->
      "text-[11.5px] leading-[1.45] font-medium text-[#6f6d68]"
    end)
    |> super()
  end

  @doc """
  One choice as the design's cards: three to a row (one to a row on a phone), each a 13px rounded
  card with a radio ring, its label and its note. The chosen card has the indigo border and a
  faint indigo ground, its ring a thick indigo one. The radios are the stock ones (`:name`,
  `:value`, `:options`, `:id`, `:label_id`, `:disabled`, `:class` for the grid), so the form reads
  them as it reads the stock cards. An empty value chooses the card of the value `""`, such as a
  key's "As its MCP says".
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
          "relative isolate flex items-start gap-[9px] rounded-[13px] border border-[#e2e0d9] bg-white px-3 py-[11px] text-[#1b1a18] transition-colors",
          "has-checked:border-[#5b57d6] has-checked:bg-[#faf9ff] has-focus-visible:outline-2 has-focus-visible:outline-offset-2 has-focus-visible:outline-[#5b57d6]",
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
          checked={option.value == (@value || "")}
          disabled={@disabled or option[:disabled] == true}
          class="peer absolute inset-0 z-[1] m-0 size-full cursor-pointer appearance-none rounded-[13px] opacity-0 disabled:cursor-not-allowed"
        />
        <span
          aria-hidden="true"
          data-role="gervaz-choice-dot"
          class="mt-px box-border size-4 flex-none rounded-full border-2 border-[#cfcdc6] bg-white transition-[border] peer-checked:border-[5px] peer-checked:border-[#5b57d6]"
        />
        <span class="min-w-0 flex-auto">
          <span class="block text-[12.5px] leading-[1.4] font-bold text-[#17161a]">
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
  The stock tabs of a `:tabs` form in the design's type: 12.5px tabs padded 9px 12px 10px, the shown
  one in the darkest ink and extra bold, the others in the body's grey. The strip draws no line of
  its own: the window draws it under the strip across its whole width (`window/1`).
  """
  def step_indicator(%{tabs: true} = assigns) do
    assigns
    |> assign_new(:class, fn ->
      "flex gap-1 overflow-x-auto max-[640px]:pe-6 max-[640px]:[mask-image:linear-gradient(to_right,#000_calc(100%-24px),transparent)]"
    end)
    |> assign_new(:tab_class, fn ->
      [
        "inline-flex flex-none items-center gap-1.5 border-b-2 px-3 pt-[9px] pb-[10px] text-[12.5px] leading-[17px] font-semibold transition-colors max-[640px]:min-h-11",
        "aria-selected:font-extrabold aria-selected:text-[#17161a] aria-[selected=false]:text-[#6f6d68] aria-[selected=false]:hover:text-[#1b1a18]"
      ]
    end)
    |> super()
  end

  def step_indicator(assigns), do: super(assigns)

  # The arrow of a select, drawn in two gradients so it takes no image: the filter bar's pick-a-person
  # and pick-a-project boxes are searchable, and read as the selects beside them.
  @chevron " pe-8 bg-[linear-gradient(45deg,transparent_50%,#8a877f_50%),linear-gradient(135deg,#8a877f_50%,transparent_50%)] bg-[position:calc(100%-17px)_18px,calc(100%-12px)_18px] bg-[size:5px_5px] bg-no-repeat"
  @field "w-full rounded-[11px] border border-[#e2e0d9] bg-white text-[13px] text-[#17161a] outline-none transition-shadow placeholder:text-[#a8a5a0] focus:border-[#c3c1f0] focus:shadow-[0_0_0_3px_rgba(91,87,214,0.1)]"

  @doc """
  A text box in the design's field: 42px high on white, a warmer border and 13px padding. A search
  box keeps the stock look.

  A field whose `ui` `extra` says `saves: :on_leave` sends its value only when the person leaves
  the box or presses Enter (`phx-debounce="blur"`, and Enter blurs it with `JS.dispatch/2`), so a
  value typed on is never saved one prefix at a time.
  """
  def text_input(%{search: true} = assigns), do: super(assigns)

  def text_input(%{extra: %{saves: :on_leave} = extra} = assigns) do
    assigns =
      assigns
      |> assign(phx_debounce: "blur", extra: Map.delete(extra, :saves))
      |> assign_new(:class, fn -> @field <> " h-[42px] px-[13px] font-medium" end)

    assigns = assign(assigns, :input, super(assigns))

    ~H"""
    <div phx-keydown={JS.dispatch("blur", to: "#" <> @id)} phx-key="Enter" data-saves="on-leave">
      {@input}
    </div>
    """
  end

  def text_input(assigns) do
    assigns
    |> assign_new(:class, fn -> @field <> " h-[42px] px-[13px] font-medium" end)
    |> super()
  end

  @doc "A number box in the design's field: 42px high on white, its digits in the mono type."
  def number_input(%{search: true} = assigns), do: super(assigns)

  def number_input(assigns) do
    assigns
    |> assign_new(:class, fn -> [@field, "h-[42px] px-[13px]", Components.mono_font()] end)
    |> super()
  end

  @doc "A select in the design's field: 42px high on white, its choice in semibold."
  def select(%{search: true} = assigns), do: super(assigns)

  def select(assigns) do
    assigns
    |> assign_new(:class, fn -> @field <> " h-[42px] ps-[10px] font-semibold" end)
    |> super()
  end

  @doc """
  A search-and-pick box of a form (a `:relation` field, "Give this card to someone else"'s "To") in
  the design's field: 42px high on white, as a select. A filter bar's is the stock box with a
  select's arrow at its end, so it reads as the selects beside it.
  """
  def search_select(%{search: true} = assigns) do
    assigns
    |> assign_new(:class, fn -> MishkaGervaz.UIAdapters.Tailwind.input_class(true) <> @chevron end)
    |> super()
  end

  def search_select(assigns) do
    assigns
    |> assign_new(:class, fn -> @field <> " h-[42px] px-[13px] font-medium" end)
    |> super()
  end

  @doc """
  A text area in the design's field: on white, padded 10px 13px, with the 5px under it that the
  design's inline text area leaves. A read-only code field is its code as text in the code box,
  posted unchanged with the form.

  A code field with `extra %{code: editor, completions: place}` (`:script`, `:expression` or
  `:loop`; the map, or the one a form's `extra fn state -> map end` gives each time it is drawn,
  as a box that follows "Written in" does, `MishkaAutomation.Builder.Typed.code_box/2`) hands the
  core's code box the help of that place (`MishkaAutomationWeb.Builder.EditorHelp`): the values of
  earlier steps, the place's own names and the language's words, written for the form's
  "Written in". The place is read from the form's `defaults`: `help: %{place => place}`, or
  `%{place => {:from, %{group => place}}}` where the form picks the group ("From group"); without
  one the box offers the language's words for the site in the `:site_id` default. A form whose
  defaults already hold the list (`completions: %{place => help}`, made once as the form opens,
  as a Lua step's Setup does) hands it on. A sentence under the box says when values of farther
  steps were left out.

  A field with `extra %{writer: writer}` lets a model write its text: it is drawn inside
  `MishkaAutomationWeb.ChangeNoteWriter`, whose bar stands under the text in the same box. With a nil
  `writer` it is the plain area.
  """
  def textarea(%{extra: %{code: language}, readonly: true} = assigns) when is_binary(language) do
    ~H"""
    <div
      id={"gvz-code-#{@id || @name}"}
      data-readonly="true"
      data-language={@extra.code}
      class={[
        MishkaAutomationWeb.Components.dark_block_class(),
        "overflow-auto rounded-[10px] border border-[#ecebe6] px-3 py-2"
      ]}
    >
      <pre class="m-0 whitespace-pre-wrap break-words font-['Space_Grotesk'] text-[12.5px] leading-[1.7] text-[#c9c7d1]">{@value}</pre>
      <textarea id={@id} name={@name} readonly hidden>{@value}</textarea>
    </div>
    """
  end

  def textarea(%{extra: %{code: language, completions: place} = extra} = assigns)
      when is_binary(language) and place in [:script, :expression, :loop] do
    %{entries: entries, cut?: cut?} = completions(assigns, place)
    assigns = assign(assigns, :extra, %{extra | completions: entries})

    case cut? do
      false ->
        super(assigns)

      true ->
        ~H"""
        {super(assigns)}
        <p data-testid="code-help-cut" class="mt-1 text-[12px] leading-[1.5] text-[#6f6c66]">
          {gettext(
            "This box offers the {$count} nearest names. A value of a step farther back can still be typed.",
            count: MishkaAutomationWeb.Builder.EditorHelp.cap()
          )}
        </p>
        """
    end
  end

  def textarea(%{extra: %{writer: nil} = extra} = assigns),
    do: assigns |> assign(:extra, Map.delete(extra, :writer)) |> textarea()

  def textarea(%{extra: %{writer: %{} = writer} = extra} = assigns) do
    assigns = assign(assigns, writer: writer, extra: Map.delete(extra, :writer))

    ~H"""
    <.live_component
      :let={debounce}
      module={MishkaAutomationWeb.ChangeNoteWriter}
      id={"#{@id}-writer"}
      writer={@writer}
      value={@value}
    >
      {textarea(written_in(assigns, debounce))}
    </.live_component>
    """
  end

  def textarea(%{extra: %{} = extra} = assigns) when map_size(extra) > 0, do: super(assigns)

  def textarea(assigns) do
    assigns
    |> assign_new(:class, fn ->
      @field <> " mb-[5px] block px-[13px] py-[10px] leading-[1.5] font-medium"
    end)
    |> super()
  end

  # The box around it has the border and the focus ring, and room under the text for the bar. While a
  # model writes, each letter is sent at once, so the answer never lands on one that waits.
  defp written_in(assigns, debounce) do
    assign(assigns,
      phx_debounce: debounce || assigns[:phx_debounce],
      class:
        "block w-full resize-none border-0 bg-transparent px-[13px] pt-[10px] pb-1 text-[13px] leading-[1.5] font-medium text-[#17161a] outline-none placeholder:text-[#a8a5a0]"
    )
  end

  defp completions(%{state: %{defaults: %{completions: %{} = read}}}, place)
       when is_map_key(read, place),
       do: listed(Map.fetch!(read, place))

  defp completions(assigns, place) do
    assigns
    |> here(place)
    |> EditorHelp.entries(language(assigns), form_site(assigns))
  end

  defp listed(entries) when is_list(entries), do: %{entries: entries, cut?: false}
  defp listed(help), do: help

  defp here(%{state: %{defaults: %{help: %{} = help} = defaults} = state}, place) do
    case help do
      %{^place => {:from, groups}} ->
        group = FormState.value(state, :from, defaults[:from])
        Map.get_lazy(groups, group, fn -> EditorHelp.place(place, nil, nil) end)

      %{^place => here} ->
        here

      _none ->
        EditorHelp.place(place, nil, nil)
    end
  end

  defp here(_assigns, place), do: EditorHelp.place(place, nil, nil)

  # The form's "Written in"; none, as for a script step's code, is Lua.
  defp language(%{state: state}), do: FormState.value(state, :language, nil)
  defp language(_assigns), do: nil

  defp form_site(%{state: %{defaults: %{site_id: site_id}}}), do: site_id
  defp form_site(_assigns), do: nil

  @doc """
  A toggle field as the design's card: its switch, then the field's label over its `ui` note, on
  the warm grey. The whole card turns it on and off. A toggle without a label (a key of a
  `:key_map`) is the stock one.

  The field's `ui` `extra` (a map, or `fn state -> map end` so it follows what the form holds)
  may carry:

    * `label`: the words the card reads in place of the field's label, such as an alert's quiet
      window as the form holds it now ("Quiet between 23:00 and 06:00, on weekdays");
    * `note`: the line under it in place of the field's `note`, so it can follow the switch too;
    * `customize`: the name of a collapsed group of the same form; the card then ends in a
      "Customize" press that opens and closes that group (`Phoenix.LiveView.JS`), above the
      switch, so pressing it never flips the toggle. The group has no label of its own (a
      collapsible group without one draws no summary), so this press is the only way to open it.
      While the switch is off the press is hidden, and the group names the switch it hangs on
      (`input[data-customizes=<group>]`) in its `ui` `class` to hide itself with it, its fields
      still in the form so what was picked is kept.
  """
  def toggle_input(%{label: label} = assigns) when is_binary(label) and label != "" do
    extra = Map.get(assigns, :extra) || %{}

    assigns =
      assigns
      |> assign_new(:checked, fn -> false end)
      |> assign_new(:disabled, fn -> false end)
      |> assign_new(:id, fn -> nil end)
      |> assign_new(:note, fn -> nil end)
      |> assign_new(:table_id, fn -> nil end)
      |> assign(:label, toggle_label(extra, label))
      |> assign(:note, Map.get(extra, :note, assigns[:note]))
      |> assign(:customize, customize(extra, assigns[:table_id]))

    ~H"""
    <label class={[
      "relative isolate flex w-full items-center gap-3 rounded-[12px] border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5 text-start",
      if(@disabled, do: "cursor-not-allowed opacity-60", else: "cursor-pointer")
    ]}>
      <input type="hidden" name={@name} value="false" disabled={@disabled} />
      <input
        type="checkbox"
        id={@id}
        name={@name}
        value="true"
        checked={@checked}
        disabled={@disabled}
        role="switch"
        aria-checked={to_string(@checked)}
        data-customizes={@customize && @customize.group}
        class="peer absolute inset-0 z-[1] m-0 size-full cursor-pointer appearance-none rounded-[12px] opacity-0 disabled:cursor-not-allowed"
      />
      <span
        aria-hidden="true"
        class="relative h-[22px] w-[38px] flex-none rounded-[12px] bg-[#d6d3cb] transition-colors peer-checked:bg-[#5b57d6] peer-focus-visible:ring-2 peer-focus-visible:ring-[#c3c1f0] peer-checked:[&>span]:left-[18px]"
      >
        <span class="absolute top-0.5 left-0.5 size-[18px] rounded-full bg-white shadow-[0_1px_3px_rgba(30,28,24,0.25)] transition-[left]" />
      </span>
      <span class="min-w-0 flex-auto">
        <span
          class="block text-[12.5px] leading-[1.4] font-bold text-[#17161a]"
          data-role="automation-toggle-label"
        >
          {@label}
        </span>
        <span
          :if={@note}
          data-role="gervaz-toggle-note"
          class="block text-[11.5px] leading-4 font-medium text-[#6f6d68]"
        >
          {@note}
        </span>
      </span>
      <button
        :if={@customize}
        type="button"
        data-role="automation-toggle-customize"
        data-testid="automation-toggle-customize"
        class="relative z-[2] hidden flex-none cursor-pointer rounded-[9px] border border-[#e2e0d9] bg-white px-[11px] py-1.5 text-[12px] font-bold text-[#4f4bcc] hover:bg-[#f2f1fc] focus-visible:ring-2 focus-visible:ring-[#c3c1f0] focus-visible:outline-none peer-checked:block"
        phx-click={JS.toggle_attribute({"open", ""}, to: @customize.to)}
      >
        {gettext("Customize")}
      </button>
    </label>
    """
  end

  def toggle_input(assigns), do: super(assigns)

  defp toggle_label(%{label: label}, _field_label) when is_binary(label) and label != "",
    do: label

  defp toggle_label(_extra, field_label), do: field_label

  defp customize(%{customize: group}, form_id) when is_atom(group) and is_binary(form_id),
    do: %{group: group, to: "##{form_id}-form [data-group=#{group}] details"}

  defp customize(_extra, _form_id), do: nil

  @doc "A time of day in the design's field: 42px high on white, its digits in the mono type."
  def time_input(%{search: true} = assigns), do: super(assigns)

  def time_input(assigns) do
    assigns
    |> assign_new(:class, fn -> [@field, "h-[42px] px-[13px]", Components.mono_font()] end)
    |> super()
  end

  @doc """
  The stock file input without its line "Accepted: .pdf, audio/*": the ends of file names and MIME
  types are for the browser. The field's description says in words what a file may be.
  """
  def upload_file_input(assigns), do: assigns |> assign(:accept, nil) |> super()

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

  def alert(%{type: :error, inner_block: [_ | _]} = assigns) do
    ~H"""
    <div
      data-role="automation-refusal"
      role="alert"
      class="mt-[15px] flex items-start gap-2 rounded-[10px] border border-[#f0d5dc] bg-[#fdf4f6] px-3 py-2 text-xs leading-[1.45] font-semibold text-[#a23a52] [overflow-wrap:anywhere]"
    >
      <Components.glyph name="info" size={13} class="mt-[2px] flex-none" />
      <div class="min-w-0 flex-auto [&_p]:m-0">{render_slot(@inner_block)}</div>
    </div>
    """
  end

  def alert(assigns), do: super(assigns)

  @doc """
  A table that shows nothing, with a design icon in its tile. The stock piece draws its icon with
  gervaz's own `render_icon/1`, which knows heroicons only, so a design name (`"key"`, `"search"`)
  was an empty tile; this is the stock markup with the icon drawn through `icon/1`. A heroicon
  name still goes to the stock piece. Its button or link (a page past the last) is drawn as the
  stock one draws it.
  """
  def empty_state(%{icon: icon} = assigns) when is_binary(icon) do
    if Icons.path(icon) do
      design_empty_state(assigns)
    else
      super(assigns)
    end
  end

  def empty_state(assigns), do: super(assigns)

  @doc """
  The table's template switcher in the design's look: a segmented control of the templates'
  labels (Lanes, Board), the current one white and raised, instead of the stock tray of icons.
  Each press is the stock one, gervaz's `"switch_template"` to the table with the template's name.
  """
  def template_switcher(assigns) do
    assigns =
      assign(
        assigns,
        :options,
        Enum.map(assigns.switchable_templates, &%{value: &1.name(), label: &1.label()})
      )

    ~H"""
    <Components.segmented
      :if={length(@options) > 1}
      label={gettext("View")}
      event="switch_template"
      param="template"
      target={@myself}
      value={@current_template.name()}
      testid="workflows-view"
      options={@options}
    />
    """
  end

  defp design_empty_state(assigns) do
    assigns =
      assigns
      |> assign_new(:message, fn -> nil end)
      |> assign_new(:action_label, fn -> nil end)
      |> assign_new(:action_path, fn -> nil end)
      |> assign_new(:action_icon, fn -> nil end)
      |> assign_new(:action_click, fn -> nil end)

    ~H"""
    <div
      data-testid="table-empty"
      class="flex flex-col items-center justify-center gap-3 rounded-[16px] border border-[#ecebe6] bg-white px-4 py-14 text-center"
    >
      <span class="grid size-[52px] place-items-center rounded-[14px] bg-[#f2f1ec] text-[#a8a5a0]">
        <Components.glyph name={@icon} size={24} />
      </span>
      <div class="font-['Space_Grotesk'] text-[14px] font-bold text-[#17161a]">{@message}</div>
      <button
        :if={@action_click && @action_label}
        type="button"
        phx-click={@action_click}
        class="mt-1 inline-flex items-center gap-2 rounded-xl bg-[linear-gradient(140deg,#6d69e6,#4f4bcc)] px-[15px] py-[9px] text-[12.5px] font-bold text-white transition-opacity hover:opacity-95"
      >
        <.icon :if={@action_icon} name={@action_icon} class="size-4" />
        {@action_label}
      </button>
      <.link
        :if={is_nil(@action_click) && @action_path && @action_label}
        navigate={@action_path}
        class="mt-1 inline-flex items-center gap-2 rounded-xl bg-[linear-gradient(140deg,#6d69e6,#4f4bcc)] px-[15px] py-[9px] text-[12.5px] font-bold text-white transition-opacity hover:opacity-95"
      >
        <.icon :if={@action_icon} name={@action_icon} class="size-4" />
        {@action_label}
      </.link>
    </div>
    """
  end

  @doc """
  One choice as the design's row of plain cards, all in one row where the form is wider than 36rem
  and two to a row in a narrower place (a phone, the editor's 320 px Inspector): each
  its label over its note, the chosen one with the indigo border on a faint indigo ground, and a
  closed one greyed. Unlike `choice_cards/1` there is no radio ring. The design draws a
  workflow's level so. The radios are the stock ones, so the form reads them as it reads the
  stock control.

  A field whose `ui` names `extra %{look: :pills}` is drawn as the design's segments instead
  (`MishkaAutomationWeb.Components.segmented/1`): one grey track, the chosen one white and
  raised, as Capture on the Knowledge page draws its four kinds.

  An option's description may have more than one line, each drawn on its own. A field whose `ui` names
  `extra %{help: fun}` has a help under its choices that opens on a press or a key, closed at first;
  `fun` answers its `:title` and `:text`.
  """
  def segmented_control(%{extra: %{look: :pills}} = assigns) do
    assigns = choice_assigns(assigns)

    ~H"""
    <div
      id={@id}
      role="radiogroup"
      aria-labelledby={@label_id}
      data-role="gervaz-segmented-control"
      class="flex w-fit max-w-full gap-[3px] overflow-x-auto rounded-[10px] border border-[#ecebe6] bg-[#f6f5f2] p-[3px] [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
    >
      <label
        :for={{option, index} <- Enum.with_index(@options)}
        data-value={option.value}
        class={[
          "relative flex h-7 flex-none items-center whitespace-nowrap rounded-[7px] px-3 text-[11.5px] font-bold transition-[background] duration-150 max-[640px]:h-11",
          "text-[#5c5a54] has-checked:bg-white has-checked:text-[#17161a] has-checked:shadow-[0_1px_2px_rgba(30,28,24,0.08)] has-focus-visible:outline-2 has-focus-visible:outline-[#5b57d6]",
          (@disabled or option.disabled) && "cursor-not-allowed opacity-60",
          !(@disabled or option.disabled) && "cursor-pointer"
        ]}
      >
        <input
          type="radio"
          id={"#{@id}-#{index}"}
          name={@name}
          value={option.value}
          checked={option.value == @value}
          disabled={@disabled or option.disabled}
          class="absolute inset-0 m-0 size-full cursor-pointer appearance-none rounded-[7px] opacity-0 disabled:cursor-not-allowed"
        />
        {option.label}
      </label>
    </div>
    """
  end

  def segmented_control(assigns) do
    assigns = assigns |> choice_assigns() |> assign(:help, choice_help(assigns))

    ~H"""
    <div class="@container">
      <div
        id={@id}
        role="radiogroup"
        aria-labelledby={@label_id}
        data-role="gervaz-segmented-control"
        class="grid grid-cols-2 gap-2 @xl:grid-flow-col @xl:auto-cols-fr @xl:grid-cols-none"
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
            class="mt-0.5 flex flex-col gap-1.5 text-[11px] leading-[15px] font-medium text-[#6f6d68]"
          >
            <span :for={line <- String.split(option.description, "\n")} class="block">{line}</span>
          </span>
        </label>
      </div>
      <Components.help :if={@help} id={"#{@id}-help"} help={@help} testid="choice-help" />
    </div>
    """
  end

  # The help under a field's choices, given in words by its `ui` `extra %{help: fun}`.
  defp choice_help(%{extra: %{help: help}}) when is_function(help, 0), do: help.()
  defp choice_help(_assigns), do: nil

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
      "relative inline-block rounded-[9px] border border-[#e2e0d9] bg-white px-[11px] py-1.5 text-[12px] leading-[normal] font-bold text-[#3a382f] transition-colors",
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
      <span aria-hidden="true" class="hidden peer-checked:inline">✓ </span>{@label}
    </label>
    """
  end

  def checkbox(assigns), do: super(assigns)

  @doc """
  A `:relation` field's search-and-pick list (`mode :search_multi`) made read-only (`disabled`,
  the field's `readonly`): its picks as plain chips, with no search box, no remove and no hidden
  value, so a form that only shows something, such as a snapshot the builder looks at, offers no
  change. An enabled one is the stock picker. In both, a pick whose record is gone (a person whose
  account was deleted) says so, so whoever may change it knows what they take out.
  """
  def multi_select(%{disabled: true} = assigns) do
    picked = named_picks(assigns)

    assigns =
      assigns
      |> assign(:picked, Enum.map(assigns[:selected] || [], &Map.get(picked, to_string(&1), &1)))
      |> assign_new(:table_id, fn -> nil end)
      |> assign_new(:filter_name, fn -> assigns[:name] end)

    ~H"""
    <div
      id={"multi-select-#{@table_id}-#{@filter_name}"}
      data-role="gervaz-multi-selected"
      data-readonly="true"
      class="flex flex-wrap gap-[6px] py-1"
    >
      <span :if={@picked == []} class="text-[12px] font-medium text-[#6f6d68]">
        {gettext("No one picked")}
      </span>
      <span
        :for={label <- @picked}
        class="inline-flex items-center rounded-[7px] border border-[#ecebe6] bg-[#f7f6f3] px-[9px] py-[3px] text-[11px] font-semibold text-[#5c5a54]"
      >
        {label}
      </span>
    </div>
    """
  end

  def multi_select(assigns) do
    gone =
      for value <- assigns[:selected] || [],
          not is_map_key(named_picks(assigns), to_string(value)),
          do: {gettext("No longer here"), value}

    super(assign(assigns, :selected_options, (assigns[:selected_options] || []) ++ gone))
  end

  defp named_picks(assigns) do
    for list <- [assigns[:options], assigns[:selected_options]],
        {label, value} <- list || [],
        into: %{},
        do: {to_string(value), label}
  end

  @doc """
  A question with nothing to type (see `MishkaGervaz.Question`) as the design's confirm: 484px
  wide, a Space Grotesk title and the design's buttons. It keeps the stock question's keyboard
  focus hook, its Escape and backdrop, and its tone colours. A question that asks for a word to
  type is the stock one.
  """
  def question(%{answer: answer} = assigns) when is_binary(answer), do: super(assigns)

  def question(assigns) do
    assigns =
      assigns
      |> assign_new(:tone, fn -> :danger end)
      |> assign_new(:body, fn -> nil end)
      |> assign_new(:confirm_label, fn -> nil end)
      |> assign_new(:loading_label, fn -> nil end)
      |> assign_new(:cancel_label, fn -> nil end)
      |> assign_new(:target, fn -> nil end)

    assigns =
      assigns
      |> assign(:confirm_label, assigns.confirm_label || dgettext("mishka_gervaz", "Confirm"))
      |> assign(:loading_label, assigns.loading_label || dgettext("mishka_gervaz", "Working…"))
      |> assign(:cancel_label, assigns.cancel_label || dgettext("mishka_gervaz", "Cancel"))

    ~H"""
    <div
      id={@id}
      data-role="gervaz-question"
      data-tone={@tone}
      phx-hook="MishkaGervaz.UIAdapters.Tailwind.QuestionFocus"
      data-focus={"#" <> @id <> "-focus"}
      phx-window-keydown={@on_cancel}
      phx-key="escape"
      phx-target={@target}
      class="fixed inset-0 z-[60] flex items-center justify-center px-6 py-8 max-[640px]:items-end max-[640px]:p-0"
    >
      <div
        id={@id <> "-backdrop"}
        aria-hidden="true"
        phx-click={@on_cancel}
        phx-target={@target}
        class="absolute inset-0 bg-[rgba(23,22,26,0.42)]"
      />
      <form
        id={@id <> "-dialog"}
        role="alertdialog"
        aria-modal="true"
        aria-labelledby={@id <> "-title"}
        aria-describedby={@body && @id <> "-body"}
        phx-submit={@on_confirm}
        phx-target={@target}
        class="relative w-[484px] max-w-full rounded-[18px] bg-white px-[22px] pt-[22px] pb-[18px] shadow-[0_30px_80px_rgba(23,22,26,0.32)] max-[640px]:w-full max-[640px]:rounded-b-none"
      >
        <.focus_wrap id={@id <> "-focus"}>
          <h2
            id={@id <> "-title"}
            class={[
              Components.space_font(),
              "m-0 min-w-0 text-[17px] leading-[1.45] font-semibold break-words text-[#17161a] [overflow-wrap:anywhere]"
            ]}
          >
            {@title}
          </h2>
          <p
            :if={@body}
            id={@id <> "-body"}
            class="m-0 mt-[7px] min-w-0 text-[12.5px] leading-[1.6] font-medium break-words text-[#5c5a54] [overflow-wrap:anywhere]"
          >
            {@body}
          </p>
          <div class="mt-[18px] flex justify-end gap-2 max-[640px]:flex-col-reverse">
            <button
              type="button"
              data-role="gervaz-question-cancel"
              phx-click={@on_cancel}
              phx-target={@target}
              class="h-10 cursor-pointer rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] leading-[normal] font-bold text-[#3a382f] transition-colors hover:bg-[#f7f6f3] max-[640px]:min-h-[48px]"
            >
              {@cancel_label}
            </button>
            <button
              type="submit"
              data-role="gervaz-question-confirm"
              phx-disable-with={@loading_label}
              class={[
                "h-10 cursor-pointer rounded-[11px] border-0 px-[17px] text-[13px] leading-[normal] font-bold text-white max-[640px]:min-h-[48px]",
                question_tone(@tone)
              ]}
            >
              {@confirm_label}
            </button>
          </div>
        </.focus_wrap>
      </form>
    </div>
    """
  end

  defp question_tone(:warn), do: "bg-[#a5691a] hover:bg-[#8a5a00]"
  defp question_tone(:danger), do: "bg-[#b3445c] hover:bg-[#9c3a50]"
  defp question_tone(_info), do: "bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] hover:opacity-95"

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
