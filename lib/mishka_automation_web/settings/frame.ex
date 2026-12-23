# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Frame do
  # NarratorDoc matches words inside others ("plugin" and "providers"), not a doc that restates the name.
  # credo:disable-for-next-line ExSlop.Check.Readability.NarratorDoc
  @moduledoc """
  The pieces the parts of the Settings page (#31) and its Connection, Provider and Plugin pages
  share, as the design draws them: a part's card with its head (`part/1`), a tile in one of the
  design's six colours (`tile/1`), the on/off switch (`switch/1`), the rows of facts (`facts/1`),
  a number tile (`stat/1`), a muted line under a card (`note/1`), a pill with a dot (`pill/1`) and
  a number with its thousands marked (`number/1`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components

  @given [:id, :part, :record, :context]

  @doc """
  A part's socket with what the page hands every part (`MishkaCmsCoreWeb.Live.Admin.LivePage`):
  its `id`, its `part`, the `record` it shows and the page's `context`.
  """
  @spec given(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def given(socket, assigns), do: assign(socket, Map.take(assigns, @given))

  @doc """
  A part's `update/2` for what the page hands it: `given/2`, then the part's own `fresh` read of
  what it shows, once: while its assign `key` is still `nil` (`mount/1` puts it so), never again
  on a later update.
  """
  @spec open(Phoenix.LiveView.Socket.t(), map(), atom(), (Phoenix.LiveView.Socket.t() ->
                                                            Phoenix.LiveView.Socket.t())) ::
          Phoenix.LiveView.Socket.t()
  def open(socket, assigns, key, fresh) do
    given = given(socket, assigns)

    case given.assigns[key] do
      nil -> fresh.(given)
      _read -> given
    end
  end

  @doc """
  A part's card: the title (Space Grotesk, 16px), the line under it and the `tools` on the right,
  then the body. `flush` draws the head padded and the body edge to edge, for a table, its head
  18px from the top (`flush_top` 16 on a record page's cards). The title
  takes the width its words need and the tools move under it when they do not fit; `wide` gives
  the title at least 380px and keeps the tools at the top beside it. `sample` puts the "Sample"
  chip (`MishkaAutomationWeb.Components.sample_chip/1`) after the title, its words saying what
  makes the part real.
  """
  attr(:title, :string, required: true)
  attr(:sub, :string, default: nil)
  attr(:sample, :string, default: nil)
  attr(:flush, :boolean, default: false)
  attr(:flush_top, :integer, default: 18, values: [16, 18])
  attr(:wide, :boolean, default: false)
  attr(:class, :any, default: nil)
  attr(:testid, :string, default: nil)

  attr(:id, :string,
    default: nil,
    doc: "what an address may end with to open the page at this part"
  )

  slot(:tools)
  slot(:inner_block)

  def part(assigns) do
    ~H"""
    <section
      id={@id}
      class={[
        @id && "scroll-mt-24",
        "rounded-2xl border border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]",
        (@flush && "overflow-hidden") || "p-5",
        @class
      ]}
      data-testid={@testid}
    >
      <div class={[
        "flex flex-wrap justify-between gap-2.5",
        (@wide && "items-start") || "items-center",
        @flush && ["px-5 pb-3", (@flush_top == 16 && "pt-4") || "pt-[18px]"]
      ]}>
        <div class={["min-w-0", @wide && "flex-[1_1_380px]"]}>
          <h2 class={[
            "m-0 text-base font-semibold tracking-[-0.01em] text-[#17161a]",
            @sample && "flex flex-wrap items-center gap-2",
            Components.space_font()
          ]}>
            {@title}
            <Components.sample_chip
              :if={@sample}
              title={@sample}
              testid={(@testid && @testid <> "-sample") || "sample-chip"}
            />
          </h2>
          <div :if={@sub} class="mt-[3px] text-xs font-medium text-[#6f6d68]">{@sub}</div>
        </div>
        <div :if={@tools != []} class="flex min-w-0 max-w-full flex-wrap items-center gap-2">
          {render_slot(@tools)}
        </div>
      </div>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc "A square tile in one of the design's colours (`:l`, `:g`, `:b`, `:a`, `:r`, `:n`), with an icon or a letter."
  attr(:tone, :atom, default: :l)
  attr(:icon, :string, default: nil)
  attr(:letter, :string, default: nil)
  attr(:size, :integer, default: 32)
  attr(:radius, :string, default: "rounded-[9px]")
  attr(:class, :any, default: nil)

  def tile(assigns) do
    ~H"""
    <span
      class={[
        "flex flex-none items-center justify-center",
        @radius,
        tone(@tone),
        @letter && ["font-semibold", Components.space_font()],
        @class
      ]}
      style={"width: #{@size}px; height: #{@size}px" <> letter_size(@letter, @size)}
    >
      <Components.glyph :if={@icon} name={@icon} size={div(@size, 2)} />
      {@letter}
    </span>
    """
  end

  defp letter_size(nil, _size), do: ""
  defp letter_size(_letter, size) when size >= 32, do: "; font-size: 15px"
  defp letter_size(_letter, _size), do: "; font-size: 14px"

  @doc "The classes of a tile's colour."
  @spec tone(atom()) :: String.t()
  def tone(:l), do: "bg-[#eeedfb] text-[#4f4bcc]"
  def tone(:g), do: "bg-[#e9f6ef] text-[#177a53]"
  def tone(:b), do: "bg-[#eef1fb] text-[#3d55b8]"
  def tone(:a), do: "bg-[#fbf0e3] text-[#8a5a00]"
  def tone(:r), do: "bg-[#fbeef1] text-[#a23a52]"
  def tone(_n), do: "bg-[#f2f1ec] text-[#5c5a54]"

  @doc """
  The on/off switch: a 38 by 22 track, green when on, with a white knob. A `<button>` with
  `aria-pressed`; `rest` carries `phx-click` and its values.
  """
  attr(:on, :boolean, required: true)
  attr(:label, :string, required: true)
  attr(:disabled, :boolean, default: false)
  attr(:rest, :global)

  def switch(assigns) do
    ~H"""
    <button
      type="button"
      aria-pressed={to_string(@on)}
      aria-label={@label}
      title={@label}
      disabled={@disabled}
      class={[
        "relative h-[22px] w-[38px] flex-none cursor-pointer rounded-[11px] border-0 p-0 transition-colors disabled:cursor-not-allowed disabled:opacity-60",
        (@on && "bg-[#1f9d6b]") || "bg-[#d6d4cd]"
      ]}
      {@rest}
    >
      <span class={[
        "absolute top-[3px] h-4 w-4 rounded-full bg-white shadow-[0_1px_2px_rgba(0,0,0,0.2)] transition-[left]",
        (@on && "left-[19px]") || "left-[3px]"
      ]}></span>
    </button>
    """
  end

  @doc "A pill with a dot, in a tone of `MishkaAutomationWeb.Design` (`:ok`, `:warn`, `:bad`, `:info`, `:mute`); `pulse` makes the dot pulse."
  attr(:tone, :atom, required: true)
  attr(:label, :string, required: true)
  attr(:big, :boolean, default: false)
  attr(:pulse, :boolean, default: false, doc: "the dot pulses, in an `:ok` or `:info` tone")
  attr(:testid, :string, default: nil)

  def pill(assigns) do
    assigns = assign(assigns, :classes, MishkaAutomationWeb.Design.tone(assigns.tone))

    ~H"""
    <span
      class={[
        "inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] text-[10.5px] font-bold",
        (@big && "px-[11px] py-1") || "px-[9px] py-[3px]",
        @classes.bg,
        @classes.fg
      ]}
      data-testid={@testid}
    >
      <span class={[
        "flex-none rounded-full",
        (@big && "h-[7px] w-[7px]") || "h-1.5 w-1.5",
        @classes.dot,
        @pulse && pulse(@tone)
      ]}></span>
      {@label}
    </span>
    """
  end

  defp pulse(:ok), do: "mk-pulse-g"
  defp pulse(:info), do: "mk-pulse-i"
  defp pulse(_tone), do: nil

  @doc "Rows of facts: each `{key, value}` with a line above it, the value bold on the right."
  attr(:rows, :list, required: true)
  attr(:mono, :list, default: [], doc: "the keys whose value is in the mono type")
  attr(:testid, :string, default: nil)

  def facts(assigns) do
    ~H"""
    <div class="mt-3 flex flex-col" data-testid={@testid}>
      <div
        :for={{key, value} <- @rows}
        class="flex items-baseline justify-between gap-3.5 border-t border-[#f0efea] py-[9px]"
      >
        <span class="flex-none text-xs font-medium text-[#6f6d68]">{key}</span>
        <span class={[
          "min-w-0 text-right text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]",
          key in @mono && Components.mono_font()
        ]}>
          {value}
        </span>
      </div>
    </div>
    """
  end

  @doc """
  A number tile at the top of a record's page: its name, the number, a note. `compact` draws the
  number a size smaller on one line of its own, as a Library page's tiles are. `sample` puts the
  "Sample" chip beside its name, its words saying what makes the number real.
  """
  attr(:label, :string, required: true)
  attr(:sample, :string, default: nil)
  attr(:value, :any, required: true)
  attr(:note, :string, default: nil)
  attr(:tone, :atom, default: nil)
  attr(:compact, :boolean, default: false)
  attr(:testid, :string, default: nil)

  def stat(assigns) do
    ~H"""
    <div
      class="rounded-2xl border border-[#ecebe6] bg-white px-4 py-3.5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid={@testid}
    >
      <div :if={!@sample} class="text-[10.5px] font-bold text-[#6f6d68]">{@label}</div>
      <div :if={@sample} class="flex items-center justify-between gap-2">
        <span class="min-w-0 truncate text-[10.5px] font-bold text-[#6f6d68]">{@label}</span>
        <Components.sample_chip
          title={@sample}
          class="py-0! text-[10px]! leading-[13px]!"
          testid={(@testid && @testid <> "-sample") || "sample-chip"}
        />
      </div>
      <div class={[
        "font-semibold tracking-[-0.02em]",
        (@compact && "mt-1 h-[27px] overflow-hidden text-[22px] leading-[27px]") ||
          "mt-[5px] text-2xl",
        Components.space_font(),
        (@tone == :bad && "text-[#a23a52]") || "text-[#17161a]"
      ]}>
        {@value}
      </div>
      <div :if={@note} class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68]">{@note}</div>
    </div>
    """
  end

  @doc "The muted line under a card's body."
  attr(:class, :any, default: "mt-3")
  attr(:testid, :string, default: nil)
  slot(:inner_block, required: true)

  def note(assigns) do
    ~H"""
    <p class={["mb-0 text-[11.5px] font-medium text-[#6f6d68]", @class]} data-testid={@testid}>
      {render_slot(@inner_block)}
    </p>
    """
  end

  @doc "The line that says who switched something off and why (`t:MishkaAutomation.Settings.Why.t/0`), or nil when nobody is known and no reason was given."
  @spec why_line(map() | nil) :: String.t() | nil
  def why_line(%{"reason" => reason, "by" => by})
      when reason not in [nil, ""] and by not in [nil, ""],
      do: gettext("Switched off by {$by}: {$reason}", by: by, reason: reason)

  def why_line(%{"reason" => reason}) when reason not in [nil, ""],
    do: gettext("Why: {$reason}", reason: reason)

  def why_line(%{"by" => by}) when by not in [nil, ""],
    do: gettext("Switched off by {$by}.", by: by)

  def why_line(_why), do: nil

  @doc "A number with a comma between its thousands, as the design writes them (14,194)."
  @spec number(integer()) :: String.t()
  def number(value) when is_integer(value) and value < 0, do: "-" <> number(-value)

  def number(value) when is_integer(value) do
    value
    |> Integer.to_string()
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end
end
