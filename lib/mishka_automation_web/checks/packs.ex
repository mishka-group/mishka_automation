# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Packs do
  @moduledoc """
  "Check packs" on Checks and learning (#337, design board Checks): a card for each pack of the site,
  a plugin's first, with its checks, which of them are on in the profile looked at, how many findings
  of each still stand, and its last results. A pack and a check open a drawer; a pack is switched off
  there with a reason, and on again. "New check" and "New pack", the page's head buttons, are its
  windows.

  A section of the tab Checks (`MishkaAutomationWeb.Checks.Section`), one site's own. What is open is
  in the address, so a press is a link and Back closes what it opened:

    * `profile` (`light`, `standard`, `strict`; `standard` for any other word), which only changes what
      is shown: a step picks its own in the builder;
    * `pack`, the key of the pack whose drawer is open, and with `check` (its id) that check's;
    * `new`, `check` or `pack`, the window that is open; a check joins the `pack` the address names;
    * `q`, the words a pack or one of its checks has (`MishkaAutomationWeb.Checks.Find`), with more packs
      than are shown at once.

  Nine packs are drawn, and nine more at a press.

  It reads off the paint: the packs, how many workflows use each, their newest results and how many
  findings stand (`MishkaAutomation.Evals.Packs`, `MishkaAutomation.Evals.PackGates`,
  `MishkaAutomation.Evals.Findings.standing/3`), four queries whatever their number, again when a pack
  changes or a run moved, at most once every two seconds. An open drawer reads its own with them: the
  workflows that use a pack and how much it found, or a check's newest findings. Its last 30 days are
  the page's (`context.numbers`).

  What a person sets for one check of a pack is asked here with its reason, from its drawer or from
  `MishkaAutomationWeb.Checks.Care` (`{:check_set, pack, check, change}`, the words of
  `MishkaAutomationWeb.Checks.PackDrawer.changes/1`).

  ## Test ids

  `checks-packs`, `checks-packs-profile-<name>`, each `checks-pack` (`data-key`, `data-off`) with
  `checks-pack-open`, `checks-pack-check` (`checks-pack-found` in it), `checks-pack-place`,
  `checks-pack-gates`, `checks-pack-rate`, `checks-pack-used` and `checks-pack-failed`; `checks-packs-more`,
  `checks-packs-none`, `checks-packs-loading`, `checks-packs-error`; the drawers' in `MishkaAutomationWeb.Checks.PackDrawer`; the windows'
  `checks-new-check-save` and `checks-new-pack-save`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{CheckPack, Scope, Topics}
  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Evals.{CheckHealth, PackGates, PackRule, Packs, Profile}
  alias MishkaAutomation.Evals.Findings, as: FindingRows
  alias MishkaAutomation.Evals.Page.{PackCheckForm, PackForm}
  alias MishkaAutomationWeb.Checks.{Find, Findings, FormWindow, PackDrawer, Section, Words}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Leave
  alias MishkaGervaz.Toast

  # How many findings of a check, and workflows of a pack, its drawer lists at once.
  @newest 5
  @users 10

  # How many packs are drawn at once; with more, they are searched.
  @cards 9

  @drawer "checks-packs-drawer"
  @window "checks-packs-window"

  @doc "What it hears beside the page's own topics: a pack that changed."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id), do: ["automation:check_pack:#{site_id}:changed"]

  @doc "A pack is one site's own."
  @spec one_site?() :: true
  def one_site?, do: true

  @doc "Whether the Undo of a message is its own: a pack that was switched off, or a check that was set."
  @spec undoes?(term()) :: boolean()
  def undoes?({:check_pack_on, _key}), do: true
  def undoes?({:check_set, _key, _id, _before}), do: true
  def undoes?(_undo), do: false

  @doc "Whether the reader of `context` may make a pack, so its head buttons are drawn."
  @spec may_make?(map()) :: boolean()
  def may_make?(%{actor: actor, site_id: site_id}),
    do: Scope.may?(CheckPack, :make, actor, site_id)

  @doc "The page's head button \"New check\": opens its window on the tab Checks."
  @spec new_check(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def new_check(socket, _params), do: new(socket, "check")

  @doc "The page's head button \"New pack\": opens its window on the tab Checks."
  @spec new_pack(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def new_pack(socket, _params), do: new(socket, "pack")

  defp new(%{assigns: %{context: %{all_sites: true}}} = socket, _what), do: socket
  defp new(socket, what), do: Leave.open(socket, Section.tab_path("checks", %{"new" => what}))

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       packs: nil,
       used: %{},
       gates: %{},
       found: nil,
       place?: false,
       failed?: false,
       refresh_due: nil,
       address: nil,
       drawer: nil,
       details: nil,
       most: @users,
       cards: @cards,
       made: nil,
       window: nil,
       round: 0
     )}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: context} = assigns, socket) do
    new_socket =
      socket
      |> assign(id: assigns.id, context: context, profile: profile(context.params["profile"]))
      |> assign(may?: may_make?(context), finds?: Findings.reads?(context.actor))
      |> searched(context.params["q"])
      |> Section.first(&read/1)
      |> opened()

    {:ok, new_socket}
  end

  # Other words begin with the first packs again.
  defp searched(%{assigns: before} = socket, given) do
    new_socket = Find.follow(socket, given)

    if new_socket.assigns.q == before[:q],
      do: new_socket,
      else: assign(new_socket, :cards, @cards)
  end

  defp profile(name), do: Enum.find(Profile.names(), :standard, &(to_string(&1) == name))

  # What the address names: a window, or the drawer of a check or of a pack.
  defp named(%{"new" => "check"} = params), do: {:new, {:check, params["pack"] || "content"}}
  defp named(%{"new" => "pack"}), do: {:new, :pack}

  defp named(%{"pack" => key, "check" => id}) when key != "" and id != "",
    do: {:drawer, {:check, key, id}}

  defp named(%{"pack" => key}) when key != "", do: {:drawer, {:pack, key}}
  defp named(_nothing), do: nil

  # The address names something else than before: that opens once the page is connected, and what was
  # open closes (the browser's Back).
  defp opened(%{assigns: %{context: %{params: params}, address: before}} = socket) do
    case {connected?(socket), named(params)} do
      {false, _named} ->
        socket

      {true, ^before} ->
        socket

      {true, named} ->
        socket |> assign(:address, named) |> put_away(before, named) |> shown(named)
    end
  end

  defp put_away(socket, {:drawer, _was}, {:drawer, _is}), do: socket

  defp put_away(socket, {:drawer, _was}, _is) do
    Section.window(:close, @drawer)
    socket
  end

  defp put_away(socket, {:new, _was}, _is) do
    Section.window(:close, @window)
    socket
  end

  defp put_away(socket, nil, _is), do: socket

  defp shown(socket, nil), do: socket

  defp shown(socket, {:drawer, drawer}) do
    Section.drawer(@drawer)
    socket |> assign(drawer: drawer, details: nil, most: @users) |> details()
  end

  defp shown(%{assigns: %{may?: false}} = socket, {:new, _what}) do
    Toast.send_toast(:info, gettext("Only an admin of Automation changes the packs."))
    Section.go_page(%{"new" => nil})
    socket
  end

  defp shown(socket, {:new, what}) do
    Section.window(:open, @window)
    socket |> assign(:window, what) |> update(:round, &(&1 + 1))
  end

  defp read(%{assigns: %{context: %{actor: actor, site_id: site_id}, finds?: finds?}}) do
    fn ->
      packs = Packs.all(site_id)
      keys = Enum.map(packs, & &1.key)

      %{
        packs: packs,
        used: Packs.used(keys, site_id),
        gates: PackGates.last(keys, site_id),
        found: if(finds?, do: standing(packs, keys, actor, site_id)),
        place?: Checks.place(site_id) != nil
      }
    end
  end

  defp standing(packs, keys, actor, site_id) do
    entries = for pack <- packs, check <- pack.checks, do: PackDrawer.entry(pack, check)

    FindingRows.standing(actor, site_id, keys ++ entries)
  end

  # What the open drawer shows of its own, once the packs are read: nothing when what it names is gone.
  defp details(%{assigns: %{packs: packs, drawer: drawer}} = socket) do
    case PackDrawer.opened(drawer, packs || []) do
      {nil, nil} ->
        socket

      {pack, check} ->
        read = asked(pack, check, socket.assigns, socket.assigns.most)
        MishkaGervaz.Messages.start_async(socket, :details, fn -> {drawer, read.()} end)
    end
  end

  defp asked(%{key: key}, nil, %{context: context, finds?: true}, most) do
    %{actor: actor, site_id: site_id} = context

    fn ->
      %{
        users: Packs.users(key, actor, site_id, most),
        all: FindingRows.how_many(actor, site_id, %{pack: key})
      }
    end
  end

  defp asked(_pack, nil, _closed, _most), do: fn -> %{users: nil, all: nil} end

  defp asked(pack, check, %{context: %{actor: actor, site_id: site_id}, finds?: finds?}, _most) do
    entry = PackDrawer.entry(pack, check)

    fn ->
      %{newest: if(finds?, do: FindingRows.newest(actor, site_id, %{check: entry}, @newest))}
    end
  end

  ## What it hears

  defp heard(socket, {:moved, :all}), do: Refresh.refresh(socket, &read/1, now: true)

  defp heard(%{assigns: %{context: %{site_id: site_id}}} = socket, {:moved, topics}) do
    cond do
      Section.moved?(topics, topics(site_id)) -> Refresh.refresh(socket, &read/1, now: true)
      Section.moved?(topics, Topics.checks(site_id)) -> Refresh.refresh(socket, &read/1)
      true -> socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  # It closed by the person, so the address names it no more: a window leaves what it was opened from.
  defp heard(%{assigns: %{address: {:drawer, _open}}} = socket, {:closed, @drawer}) do
    Section.go_page(%{"pack" => nil, "check" => nil})
    socket
  end

  defp heard(%{assigns: %{address: {:new, _what}, made: nil}} = socket, {:closed, @window}) do
    Section.go_page(%{"new" => nil})
    socket
  end

  defp heard(socket, {:form_saved, :create, %PackCheckForm{kept: %{pack: pack}}}) do
    Section.window(:close, @window)

    Toast.send_toast(
      :ok,
      gettext(
        "The check joined the pack \"{$pack}\". Steps that use it have it from the next run.",
        pack: name(socket, pack)
      )
    )

    socket |> assign(:made, pack.key) |> Refresh.refresh(&read/1, now: true)
  end

  defp heard(socket, {:form_saved, :create, %PackForm{name: name, kept: %{key: key}}}) do
    Section.window(:close, @window)

    Toast.send_toast(
      :ok,
      gettext("The pack \"{$pack}\" is ready. Pick it on a step in the builder.", pack: name),
      navigate: Routes.workflows_path(),
      link_label: gettext("Workflows")
    )

    socket |> assign(:made, key) |> Refresh.refresh(&read/1, now: true)
  end

  defp heard(socket, {:answer, "pack_off", %{"key" => key, "reason" => reason}}),
    do:
      together(
        socket,
        key,
        pack(socket, key),
        {:switch_off, :ask_switch_off},
        %{reason: reason},
        :off
      )

  defp heard(socket, {:answer, "pack_remove", %{"key" => key}}),
    do: changed(socket, key, &gone/2, :removed)

  defp heard(socket, {:answer, "check_remove", %{"key" => key, "id" => id} = said}) do
    case check(socket, key, id) do
      {_pack, check} ->
        given = %{check_id: id, reason: said["reason"]}
        actions = {:remove_check, :ask_remove_check}
        together(socket, key, check, actions, given, :check_removed)

      nil ->
        gone(socket)
    end
  end

  defp heard(socket, {:checks_find, text}), do: Find.typed(socket, text)

  defp heard(socket, {:check_set, key, id, change}), do: set(socket, key, id, change)

  defp heard(
         socket,
         {:answer, "check_set", %{"key" => key, "id" => id, "change" => change} = said}
       ) do
    case check(socket, key, id) do
      {_pack, check} -> set(socket, key, check, change, said["reason"])
      nil -> gone(socket)
    end
  end

  defp heard(socket, {:toast_undo, {:check_pack_on, key}}), do: switch_on(socket, key)

  defp heard(socket, {:toast_undo, {:check_set, key, id, before}}),
    do:
      changed(
        socket,
        key,
        &Scope.update(&1, :set_check, Map.put(before, :check_id, id), &2),
        :check_set_back
      )

  defp heard(socket, _message), do: socket

  # One person's own, or the question to a second one, as `PackRule` says of what it makes weaker.
  defp together(socket, _key, nil, _actions, _given, _done),
    do: Refresh.refresh(socket, &read/1, now: true)

  defp together(socket, key, what, {alone, ask}, given, done) do
    case {PackRule.two_people?(what), done} do
      {true, _done} ->
        changed(socket, key, &Scope.update(&1, ask, given, &2), {:asked, what})

      {false, :check_removed} ->
        changed(socket, key, &Scope.update(&1, alone, Map.delete(given, :reason), &2), done)

      {false, _done} ->
        changed(socket, key, &Scope.update(&1, alone, given, &2), done)
    end
  end

  # What makes a check do less is asked first, with why. The rest is done, and can be taken back.
  defp set(%{assigns: %{may?: false}} = socket, _key, _id, _change), do: socket

  defp set(socket, key, id, change) do
    case check(socket, key, id) do
      nil ->
        gone(socket)

      {pack, check} ->
        case {change in PackDrawer.changes(check), PackDrawer.weaker?(change)} do
          {false, _weaker?} ->
            Refresh.refresh(socket, &read/1, now: true)

          {true, true} ->
            asked = %{"key" => key, "id" => id, "change" => change}
            Section.ask(socket, PackDrawer.set(pack, check, change), "check_set", asked)

          {true, false} ->
            set(socket, key, check, change, nil)
        end
    end
  end

  defp set(socket, key, %{id: id} = check, change, reason) do
    two? = PackRule.two_people?(check) and PackDrawer.weaker?(change)
    action = if two?, do: :ask_check, else: :set_check
    given = Map.merge(%{check_id: id, reason: reason}, given(change))
    done = if two?, do: {:asked, check}, else: {:check, change, check, undone(check, change)}
    changed(socket, key, &Scope.update(&1, action, given, &2), done)
  end

  defp given("strict"), do: %{from: :strict}
  defp given("own"), do: %{from: :own}
  defp given("note"), do: %{when_fails: :note}
  defp given("block"), do: %{when_fails: :own}
  defp given("back"), do: %{}

  # What its Undo sets: what the change moved, as it was, with the reason it had. A security check has no
  # Undo: to make it weaker again takes a second person.
  defp undone(%{security: true}, _change), do: nil
  defp undone(_check, "back"), do: nil
  defp undone(_check, "strict"), do: %{from: :own}
  defp undone(_check, "note"), do: %{when_fails: :own}

  defp undone(%{set: set}, "own"),
    do: %{from: Profile.named(set["from"]), reason: set["reason"]}

  defp undone(%{set: set}, "block"), do: %{when_fails: :note, reason: set["reason"]}

  defp gone(socket) do
    Toast.send_toast(:error, gettext("This check is not in the pack any more."))
    Refresh.refresh(socket, &read/1, now: true)
  end

  defp check(socket, key, id) do
    with %{checks: checks} = pack <- pack(socket, key),
         %{} = check <- Enum.find(checks, &(&1.id == id)),
         do: {pack, check}
  end

  defp gone(row, actor) do
    case Scope.destroy(row, :destroy, actor) do
      :ok -> {:ok, row}
      {:error, error} -> {:error, error}
    end
  end

  # A pack that is on has a question that waits, which this takes back.
  defp switch_on(socket, key) do
    done = if match?(%{off: nil}, pack(socket, key)), do: :kept_on, else: :on
    changed(socket, key, &Scope.update(&1, :switch_on, %{}, &2), done)
  end

  defp changed(%{assigns: %{context: %{actor: actor}}} = socket, key, change, done) do
    pack = pack(socket, key)

    with {:ok, row} <- Packs.row(key, actor), {:ok, _changed} <- change.(row, actor) do
      said(done, (pack && pack.name) || "", key)
      if done == :removed, do: Section.window(:close, @drawer)
      if done == :check_removed, do: Section.go_page(%{"check" => nil})
    else
      {:error, error} -> Toast.send_toast(:error, FormWindow.sentence(error))
    end

    Refresh.refresh(socket, &read/1, now: true)
  end

  defp said(:off, name, key),
    do:
      Toast.send_toast(:warn, gettext("The pack \"{$pack}\" is off.", pack: name),
        undo: {:check_pack_on, key}
      )

  defp said(:on, name, key) do
    Section.forget(&(&1 == {:check_pack_on, key}))
    Toast.send_toast(:ok, gettext("The pack \"{$pack}\" is on again.", pack: name))
  end

  defp said(:kept_on, name, _key),
    do:
      Toast.send_toast(
        :ok,
        gettext("The question was taken back. The pack \"{$pack}\" stays on.", pack: name)
      )

  defp said(:removed, name, _key),
    do: Toast.send_toast(:ok, gettext("The pack \"{$pack}\" was removed.", pack: name))

  defp said(:check_removed, name, _key),
    do: Toast.send_toast(:ok, gettext("The check left the pack \"{$pack}\".", pack: name))

  defp said(:check_set_back, _name, _key),
    do: Toast.send_toast(:ok, gettext("The check is as it was."))

  defp said({:asked, what}, _name, _key) do
    says =
      case what do
        %{checks: _checks} ->
          gettext(
            "A second person was asked, on a card in Decisions. The pack stays on until their yes."
          )

        _check ->
          gettext(
            "A second person was asked, on a card in Decisions. The check stays as it is until their yes."
          )
      end

    Toast.send_toast(:info, says,
      navigate: Routes.decisions_path(),
      link_label: gettext("Decisions")
    )
  end

  defp said({:check, change, check, undo}, _name, key) do
    Section.forget(&match?({:check_set, ^key, _id, _before}, &1))
    undo = if undo, do: [undo: {:check_set, key, check.id, undo}], else: []
    Toast.send_toast(:ok, set_to(change, PackDrawer.name(check), check), undo)
  end

  defp set_to("strict", name, _check),
    do: gettext("\"{$check}\" is on from Strict only, from the next run.", check: name)

  defp set_to("own", name, check),
    do:
      gettext("\"{$check}\" is on from {$profile} again.",
        check: name,
        profile: Profile.label(check.own.from)
      )

  defp set_to("note", name, _check),
    do:
      gettext("\"{$check}\" only writes down what it finds now, and stops no step.", check: name)

  defp set_to("block", name, _check),
    do: gettext("\"{$check}\" keeps a step from going on again.", check: name)

  defp set_to("back", name, _check),
    do: gettext("The question was taken back. \"{$check}\" stays as it is.", check: name)

  defp pack(%{assigns: %{packs: packs}}, key), do: Enum.find(packs || [], &(&1.key == key))

  defp name(socket, %{key: key, name: own}) do
    case pack(socket, key) do
      nil -> own
      pack -> pack.name
    end
  end

  ## What is pressed

  @impl true
  def handle_event("retry", _params, socket) do
    new_socket = socket |> assign(failed?: false) |> Refresh.refresh(&read/1, now: true)
    {:noreply, new_socket}
  end

  def handle_event("cards", _params, socket),
    do: {:noreply, update(socket, :cards, &(&1 + @cards))}

  def handle_event("users", _params, socket),
    do: {:noreply, socket |> update(:most, &(&1 + @users)) |> details()}

  def handle_event("on", %{"key" => key}, socket), do: {:noreply, switch_on(socket, key)}

  def handle_event("off", %{"key" => key}, socket),
    do: {:noreply, ask(socket, key, &PackDrawer.off/1, "pack_off")}

  def handle_event("set", %{"key" => key, "id" => id, "change" => change}, socket),
    do: {:noreply, set(socket, key, id, change)}

  def handle_event("remove", %{"key" => key}, socket),
    do: {:noreply, ask(socket, key, &PackDrawer.remove/1, "pack_remove")}

  def handle_event("check_remove", %{"key" => key, "id" => id}, socket) do
    new_socket =
      case check(socket, key, id) do
        {_pack, check} ->
          confirm = &PackDrawer.take_out(&1, check)
          ask(socket, key, confirm, "check_remove", %{"id" => id})

        nil ->
          gone(socket)
      end

    {:noreply, new_socket}
  end

  defp ask(socket, key, confirm, event, more \\ %{}) do
    case pack(socket, key) do
      nil -> socket
      pack -> Section.ask(socket, confirm.(pack), event, Map.put(more, "key", key))
    end
  end

  @impl true
  def handle_async(:refresh, {:ok, read}, socket) do
    new_socket =
      socket
      |> assign(read)
      |> assign(failed?: false)
      |> made()
      |> details()
      |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  def handle_async(:refresh, {:exit, _reason}, socket) do
    new_socket =
      socket |> assign(failed?: is_nil(socket.assigns.packs)) |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  def handle_async(:details, {:ok, {drawer, details}}, %{assigns: %{drawer: drawer}} = socket),
    do: {:noreply, assign(socket, :details, details)}

  def handle_async(:details, {:ok, _of_another}, socket), do: {:noreply, socket}

  def handle_async(:details, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :details, :failed)}

  # The pack that was made, or that a check joined, opens once it is read.
  defp made(%{assigns: %{made: nil}} = socket), do: socket

  defp made(%{assigns: %{made: key}} = socket) do
    case pack(socket, key) do
      nil ->
        socket

      _pack ->
        Section.go_page(%{"new" => nil, "check" => nil, "pack" => key})
        assign(socket, :made, nil)
    end
  end

  ## What it shows

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :listed, listed(assigns.packs, assigns.q))

    ~H"""
    <div>
      <section id="packs" class="flex scroll-mt-20 flex-col gap-3.5" data-testid="checks-packs">
        <Section.head title={gettext("Check packs")}>
          <:sub>
            {gettext(
              "A pack is a set of checks a step uses together. Press a pack or a check to open it."
            )}
          </:sub>
          <div class="flex flex-wrap items-center gap-x-3 gap-y-2">
            <Find.box
              :if={@q || length(@packs || []) > most()}
              of={:packs}
              q={@q}
              round={@find_round}
              user={@context.actor}
            />
            <.link
              navigate={Routes.settings_path("plugins")}
              class="text-[12px] font-bold text-[#4f4bcc] no-underline hover:underline"
            >
              {gettext("Plugins that bring packs")}
            </.link>
            <Components.segmented
              label={gettext("Show which checks are on in this profile")}
              value={to_string(@profile)}
              options={
                for name <- Profile.names(),
                    do: %{
                      value: to_string(name),
                      label: Profile.label(name),
                      patch: Section.path(@context, %{"profile" => to_string(name)})
                    }
              }
              testid="checks-packs-profile"
            />
          </div>
        </Section.head>
        <p class="m-0 -mt-1.5 text-[12px] font-medium leading-[1.5] text-[#6f6d68]">
          {Words.profile_text(@profile)}
          {gettext("This only changes what you see here: each step picks its own in the builder.")}
        </p>

        <Section.failed
          :if={@failed?}
          title={gettext("The packs could not be read")}
          target={@myself}
          testid="checks-packs-error"
        />
        <div
          :if={!@failed?}
          class="grid grid-cols-3 items-start gap-3.5 max-[1100px]:grid-cols-2 max-[640px]:grid-cols-1"
          aria-busy={is_nil(@packs) && "true"}
        >
          <Section.card
            :for={_ <- 1..2}
            :if={is_nil(@packs)}
            class="mk-late flex flex-col gap-2"
            data-testid="checks-packs-loading"
          >
            <span class="mk-skel h-10 rounded-xl"></span>
            <span :for={_ <- 1..4} class="mk-skel h-6 rounded-lg"></span>
          </Section.card>
          <.pack
            :for={pack <- Enum.take(@listed, @cards)}
            pack={pack}
            profile={@profile}
            gates={@gates[pack.key]}
            found={@found || %{}}
            used={@used[pack.key] || 0}
            place?={@place?}
            context={@context}
          />
        </div>
        <Components.list_state
          :if={@packs && @q && @listed == []}
          status={:empty}
          title={gettext("No pack or check has \"{$words}\"", words: @q)}
          text={gettext("It looks in the names of the packs and of their checks.")}
          testid="checks-packs-none"
        >
          <:action>
            <Components.action_button patch={Section.path(@context, %{"q" => nil})}>
              {gettext("Show every pack")}
            </Components.action_button>
          </:action>
        </Components.list_state>
        <div :if={length(@listed) > @cards} class="flex justify-center">
          <Components.action_button
            phx-click="cards"
            phx-target={@myself}
            data-testid="checks-packs-more"
          >
            {gettext("Show more packs")}
          </Components.action_button>
        </div>
      </section>

      <PackDrawer.drawer
        id="checks-packs-drawer"
        open={@drawer}
        packs={@packs}
        used={@used}
        gates={@gates}
        found={@found}
        finds?={@finds?}
        details={@details}
        context={@context}
        profile={@profile}
        place?={@place?}
        may?={@may?}
        myself={@myself}
      />
      <FormWindow.window
        :if={@window}
        id="checks-packs-window"
        form={"checks-packs-form-#{@round}"}
        user={@context.actor}
        {window(@window, @packs || [])}
      />
    </div>
    """
  end

  defp window({:check, key}, packs),
    do: [
      resource: PackCheckForm,
      icon: "shield",
      title: gettext("New check"),
      sub: gettext("It joins a pack. Steps that use the pack get it at once."),
      width: "sm:w-[min(760px,calc(100vw-48px))]",
      note:
        gettext("What it finds on a record that is there already is known, and blocks nothing."),
      submit: gettext("Add the check"),
      save: "checks-new-check-save",
      defaults: %{packs: Enum.map(packs, &{&1.name, &1.key}), pack: key}
    ]

  defp window(:pack, _packs),
    do: [
      resource: PackForm,
      icon: "layers",
      title: gettext("New pack"),
      sub: gettext("A set of checks that steps can use together."),
      width: "sm:w-[min(720px,calc(100vw-48px))]",
      note: gettext("A plugin can bring a pack too. This form makes one by hand, for this site."),
      submit: gettext("Create the pack"),
      save: "checks-new-pack-save",
      defaults: %{}
    ]

  attr(:pack, :map, required: true)
  attr(:profile, :atom, required: true)
  attr(:gates, :map, default: nil)
  attr(:found, :map, required: true)
  attr(:used, :integer, required: true)
  attr(:place?, :boolean, required: true)
  attr(:context, :map, required: true)

  defp pack(assigns) do
    %{pack: pack, profile: profile, gates: read} = assigns
    off? = pack.off != nil

    assigns =
      assign(assigns,
        off?: off?,
        on: if(off?, do: 0, else: Enum.count(pack.checks, &Packs.on?(&1, profile))),
        failed: failed(pack, assigns.context.numbers),
        gates: (read && read.gates) || [],
        unsteady: (read && read.unsteady) || MapSet.new()
      )

    ~H"""
    <Section.card
      class={["p-4.5!", @off? && "opacity-60"]}
      data-testid="checks-pack"
      data-key={@pack.key}
      data-off={to_string(@off?)}
    >
      <.link
        patch={Section.path(@context, %{"pack" => @pack.key, "check" => nil})}
        title={gettext("Open this pack")}
        class="mk-row flex w-full items-center gap-[11px] rounded-xl p-0.5 text-left text-[#1b1a18] no-underline"
        data-testid="checks-pack-open"
      >
        <span class="flex size-10 flex-none items-center justify-center rounded-xl bg-[#eeedfb] text-[#4f4bcc]">
          <Components.glyph name={@pack.icon} size={19} />
        </span>
        <span class="min-w-0 flex-auto">
          <span class={["block text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
            {@pack.name}
          </span>
          <span class={["block truncate text-[10.5px] text-[#6f6d68]", Components.mono_font()]}>
            {PackDrawer.source(@pack)}
          </span>
        </span>
        <Components.chip>
          {if @off?,
            do: gettext("Off"),
            else: gettext("{$on} of {$count} on", on: @on, count: length(@pack.checks))}
        </Components.chip>
      </.link>
      <PackDrawer.place
        :if={Packs.of_code?(@pack)}
        place?={@place?}
        class="mt-2.5 px-2"
        testid="checks-pack-place"
      />
      <div class="mt-3 flex flex-col gap-[5px]">
        <.check
          :for={check <- @pack.checks}
          check={check}
          key={@pack.key}
          on?={!@off? and Packs.on?(check, @profile)}
          unsteady?={MapSet.member?(@unsteady, PackDrawer.entry(@pack, check))}
          found={@found[PackDrawer.entry(@pack, check)] || %{found: 0, new: 0}}
          context={@context}
        />
        <p :if={@pack.checks == []} class="m-0 px-2 text-xs font-medium text-[#6f6d68]">
          {gettext("It has no check yet.")}
        </p>
      </div>
      <div class="mt-3 border-t border-[#f0efea] pt-3">
        <div class="flex items-center justify-between gap-2">
          <span class="text-[10.5px] font-bold text-[#6f6d68]">
            {gettext("Last {$count} results", count: PackGates.most())}
          </span>
          <span
            class={["text-[10.5px] text-[#6f6d68]", Components.mono_font()]}
            data-testid="checks-pack-rate"
          >
            {Words.gates(@gates)}
          </span>
        </div>
        <div class="mt-1.5 flex h-4 gap-0.5" aria-hidden="true" data-testid="checks-pack-gates">
          <span
            :for={gate <- padded(@gates)}
            class={["min-w-0 flex-1 rounded-[2px]", bar(gate)]}
            data-gate={gate}
          ></span>
        </div>
        <p
          class="m-0 mt-2.5 text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="checks-pack-used"
        >
          <.link
            :if={@used > 0}
            patch={Section.path(@context, %{"pack" => @pack.key, "check" => nil})}
            class="font-bold text-[#4f4bcc] no-underline hover:underline"
          >
            {gettext("Used by {$workflows}", workflows: Words.used(@used))}
          </.link>
          <span :if={@failed > 0} data-testid="checks-pack-failed">
            · {gettext("{$count} failed first in {$days} days",
              count: Localized.number(@failed),
              days: CheckHealth.days()
            )}
          </span>
          <span :if={@used == 0}>
            {gettext("No workflow uses it yet.")}
            <.link navigate={Routes.workflows_path()} class="font-bold text-[#4f4bcc]">
              {gettext("Pick it on a step in the builder")}
            </.link>
          </span>
        </p>
      </div>
    </Section.card>
    """
  end

  defp failed(%{key: key, checks: checks}, numbers) do
    case PackDrawer.sum(numbers, Enum.map(checks, &{key, &1.id})) do
      %{failed: failed} -> failed
      nil -> 0
    end
  end

  defp most, do: @cards

  defp listed(packs, q),
    do:
      for(
        pack <- packs || [],
        Find.match?(q, [pack.name | Enum.map(pack.checks, &PackDrawer.name/1)]),
        do: pack
      )

  defp padded(gates), do: List.duplicate(nil, PackGates.most() - length(gates)) ++ gates

  defp bar(:pass), do: "bg-[#1f9d6b]"
  defp bar(:fail), do: "bg-[#c8546d]"
  defp bar(:unknown), do: "bg-[#e0a23a]"
  defp bar(nil), do: "bg-[#f0efea]"

  attr(:check, :map, required: true)
  attr(:key, :string, required: true)
  attr(:on?, :boolean, required: true)
  attr(:unsteady?, :boolean, required: true)

  attr(:found, :map,
    required: true,
    doc: "how many of its findings stand, and how many are `new`"
  )

  attr(:context, :map, required: true)

  defp check(assigns) do
    ~H"""
    <.link
      patch={Section.path(@context, %{"pack" => @key, "check" => @check.id})}
      class={[
        "mk-row grid w-full grid-cols-[8px_minmax(0,1fr)_auto_minmax(48px,auto)] items-center gap-2 rounded-[9px] px-[9px] py-1.5 text-left no-underline max-[640px]:min-h-11",
        (@on? && "bg-[#faf9f6]") || "bg-transparent"
      ]}
      data-testid="checks-pack-check"
      data-check={@check.check}
      data-on={to_string(@on?)}
    >
      <span class={["size-2 rounded-full", (@on? && "bg-[#1f9d6b]") || "bg-[#e4e2dc]"]}></span>
      <span class={[
        "truncate text-xs font-semibold max-[640px]:whitespace-normal",
        (@on? && "text-[#17161a]") || "text-[#6f6d68]"
      ]}>
        {PackDrawer.name(@check)}
        <span :if={@unsteady?} class="font-bold text-[#8a5a00]" data-testid="checks-pack-unsteady">
          · {gettext("unsteady")}
        </span>
      </span>
      <span class={["rounded-full px-2 py-0.5 text-[10.5px] font-bold", Words.kind_class(@check.kind)]}>
        {Words.kind(@check.kind)}
      </span>
      <span
        class={[
          "text-right text-[11px]",
          (@found.new > 0 && "font-bold text-[#a23a52]") || "font-medium text-[#6f6d68]"
        ]}
        data-testid="checks-pack-found"
      >
        {cond do
          !@check.there? -> gettext("gone")
          @found.new > 0 -> gettext("{$count} new", count: @found.new)
          @found.found > 0 -> gettext("{$count} known", count: @found.found)
          @on? -> nil
          true -> gettext("off")
        end}
      </span>
    </.link>
    """
  end
end
