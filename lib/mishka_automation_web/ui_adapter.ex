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
