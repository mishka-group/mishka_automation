# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.PackDrawer do
  @moduledoc """
  The drawer of a pack or of one of its checks on Checks and learning (#337). A pack says where it
  comes from, lists its checks and the workflows that use it, each a link, and how its last results
  went. A check says what it asks, the newest things it found with a link to them all, and its week.
  Under them stands what may be done to it (`MishkaAutomationWeb.Checks.Packs` answers the presses);
  `off/1`, `remove/1` and `take_out/1` are the questions asked first.

  ## Test ids

  `checks-pack-gone`, `checks-pack-loading`; a pack's `checks-pack-drawer`, `checks-pack-off-why`, each
  `checks-pack-drawer-check`, `checks-pack-users` with each `checks-pack-user` and `checks-pack-users-more`,
  `checks-pack-findings`, `checks-pack-off`, `checks-pack-on`, `checks-pack-remove`, `checks-pack-add`; a
  check's `checks-check-drawer`, `checks-check-asks`, `checks-check-found` with each
  `checks-check-finding`, `checks-check-findings`, `checks-check-pack`, `checks-check-week` and
  `checks-check-remove`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias MishkaAutomation.Evals.{Grader, Packs, Profile}
  alias MishkaAutomation.{PlainWords, Plugins}
  alias MishkaAutomationWeb.Checks.{Section, Words}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias Phoenix.LiveView.JS

  @doc "The name of a check, which its findings are found by."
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
  attr(:packs, :any, required: true, doc: "the packs, nil while they are read")
  attr(:used, :map, required: true)
  attr(:gates, :map, required: true)
  attr(:found, :any, required: true, doc: "`MishkaAutomation.Evals.Findings.standing/4`, or nil")
  attr(:finds?, :boolean, required: true, doc: "whether the person may read what checks found")

  attr(:details, :any,
    default: nil,
    doc: "what it read for itself, nil while it reads, or `:failed`"
  )

  attr(:context, :map, required: true)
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
      chips={chips(@pack, @check, @profile)}
    >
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
      <.pack
        :if={@pack && is_nil(@check)}
        pack={@pack}
        used={@used[@pack.key] || 0}
        gates={@gates[@pack.key]}
        found={(@found && @found.checks) || %{}}
        details={@details}
        context={@context}
        profile={@profile}
        place?={@place?}
        may?={@may?}
        myself={@myself}
      />
      <.check
        :if={@check}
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
  attr(:found, :map, required: true)
  attr(:details, :any, default: nil)
  attr(:context, :map, required: true)
  attr(:profile, :atom, required: true)
  attr(:place?, :boolean, required: true)
  attr(:may?, :boolean, required: true)
  attr(:myself, :any, required: true)

  defp pack(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-pack-drawer">
      <.top of={@pack.key} />
      <Components.drawer_note :if={@pack.off} tone={:warn} testid="checks-pack-off-why">
        {gettext("It is switched off: {$reason} Steps that use it run without these checks.",
          reason: ended(@pack.off.reason)
        )}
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
              note: line([Words.kind(check.kind), from(check), standing(@found[name(check)])]),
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
      <Components.drawer_section title={gettext("Last results")}>
        <p class="m-0 text-[13px] font-medium text-[#3a382f]">
          {Words.gates((@gates && @gates.gates) || [])}
        </p>
      </Components.drawer_section>
      <div :if={is_map(@details) and is_integer(@details[:all])} class="flex flex-wrap gap-2">
        <Components.action_button
          :if={@details.all > 0}
          patch={Section.tab_path("findings", %{"findings" => "all", "pack" => @pack.key})}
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

  attr(:of, :string,
    required: true,
    doc: "what the drawer shows, so that another one is another element"
  )

  # Takes the focus when a press inside the drawer changes what it shows, so a person reads from the top.
  defp top(assigns) do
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

  defp rows(pack),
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
        name: name(assigns.check),
        week: of(assigns.details, :week),
        newest: of(assigns.details, :newest)
      )

    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-check-drawer">
      <.top of={@pack.key <> ":" <> @check.id} />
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
      <.found name={@name} finds?={@finds?} newest={@newest} />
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
          :if={@finds?}
          variant={:primary}
          patch={Section.tab_path("findings", %{"findings" => "all", "check" => @name})}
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

  defp of(:failed, _name), do: :failed
  defp of(%{} = details, name), do: details[name]
  defp of(nil, _name), do: nil

  attr(:name, :string, required: true)
  attr(:finds?, :boolean, required: true)
  attr(:newest, :any, required: true)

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
                Section.tab_path("findings", %{
                  "findings" => "all",
                  "check" => @name,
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
