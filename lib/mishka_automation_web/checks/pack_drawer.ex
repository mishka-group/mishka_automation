# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.PackDrawer do
  @moduledoc """
  The drawer of a pack or of one of its checks on Checks and learning (#337). A pack says where it
  comes from, lists its checks and the workflows that use it, each a link, and how its last results
  went. A check says what it asks, the newest things it found with a link to them all, what the site set
  for it, and why it needs a look when it does (`MishkaAutomationWeb.Checks.Care`). Both have their last
  30 days, which the page read (`context.numbers`). Under them stands what may be done to it
  (`MishkaAutomationWeb.Checks.Packs` answers the presses); `off/1`, `remove/1`, `take_out/1` and `set/3`
  are the questions asked first.

  It is always of one site, which its presses name and which it says when the page shows another or every
  one. A pack a plugin brings, for a master who shows every site, is drawn by
  `MishkaAutomationWeb.Checks.PackSites` instead, and leads here from each of its sites.

  What a site may set for one check (`changes/1`), by its word: `"strict"`, it is on from Strict only;
  `"own"`, from its pack's profile again; `"note"`, it only writes down what it finds; `"block"`, it
  keeps the step again. Of a security check the two that make it weaker ask a second person, as taking it out and
  switching its pack off do (`MishkaAutomation.Evals.PackRule`), and `"back"` takes that question back.

  ## Test ids

  `checks-pack-gone`, `checks-pack-loading`, `checks-drawer-site`, `checks-drawer-every`; a pack's `checks-pack-drawer`, `checks-pack-off-why`, `checks-pack-asked`, `checks-pack-back`, each
  `checks-pack-drawer-check`, `checks-pack-users` with each `checks-pack-user` and `checks-pack-users-more`,
  `checks-pack-month`, `checks-pack-findings`, `checks-pack-off`, `checks-pack-on`, `checks-pack-remove`, `checks-pack-add`; a
  check's `checks-check-drawer`, `checks-check-asks`, `checks-check-found` with each
  `checks-check-finding`, `checks-check-findings`, `checks-check-pack`, `checks-check-care`,
  `checks-check-month`, `checks-check-set-why`, `checks-check-asked`, each
  `checks-check-set-<strict|own|note|block|back>` and `checks-check-remove`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias MishkaAutomation.Evals.{
    CheckHealth,
    EverySite,
    Grader,
    PackGates,
    PackRule,
    Packs,
    Profile
  }

  alias MishkaAutomation.{PlainWords, Plugins}
  alias MishkaAutomationWeb.Checks.{Care, PackSites, Section, Words}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Knowledge.Words, as: Knowledge
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias Phoenix.LiveView.JS

  @doc "What the findings of `check` of `pack` are found by in the address (`MishkaAutomation.Evals.Packs.entry/2`)."
  @spec entry(Packs.t(), Packs.check()) :: String.t()
  def entry(%{key: key}, %{id: id}), do: Packs.entry(key, id)

  @doc "The name of a check."
  @spec name(Packs.check()) :: String.t()
  def name(check), do: check.name || check.check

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
        ) <> if(PackRule.two_people?(pack), do: " " <> second(pack), else: ""),
      tone: :danger,
      confirm_label: agreed(pack, gettext("Switch it off")),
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

  @doc "Asks before `check` leaves its pack, with why when a second person is asked."
  @spec take_out(Packs.t(), Packs.check()) :: keyword()
  def take_out(pack, check) do
    does = gettext("No step that uses the pack asks it any more.")

    confirm = [
      title: gettext("Take this check out of \"{$pack}\"?", pack: pack.name),
      tone: :danger,
      confirm_label: agreed(check, gettext("Take it out"))
    ]

    case PackRule.two_people?(check) do
      true ->
        confirm ++
          [
            body: does <> " " <> second(check),
            reason: [
              label: gettext("Why"),
              placeholder: gettext("Another check looks for the same"),
              required: true
            ]
          ]

      false ->
        confirm ++ [body: does <> " " <> gettext("This cannot be taken back.")]
    end
  end

  @doc "What a person may set for `check` on their site, each by its word (see the moduledoc). None while a second person is asked but taking that back."
  @spec changes(Packs.check()) :: [String.t()]
  def changes(%{there?: false}), do: []
  def changes(%{set: %{"asked" => %{}}}), do: ["back"]

  def changes(%{set: set, own: own, runs: runs} = check) do
    set = set || %{}

    [
      if(set["from"], do: "own", else: own.from != :strict && "strict"),
      cond do
        set["when_fails"] -> "block"
        runs == :place or check.when_fails == "note" -> nil
        true -> "note"
      end
    ]
    |> Enum.filter(& &1)
  end

  @doc "A change of `changes/1` as its button says it."
  @spec change(String.t(), Packs.check()) :: String.t()
  def change("strict", _check), do: gettext("Use it from Strict only")

  def change("own", check),
    do: gettext("Use it from {$profile} again", profile: Profile.label(check.own.from))

  def change("note", _check), do: gettext("Only write it down")
  def change("block", _check), do: gettext("Let it block again")
  def change("back", _check), do: gettext("Take the question back")

  @doc "Whether `change` makes its check do less, so that it asks for a reason, and for a second person on a security check."
  @spec weaker?(String.t()) :: boolean()
  def weaker?(change), do: change in ["strict", "note"]

  @doc "Asks for the reason before `check` is made to do less, and says who decides."
  @spec set(Packs.t(), Packs.check(), String.t()) :: keyword()
  def set(pack, check, change) do
    does =
      case change do
        "strict" ->
          gettext(
            "Only steps that use the pack \"{$pack}\" in Strict have it, from their next run.",
            pack: pack.name
          )

        "note" ->
          gettext(
            "What it finds is still listed, but it stops no step that uses the pack \"{$pack}\".",
            pack: pack.name
          )
      end

    [
      title: change(change, check) <> ": " <> name(check),
      body:
        does <>
          " " <>
          if(PackRule.two_people?(check),
            do: second(check),
            else: gettext("You can take it back here.")
          ),
      tone: :warning,
      confirm_label: agreed(check, change(change, check)),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("It stops work that is fine for us"),
        required: true
      ]
    ]
  end

  defp agreed(what, label),
    do: if(PackRule.two_people?(what), do: gettext("Ask a second person"), else: label)

  defp second(%{checks: _checks}),
    do:
      gettext(
        "It holds a security check, so one person can't do this alone: a second one is asked in Decisions, and nothing changes before their yes."
      )

  defp second(_check),
    do:
      gettext(
        "It is a security check, so one person can't do this alone: a second one is asked in Decisions, and nothing changes before their yes."
      )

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
  attr(:packs, :any, required: true, doc: "the packs, nil while they are read")
  attr(:used, :map, required: true)
  attr(:gates, :map, required: true)
  attr(:found, :any, required: true, doc: "`MishkaAutomation.Evals.Findings.standing/3`, or nil")
  attr(:finds?, :boolean, required: true, doc: "whether the person may read what checks found")

  attr(:details, :any,
    default: nil,
    doc: "what it read for itself, nil while it reads, or `:failed`"
  )

  attr(:context, :map, required: true)

  attr(:across, :map,
    default: nil,
    doc: "of every site: `MishkaAutomationWeb.Checks.PackSites.body/1`"
  )

  attr(:profile, :atom, required: true)
  attr(:place?, :boolean, required: true, doc: "whether the site has a server runner")
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  @doc "The drawer, see the moduledoc."
  def drawer(assigns) do
    {pack, check} = opened(assigns.open, assigns.packs || [])
    assigns = assign(assigns, pack: pack, check: check)

    ~H"""
    <Windows.drawer
      id={@id}
      ui={UIAdapter}
      title={title(@pack, @check)}
      sub={sub(@pack, @check)}
      icon="shield"
      chips={chips(@pack, @check, @profile, @across)}
    >
      <div
        :if={@pack && is_map_key(@context, :follows)}
        class="mb-3 flex flex-wrap items-center gap-x-3 gap-y-1"
      >
        <Components.site_label
          name={Knowledge.site_name(@context.site_id)}
          testid="checks-drawer-site"
        />
        <.link
          :if={!@pack.made? and !@context.elsewhere?}
          patch={Section.path(@context, every(@check))}
          class="text-[12px] font-bold text-[#4f4bcc] no-underline hover:underline"
          data-testid="checks-drawer-every"
        >
          {gettext("See it on every site")}
        </.link>
      </div>
      <div
        :if={is_nil(@packs) and @open != nil}
        class="mk-late flex flex-col gap-3"
        data-testid="checks-pack-loading"
      >
        <span :for={_ <- 1..3} class="mk-skel h-12 rounded-lg"></span>
      </div>
      <p
        :if={@packs != nil and is_nil(@pack) and @open != nil}
        class="m-0 text-[13px] font-medium text-[#5c5a54]"
        data-testid="checks-pack-gone"
      >
        {gettext("It is not there any more.")}
      </p>
      <PackSites.body
        :if={@pack && @across}
        pack={@pack}
        check={@check}
        across={@across}
        details={@details}
        found={@found || %{}}
        finds?={@finds?}
        context={@context}
        profile={@profile}
        may?={@may?}
        myself={@myself}
      />
      <.pack
        :if={@pack && is_nil(@check) && is_nil(@across)}
        pack={@pack}
        used={@used[@pack.key] || 0}
        gates={@gates[@pack.key]}
        found={@found || %{}}
        details={@details}
        context={@context}
        profile={@profile}
        place?={@place?}
        may?={@may?}
        myself={@myself}
      />
      <.check
        :if={@check && is_nil(@across)}
        pack={@pack}
        check={@check}
        finds?={@finds?}
        details={@details}
        context={@context}
        may?={@may?}
        myself={@myself}
      />
    </Windows.drawer>
    """
  end

  # A check its site added stands on that site alone, so the way back is its pack.
  defp every(%{made: %{}}), do: %{"at" => nil, "check" => nil}
  defp every(_shipped), do: %{"at" => nil}

  @doc "The pack and the check that `open` names among `packs`, each nil when it is gone. A check goes by its id or its name."
  @spec opened(tuple() | nil, [Packs.t()]) :: {Packs.t() | nil, Packs.check() | nil}
  def opened({:pack, key}, packs), do: {Enum.find(packs, &(&1.key == key)), nil}

  def opened({:check, key, id}, packs) do
    with %{checks: checks} = pack <- Enum.find(packs, &(&1.key == key)),
         %{} = check <- Enum.find(checks, &(&1.id == id)) || Enum.find(checks, &(name(&1) == id)) do
      {pack, check}
    else
      _gone -> {nil, nil}
    end
  end

  def opened(nil, _packs), do: {nil, nil}

  defp title(nil, _check), do: gettext("Check packs")
  defp title(pack, nil), do: pack.name
  defp title(_pack, check), do: name(check)

  defp chips(nil, _check, _profile, _across), do: []

  defp chips(_pack, nil, _profile, %{spread: %{sites: sites, off: off}}),
    do: [{:ok, PackSites.on(sites - off, sites)}]

  defp chips(_pack, %{} = check, profile, %{spread: %{sites: sites} = spread}),
    do: [
      {:info, Words.kind(check.kind)},
      {:ok,
       gettext("{$profile}: {$on}",
         profile: Profile.label(profile),
         on: PackSites.on(EverySite.on(spread, check, profile), sites)
       )}
    ]

  defp chips(_pack, _check, _profile, %{}), do: []
  defp chips(pack, check, profile, nil), do: chips(pack, check, profile)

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
  attr(:found, :map, required: true)
  attr(:details, :any, default: nil)
  attr(:context, :map, required: true)
  attr(:profile, :atom, required: true)
  attr(:place?, :boolean, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp pack(assigns) do
    assigns = assign(assigns, :asked, PackRule.asked(assigns.pack.row))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-pack-drawer">
      <.top of={@pack.key} />
      <Components.drawer_note :if={@pack.off} tone={:warn} testid="checks-pack-off-why">
        {gettext("It is switched off: {$reason} Steps that use it run without these checks.",
          reason: ended(@pack.off.reason)
        )}
      </Components.drawer_note>
      <Components.drawer_note :if={@asked} tone={:info} testid="checks-pack-asked">
        {asked(@asked, gettext("switch the pack off"))}
        <.link navigate={Routes.decisions_path()} class="font-bold text-[#4f4bcc]">
          {gettext("Decisions")}
        </.link>
      </Components.drawer_note>
      <Components.drawer_section title={gettext("The pack")}>
        <p :if={@pack.about} class="m-0 mb-2 text-[13px] font-medium text-[#3a382f]">
          {@pack.about}
        </p>
        <Components.drawer_rows rows={rows(@pack)} />
        <.place
          :if={Packs.of_code?(@pack)}
          place?={@place?}
          class="mt-2"
          testid="checks-pack-drawer-place"
        />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Its checks: press one")}>
        <Components.drawer_list items={
          for check <- @pack.checks do
            on? = is_nil(@pack.off) and Packs.on?(check, @profile)

            %{
              title: name(check),
              note:
                line([Words.kind(check.kind), from(check), standing(@found[entry(@pack, check)])]),
              tone: if(on?, do: :ok, else: :mute),
              patch: Section.path(@context, %{"pack" => @pack.key, "check" => check.id}),
              testid: "checks-pack-drawer-check"
            }
          end
        } />
        <p :if={@pack.checks == []} class="m-0 text-[12.5px] font-medium text-[#6f6d68]">
          {gettext("It has no check yet.")}
        </p>
      </Components.drawer_section>
      <.users used={@used} details={@details} myself={@myself} />
      <.month
        numbers={@context.numbers}
        of={for check <- @pack.checks, do: {@pack.key, check.id}}
        testid="checks-pack-month"
        last={
          {gettext("Last {$count} results", count: PackGates.most()),
           Words.gates((@gates && @gates.gates) || [])}
        }
      />
      <div
        :if={is_map(@details) and is_integer(@details[:all]) and !@context[:elsewhere?]}
        class="flex flex-wrap gap-2"
      >
        <Components.action_button
          :if={@details.all > 0}
          patch={Section.tab_path(@context, "findings", %{"findings" => "all", "pack" => @pack.key})}
          data-testid="checks-pack-findings"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{See its 1 finding}}\n* {{See its {$count} findings}}",
            count: @details.all
          )}
        </Components.action_button>
      </div>
      <div :if={@may?} class="flex flex-wrap gap-2">
        <Components.action_button
          variant={:primary}
          icon="plus"
          patch={Section.path(@context, %{"new" => "check", "pack" => @pack.key, "check" => nil})}
          data-testid="checks-pack-add"
        >
          {gettext("Add a check to it")}
        </Components.action_button>
        <Components.action_button
          :if={@pack.off}
          phx-click="on"
          phx-value-site={@context.site_id}
          phx-value-key={@pack.key}
          phx-target={@myself}
          data-testid="checks-pack-on"
        >
          {gettext("Switch it on")}
        </Components.action_button>
        <Components.action_button
          :if={@asked}
          phx-click="on"
          phx-value-site={@context.site_id}
          phx-value-key={@pack.key}
          phx-target={@myself}
          data-testid="checks-pack-back"
        >
          {gettext("Take the question back")}
        </Components.action_button>
        <Components.action_button
          :if={is_nil(@pack.off) and is_nil(@asked)}
          variant={:danger_outline}
          phx-click="off"
          phx-value-site={@context.site_id}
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
          phx-value-site={@context.site_id}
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

  attr(:of, :string,
    required: true,
    doc: "what the drawer shows, so that another one is another element"
  )

  @doc "Takes the focus when a press inside the drawer changes what it shows, so a person reads from the top."
  def top(assigns) do
    ~H"""
    <span
      id={"checks-drawer-top-" <> Base.encode16(@of, case: :lower)}
      tabindex="-1"
      class="-mb-4 block outline-none"
      phx-mounted={JS.focus()}
    ></span>
    """
  end

  attr(:used, :integer, required: true)
  attr(:details, :any, required: true)
  attr(:myself, :any, required: true)

  defp users(assigns) do
    assigns = assign(assigns, :users, of(assigns.details, :users))

    ~H"""
    <Components.drawer_section
      title={gettext("Workflows that use it: {$count}", count: @used)}
      testid="checks-pack-users"
    >
      <p :if={@used == 0} class="m-0 text-[12.5px] font-medium text-[#5c5a54]">
        {gettext("No workflow uses it yet. Pick it on a step in the builder.")}
        <.link navigate={Routes.workflows_path()} class="font-bold text-[#4f4bcc]">
          {gettext("Workflows")}
        </.link>
      </p>
      <.workflows :if={@used > 0} users={@users} read?={@details != nil} myself={@myself} />
    </Components.drawer_section>
    """
  end

  attr(:users, :any, required: true)
  attr(:read?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp workflows(%{read?: false} = assigns) do
    ~H"""
    <span class="mk-skel block h-12 rounded-lg"></span>
    """
  end

  defp workflows(%{users: %{rows: [_one | _more]}} = assigns) do
    ~H"""
    <div class="flex flex-col gap-2">
      <Components.drawer_list items={
        for user <- @users.rows,
            do: %{
              title: user.name,
              note: user(user),
              tone: :info,
              navigate: Routes.workflow_path(user.id),
              testid: "checks-pack-user"
            }
      } />
      <Components.action_button
        :if={@users.more?}
        class="self-start"
        phx-click="users"
        phx-target={@myself}
        data-testid="checks-pack-users-more"
      >
        {gettext("Show more workflows")}
      </Components.action_button>
    </div>
    """
  end

  defp workflows(assigns) do
    ~H"""
    <p class="m-0 text-[12.5px] font-medium text-[#5c5a54]">
      {if @users == :failed,
        do: gettext("They could not be read."),
        else: gettext("Your role does not open these workflows.")}
    </p>
    """
  end

  defp user(%{steps: steps, draft?: draft?}) do
    steps = Enum.map_join(steps, ", ", &"#{&1.name} (#{Profile.label(&1.profile)})")
    if draft?, do: gettext("{$steps}, in its draft", steps: steps), else: steps
  end

  @doc "What is known of a pack, as rows of its drawer."
  @spec rows(Packs.t()) :: [{String.t(), String.t()}]
  def rows(pack),
    do:
      [
        {gettext("Comes from"), source(pack)},
        pack.source && pack.source.version && {gettext("Version"), pack.source.version},
        !Packs.of_code?(pack) && {gettext("Runs"), gettext("inside the run")},
        pack.made? && {gettext("A step starts it in"), Profile.label(pack.profile)}
      ]
      |> Enum.filter(& &1)

  defp standing(%{found: 0}), do: gettext("nothing stands")

  defp standing(%{found: count, new: 0}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 finding, known}}\n* {{{$count} findings, all known}}",
        count: count
      )

  defp standing(%{found: count, new: new}),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 finding, new}}\n* {{{$count} findings, {$new} new}}",
        count: count,
        new: new
      )

  defp standing(nil), do: nil

  defp line(parts), do: parts |> Enum.filter(& &1) |> Enum.join(" · ")

  defp from(check), do: gettext("from {$profile}", profile: Profile.label(check.from))

  attr(:pack, :map, required: true)
  attr(:check, :map, required: true)
  attr(:finds?, :boolean, required: true)
  attr(:details, :any, default: nil)
  attr(:context, :map, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp check(assigns) do
    assigns =
      assign(assigns,
        entry: entry(assigns.pack, assigns.check),
        newest: of(assigns.details, :newest),
        care: cared(assigns.context.numbers, assigns.pack, assigns.check),
        set: assigns.check.set || %{}
      )

    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-check-drawer">
      <.top of={@pack.key <> ":" <> @check.id} />
      <Components.drawer_note :if={!@check.there?} tone={:warn}>
        {gettext("This check is not installed now, so a step that uses the pack waits for a person.")}
      </Components.drawer_note>
      <Components.drawer_note :if={@care} tone={:warn} testid="checks-check-care">
        {gettext("It needs a look: {$flag}.", flag: Care.label(@care.flag))} {Care.why(@care)}
      </Components.drawer_note>
      <Components.drawer_note :if={@set["asked"]} tone={:info} testid="checks-check-asked">
        {asked(@set["asked"], does(@set["asked"]))}
        <.link navigate={Routes.decisions_path()} class="font-bold text-[#4f4bcc]">
          {gettext("Decisions")}
        </.link>
      </Components.drawer_note>
      <Components.drawer_note :if={@set["from"] || @set["when_fails"]} testid="checks-check-set-why">
        {was_set(@set)}
      </Components.drawer_note>
      <Components.drawer_section title={gettext("What it asks")}>
        <p class="m-0 text-[13px] font-semibold text-[#17161a]" data-testid="checks-check-asks">
          {asks(@check)}
        </p>
        <p class="m-0 mt-1 text-[12.5px] font-medium text-[#5c5a54]">
          {Words.kind_text(@check.kind)}
        </p>
      </Components.drawer_section>
      <.found entry={@entry} finds?={@finds?} newest={@newest} context={@context} />
      <Components.drawer_section title={gettext("Facts")}>
        <Components.drawer_rows rows={[
          {gettext("Costs"), Words.cost(@check.cost)},
          {gettext("On from the profile"), Profile.label(@check.from)},
          {gettext("When it fails"), Words.when_fails(@check.kind, @check.when_fails)},
          {gettext("When it gives no answer"), Words.no_answer(@check.kind)}
        ]} />
      </Components.drawer_section>
      <.month
        numbers={@context.numbers}
        of={[{@pack.key, @check.id}]}
        testid="checks-check-month"
      />
      <div :if={@may? and is_nil(@pack.off)} class="flex flex-wrap gap-2">
        <Components.action_button
          :for={change <- changes(@check)}
          phx-click="set"
          phx-value-site={@context.site_id}
          phx-value-key={@pack.key}
          phx-value-id={@check.id}
          phx-value-change={change}
          phx-target={@myself}
          data-testid={"checks-check-set-" <> change}
        >
          {change(change, @check)}
        </Components.action_button>
      </div>
      <div class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@finds? and !@context[:elsewhere?]}
          variant={:primary}
          patch={Section.tab_path(@context, "findings", %{"findings" => "all", "check" => @entry})}
          data-testid="checks-check-findings"
        >
          {gettext("See all its findings")}
        </Components.action_button>
        <Components.action_button
          patch={Section.path(@context, %{"pack" => @pack.key, "check" => nil})}
          data-testid="checks-check-pack"
        >
          {gettext("Open its pack")}
        </Components.action_button>
        <Components.action_button
          :if={@may? and @check.made != nil and is_nil(@set["asked"])}
          variant={:danger_outline}
          phx-click="check_remove"
          phx-value-site={@context.site_id}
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

  defp cared(%{care: [_one | _more] = care}, pack, check),
    do: Enum.find(care, &(&1.pack.key == pack.key and &1.check.id == check.id))

  defp cared(_none, _pack, _check), do: nil

  defp asked(%{"by" => by, "reason" => reason}, what),
    do:
      gettext(
        "{$who} asked a second person: {$what}. \"{$reason}\" Until their yes it stays as it is.",
        who: by || gettext("Somebody"),
        what: what,
        reason: reason
      )

  defp was_set(%{"by" => by, "reason" => reason} = set) do
    said =
      gettext("Set on this site by {$who}: {$what}. \"{$reason}\"",
        who: by || gettext("somebody"),
        what: does(set),
        reason: reason
      )

    case set["agreed_by"] do
      nil -> said
      second -> said <> " " <> gettext("{$who} agreed.", who: second)
    end
  end

  defp does(%{"remove" => true}), do: gettext("take it out of the pack")

  defp does(set) do
    [
      set["from"] &&
        gettext("on from {$profile} only", profile: Profile.label(Profile.named(set["from"]))),
      set["when_fails"] && gettext("it only writes down what it finds")
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
  end

  attr(:numbers, :any, required: true, doc: "the page's, nil until they are read")
  attr(:of, :list, required: true, doc: "the checks that are counted")
  attr(:testid, :string, required: true)
  attr(:last, :any, default: nil, doc: "a row that stands first")

  @doc "The last 30 days of the checks `of` together."
  def month(assigns) do
    assigns = assign(assigns, :sum, sum(assigns.numbers, assigns.of))

    ~H"""
    <Components.drawer_section
      title={gettext("Last {$days} days", days: CheckHealth.days())}
      testid={@testid}
    >
      <span :if={is_nil(@sum)} class="mk-skel block h-24 rounded-lg"></span>
      <Components.drawer_rows :if={@sum} rows={List.wrap(@last) ++ counted(@sum)} />
    </Components.drawer_section>
    """
  end

  @doc """
  The last 30 days of the checks `keys` (`t:MishkaAutomation.Evals.CheckHealth.key/0`) together, from the page's
  numbers; nil until they are read.
  """
  @spec sum(map() | nil, [CheckHealth.key()]) :: CheckHealth.numbers() | nil
  def sum(%{month: %{} = month}, keys) do
    keys
    |> Enum.map(&month[&1])
    |> Enum.filter(& &1)
    |> Enum.reduce(CheckHealth.none(), fn numbers, sum ->
      Map.merge(sum, numbers, fn _name, a, b -> plus(a, b) end)
    end)
  end

  def sum(_not_read, _keys), do: nil

  defp plus(nil, b), do: b
  defp plus(a, nil), do: a
  defp plus(%Decimal{} = a, b), do: Decimal.add(a, b)
  defp plus(a, b), do: a + b

  defp counted(%{asked: 0}), do: [{gettext("Asked"), gettext("not once")}]

  defp counted(sum),
    do:
      [
        {gettext("Asked"), Words.times(sum.asked)},
        {gettext("Failed first"), Words.times(sum.failed)},
        {gettext("Repaired in the same run"), Words.times(sum.repaired)},
        {gettext("Let pass by a person"),
         gettext("{$some} of {$count} findings", some: sum.overruled, count: sum.found)},
        {gettext("Gave no answer"), Words.times(sum.unknown)},
        {gettext("Took each time"), Words.each(sum)},
        {gettext("Spent in all"), Words.spent(sum)}
      ]
      |> Enum.filter(&elem(&1, 1))

  defp of(:failed, _name), do: :failed
  defp of(%{} = details, name), do: details[name]
  defp of(nil, _name), do: nil

  attr(:entry, :string, required: true)
  attr(:finds?, :boolean, required: true)
  attr(:newest, :any, required: true)
  attr(:context, :map, required: true)

  defp found(%{finds?: false} = assigns) do
    ~H"""
    <Components.drawer_section title={gettext("What it found")} testid="checks-check-found">
      <p class="m-0 text-[12.5px] font-medium text-[#5c5a54]">{Words.closed()}</p>
    </Components.drawer_section>
    """
  end

  defp found(assigns) do
    ~H"""
    <Components.drawer_section title={found_title(@newest)} testid="checks-check-found">
      <span :if={is_nil(@newest)} class="mk-skel block h-12 rounded-lg"></span>
      <p :if={@newest == :failed} class="m-0 text-[12.5px] font-medium text-[#5c5a54]">
        {gettext("What it found could not be read.")}
      </p>
      <p
        :if={is_map(@newest) and @newest.rows == []}
        class="m-0 text-[12.5px] font-medium text-[#5c5a54]"
      >
        {gettext("It has found nothing yet.")}
      </p>
      <Components.drawer_list
        :if={is_map(@newest) and @newest.rows != []}
        items={
          for finding <- @newest.rows do
            seen = Words.seen(finding)

            %{
              title: finding.said,
              note: seen.text <> " · " <> WorkflowParts.ago(finding.last_at),
              tone: seen.tone,
              patch:
                Section.tab_path(@context, "findings", %{
                  "findings" => "all",
                  "check" => @entry,
                  "finding" => finding.id
                }),
              testid: "checks-check-finding"
            }
          end
        }
      />
    </Components.drawer_section>
    """
  end

  defp found_title(%{rows: [_one | _more] = rows, count: count}),
    do: gettext("What it found: {$shown} of {$count}", shown: length(rows), count: count)

  defp found_title(_none), do: gettext("What it found")

  @doc "What a check asks, with its options."
  @spec asks(Packs.check()) :: String.t()
  def asks(%{check: key, options: options, about: about}) do
    with {:ok, grader} <- Plugins.fetch(:checks, key),
         {:ok, built} <- Grader.options(grader, options) do
      grader |> Grader.expects(built) |> unmark()
    else
      _gone_or_too_little -> about || key
    end
  end

  defp ended(text), do: if(String.ends_with?(text, [".", "!", "?"]), do: text, else: text <> ".")
end
