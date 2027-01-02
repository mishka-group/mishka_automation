# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.PackSites do
  @moduledoc """
  The drawer of a pack a plugin brings, or of one of its checks, for a master who shows every site
  (#420): what it is, how it did in the last 30 days on all of them, and one row for each site, with how that site
  has it and its own switch. The sites are searched and come ten at a time, in the order of their names
  (`MishkaCmsCore.Layouts.SiteSwitcher.page/5`), with one read for the packs of those shown
  (`MishkaAutomation.Evals.EverySite.at/2`).

  A press on a row is answered by `MishkaAutomationWeb.Checks.Packs` on the row's own site; the name of the
  site opens the pack or the check as that site has it.

  ## Test ids

  `checks-sites` (`data-of` `pack` or `check`), each `checks-site-row` (`data-site`, `data-state` `on`, `off`, `asked`
  or `set`) with `checks-site-open`, `checks-site-state`, `checks-site-<off|on>` or
  `checks-site-set-<strict|own|note|block|back>`; `checks-sites-more`, `checks-sites-none`,
  `checks-sites-findings`, `checks-sites-month`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.{EverySite, PackRule, Packs, Profile}
  alias MishkaAutomationWeb.Checks.{Find, PackDrawer, Section, Words}
  alias MishkaAutomationWeb.Components

  @doc "On how many of `sites` something is on, in words."
  @spec on(non_neg_integer(), non_neg_integer()) :: String.t()
  def on(count, sites),
    do: gettext("On in {$count} of {$sites} sites", count: count, sites: sites)

  @doc "How often the checks of a card were asked and failed first in the last 30 days, in a line; `sum` nil until it is read."
  @spec asked(map() | nil) :: String.t() | nil
  def asked(nil), do: nil
  def asked(%{asked: 0}), do: gettext("Not asked in the last 30 days")

  def asked(%{asked: asked, failed: failed}),
    do:
      gettext("Asked {$asked} in 30 days, failed first {$failed}",
        asked: Words.times(asked),
        failed: Words.times(failed)
      )

  attr(:pack, :map, required: true)
  attr(:check, :map, default: nil)

  attr(:across, :map,
    required: true,
    doc: "`spread` (`t:EverySite.spread/0`), the `words` its sites are searched by, and `round`"
  )

  attr(:details, :any, required: true, doc: "the sites, nil while they are read, or `:failed`")
  attr(:found, :map, required: true)
  attr(:finds?, :boolean, required: true)
  attr(:context, :map, required: true)
  attr(:profile, :atom, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  @doc "What the drawer shows, see the moduledoc."
  def body(assigns) do
    %{pack: pack, check: check} = assigns
    checks = if check, do: [check], else: pack.checks

    assigns =
      assign(assigns,
        of: for(one <- checks, do: {pack.key, one.id}),
        kept:
          if(check, do: %{"check" => PackDrawer.entry(pack, check)}, else: %{"pack" => pack.key})
      )

    ~H"""
    <div
      class="flex flex-col gap-4"
      data-testid="checks-sites"
      data-of={(@check && "check") || "pack"}
    >
      <PackDrawer.top of={@pack.key <> ":" <> ((@check && @check.id) || "")} />
      <Components.drawer_section title={(@check && gettext("What it asks")) || gettext("The pack")}>
        <p
          :if={is_nil(@check) && @pack.about}
          class="m-0 mb-2 text-[13px] font-medium text-[#3a382f]"
        >
          {@pack.about}
        </p>
        <p :if={@check} class="m-0 mb-2 text-[13px] font-semibold text-[#17161a]">
          {PackDrawer.asks(@check)}
        </p>
        <Components.drawer_rows rows={rows(@pack, @check)} />
      </Components.drawer_section>

      <Components.drawer_section :if={is_nil(@check)} title={gettext("Its checks: press one")}>
        <Components.drawer_list items={
          for check <- @pack.checks do
            %{
              title: PackDrawer.name(check),
              note: says(check, @across.spread, @profile),
              tone: if(Packs.on?(check, @profile), do: :ok, else: :mute),
              patch: Section.path(@context, %{"pack" => @pack.key, "check" => check.id}),
              testid: "checks-pack-drawer-check"
            }
          end
        } />
      </Components.drawer_section>

      <Components.drawer_section title={gettext("On each site")}>
        <Find.box
          :if={@across.words || (is_map(@details) and @details.more?)}
          of={:sites}
          q={@across.words}
          round={@across.round}
          user={@context.actor}
        />
        <span :if={is_nil(@details)} class="mk-skel block h-24 rounded-lg"></span>
        <p :if={@details == :failed} class="m-0 text-[12.5px] font-medium text-[#5c5a54]">
          {gettext("They could not be read.")}
        </p>
        <p
          :if={is_map(@details) and @details.sites == []}
          class="m-0 mt-2 text-[12.5px] font-medium text-[#5c5a54]"
          data-testid="checks-sites-none"
        >
          {gettext("No site has \"{$words}\" in its name.", words: @across.words || "")}
        </p>
        <ul :if={is_map(@details)} class="m-0 mt-1 flex list-none flex-col p-0">
          <.site
            :for={site <- @details.sites}
            site={site}
            check={@check && Enum.find(site.pack.checks, &(&1.id == @check.id))}
            context={@context}
            profile={@profile}
            may?={@may?}
            myself={@myself}
          />
        </ul>
        <Components.action_button
          :if={is_map(@details) and @details.more?}
          class="mt-2 self-start"
          phx-click="users"
          phx-target={@myself}
          data-testid="checks-sites-more"
        >
          {gettext("Show more sites")}
        </Components.action_button>
      </Components.drawer_section>

      <PackDrawer.month numbers={@context.numbers} of={@of} testid="checks-sites-month" />

      <div :if={@finds?} class="flex flex-wrap gap-2">
        <Components.action_button
          patch={Section.tab_path(@context, "findings", Map.put(@kept, "findings", "all"))}
          data-testid="checks-sites-findings"
        >
          {gettext("See its findings on every site")}
        </Components.action_button>
        <Components.action_button
          :if={@check}
          patch={Section.path(@context, %{"pack" => @pack.key, "check" => nil})}
          data-testid="checks-check-pack"
        >
          {gettext("Open its pack")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  defp rows(pack, nil), do: PackDrawer.rows(pack)

  defp rows(_pack, check),
    do: [
      {gettext("Costs"), Words.cost(check.cost)},
      {gettext("On from the profile"), Profile.label(check.from)},
      {gettext("When it fails"), Words.when_fails(check.kind, check.when_fails)}
    ]

  defp says(check, nil, _profile), do: Words.kind(check.kind)

  defp says(check, spread, profile) do
    only = spread.checks[check.id].note

    [
      Words.kind(check.kind),
      if(Packs.on?(check, profile),
        do: on(EverySite.on(spread, check, profile), spread.sites),
        else: gettext("Off in {$profile}", profile: Profile.label(profile))
      ),
      if(only > 0,
        do:
          gettext(
            ".input {$count :number}\n.match $count\none {{only written down on 1 site}}\n* {{only written down on {$count} sites}}",
            count: only
          )
      )
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  attr(:site, :map, required: true)
  attr(:check, :map, default: nil)
  attr(:context, :map, required: true)
  attr(:profile, :atom, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp site(assigns) do
    {state, says} = stands(assigns.site.pack, assigns.check, assigns.profile)

    presses =
      if assigns.may?, do: presses(assigns.site.pack, assigns.check, state), else: []

    assigns = assign(assigns, state: state, says: says, presses: presses)

    ~H"""
    <li
      class="flex flex-wrap items-center justify-between gap-x-3 gap-y-2 border-t border-[#f0efea] py-2.5 first:border-t-0"
      data-testid="checks-site-row"
      data-site={@site.id}
      data-state={@state}
    >
      <span class="min-w-0 flex-[1_1_180px]">
        <.link
          patch={Section.path(@context, %{"at" => @site.id})}
          class="inline-flex max-w-full text-[13px] font-bold text-[#17161a] no-underline hover:underline max-[640px]:min-h-11 max-[640px]:items-center"
          title={gettext("Open it as this site has it")}
          data-testid="checks-site-open"
        >
          <span class="truncate">{@site.name}</span>
        </.link>
        <span
          class={[
            "block text-[11.5px] font-medium leading-[1.45] [overflow-wrap:anywhere]",
            (@state == :on && "text-[#6f6d68]") || "text-[#8a5a00]"
          ]}
          data-testid="checks-site-state"
        >
          {@says}
        </span>
      </span>
      <span :if={@presses != []} class="flex flex-wrap gap-1.5">
        <Components.action_button
          :for={press <- @presses}
          phx-click={press.event}
          phx-value-site={@site.id}
          phx-value-key={@site.pack.key}
          phx-value-id={@check && @check.id}
          phx-value-change={press[:change]}
          phx-target={@myself}
          aria-label={press.label <> ": " <> @site.name}
          data-testid={"checks-site-" <> press.testid}
        >
          {press.label}
        </Components.action_button>
      </span>
    </li>
    """
  end

  # How the site has it: its state and a line that says it.
  defp stands(%{off: %{reason: reason}}, _check, _profile),
    do: {:off, gettext("Off. {$reason}", reason: reason)}

  defp stands(pack, nil, profile) do
    on = Enum.count(pack.checks, &Packs.on?(&1, profile))
    counts = gettext("{$on} of {$count} on", on: on, count: length(pack.checks))

    case PackRule.asked(pack.row) do
      nil -> {:on, counts}
      _question -> {:asked, gettext("A second person is asked whether it may go off.")}
    end
  end

  defp stands(_pack, %{set: %{"asked" => %{}}}, _profile),
    do: {:asked, gettext("A second person is asked about it. It stays as it is.")}

  defp stands(_pack, %{set: set} = check, _profile) do
    from = gettext("On from {$profile}", profile: Profile.label(check.from))
    only = if (set || %{})["when_fails"], do: gettext("only written down")
    changed? = only != nil or (set || %{})["from"] != nil
    {if(changed?, do: :set, else: :on), [from, only] |> Enum.filter(& &1) |> Enum.join(", ")}
  end

  defp presses(_pack, nil, :on),
    do: [%{event: "off", label: gettext("Switch it off"), testid: "off"}]

  defp presses(_pack, nil, :asked),
    do: [%{event: "on", label: gettext("Take the question back"), testid: "on"}]

  defp presses(_pack, nil, :off),
    do: [%{event: "on", label: gettext("Switch it on"), testid: "on"}]

  defp presses(_pack, _check, :off), do: []

  defp presses(_pack, check, _state),
    do:
      for(
        change <- PackDrawer.changes(check),
        do: %{
          event: "set",
          change: change,
          label: PackDrawer.change(change, check),
          testid: "set-" <> change
        }
      )
end
