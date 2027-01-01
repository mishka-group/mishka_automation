# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Care do
  @moduledoc """
  "Checks that need a look" on Checks and learning (#420): the checks that stood out in the last 30 days
  (`MishkaAutomation.Evals.CheckHealth`), each with why and what can be done about it. A person who may
  change the packs changes it from here; everyone else sees what it found and opens it.

  The first section of the tab Checks (`MishkaAutomationWeb.Checks.Section`), and not
  drawn when nothing stands out. It reads nothing: its rows are the page's (`context.numbers`,
  `MishkaAutomationWeb.Checks.Numbers`). `care=all` of the address shows them all, not the first five. A
  press that changes a check is asked and done by `MishkaAutomationWeb.Checks.Packs`, which hears
  `{:check_set, {site, pack}, check, change}`. For a master who shows every site each row says its site, and
  acts on it.

  `label/1`, `why/1` and `offer/1` say the same in the drawer of a check.

  ## Test ids

  `checks-care`, each `checks-care-row` (`data-check`, `data-flag`) with `checks-care-site` (on All sites), `checks-care-open`,
  `checks-care-findings`, `checks-care-set` and `checks-care-rule`; `checks-care-all`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.CheckHealth
  alias MishkaAutomationWeb.Checks.{Findings, PackDrawer, Packs, Section, Words}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Knowledge.Words, as: Knowledge

  @first 5

  @impl true
  def update(%{heard: _message}, socket), do: {:ok, socket}

  def update(%{context: %{numbers: numbers, actor: actor} = context} = assigns, socket) do
    care = (numbers && numbers[:care]) || []
    shown = if context.params["care"] == "all", do: care, else: Enum.take(care, @first)

    {:ok,
     assign(socket,
       id: assigns.id,
       context: context,
       care: care,
       shown: shown,
       checks: numbers[:checks],
       may?: Packs.may_make?(context),
       finds?: Findings.reads?(actor)
     )}
  end

  @impl true
  def handle_event("set", %{"key" => key, "id" => id, "change" => change} = given, socket) do
    send(self(), {:check_set, {given["site"], key}, id, change})
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div data-none={@care == []}>
      <Section.card :if={@care != []} data-testid="checks-care">
        <Section.head title={gettext("Checks that need a look")}>
          <:sub>
            {gettext(
              "A check gets better too. These stand out in the last 30 days. Each says why, and what you can do."
            )}
          </:sub>
          <Components.chip>
            {if @context.all_sites,
              do: gettext("{$count} on all sites", count: length(@care)),
              else: gettext("{$some} of {$count} checks", some: length(@care), count: @checks)}
          </Components.chip>
        </Section.head>
        <div class="mt-3 flex flex-col">
          <.row
            :for={care <- @shown}
            care={care}
            context={@context}
            may?={@may?}
            finds?={@finds?}
            myself={@myself}
          />
        </div>
        <.link
          :if={length(@care) > length(@shown)}
          patch={Section.path(@context, %{"care" => "all"})}
          class="mt-2 inline-flex min-h-[30px] items-center text-[12px] font-bold text-[#4f4bcc] no-underline hover:underline"
          data-testid="checks-care-all"
        >
          {gettext("Show all {$count}", count: length(@care))}
        </.link>
      </Section.card>
    </div>
    """
  end

  attr(:care, :map, required: true)
  attr(:context, :map, required: true)
  attr(:may?, :boolean, required: true)
  attr(:finds?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp row(assigns) do
    %{care: %{site_id: site_id, pack: pack, check: check}, context: context} = assigns
    names = Map.merge(%{"pack" => pack.key, "check" => check.id}, Section.at(context, site_id))

    assigns =
      assign(assigns,
        offer: assigns.may? && offer(assigns.care),
        opens: Section.path(context, names),
        names: names
      )

    ~H"""
    <div
      class="flex flex-wrap items-center gap-x-4 gap-y-2 border-t border-[#f0efea] py-3 first:border-t-0"
      data-testid="checks-care-row"
      data-check={@care.check.check}
      data-flag={@care.flag}
    >
      <div class="min-w-0 flex-[1_1_320px]">
        <span class="flex flex-wrap items-center gap-2">
          <.link
            patch={@opens}
            class="text-[13.5px] font-bold text-[#17161a] no-underline hover:underline"
            data-testid="checks-care-open"
          >
            {PackDrawer.name(@care.check)}
          </.link>
          <span class={["rounded-full px-2 py-0.5 text-[10.5px] font-bold", tone(@care.flag)]}>
            {label(@care.flag)}
          </span>
          <Components.site_label
            :if={@context.all_sites}
            name={Knowledge.site_name(@care.site_id)}
            testid="checks-care-site"
          />
        </span>
        <p class="m-0 mt-0.5 text-[12.5px] font-medium leading-[1.5] text-[#5c5a54]">
          {@care.pack.name} · {why(@care)}
        </p>
      </div>
      <div class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@finds? and @care.numbers.found > 0}
          patch={findings(@care, @context)}
          data-testid="checks-care-findings"
        >
          {gettext("See its findings")}
        </Components.action_button>
        <Components.action_button
          :if={@care.numbers.found == 0 or !@finds?}
          patch={@opens}
        >
          {gettext("Open the check")}
        </Components.action_button>
        <Components.action_button
          :if={@may? and @care.flag == :costly and @care.check.kind == :judge}
          patch={Section.path(@context, Map.merge(@names, %{"new" => "check", "check" => nil}))}
          data-testid="checks-care-rule"
        >
          {gettext("Use a rule instead")}
        </Components.action_button>
        <Components.action_button
          :if={@offer}
          phx-click="set"
          phx-value-site={@care.site_id}
          phx-value-key={@care.pack.key}
          phx-value-id={@care.check.id}
          phx-value-change={@offer}
          phx-target={@myself}
          data-testid="checks-care-set"
        >
          {PackDrawer.change(@offer, @care.check)}
        </Components.action_button>
      </div>
    </div>
    """
  end

  defp findings(%{pack: pack, check: check, site_id: site_id}, context) do
    kept = %{"findings" => "all", "check" => PackDrawer.entry(pack, check)}
    of = if context.all_sites, do: %{"site" => site_id}, else: %{}
    Section.tab_path(context, "findings", Map.merge(of, kept))
  end

  @doc "What is offered for a check that needs a look: a change of `MishkaAutomationWeb.Checks.PackDrawer`, or nil."
  @spec offer(%{:flag => CheckHealth.flag(), :check => map(), optional(atom()) => term()}) ::
          String.t() | nil
  def offer(%{flag: :overruled, check: check}), do: first(["strict", "note"], check)

  def offer(%{flag: flag, check: check}) when flag in [:unsteady, :no_answer],
    do: first(["note", "strict"], check)

  def offer(_settles_itself), do: nil

  defp first(changes, check), do: Enum.find(changes, &(&1 in PackDrawer.changes(check)))

  @doc "A flag in two or three words."
  @spec label(CheckHealth.flag()) :: String.t()
  def label(:unsteady), do: gettext("unsteady")
  def label(:no_answer), do: gettext("gives no answer")
  def label(:overruled), do: gettext("overruled often")
  def label(:costly), do: gettext("slow or costly")
  def label(:never_fails), do: gettext("never fails")

  defp tone(flag) when flag in [:unsteady, :no_answer], do: "bg-[#fbeef1] text-[#a23a52]"
  defp tone(:never_fails), do: "bg-[#f2f1ec] text-[#5c5a54]"
  defp tone(_flag), do: "bg-[#fdf3dc] text-[#8a5a00]"

  @doc "Why a check needs a look, in its own numbers."
  @spec why(%{:flag => CheckHealth.flag(), :numbers => map(), optional(atom()) => term()}) ::
          String.t()
  def why(%{flag: :unsteady}),
    do: gettext("The same work passed and failed. Its answer cannot be trusted yet.")

  def why(%{flag: :no_answer, numbers: %{unknown: unknown, asked: asked}}),
    do:
      gettext("It gave no answer {$unknown} of {$asked} times, and each time a step waited.",
        unknown: unknown,
        asked: asked
      )

  def why(%{flag: :overruled, numbers: %{overruled: overruled, found: found}}),
    do:
      gettext(
        "People let {$overruled} of its {$found} findings pass. It may be too strict for your work.",
        overruled: overruled,
        found: found
      )

  def why(%{flag: :costly, numbers: numbers}) do
    case Words.spent(numbers) do
      nil ->
        gettext("{$each} each time, and a step waits for it.", each: Words.each(numbers))

      spent ->
        gettext("{$each} each time, {$spent} in 30 days.",
          each: Words.each(numbers),
          spent: spent
        )
    end
  end

  def why(%{flag: :never_fails, check: %{cost: :model}, numbers: %{asked: asked}}),
    do:
      gettext("Asked {$times}, and it never failed. Maybe it checks too little to be paid for.",
        times: Words.times(asked)
      )

  def why(%{flag: :never_fails, numbers: %{asked: asked}}),
    do:
      gettext(
        "Asked {$times}, and it never failed. It costs nothing, so it can stay. Or it checks too little.",
        times: Words.times(asked)
      )
end
