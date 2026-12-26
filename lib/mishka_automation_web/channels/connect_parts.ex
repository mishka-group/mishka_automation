# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.ConnectParts do
  @moduledoc """
  What the Connect page of a chat platform draws (#61, design board Connect), every word of it from
  the platform's guide (`MishkaAutomation.Channels.Platform.Guide`) and the account's row:

    * `cards/1`: the installed platforms, each with how its messages arrive, what is pasted and how far
      its steps are;
    * `step/1`: one step on the line, Done, Now or Next, with what its kind needs;
    * `hears/1`, `proof/1`, `after_it/1` and `foot/1`: the column on the right and the line under it.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaAutomationWeb.Components,
    only: [action_button: 1, card: 1, chip: 1, glyph: 1, mono_font: 0, space_font: 0]

  alias MishkaAutomation.Resources.Changes.ChannelAccountStep
  alias MishkaAutomationWeb.FieldTypes.SecretFields
  alias MishkaAutomationWeb.Routes
  alias Phoenix.LiveView.JS

  @tiles [
    "bg-[#eef1fb] text-[#3d55b8]",
    "bg-[#e9f6ef] text-[#177a53]",
    "bg-[#eeedfb] text-[#4f4bcc]"
  ]

  @doc """
  How far the accounts of one platform are, for its card: the step of the one being connected,
  connected, or not started. `steps` is how many steps its guide has.
  """
  @spec progress([MishkaAutomation.ChannelAccount.t()], non_neg_integer()) ::
          {:step, pos_integer(), pos_integer()} | :connected | :none
  def progress(accounts, steps) do
    connecting = Enum.find(accounts, &(&1.state == :connecting and &1.step > 0))
    live? = Enum.any?(accounts, &(&1.state in [:connected, :paused, :failing]))

    cond do
      connecting -> {:step, connecting.step + 1, steps}
      live? -> :connected
      true -> :none
    end
  end

  attr(:progress, :any, required: true)
  attr(:testid, :string, default: nil)

  @doc "How far connecting is, as a pill."
  def progress_pill(assigns) do
    ~H"""
    <span
      class={[
        "inline-flex flex-none items-center rounded-full px-[9px] py-[3px] text-[11px] leading-[1.45] font-bold whitespace-nowrap",
        tone(@progress)
      ]}
      data-testid={@testid}
    >
      {said(@progress)}
    </span>
    """
  end

  defp tone(:connected), do: "bg-[#edf7f1] text-[#177a53]"
  defp tone(:none), do: "bg-[#f2f1ec] text-[#5c5a54]"
  defp tone(_step), do: "bg-[#f2f1fc] text-[#4f4bcc]"

  defp said(:connected), do: gettext("connected")
  defp said(:none), do: gettext("not started")
  defp said({:step, at, of}), do: gettext("step {$at} of {$of}", at: at, of: of)

  attr(:platforms, :list, required: true, doc: "`%{info:, guide:, way:, progress:}` of each")
  attr(:key, :string, required: true)

  @doc "The installed platforms as cards, the chosen one marked."
  def cards(assigns) do
    ~H"""
    <div class="grid grid-cols-1 gap-[14px] min-[760px]:grid-cols-3" data-testid="connect-platforms">
      <.link
        :for={{platform, index} <- Enum.with_index(@platforms)}
        patch={Routes.channel_connect_path(platform.info.key)}
        aria-current={platform.info.key == @key && "true"}
        data-testid="connect-platform"
        data-platform={platform.info.key}
        class={[
          "mk-card flex flex-col rounded-2xl border px-4 py-[15px] text-[#1b1a18] no-underline",
          if(platform.info.key == @key,
            do: "border-[#5b57d6] bg-[#faf9ff] shadow-[0_0_0_3px_rgba(109,105,230,0.14)]",
            else: "border-[#ecebe6] bg-white shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
          )
        ]}
      >
        <span class="flex items-center gap-[11px]">
          <.letter info={platform.info} index={index} />
          <span class="min-w-0 flex-auto">
            <span class={["block text-base font-semibold text-[#17161a]", space_font()]}>
              {platform.info.label}
            </span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{platform.guide.arrive}</span>
          </span>
          <.progress_pill progress={platform.progress} testid="connect-platform-state" />
        </span>
        <span class="mt-[11px] block text-xs font-medium text-[#5c5a54]">
          {gettext("You paste:")}
          <span class="font-bold text-[#17161a]">{platform.guide.paste}</span>
        </span>
        <span class="mt-[9px] flex flex-wrap gap-1.5">
          <.chip>{platform.way.open}</.chip>
          <.chip>{platform.guide.time}</.chip>
        </span>
      </.link>
    </div>
    """
  end

  attr(:info, :any, required: true)
  attr(:index, :integer, default: 0)

  @doc "The first letter of a platform on its tile."
  def letter(assigns) do
    assigns = assign(assigns, :tone, Enum.at(@tiles, rem(assigns.index, length(@tiles))))

    ~H"""
    <span
      aria-hidden="true"
      class={[
        "flex size-[38px] flex-none items-center justify-center rounded-[11px] text-base font-semibold",
        space_font(),
        @tone
      ]}
    >
      {String.first(@info.label)}
    </span>
    """
  end

  attr(:step, :any, required: true)
  attr(:index, :integer, required: true)
  attr(:last?, :boolean, required: true)
  attr(:account, :any, required: true)
  attr(:rooms, :any, required: true, doc: "the stream of its rooms")

  attr(:busy, :any,
    default: nil,
    doc: "`:checking` or `:setting_up`, while the platform is asked"
  )

  attr(:refused, :string, default: nil, doc: "why the platform could not be told the address")
  slot(:form, doc: "the form of a `:fields` step")

  @doc "One step of connecting, on the line of steps."
  def step(assigns) do
    %{account: account, index: index, step: step} = assigns
    at = place(account, index)

    assigns =
      assign(assigns,
        at: at,
        shown?: at in [:done, :now],
        found: (at != :next && account.found[to_string(index)]) || [],
        ready?: at == :now and ChannelAccountStep.ready?(step, account)
      )

    ~H"""
    <li class="flex gap-[14px]" data-testid="connect-step" data-at={@at} data-kind={@step.kind}>
      <div class="flex flex-col items-center" aria-hidden="true">
        <span class={[
          "flex size-[30px] flex-none items-center justify-center rounded-full border-2 text-xs font-extrabold transition-colors duration-300",
          ring(@at)
        ]}>
          {if @at == :done, do: "✓", else: @index + 1}
        </span>
        <span class={[
          "my-1 w-0.5 flex-auto transition-colors duration-300",
          line(@at, @last?)
        ]}></span>
      </div>
      <div class="min-w-0 flex-auto pb-[18px]">
        <div class="flex flex-wrap items-center gap-2">
          <span class="text-sm font-bold text-[#17161a]">{@step.title}</span>
          <span class={[
            "inline-flex rounded-full px-[9px] py-0.5 text-[11px] leading-[1.45] font-bold",
            pill(@at)
          ]}>
            {word(@at)}
          </span>
        </div>
        <p class="m-0 mt-[3px] text-[12.5px] leading-[1.5] font-medium text-[#6f6d68]">
          {@step.text}
          <a
            :if={@step.link && @at != :next}
            href={@step.link.to}
            target="_blank"
            rel="noopener"
            class="font-bold text-[#4f4bcc]"
            data-testid="connect-link"
          >
            {@step.link.text}
          </a>
        </p>

        <div :if={@step.kind == :fields and @shown?} class="mt-2.5">
          {if @at == :now and not @ready?, do: render_slot(@form)}
          <.locked :if={@at == :done or @ready?} step={@step} account={@account} />
        </div>

        <.code
          :if={@step.code && @shown?}
          step={@step}
          id={"connect-code-#{@index}"}
          short?={@at == :done}
        />
        <.rooms :if={@step.kind == :rooms and @shown?} rooms={@rooms} />

        <div
          :if={@at == :now and @step.kind == :auto and @busy == :setting_up}
          role="status"
          class="mt-2.5 flex items-center gap-[9px] text-xs font-semibold text-[#4f4bcc]"
          data-testid="connect-busy"
        >
          <span class="size-[13px] animate-spin rounded-full border-2 border-[#dcdaf7] border-t-[#5b57d6]"></span>
          {@step.busy}
        </div>

        <div
          :if={@at == :now and @refused}
          role="alert"
          class="mt-2.5 text-[12px] font-bold text-[#a23a52]"
          data-testid="connect-refused"
        >
          {@refused}
        </div>

        <div
          :if={@at == :now and @step.kind == :wait and not @ready?}
          role="status"
          class="mt-2.5 flex flex-wrap items-center gap-[9px] rounded-[11px] border border-[#f0e1b8] bg-[#fffdf6] px-[11px] py-2 text-xs font-semibold text-[#6b4a00]"
          data-testid="connect-waiting"
        >
          <span class="mk-pulse-a size-2 rounded-full bg-[#e0a23a]"></span>
          <span class="flex-auto">{@step.waiting}</span>
          <button
            :if={@step.help != []}
            type="button"
            phx-click="help"
            class="cursor-pointer border-0 bg-transparent p-0 text-[11.5px] font-extrabold text-[#8a5a00] underline"
            data-testid="connect-help"
          >
            {gettext("Nothing arrives?")}
          </button>
        </div>

        <ul
          :if={checks(@step, @found, @at, @ready?) != []}
          class="m-0 mt-2.5 flex list-none flex-col gap-[5px] p-0"
          data-testid="connect-found"
        >
          <li
            :for={said <- checks(@step, @found, @at, @ready?)}
            class="mk-in flex items-center gap-2 text-xs font-semibold text-[#177a53]"
          >
            <span class="size-[7px] flex-none rounded-full bg-[#1f9d6b]"></span>{said}
          </li>
        </ul>

        <div :if={@at == :now} class="mt-3 flex flex-wrap gap-2">
          <.go
            step={@step}
            ready?={@ready?}
            busy={@busy}
            refused={@refused}
            last?={@last?}
            index={@index}
          />
          <.action_button
            :if={@index > 0}
            phx-click="back"
            phx-disable-with={gettext("Back")}
            data-testid="connect-back"
          >
            {gettext("Back")}
          </.action_button>
        </div>
      </div>
    </li>
    """
  end

  defp place(%{state: :connecting, step: step}, index) when index == step, do: :now
  defp place(%{state: :connecting, step: step}, index) when index > step, do: :next
  defp place(_past_or_connected, _index), do: :done

  # The one button that goes on: the form's own, a try again, or the step's words.
  defp go(%{step: %{kind: :fields}, ready?: false} = assigns) do
    ~H"""
    <.action_button
      variant={:primary}
      type="submit"
      form={"connect-keys-#{@index}-form"}
      class="h-9! text-[12.5px]!"
      phx-disable-with={gettext("Checking…")}
      data-testid="connect-check"
    >
      {gettext("Check it")}
    </.action_button>
    """
  end

  defp go(%{step: %{kind: :auto}, refused: refused} = assigns) when is_binary(refused) do
    ~H"""
    <.action_button
      variant={:primary}
      phx-click="set_up"
      class="h-9! text-[12.5px]!"
      data-testid="connect-again"
    >
      {gettext("Try again")}
    </.action_button>
    """
  end

  defp go(%{ready?: true} = assigns) do
    ~H"""
    <.action_button
      variant={:primary}
      phx-click="next"
      class="h-9! text-[12.5px]!"
      phx-disable-with={@step.button || gettext("Next")}
      data-testid="connect-next"
    >
      {@step.button || gettext("Next")}
    </.action_button>
    """
  end

  defp go(assigns), do: ~H""

  defp checks(_step, _found, :next, _ready?), do: []
  defp checks(%{kind: :wait, got: got}, _found, :done, _ready?) when is_binary(got), do: [got]
  defp checks(%{kind: :wait, got: got}, _found, :now, true) when is_binary(got), do: [got]
  defp checks(_step, found, _at, _ready?), do: found

  defp ring(:done), do: "border-[#1f9d6b] bg-[#1f9d6b] text-white"
  defp ring(:now), do: "mk-pulse-i border-[#5b57d6] bg-[#5b57d6] text-white"
  defp ring(:next), do: "border-[#dcdad3] bg-white text-[#6f6d68]"

  defp line(_at, true), do: "bg-transparent"
  defp line(:done, _last?), do: "bg-[#1f9d6b]"
  defp line(_at, _last?), do: "bg-[#e6e4de]"

  defp pill(:done), do: "bg-[#edf7f1] text-[#177a53]"
  defp pill(:now), do: "bg-[#f2f1fc] text-[#4f4bcc]"
  defp pill(:next), do: "bg-[#f2f1ec] text-[#5c5a54]"

  defp word(:done), do: gettext("Done")
  defp word(:now), do: gettext("Now")
  defp word(:next), do: gettext("Next")

  attr(:step, :any, required: true)
  attr(:account, :any, required: true)

  # What was typed once it is sealed: its ends, and never the rest.
  defp locked(assigns) do
    ~H"""
    <dl class="m-0 flex flex-col gap-2.5" data-testid="connect-locked">
      <div :for={field <- @step.fields}>
        <dt class="text-[11.5px] leading-[1.45] font-bold text-[#5c5a54]">{field.label}</dt>
        <dd class={[
          "m-0 mt-1 flex h-10 items-center gap-2 rounded-[11px] border border-[#ecebe6] bg-[#faf9f6] px-3 text-xs text-[#3a382f]",
          mono_font()
        ]}>
          <.glyph name="key" size={14} />
          <span class="min-w-0 flex-auto truncate" dir="ltr">
            {@account.hints[field.key] || "••••••••"}
          </span>
          <.chip class="px-[7px]! py-px! text-[10px]!">
            {if is_map_key(@account.settings, field.key),
              do: SecretFields.sealed(false),
              else: gettext("sealed")}
          </.chip>
        </dd>
      </div>
    </dl>
    """
  end

  attr(:step, :any, required: true)
  attr(:id, :string, required: true)

  attr(:short?, :boolean,
    required: true,
    doc: "a done step shows its first lines; Copy takes all"
  )

  defp code(assigns) do
    ~H"""
    <div class="mt-2.5 rounded-xl bg-[#17161a] px-[13px] py-[11px]">
      <div class="flex items-center justify-between gap-2.5">
        <span class="text-[10.5px] font-bold text-[#a5a1ff]">{@step.code_title}</span>
        <button
          id={@id}
          type="button"
          phx-hook="CopyToClipboard"
          data-copy={@step.code}
          data-testid={@id}
          class="group inline-flex cursor-pointer items-center gap-1.5 rounded-[7px] border border-white/16 bg-transparent px-2 py-0.5 text-[10.5px] font-bold text-white"
        >
          <.glyph name="copy" size={11} />
          <span class="group-data-[copied]:hidden">{gettext("Copy")}</span>
          <span class="hidden group-data-[copied]:inline">{gettext("Copied")}</span>
        </button>
      </div>
      <div
        dir="ltr"
        class={[
          "mt-[7px] text-[11.5px] leading-[1.6] [overflow-wrap:anywhere] whitespace-pre-wrap text-[#e8e6f0]",
          @short? && "line-clamp-3",
          mono_font()
        ]}
        phx-no-format
      >{@step.code}</div>
    </div>
    """
  end

  attr(:rooms, :any, required: true)

  defp rooms(assigns) do
    ~H"""
    <ul
      id="connect-rooms"
      phx-update="stream"
      class="m-0 mt-2.5 flex list-none flex-col gap-1.5 p-0"
      data-testid="connect-rooms"
    >
      <li
        id="connect-rooms-none"
        class="hidden text-xs font-semibold text-[#6f6d68] only:block"
      >
        {gettext("No room yet. One appears here with its first message.")}
      </li>
      <li
        :for={{id, room} <- @rooms}
        id={id}
        class="mk-in flex flex-wrap items-center gap-2.5 rounded-[11px] bg-[#faf9f6] py-[7px] ps-[11px] pe-2"
        data-testid="connect-room"
      >
        <span class="min-w-0 flex-[1_1_180px]">
          <span class="block truncate text-[12.5px] font-bold text-[#17161a]">{name(room)}</span>
          <span class="block text-[11px] font-medium text-[#6f6d68]">{kind(room.kind)}</span>
        </span>
        <.chip>{room.lives_here || gettext("No team yet")}</.chip>
        <.action_button
          phx-click="room"
          phx-value-id={room.id}
          data-testid="connect-room-team"
          data-room={room.id}
        >
          {if room.lives_here, do: gettext("Change"), else: gettext("Pick its team")}
        </.action_button>
      </li>
    </ul>
    """
  end

  @doc "What a room is called on a page."
  @spec name(MishkaAutomation.ChannelRoom.t()) :: String.t()
  def name(%{kind: :direct, name: name}) when is_binary(name),
    do: gettext("Private chat with {$name}", name: name)

  def name(%{kind: :direct}), do: gettext("A private chat")
  def name(%{name: name}) when is_binary(name), do: name
  def name(%{external_id: id}), do: id

  @doc "What kind of place a room is."
  @spec kind(:direct | :group | :channel) :: String.t()
  def kind(:direct), do: gettext("a private chat")
  def kind(:group), do: gettext("a group")
  def kind(:channel), do: gettext("a channel")

  attr(:guide, :any, required: true)
  attr(:way, :any, required: true)

  @doc "What the bot will hear, and the choice of its ways when the platform has more than one."
  def hears(assigns) do
    assigns = assign(assigns, :choice?, match?([_one, _two | _rest], assigns.guide.ways))

    ~H"""
    <.card body_class="p-5" testid="connect-hears">
      <h2 class={["m-0 text-base font-semibold text-[#17161a]", space_font()]}>
        {gettext("What this bot will hear")}
      </h2>
      <p class="m-0 mt-[3px] text-xs font-medium text-[#6f6d68]">
        {if @choice?,
          do:
            gettext(
              "You choose. The first way is the default, and you can change it later in the settings of the bot."
            ),
          else:
            gettext(
              "Only what is meant for it. This is fixed by how it is connected, not by a promise."
            )}
      </p>
      <div
        :if={@choice?}
        role="radiogroup"
        aria-label={gettext("How much the bot hears")}
        class="mt-3 flex flex-col gap-[7px]"
      >
        <button
          :for={{way, index} <- Enum.with_index(@guide.ways)}
          type="button"
          role="radio"
          aria-checked={to_string(way.key == @way.key)}
          phx-click={way.key != @way.key && JS.push("listen", value: %{way: way.key})}
          data-testid="connect-way"
          data-way={way.key}
          class={[
            "mk-card flex items-start gap-2.5 rounded-xl border px-3 py-2.5 text-start text-[#1b1a18]",
            if(way.key == @way.key,
              do: "border-[#5b57d6] bg-[#faf9ff]",
              else: "cursor-pointer border-[#ecebe6] bg-white"
            )
          ]}
        >
          <span class={[
            "mt-px size-4 flex-none rounded-full bg-white",
            if(way.key == @way.key,
              do: "border-[5px] border-[#5b57d6]",
              else: "border-2 border-[#cfcdc6]"
            )
          ]}></span>
          <span class="min-w-0 flex-auto">
            <span class="flex flex-wrap items-center gap-[7px] text-[12.5px] font-bold text-[#17161a]">
              {way.title}
              <span
                :if={index == 0}
                class="rounded-full bg-[#f2f1ec] px-2 py-px text-[11px] font-bold text-[#5c5a54]"
              >
                {gettext("default")}
              </span>
            </span>
            <span class="mt-0.5 block text-[11.5px] font-medium text-[#6f6d68]">{way.text}</span>
          </span>
        </button>
      </div>
      <ul class="m-0 mt-3 flex list-none flex-col gap-1.5 p-0">
        <li
          :for={heard <- @way.hears}
          class="flex items-center justify-between gap-2 rounded-[11px] bg-[#faf9f6] px-[11px] py-2"
          data-testid="connect-heard"
        >
          <span class="text-[12.5px] font-semibold text-[#17161a]">{heard.text}</span>
          <span class={[
            "flex-none rounded-full px-[9px] py-0.5 text-[11px] font-bold whitespace-nowrap",
            answer_tone(heard.answer)
          ]}>
            {answer(heard.answer)}
          </span>
        </li>
      </ul>
      <div
        :if={@way.needs}
        class="mk-in mt-2.5 rounded-[10px] border border-[#f3e3b8] bg-[#fdf8ea] px-[11px] py-2 text-[11.5px] leading-[1.5] font-semibold text-[#6b4a00]"
        data-testid="connect-needs"
      >
        {@way.needs}
      </div>
    </.card>
    """
  end

  defp answer(:yes), do: gettext("Yes")
  defp answer(:no), do: gettext("No")
  defp answer(:never), do: gettext("Never")
  defp answer(:dropped), do: gettext("Read, then dropped")

  defp answer_tone(:yes), do: "bg-[#edf7f1] text-[#177a53]"
  defp answer_tone(:no), do: "bg-[#f2f1ec] text-[#5c5a54]"
  defp answer_tone(:never), do: "bg-[#fbeef1] text-[#a23a52]"
  defp answer_tone(:dropped), do: "bg-[#fdf3dc] text-[#8a5a00]"

  attr(:guide, :any, required: true)

  @doc "How a request of the platform is known to be real."
  def proof(assigns) do
    ~H"""
    <.card body_class="p-5" testid="connect-proof">
      <div class="flex items-center gap-2.5">
        <span class="flex size-8 flex-none items-center justify-center rounded-[10px] bg-[#e9f6ef] text-[#177a53]">
          <.glyph name="shield" size={16} />
        </span>
        <h2 class={["m-0 text-base font-semibold text-[#17161a]", space_font()]}>
          {gettext("How we know a request is real")}
        </h2>
      </div>
      <p class="m-0 mt-[9px] text-[12.5px] leading-[1.55] font-medium text-[#3a382f]">
        {@guide.proof}
      </p>
      <div
        dir="ltr"
        class={[
          "mt-[9px] rounded-[9px] border border-[#ecebe6] bg-[#faf9f6] px-2.5 py-[7px] text-[11px] [overflow-wrap:anywhere] text-[#4f4bcc]",
          mono_font()
        ]}
      >
        {@guide.header}
      </div>
      <p class="m-0 mt-[9px] text-[11.5px] font-medium text-[#6f6d68]">
        {gettext(
          "An account without its secret refuses everything. The same request twice starts nothing."
        )}
      </p>
    </.card>
    """
  end

  attr(:key, :string, required: true)

  @doc "What a person does once the account is connected."
  def after_it(assigns) do
    assigns = assign(assigns, :rows, after_rows(assigns.key))

    ~H"""
    <.card body_class="p-5" testid="connect-after">
      <h2 class={["m-0 text-base font-semibold text-[#17161a]", space_font()]}>
        {gettext("After it is connected")}
      </h2>
      <div class="mt-2.5 flex flex-col gap-[9px]">
        <.link
          :for={row <- @rows}
          navigate={row.to}
          class="mk-row flex items-start gap-2.5 rounded-[10px] p-1 text-inherit no-underline"
        >
          <span class="flex size-[26px] flex-none items-center justify-center rounded-lg bg-[#f2f1fc] text-[#4f4bcc]">
            <.glyph name={row.icon} size={13} />
          </span>
          <span class="min-w-0 flex-auto">
            <span class="block text-[12.5px] font-bold text-[#17161a]">{row.title}</span>
            <span class="block text-[11.5px] font-medium text-[#6f6d68]">{row.text}</span>
          </span>
          <span class="mt-1 inline-flex text-[#4f4bcc]"><.glyph name="chevr" size={13} stroke="2" /></span>
        </.link>
      </div>
    </.card>
    """
  end

  defp after_rows(key) do
    [
      %{
        title: gettext("Pick a team for each room"),
        text: gettext("A room appears with its first message. A team lives in it."),
        icon: "users",
        to: Routes.channel_path(key)
      },
      %{
        title: gettext("Set who can do what"),
        text: gettext("What people there may ask, and what the bots may do."),
        icon: "shield",
        to: Routes.channel_path(key)
      },
      %{
        title: gettext("Link people with a code"),
        text: gettext("A person in a chat is a guest until they link their account."),
        icon: "link",
        to: Routes.channel_path(key)
      }
    ]
  end

  attr(:guide, :any, required: true)
  attr(:way, :any, required: true)

  @doc "What is kept open, and the platform's limits."
  def foot(assigns) do
    ~H"""
    <section
      class="flex flex-wrap items-center gap-2.5 rounded-2xl border border-[#ecebe6] bg-white px-5 py-4 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="connect-foot"
    >
      <span class="inline-flex items-center gap-2 text-[12.5px] font-bold text-[#17161a]">
        <.glyph name="bolt" size={15} />{@way.footer}
      </span>
      <span class="flex-auto"></span>
      <.chip :for={limit <- @guide.limits} class="!whitespace-normal">{limit}</.chip>
    </section>
    """
  end
end
