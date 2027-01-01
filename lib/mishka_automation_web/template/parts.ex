# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Template.Parts do
  @moduledoc """
  How the Templates page (#34) draws, as the design draws it (`develop/.../pages/Templates.js`):
  the group chips with their counts, a template's card (tint tile, source chip, name,
  description, the bars of its steps and their shape line, what it needs, "Use"), the card
  skeletons, and the setup panel's pieces: the four step marks, a step of "Its steps", a row of
  "It needs these connections" and a row of the sandbox try.

  Every control carries a `data-testid`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Need
  alias MishkaAutomationWeb.{Components, Design}
  alias MishkaAutomationWeb.Run.Costs
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Localized
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCoreWeb.Live.Admin.RecordPage
  alias Phoenix.LiveView.JS

  @tints %{
    blue: {"bg-[#eef1fb]", "text-[#3d55b8]"},
    green: {"bg-[#e9f6ef]", "text-[#177a53]"},
    lavender: {"bg-[#eeedfb]", "text-[#4f4bcc]"},
    peach: {"bg-[#fbf0e3]", "text-[#8a5a00]"}
  }

  @bars %{
    trigger: "bg-[#1f9d6b]",
    ai: "bg-[#8b87ea]",
    human: "bg-[#e0a23a]",
    other: "bg-[#cfcdc6]"
  }

  @doc """
  What the person may not do that a step of the template does (`MishkaAutomation.Template.lacking/3`),
  in one amber box with what helps: nothing when they may do it all.
  """
  attr(:sentences, :list, required: true)
  attr(:class, :string, default: nil)

  def lacking(assigns) do
    ~H"""
    <div
      :if={@sentences != []}
      class={[
        "rounded-[10px] border border-[#f3e3b8] bg-[#fdf8ea] px-[11px] py-2 text-[11.5px] font-semibold leading-normal text-[#6b4a00]",
        @class
      ]}
      data-testid="template-lacking"
    >
      <div :for={sentence <- @sentences}>{sentence}</div>
      <div class="mt-0.5 font-medium">
        {gettext(
          "The workflow runs as you, so this step cannot work. Ask an admin for this right, or let a person who has it make the workflow."
        )}
      </div>
    </div>
    """
  end

  @doc """
  What a workflow made from the template begins with, two soft boxes side by side, each its label
  over its value: "Usual cost" ("About $0.02 a run"), left out when the template declares none, and
  "Starts at" (its level, and why it is 1: `MishkaAutomation.Template.start/3`).
  """
  attr(:level, :integer, default: 1)
  attr(:why, :any, default: nil)
  attr(:cost, :string, default: nil)
  attr(:class, :string, default: nil)

  def begins(assigns) do
    ~H"""
    <div
      class={["grid grid-cols-2 gap-2 [&>:only-child]:col-span-2", @class]}
      data-testid="template-begins"
    >
      <Components.soft :if={@cost} class="px-[11px] py-[9px]" testid="template-cost">
        <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Usual cost")}</div>
        <div class="mt-0.5 text-[12.5px] font-bold text-[#17161a]">{@cost}</div>
      </Components.soft>
      <Components.soft class="px-[11px] py-[9px]" testid="template-level">
        <div class="text-[10.5px] font-bold text-[#6f6d68]">{gettext("Starts at")}</div>
        <div class="mt-0.5 text-[12.5px] font-bold text-[#17161a]">
          {starts_at(@level)}
        </div>
        <div
          :if={@why}
          class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68] [overflow-wrap:anywhere]"
          data-testid="template-level-why"
        >
          {why_not(@why)}
        </div>
      </Components.soft>
    </div>
    """
  end

  defp starts_at(1), do: gettext("Level 1, asks before every step")

  defp starts_at(_level),
    do: gettext("Level 2: its own approval step asks you before anything is saved or sent")

  defp why_not(:no_yes),
    do:
      gettext(
        "No step of it waits for a person's yes. With an Approval step before everything it changes, it would start at level 2."
      )

  defp why_not({:changes_first, step}),
    do:
      gettext(
        "\"{$step}\" changes something before a person says yes. With the approval before that step, it would start at level 2.",
        step: step
      )

  defp why_not(:saved),
    do: gettext("Only a template an extension ships can start at level 2.")

  @doc """
  What a run of a template costs, as the panel and the Use window say it: what the last runs of the
  workflows made from it cost on the site (`usual`, the page's read of
  `MishkaAutomation.Spend.Page.template_usual/3`, for this template), or that no price is known for
  their model, else its developer's words
  (`usual_cost`), else "No model cost, it has no AI step" when none of its steps calls a model;
  nil (nothing shown) for a template with an AI step whose developer said nothing, as a sample
  figure would not be true.
  """
  @spec cost_of(map(), struct() | nil) :: String.t() | nil
  def cost_of(entry, usual \\ nil)

  def cost_of(%{key: key}, %{result: %{key: key, usual: %{"runs" => runs} = usual}}) do
    case Costs.a_run_known?(usual) do
      true ->
        gettext(
          ".input {$count :number}\n.match $count\none {{About {$cost} a run, from its last run here}}\n* {{About {$cost} a run, from its last {$count} runs here}}",
          count: runs,
          cost: Costs.a_run(usual)
        )

      false ->
        gettext(
          ".input {$count :number}\n.match $count\none {{Not known: its last run here used a model with no known price}}\n* {{Not known: its last {$count} runs here used a model with no known price}}",
          count: runs
        )
    end
  end

  def cost_of(%{usual_cost: cost}, _usual) when is_binary(cost), do: cost

  def cost_of(entry, _usual) do
    case calls_model?(entry) do
      true -> nil
      false -> gettext("No model cost, it has no AI step")
    end
  end

  @doc "Whether a step of the template calls a model."
  @spec calls_model?(map()) :: boolean()
  def calls_model?(%{steps: steps}), do: Enum.any?(steps, &(&1.kind in [:ai, :agent]))

  @doc """
  "On {site}", the site a master sets the template up on, from the site cache (no query); nothing
  for a site admin, who works only in their own, or before a site is picked.
  """
  attr(:context, :map, required: true)
  attr(:class, :string, default: nil)

  def site_line(%{context: %{actor: actor, site_id: site_id}} = assigns)
      when is_binary(site_id) do
    assigns =
      assign(assigns,
        master: AdminSite.master?(actor),
        name:
          case SiteState.get(site_id) do
            {:ok, %{name: name}} -> name
            {:error, :not_found} -> nil
          end
      )

    ~H"""
    <p
      :if={@master and @name}
      class={["m-0 text-xs font-semibold text-[#6f6d68]", @class]}
      data-testid="template-site"
    >
      {gettext("On {$site}", site: @name)}
    </p>
    """
  end

  def site_line(assigns), do: ~H""

  @doc "The words of the four steps of the setup, in order."
  @spec mark_names() :: [String.t()]
  def mark_names, do: [gettext("Pick"), gettext("Connect"), gettext("Fill in"), gettext("Try it")]

  @doc "A group chip of the gallery: black when on, its count in the mono type."
  attr(:chip, :map, required: true)
  attr(:on, :boolean, required: true)

  def chip(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="group"
      phx-value-cat={@chip.value}
      aria-pressed={to_string(@on)}
      data-testid={"templates-chip-#{@chip.value}"}
      class={[
        "inline-flex cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[20px] border px-[13px] py-1.5 text-xs font-bold transition-[background] duration-150",
        @on && "border-[#17161a] bg-[#17161a] text-white",
        !@on && "border-[#ecebe6] bg-white text-[#3a382f]"
      ]}
    >
      {@chip.label}
      <span class={["text-[10.5px]", Components.mono_font()]}>{Localized.number(@chip.count)}</span>
    </button>
    """
  end

  @doc """
  A template's card; the chosen one has an indigo border and reads "In setup →". A saved template
  the person may change has a "⋯" menu at its corner (`card_menu/1`), drawn beside the card's own
  button so no button holds another. Its face is `card_face/1`. One that cannot be used here
  (`refused`, an extension it needs is not installed) is disabled and says why in place of "Use".
  """
  attr(:entry, :map, required: true)
  attr(:on, :boolean, required: true)
  attr(:needs, :string, required: true, doc: "what it needs, in words")

  def card(assigns) do
    ~H"""
    <div class="relative flex flex-col">
      <button
        type="button"
        phx-click="use"
        phx-value-template={@entry.key}
        aria-pressed={to_string(@on)}
        disabled={@entry.refused != nil}
        data-testid={"template-card-#{@entry.key}"}
        class={[
          "mk-card mk-in flex h-full w-full cursor-pointer flex-col rounded-2xl border bg-white p-[18px] text-left text-[#1b1a18] shadow-[0_1px_2px_rgba(30,28,24,0.04)] disabled:cursor-not-allowed",
          @on && "border-[#8b87ea]",
          !@on && "border-[#ecebe6]"
        ]}
      >
        <.card_face entry={@entry} on={@on} needs={@needs} />
      </button>
      <.card_menu :if={@entry.manage?} entry={@entry} />
    </div>
    """
  end

  @doc """
  What a template's card shows, inside whatever holds it (the gallery's button, a radio of the
  "New workflow" form): the tint tile and the source chip, "Featured" when the site features it,
  the name and the description, the bars of its steps and their shape line, what it needs, and
  "Use" ("In setup →" when `on`); or why it cannot be used here (`refused`) in place of both.
  """
  attr(:entry, :map, required: true)
  attr(:on, :boolean, default: false)
  attr(:needs, :string, required: true, doc: "what it needs, in words")

  def card_face(assigns) do
    {tile, ink} = tint(assigns.entry.tint)
    assigns = assign(assigns, tile: tile, ink: ink)

    ~H"""
    <span class="flex items-start justify-between gap-2">
      <span class={[
        "flex h-11 w-11 flex-none items-center justify-center rounded-xl",
        @tile,
        @ink
      ]}>
        <Components.glyph name={@entry.icon} size={20} />
      </span>
      <Components.chip testid={"template-source-#{@entry.key}"} class={@entry.manage? && "mr-8"}>
        {@entry.source}
      </Components.chip>
    </span>
    <span
      :if={@entry.featured_at}
      class="mt-3 inline-flex w-fit items-center gap-1 text-[11px] font-bold text-[#8a5a00]"
      data-testid={"template-featured-#{@entry.key}"}
    >
      <Components.glyph name="star" size={12} /> {gettext("Featured")}
    </span>
    <span class={[
      "mt-3.5 block text-base font-semibold text-[#17161a]",
      @entry.featured_at && "mt-1",
      Components.space_font()
    ]}>
      {@entry.name}
    </span>
    <span class="mt-[5px] line-clamp-3 block min-h-[54px] text-[12.5px] font-medium text-[#5c5a54]">
      {@entry.description}
    </span>
    <.bars mix={@entry.mix} class="mt-2.5" />
    <span class="mt-[5px] block text-[11.5px] font-medium text-[#5c5a54]">
      {@entry.shape}
    </span>
    <span class="mt-3 flex items-center justify-between gap-2 border-t border-[#f0efea] pt-3">
      <span
        :if={@entry.refused}
        class="text-xs font-bold text-[#8a5a00]"
        data-testid={"template-refused-#{@entry.key}"}
      >
        {@entry.refused}
      </span>
      <span :if={!@entry.refused} class="text-xs font-medium text-[#6f6d68]">{@needs}</span>
      <span
        :if={!@entry.refused}
        class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc]"
      >
        {if @on, do: gettext("In setup →"), else: gettext("Use")}
      </span>
    </span>
    """
  end

  @doc "The bars of a template's steps, the trigger's first (`MishkaAutomation.Template.Page.Entry` `mix`)."
  attr(:mix, :list, required: true)
  attr(:class, :any, default: nil)

  def bars(assigns) do
    ~H"""
    <span class={["flex items-center gap-[3px]", @class]} aria-hidden="true">
      <span :for={bar <- @mix} class={["h-1.5 flex-1 rounded-[3px]", bar(bar)]}></span>
    </span>
    """
  end

  @doc "The colours of a template's tile, `{ground, ink}`."
  @spec tint(atom()) :: {String.t(), String.t()}
  def tint(tint), do: Map.get(@tints, tint, @tints.lavender)

  @doc """
  The menu of a saved template's card: the same `RecordPage.more/1` as One workflow's, opened and
  closed in the browser (`Phoenix.LiveView.JS`; a press outside or Escape closes it): "Rename and describe", "Update from its workflow" and
  "Remove". "Update from its workflow" is disabled, with the reason under it, when the workflow
  is gone or the person may not read it. A press sends the page `"template_rename"`,
  `"template_refresh"` or `"template_remove"` with the card's `template` key; the page checks the
  right again through the resource's policies.
  """
  attr(:entry, :map, required: true)

  def card_menu(assigns) do
    row_id = Template.saved_row(assigns.entry).id
    id = "template-menu-" <> row_id

    assigns =
      assign(assigns,
        id: id,
        more: "template-more-" <> row_id,
        key: assigns.entry.key,
        row_id: row_id
      )

    ~H"""
    <div class="absolute top-3 right-3" id={@id} data-testid={"template-menu-#{@row_id}"}>
      <RecordPage.more id={@more} label={gettext("Actions of this template")} icon_only>
        <.menu_item
          event="template_rename"
          key={@key}
          list={@more <> "-menu"}
          testid={"template-rename-#{@row_id}"}
        >
          {gettext("Rename and describe")}
        </.menu_item>
        <.menu_item
          event="template_refresh"
          key={@key}
          list={@more <> "-menu"}
          testid={"template-refresh-#{@row_id}"}
          disabled={@entry.source_workflow != :ready}
        >
          {gettext("Update from its workflow")}
          <:reason :if={@entry.source_workflow != :ready}>
            {no_workflow(@entry.source_workflow)}
          </:reason>
        </.menu_item>
        <.menu_item
          event="template_remove"
          key={@key}
          list={@more <> "-menu"}
          testid={"template-remove-#{@row_id}"}
          danger
        >
          {gettext("Remove")}
        </.menu_item>
      </RecordPage.more>
    </div>
    """
  end

  defp no_workflow(:gone), do: gettext("The workflow it was saved from is gone.")
  defp no_workflow(_hidden), do: gettext("You may not read the workflow it was saved from.")

  attr(:event, :string, required: true)
  attr(:key, :string, required: true)
  attr(:list, :string, required: true)
  attr(:testid, :string, required: true)
  attr(:disabled, :boolean, default: false)
  attr(:danger, :boolean, default: false)
  slot(:inner_block, required: true)
  slot(:reason)

  defp menu_item(assigns) do
    ~H"""
    <button
      type="button"
      role="menuitem"
      disabled={@disabled}
      phx-click={
        JS.push(@event, value: %{template: @key})
        |> JS.set_attribute({"hidden", "hidden"}, to: "##{@list}")
      }
      data-testid={@testid}
      class={[
        "disabled:cursor-not-allowed disabled:opacity-60 disabled:hover:bg-transparent!",
        @danger && "text-[#a23a52]!"
      ]}
    >
      {render_slot(@inner_block)}
      <span :if={@reason != []} class="mt-0.5 block text-[11px] font-medium text-[#6f6d68]">
        {render_slot(@reason)}
      </span>
    </button>
    """
  end

  defp bar(kind), do: Map.get(@bars, kind, @bars.other)

  @doc "Nine card skeletons while the gallery is read, shown only after 0.2 s."
  def skeletons(assigns) do
    ~H"""
    <div
      class="grid grid-cols-1 gap-3.5 opacity-0 [animation:mk-in_.2s_.2s_forwards] sm:grid-cols-2 xl:grid-cols-3"
      aria-busy="true"
      aria-label={gettext("Loading")}
      data-testid="templates-loading"
    >
      <div :for={_ <- 1..9} class="mk-skel h-[236px] rounded-2xl"></div>
    </div>
    """
  end

  @doc """
  The four step marks: a numbered circle (grey ahead, indigo now, green with a check when done),
  joined by lines. A press sends `"mark"` with its number; once the workflow is made they are
  done and cannot be pressed.
  """
  attr(:step, :integer, required: true)
  attr(:done, :list, required: true, doc: "the numbers of the steps done")
  attr(:created, :boolean, required: true)
  attr(:target, :any, required: true)

  def marks(assigns) do
    assigns = assign(assigns, :names, Enum.with_index(mark_names(), 1))

    ~H"""
    <div class="mt-3.5 flex items-center" data-testid="template-marks">
      <button
        :for={{name, n} <- @names}
        type="button"
        phx-click="mark"
        phx-value-step={n}
        phx-target={@target}
        disabled={@created}
        aria-current={(n == @step && "step") || nil}
        data-testid={"template-mark-#{n}"}
        class="flex flex-1 cursor-pointer flex-col items-center gap-1.5 border-0 bg-transparent p-0 disabled:cursor-default"
      >
        <span class="flex w-full items-center">
          <span class={["h-0.5 flex-1", line(n == 1, n <= @step or @created)]}></span>
          <span class={[
            "flex h-[26px] w-[26px] flex-none items-center justify-center rounded-full border-2 text-[11px] font-extrabold transition-[background] duration-300",
            mark_class(mark_state(n, @step, @done, @created))
          ]}>
            <Components.glyph
              :if={mark_state(n, @step, @done, @created) == :done}
              name="check"
              size={12}
              stroke="2.4"
            />
            <span :if={mark_state(n, @step, @done, @created) != :done}>{n}</span>
          </span>
          <span class={["h-0.5 flex-1", line(n == 4, n < @step or @created)]}></span>
        </span>
        <span class={[
          "text-[11px] font-bold",
          (mark_state(n, @step, @done, @created) == :ahead && "text-[#6f6d68]") || "text-[#17161a]"
        ]}>
          {name}
        </span>
      </button>
    </div>
    """
  end

  defp mark_state(_n, _step, _done, true), do: :done

  defp mark_state(n, step, done, false) do
    cond do
      n == step -> :now
      n in done -> :done
      true -> :ahead
    end
  end

  defp mark_class(:done), do: "border-[#1f9d6b] bg-[#1f9d6b] text-white"
  defp mark_class(:now), do: "border-[#5b57d6] bg-[#5b57d6] text-white"
  defp mark_class(:ahead), do: "border-[#e4e2dc] bg-white text-[#6f6d68]"

  defp line(true, _reached), do: "bg-transparent"
  defp line(false, true), do: "bg-[#1f9d6b]"
  defp line(false, false), do: "bg-[#e4e2dc]"

  @doc "One step of \"Its steps\": its number, its name and its kind's chip."
  attr(:step, :map, required: true)
  attr(:n, :integer, required: true)

  def step_row(assigns) do
    assigns = assign(assigns, :kind, Design.step_kind(assigns.step.kind))

    ~H"""
    <div class="flex items-center gap-[9px] text-[12.5px] font-semibold text-[#3a382f]">
      <span class={[
        "flex h-5 w-5 flex-none items-center justify-center rounded-full text-[10px] font-extrabold",
        @kind.bg,
        @kind.fg
      ]}>
        {@n}
      </span>
      <span class="flex-auto">{@step.name}</span>
      <Components.chip class="px-[7px] py-px text-[10.5px]">{@kind.label}</Components.chip>
    </div>
    """
  end

  @doc "A row of \"It needs these connections\": a dot, its name and help, then Connected or Connect."
  attr(:need, :map, required: true)
  attr(:picked, :map, default: %{}, doc: "what is picked in place of what the site lacks")
  attr(:may_connect, :boolean, required: true)
  attr(:target, :any, required: true)

  def need_row(assigns) do
    assigns = assign(assigns, open: Need.open([assigns.need], assigns.picked) != [])

    ~H"""
    <div
      class="flex items-center gap-2.5 rounded-xl border border-[#ecebe6] bg-[#faf9f6] px-3 py-2.5"
      data-testid={"template-need-#{@need.name}"}
    >
      <Components.dot tone={(@open && :warn) || :ok} />
      <div class="min-w-0 flex-auto">
        <div class="text-[12.5px] font-bold text-[#17161a]">{@need.name}</div>
        <div class="text-[11.5px] font-medium text-[#6f6d68]">{need_help(@need, @open, @picked)}</div>
      </div>
      <span
        :if={@need.connected?}
        class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] bg-[#edf7f1] px-[9px] py-[3px] text-[10.5px] font-bold text-[#177a53]"
        data-testid="template-need-connected"
      >
        {gettext("Connected")}
      </span>
      <button
        :if={!@need.connected? and @need.kind == :connection and @may_connect}
        type="button"
        phx-click="connect"
        phx-value-name={@need.name}
        phx-target={@target}
        data-testid="template-need-connect"
        class="mk-b2 inline-flex cursor-pointer items-center gap-1.5 whitespace-nowrap rounded-[20px] border border-[#c3c1f0] bg-[#f2f1fc] px-[11px] py-[3px] text-[10.5px] font-bold text-[#4f4bcc]"
      >
        {gettext("Connect")}
      </button>
      <.link
        :if={!@need.connected? and @need.kind == :setup}
        navigate={@need.check.path()}
        data-testid="template-need-setup"
        class="mk-b2 inline-flex items-center gap-1.5 whitespace-nowrap rounded-[20px] border border-[#c3c1f0] bg-[#f2f1fc] px-[11px] py-[3px] text-[10.5px] font-bold text-[#4f4bcc] no-underline"
      >
        {(@need[:why] && gettext("Which model does which job")) || gettext("Set it up")}
      </.link>
      <span
        :if={
          !@need.connected? and
            (@need.kind == :extension or (@need.kind == :connection and !@may_connect))
        }
        class="whitespace-nowrap text-[10.5px] font-bold text-[#8a5a00]"
      >
        {gettext("Missing")}
      </span>
    </div>
    """
  end

  # A need no model answers says why, until another job is picked for it.
  defp need_help(%{why: _why} = need, false, picked),
    do:
      gettext("Another job does its work: {$job}. You can change that at Fill in.",
        job: Need.stand_ins(need, picked)
      )

  defp need_help(%{why: why} = need, true, _picked), do: why(why, need.instead)
  defp need_help(need, _open, _picked), do: need.help

  @doc "What the site lacks (`why`), what follows, and that another job may be picked when one can."
  @spec why(String.t(), [keyword()]) :: String.t()
  def why(why, []),
    do: gettext("{$why} The step that asks it fails until this is set right.", why: why)

  def why(why, _keys) do
    gettext(
      "{$why} The step that asks it fails until this is set right, or until you pick another job for it in the form.",
      why: why
    )
  end

  @doc """
  When the try's draft starts on its own next, in its time zone ("Starts on its own next at
  10:45, Etc/UTC"); nothing for a draft started by hand.
  """
  attr(:next, :any, required: true)

  def next_start(%{next: {at, zone}} = assigns) do
    assigns =
      assign(assigns,
        at: Calendar.strftime(at, "%Y-%m-%d %H:%M"),
        zone: SiteClock.zone_name(zone)
      )

    ~H"""
    <p class="m-0 mt-2.5 text-[11.5px] font-semibold text-[#3a382f]" data-testid="template-next-start">
      {gettext("Once published, it starts on its own next at {$at} ({$zone}).", at: @at, zone: @zone)}
    </p>
    """
  end

  def next_start(assigns), do: ~H""

  @doc "A row of the sandbox try: a circle, the step's name and what it did."
  attr(:step, :map, required: true)
  attr(:target, :any, required: true)

  def try_row(assigns) do
    ~H"""
    <div
      class={[
        "rounded-xl border px-[11px] py-2 text-[12.5px] font-semibold",
        @step.status == :failed && "border-[#f0c9d2] bg-[#fbeef1] text-[#a23a52]",
        @step.status != :failed && "border-[#ecebe6] bg-[#faf9f6] text-[#3a382f]"
      ]}
      data-testid={"template-try-#{@step.id}"}
      data-status={@step.status}
    >
      <div class="flex items-center gap-[9px]">
        <span class={[
          "box-border flex h-[18px] w-[18px] flex-none items-center justify-center rounded-full border-2 text-white",
          circle(@step.status)
        ]}>
          <Components.glyph
            :if={@step.status in [:done, :written, :answered]}
            name="check"
            size={10}
            stroke="2.6"
          />
          <Components.glyph
            :if={@step.status in [:failed, :not_well]}
            name="x"
            size={10}
            stroke="2.6"
          />
        </span>
        <span class="flex-auto">{@step.name}</span>
        <span class={["text-[10.5px]", Components.mono_font(), word_class(@step.status)]}>
          {word(@step.status)}
          <span :if={@step.status == :not_well and @step[:outcome]}>· {@step.outcome}</span>
        </span>
      </div>
      <p
        :if={@step[:detail] && @step.status != :failed}
        class="m-0 mt-1 pl-[27px] text-[11.5px] font-medium text-[#5c5a54]"
        data-testid="template-try-detail"
      >
        {@step.detail}
      </p>
      <div :if={@step.status == :failed} class="mt-1.5 flex items-start gap-2 pl-[27px]">
        <p class="m-0 flex-auto text-[11.5px] font-semibold" data-testid="template-try-error">
          {@step.error}
        </p>
        <button
          type="button"
          phx-click="try"
          phx-target={@target}
          data-testid="template-try-again"
          class="mk-b2 whitespace-nowrap rounded-lg border border-[#f0c9d2] bg-white px-2.5 py-1 text-[11px] font-bold text-[#a23a52]"
        >
          {gettext("Try again")}
        </button>
      </div>
    </div>
    """
  end

  defp circle(status) when status in [:done, :written, :answered],
    do: "border-[#1f9d6b] bg-[#1f9d6b]"

  defp circle(:running), do: "mk-pulse-i border-[#5b57d6] bg-white"
  defp circle(:not_well), do: "border-[#b7791f] bg-[#b7791f]"
  defp circle(:failed), do: "border-[#c8546d] bg-[#c8546d]"
  defp circle(_waits), do: "border-[#dcdad3] bg-white"

  defp word_class(status) when status in [:done, :written, :answered], do: "text-[#177a53]"
  defp word_class(:running), do: "text-[#4f4bcc]"
  defp word_class(:not_well), do: "text-[#8a5a12]"
  defp word_class(:failed), do: "text-[#a23a52]"
  defp word_class(_waits), do: "text-[#8a877f]"

  @doc "What a step of the try did, in the panel's words."
  @spec word(atom()) :: String.t()
  def word(:running), do: gettext("running")
  def word(:done), do: gettext("done")
  def word(:written), do: gettext("written down, not done")
  def word(:answered), do: gettext("answered by the sandbox")
  def word(:not_well), do: gettext("not well")
  def word(:failed), do: gettext("failed")
  def word(:skipped), do: gettext("not needed this time")
  def word(_waits), do: gettext("waits")

  @doc """
  What a template needs, in a few words for its card: "Needs a model key, the connection "GitHub"",
  and "Needs nothing more" when it needs nothing. A need with no `:in_sentence` of its own is said by its name.
  """
  @spec needs_words([map()]) :: String.t()
  def needs_words([]), do: gettext("Needs nothing more")

  def needs_words(needs),
    do: gettext("Needs {$things}", things: Enum.map_join(needs, ", ", &in_sentence/1))

  defp in_sentence(%{in_sentence: words}), do: words

  defp in_sentence(%{kind: :connection, name: name}),
    do: gettext("the connection \"{$name}\"", name: name)

  defp in_sentence(%{name: name}), do: name
end
