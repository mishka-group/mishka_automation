# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.PackDrawer do
  @moduledoc """
  The drawer of a pack or of one of its checks on Checks and learning (#337): where it comes from, who
  uses it, what each check asks and does, and how the last gates went; with what may be done to it
  (`MishkaAutomationWeb.Checks.Packs` answers the presses). `off/1`, `remove/1` and `take_out/1` are
  the questions asked first.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias MishkaAutomation.Evals.{Grader, Packs, Profile}
  alias MishkaAutomation.{PlainWords, Plugins}
  alias MishkaAutomationWeb.Checks.Words
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @doc "Where a pack comes from: a package, or this site."
  @spec source(Packs.t()) :: String.t()
  def source(%{made?: true}), do: gettext("made on this site")
  def source(%{source: %{app: app}}) when not is_nil(app), do: PlainWords.plugin(app)
  def source(_unknown), do: gettext("a plugin")

  @doc "Asks before a pack is switched off, with why."
  @spec off(Packs.t()) :: keyword()
  def off(pack),
    do: [
      title: gettext("Switch off the pack \"{$pack}\"?", pack: pack.name),
      body:
        gettext(
          "Steps that use it run without these checks from the next run on, and their log says so."
        ),
      tone: :danger,
      confirm_label: gettext("Switch it off"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The policy page moves this week"),
        required: true
      ]
    ]

  @doc "Asks before a made pack is removed."
  @spec remove(Packs.t()) :: keyword()
  def remove(pack),
    do: [
      title: gettext("Remove the pack \"{$pack}\"?", pack: pack.name),
      body: gettext("Its checks go with it. This cannot be taken back."),
      tone: :danger,
      confirm_label: gettext("Remove it")
    ]

  @doc "Asks before a check leaves its pack."
  @spec take_out(Packs.t()) :: keyword()
  def take_out(pack),
    do: [
      title: gettext("Take this check out of \"{$pack}\"?", pack: pack.name),
      body: gettext("No step that uses the pack asks it any more. This cannot be taken back."),
      tone: :danger,
      confirm_label: gettext("Take it out")
    ]

  attr(:place?, :boolean, required: true)
  attr(:class, :any, default: nil)
  attr(:testid, :string, required: true)

  @doc "Where a pack that checks code runs, with the way to Coding agents: a line of its card and of its drawer."
  def place(assigns) do
    ~H"""
    <p class={["m-0 text-xs font-medium text-[#5c5a54]", @class]} data-testid={@testid}>
      {if @place?,
        do: gettext("Checks the code of a Coding agent step, on the server runner."),
        else: gettext("Needs a place to run code: a server runner.")}
      <.link navigate={Routes.agents_path()} class="font-bold text-[#4f4bcc]">
        {if @place?, do: gettext("Coding agents"), else: gettext("Pair one")}
      </.link>
    </p>
    """
  end

  attr(:id, :string, required: true)
  attr(:open, :any, required: true, doc: "`{:pack, key}`, `{:check, key, id}` or nil")
  attr(:packs, :list, required: true)
  attr(:used, :map, required: true)
  attr(:gates, :map, required: true)
  attr(:week, :any, default: nil, doc: "the check's numbers, nil while they are read")
  attr(:profile, :atom, required: true)
  attr(:place?, :boolean, required: true, doc: "whether the site has a server runner")
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  @doc "The drawer, see the moduledoc."
  def drawer(assigns) do
    {pack, check} = opened(assigns.open, assigns.packs)
    assigns = assign(assigns, pack: pack, check: check)

    ~H"""
    <Windows.drawer
      id={@id}
      ui={UIAdapter}
      title={title(@pack, @check)}
      sub={sub(@pack, @check)}
      icon="shield"
      chips={chips(@pack, @check, @profile)}
    >
      <p
        :if={is_nil(@pack) and @open != nil}
        class="m-0 text-[13px] font-medium text-[#5c5a54]"
        data-testid="checks-pack-gone"
      >
        {gettext("It is not there any more.")}
      </p>
      <.pack
        :if={@pack && is_nil(@check)}
        pack={@pack}
        used={@used[@pack.key] || 0}
        gates={@gates[@pack.key]}
        profile={@profile}
        place?={@place?}
        may?={@may?}
        myself={@myself}
      />
      <.check
        :if={@check}
        pack={@pack}
        check={@check}
        week={@week}
        may?={@may?}
        myself={@myself}
      />
    </Windows.drawer>
    """
  end

  defp opened({:pack, key}, packs), do: {Enum.find(packs, &(&1.key == key)), nil}

  defp opened({:check, key, id}, packs) do
    with %{checks: checks} = pack <- Enum.find(packs, &(&1.key == key)),
         %{} = check <- Enum.find(checks, &(&1.id == id)) do
      {pack, check}
    else
      _gone -> {nil, nil}
    end
  end

  defp opened(nil, _packs), do: {nil, nil}

  defp title(nil, _check), do: gettext("Check packs")
  defp title(pack, nil), do: pack.name
  defp title(_pack, check), do: check.name || check.check

  defp chips(nil, _check, _profile), do: []

  defp chips(%{off: nil} = pack, nil, profile) do
    on = Enum.count(pack.checks, &Packs.on?(&1, profile))

    [
      {:ok, gettext("{$on} of {$count} checks on", on: on, count: length(pack.checks))},
      {:info, gettext("Profile: {$profile}", profile: Profile.label(profile))}
    ]
  end

  defp chips(%{off: nil}, check, profile) do
    name = Profile.label(profile)

    on =
      if Packs.on?(check, profile),
        do: {:ok, gettext("On in {$profile}", profile: name)},
        else: {:mute, gettext("Off in {$profile}", profile: name)}

    [{:info, Words.kind(check.kind)}, on]
  end

  defp chips(_off, nil, _profile), do: [{:mute, gettext("Switched off")}]

  defp chips(_off, check, _profile),
    do: [{:info, Words.kind(check.kind)}, {:mute, gettext("Switched off")}]

  defp sub(nil, _check), do: nil
  defp sub(pack, nil), do: gettext("A check pack · {$source}", source: source(pack))
  defp sub(pack, _check), do: gettext("A check of the pack \"{$pack}\"", pack: pack.name)

  attr(:pack, :map, required: true)
  attr(:used, :integer, required: true)
  attr(:gates, :map, default: nil)
  attr(:profile, :atom, required: true)
  attr(:place?, :boolean, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp pack(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-pack-drawer">
      <Components.drawer_note :if={@pack.off} tone={:warn} testid="checks-pack-off-why">
        {gettext("It is switched off: {$reason} Steps that use it run without these checks.",
          reason: ended(@pack.off.reason)
        )}
      </Components.drawer_note>
      <Components.drawer_section title={gettext("The pack")}>
        <p :if={@pack.about} class="m-0 mb-2 text-[13px] font-medium text-[#3a382f]">
          {@pack.about}
        </p>
        <Components.drawer_rows rows={rows(@pack, @used)} />
        <.place
          :if={Packs.of_code?(@pack)}
          place?={@place?}
          class="mt-2"
          testid="checks-pack-drawer-place"
        />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Its checks")}>
        <Components.drawer_list items={
          for check <- @pack.checks do
            on? = is_nil(@pack.off) and Packs.on?(check, @profile)

            %{
              title: check.name || check.check,
              note: Words.kind(check.kind) <> " · " <> from(check),
              tone: if(on?, do: :ok, else: :mute)
            }
          end
        } />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Last gates")}>
        <p class="m-0 text-[13px] font-medium text-[#3a382f]">
          {Words.gates((@gates && @gates.gates) || [])}
        </p>
      </Components.drawer_section>
      <div :if={@may?} class="flex flex-wrap gap-2">
        <Components.action_button
          variant={:primary}
          icon="plus"
          phx-click="add"
          phx-value-key={@pack.key}
          phx-target={@myself}
          data-testid="checks-pack-add"
        >
          {gettext("Add a check to it")}
        </Components.action_button>
        <Components.action_button
          :if={@pack.off}
          phx-click="on"
          phx-value-key={@pack.key}
          phx-target={@myself}
          data-testid="checks-pack-on"
        >
          {gettext("Switch it on")}
        </Components.action_button>
        <Components.action_button
          :if={is_nil(@pack.off)}
          variant={:danger_outline}
          phx-click="off"
          phx-value-key={@pack.key}
          phx-target={@myself}
          data-testid="checks-pack-off"
        >
          {gettext("Switch it off")}
        </Components.action_button>
        <Components.action_button
          :if={@pack.made? and @used == 0}
          variant={:danger_outline}
          phx-click="remove"
          phx-value-key={@pack.key}
          phx-target={@myself}
          data-testid="checks-pack-remove"
        >
          {gettext("Remove it")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  defp rows(pack, used),
    do:
      [
        {gettext("Comes from"), source(pack)},
        pack.source && pack.source.version && {gettext("Version"), pack.source.version},
        {gettext("Used by"), Words.used(used)},
        !Packs.of_code?(pack) && {gettext("Runs"), gettext("inside the run")},
        pack.made? && {gettext("A step starts it in"), Profile.label(pack.profile)}
      ]
      |> Enum.filter(& &1)

  defp from(check), do: gettext("from {$profile}", profile: Profile.label(check.from))

  attr(:pack, :map, required: true)
  attr(:check, :map, required: true)
  attr(:week, :any, default: nil)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp check(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-check-drawer">
      <Components.drawer_note :if={!@check.there?} tone={:warn}>
        {gettext("This check is not installed now, so a step that uses the pack waits for a person.")}
      </Components.drawer_note>
      <Components.drawer_section title={gettext("What it asks")}>
        <p class="m-0 text-[13px] font-semibold text-[#17161a]" data-testid="checks-check-asks">
          {asks(@check)}
        </p>
        <p class="m-0 mt-1 text-[12.5px] font-medium text-[#5c5a54]">
          {Words.kind_text(@check.kind)}
        </p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Facts")}>
        <Components.drawer_rows rows={[
          {gettext("Costs"), Words.cost(@check.cost)},
          {gettext("On from the profile"), Profile.label(@check.from)},
          {gettext("When it fails"), Words.when_fails(@check.kind, @check.when_fails)},
          {gettext("When it gives no answer"), Words.no_answer(@check.kind)}
        ]} />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Last 7 days")} testid="checks-check-week">
        <p :if={@week == :failed} class="m-0 text-[12.5px] font-medium text-[#5c5a54]">
          {gettext("Its numbers could not be read.")}
        </p>
        <span :if={is_nil(@week)} class="mk-skel block h-12 rounded-lg"></span>
        <Components.drawer_rows
          :if={is_map(@week)}
          rows={[
            {gettext("Asked"), times(@week.asked)},
            {gettext("Failed"), Localized.number(@week.failed)},
            {gettext("Gave no answer"), Localized.number(@week.unknown)}
          ]}
        />
      </Components.drawer_section>
      <div class="flex flex-wrap gap-2">
        <Components.action_button
          variant={:primary}
          phx-click="findings"
          phx-value-name={@check.name || @check.check}
          phx-target={@myself}
          data-testid="checks-check-findings"
        >
          {gettext("See its findings")}
        </Components.action_button>
        <Components.action_button
          :if={@may? and @check.made != nil}
          variant={:danger_outline}
          phx-click="check_remove"
          phx-value-key={@pack.key}
          phx-value-id={@check.id}
          phx-target={@myself}
          data-testid="checks-check-remove"
        >
          {gettext("Take it out of the pack")}
        </Components.action_button>
      </div>
    </div>
    """
  end

  defp asks(%{check: key, options: options, about: about}) do
    with {:ok, grader} <- Plugins.fetch(:checks, key),
         {:ok, built} <- Grader.options(grader, options) do
      grader |> Grader.expects(built) |> unmark()
    else
      _gone_or_too_little -> about || key
    end
  end

  defp times(count),
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 time}}\n* {{{$count} times}}",
        count: count
      )

  defp ended(text), do: if(String.ends_with?(text, [".", "!", "?"]), do: text, else: text <> ".")
end
