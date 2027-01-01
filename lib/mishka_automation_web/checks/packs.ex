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

  For a master who shows every site, a pack a plugin brings is one card with on how many sites it and each of
  its checks is on, and opens to one row a site with its own switch (`MishkaAutomationWeb.Checks.PackSites`);
  a pack made on a site is a card of its own with its site, nine a page, searched in the database
  (`MishkaAutomation.Evals.EverySite`).

  A section of the tab Checks (`MishkaAutomationWeb.Checks.Section`). What is open is
  in the address, so a press is a link and Back closes what it opened:

    * `profile` (`light`, `standard`, `strict`; `standard` for any other word), which only changes what
      is shown: a step picks its own in the builder;
    * `pack`, the key of the pack whose drawer is open, and with `check` (its id) that check's;
    * `at`, the site the drawer shows them of, where the page shows another or every one;
    * `new`, `check` or `pack`, the window that is open; a check joins the `pack` the address names;
    * `q`, the words a pack or one of its checks has (`MishkaAutomationWeb.Checks.Find`), with more packs
      than are shown at once.

  Nine packs are drawn, and nine more at a press.

  It reads off the paint: the packs, how many workflows use each, their newest results and how many
  findings stand (`MishkaAutomation.Evals.Packs`, `MishkaAutomation.Evals.PackGates`,
  `MishkaAutomation.Evals.Findings.standing/3`), four queries whatever their number, again when a pack
  changes or a run moved, at most once every two seconds. An open drawer reads its own with them: the
  workflows that use a pack and how much it found, or a check's newest findings. Its last 30 days are
  the page's (`context.numbers`). With every site shown it is at most ten queries, however many sites there
  are, and a drawer of one site reads that site's pack with its numbers.

  What a person sets for one check of a pack is asked here with its reason, from its drawer or from
  `MishkaAutomationWeb.Checks.Care` (`{:check_set, {site, pack}, check, change}`, the words of
  `MishkaAutomationWeb.Checks.PackDrawer.changes/1`).

  ## Test ids

  `checks-packs`, `checks-packs-profile-<name>`, each `checks-pack` (`data-key`, `data-off`) with
  `checks-pack-open`, `checks-pack-many`, `checks-pack-site`, `checks-pack-check` (`checks-pack-found` and
  `checks-pack-check-sites` in it), `checks-pack-added`, `checks-pack-place`,
  `checks-pack-gates`, `checks-pack-rate`, `checks-pack-used` and `checks-pack-failed`; `checks-packs-more`, `checks-packs-pages`,
  `checks-packs-none`, `checks-packs-loading`, `checks-packs-error`; the drawers' in `MishkaAutomationWeb.Checks.PackDrawer`; the windows'
  `checks-new-check-save` and `checks-new-pack-save`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{CheckPack, Scope, Topics}
  alias MishkaAutomation.Coding.Checks
  alias MishkaAutomation.Evals.{CheckHealth, EverySite, PackGates, PackRule, Packs, Profile}
  alias MishkaAutomation.Evals.Findings, as: FindingRows
  alias MishkaAutomation.Evals.Page.{PackCheckForm, PackForm}
  alias MishkaAutomationWeb.Checks.{Find, Findings, FormWindow, Numbers}
  alias MishkaAutomationWeb.Checks.{PackDrawer, PackSites, Section, Words}
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Knowledge.Words, as: Knowledge
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaCmsCore.Layouts.SiteSwitcher
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Leave
  alias MishkaGervaz.Toast

  # How many findings of a check, and workflows or sites of a pack, its drawer lists at once.
  @newest 5
  @users 10

  # How many packs are drawn at once, and on a page of those sites made; with more, they are searched.
  @cards 9

  @drawer "checks-packs-drawer"
  @window "checks-packs-window"

  @doc "What it hears beside the page's own topics: a pack that changed."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id), do: ["automation:check_pack:#{site_id}:changed"]

  @doc "Whether the Undo of a message is its own: a pack that was switched off, or a check that was set."
  @spec undoes?(term()) :: boolean()
  def undoes?({:check_pack_on, _which}), do: true
  def undoes?({:check_set, _which, _id, _before}), do: true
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

  defp new(%{assigns: %{scope: scope}} = socket, what),
    do: Leave.open(socket, Section.tab_path(scope, "checks", %{"new" => what}))

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       packs: nil,
       used: %{},
       gates: %{},
       found: nil,
       place?: false,
       sites: %{},
       spread: %{},
       month: %{},
       count: 0,
       page: 1,
       failed?: false,
       refresh_due: nil,
       address: nil,
       drawer: nil,
       at: nil,
       there: nil,
       details: nil,
       find_site: nil,
       site_round: 0,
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
      else: new_socket |> assign(cards: @cards, page: 1) |> listed_anew()
  end

  # Those sites made are searched and paged in the database; the packs of one site are all here.
  defp listed_anew(%{assigns: %{started?: true, context: %{all_sites: true}}} = socket),
    do: Refresh.refresh(socket, &read/1, now: true)

  defp listed_anew(socket), do: socket

  defp profile(name), do: Enum.find(Profile.names(), :standard, &(to_string(&1) == name))

  # What the address names: a window, or the drawer of a check or of a pack, each with its site.
  defp named(%{params: params} = context), do: named(params, at(context))

  defp named(%{"new" => "check"} = params, at),
    do: {:new, {:check, params["pack"] || "content", at}}

  defp named(%{"new" => "pack"}, at), do: {:new, {:pack, at}}

  defp named(%{"pack" => key, "check" => id}, at) when key != "" and id != "",
    do: {:drawer, {{:check, key, id}, at}}

  defp named(%{"pack" => key}, at) when key != "", do: {:drawer, {{:pack, key}, at}}
  defp named(_nothing, _at), do: nil

  defp at(%{params: params, site_id: site_id}), do: Helpers.uuid(params["at"]) || site_id

  # The address names something else than before: that opens once the page is connected, and what was
  # open closes (the browser's Back).
  defp opened(%{assigns: %{context: context, address: before}} = socket) do
    case {connected?(socket), named(context)} do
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

  defp shown(%{assigns: before} = socket, {:drawer, {drawer, at}}) do
    Section.drawer(@drawer)
    # Another check of the same pack and site is drawn at once.
    there = if before.at == at and key(before.drawer) == key(drawer), do: before.there

    socket
    |> assign(drawer: drawer, at: at, there: there, details: nil, most: @users, find_site: nil)
    |> update(:site_round, &(&1 + 1))
    |> details()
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

  defp key(nil), do: nil
  defp key(drawer), do: elem(drawer, 1)

  defp read(%{assigns: %{context: %{all_sites: true, actor: actor}} = assigns}) do
    %{finds?: finds?, q: q, page: page} = assigns

    fn ->
      shipped = Packs.shipped()
      %{rows: rows, count: count} = EverySite.made(q, page, @cards)
      packs = shipped ++ Enum.map(rows, & &1.pack)
      keys = Enum.map(packs, & &1.key)
      gates = PackGates.across(for row <- rows, do: {row.site_id, row.pack.key})

      %{
        packs: packs,
        sites: Map.new(rows, &{&1.pack.key, &1.site_id}),
        count: count,
        spread: EverySite.spread(shipped),
        month: CheckHealth.month(packs -- shipped, nil),
        used: Packs.used(keys, nil),
        gates: Map.new(gates, fn {{_site_id, key}, said} -> {key, said} end),
        found: if(finds?, do: standing(packs, keys, actor, nil))
      }
    end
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

  # What the open drawer shows of its own. Of the page's site, once its packs are read: nothing when what it
  # names is gone.
  defp details(%{assigns: %{drawer: nil}} = socket), do: socket

  defp details(%{assigns: %{at: site, context: %{site_id: site}} = assigns} = socket)
       when is_binary(site) do
    %{packs: packs, drawer: drawer, most: most} = assigns

    case PackDrawer.opened(drawer, packs || []) do
      {nil, nil} ->
        socket

      {pack, check} ->
        read = asked(pack, check, assigns, most)

        MishkaGervaz.Messages.start_async(socket, :details, fn ->
          {{drawer, site}, %{details: read.()}}
        end)
    end
  end

  # Of another site, or of every one, it reads all it shows.
  defp details(%{assigns: %{drawer: drawer, at: at} = assigns} = socket) do
    assigns = Map.take(assigns, [:context, :finds?, :most, :find_site])
    read = fn -> {{drawer, at}, elsewhere(drawer, at, assigns)} end
    MishkaGervaz.Messages.start_async(socket, :details, read)
  end

  # A pack a plugin brings stands on every site, one that was made on its own alone.
  defp elsewhere(drawer, nil, %{context: %{all_sites: true}} = assigns) do
    key = key(drawer)

    case Packs.brought([key]) do
      %{^key => _pack} -> %{there: nil, details: sites(key, assigns)}
      _made -> there(drawer, EverySite.site_of(key), assigns)
    end
  end

  defp elsewhere(drawer, site_id, assigns), do: there(drawer, site_id, assigns)

  defp there(drawer, site_id, %{context: context, finds?: finds?, most: most}) do
    with "" <> _id <- site_id, %{} = context <- Section.at_site(context, site_id) do
      key = key(drawer)
      packs = [key] |> Packs.fetch(site_id) |> Map.values()
      gates = PackGates.last([key], site_id)
      context = %{context | numbers: Numbers.of_packs(packs, gates, site_id)}

      there = %{
        context: context,
        packs: packs,
        used: Packs.used([key], site_id),
        gates: gates,
        found: if(finds?, do: standing(packs, [key], context.actor, site_id)),
        place?: Enum.any?(packs, &Packs.of_code?/1) and Checks.place(site_id) != nil
      }

      case PackDrawer.opened(drawer, packs) do
        {nil, nil} ->
          %{there: there, details: nil}

        {pack, check} ->
          read = asked(pack, check, %{context: context, finds?: finds?}, most)
          %{there: there, details: read.()}
      end
    else
      _not_theirs -> %{there: %{packs: []}, details: nil}
    end
  end

  # The sites by name, from memory, each with the pack as it has it.
  defp sites(key, %{context: %{actor: actor}, most: most, find_site: words}) do
    term = words || ""
    ids = SiteSwitcher.search_ids(term, actor, Routes.checks_path())
    page = SiteSwitcher.page(term, nil, 0, most, ids)
    packs = EverySite.at(key, Enum.map(page.sites, & &1.id))

    %{
      sites: for(%{id: id, name: name} <- page.sites, do: %{id: id, name: name, pack: packs[id]}),
      more?: page.more?,
      total: page.total
    }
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
      Section.moved?(topics, &topics/1, site_id) ->
        Refresh.refresh(socket, &read/1, now: true)

      Section.moved?(topics, &Topics.checks/1, site_id) ->
        Refresh.refresh(socket, &read/1)

      true ->
        socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  # It closed by the person, so the address names it no more: a window leaves what it was opened from.
  defp heard(%{assigns: %{address: {:drawer, _open}}} = socket, {:closed, @drawer}) do
    Section.go_page(%{"pack" => nil, "check" => nil, "at" => nil})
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
        pack: Packs.of_row(pack).name
      )
    )

    opens(socket, pack)
  end

  defp heard(socket, {:form_saved, :create, %PackForm{name: name, kept: pack}}) do
    Section.window(:close, @window)

    Toast.send_toast(
      :ok,
      gettext("The pack \"{$pack}\" is ready. Pick it on a step in the builder.", pack: name),
      navigate: Routes.workflows_path(),
      link_label: gettext("Workflows")
    )

    opens(socket, pack)
  end

  defp heard(socket, {:answer, "pack_off", %{"reason" => reason} = said}) do
    which = which(said, socket)
    actions = {:switch_off, :ask_switch_off}
    together(socket, which, pack(socket, which), actions, %{reason: reason}, :off)
  end

  defp heard(socket, {:answer, "pack_remove", said}),
    do: changed(socket, which(said, socket), &gone/2, :removed)

  defp heard(socket, {:answer, "check_remove", %{"id" => id} = said}) do
    which = which(said, socket)

    case check(socket, which, id) do
      {_pack, check} ->
        given = %{check_id: id, reason: said["reason"]}
        actions = {:remove_check, :ask_remove_check}
        together(socket, which, check, actions, given, :check_removed)

      nil ->
        gone(socket)
    end
  end

  defp heard(socket, {:checks_find, text}), do: Find.typed(socket, text)

  defp heard(%{assigns: %{drawer: drawer}} = socket, {:checks_find_site, text})
       when drawer != nil,
       do: socket |> assign(find_site: Helpers.search_text(text), most: @users) |> details()

  defp heard(%{assigns: %{context: %{site_id: own}}} = socket, {:check_set, which, id, change}) do
    {site_id, key} = which
    set(socket, {site_id || own, key}, id, change)
  end

  defp heard(socket, {:answer, "check_set", %{"id" => id, "change" => change} = said}) do
    which = which(said, socket)

    case check(socket, which, id) do
      {_pack, check} -> set(socket, which, check, change, said["reason"])
      nil -> gone(socket)
    end
  end

  defp heard(socket, {:toast_undo, {:check_pack_on, which}}), do: switch_on(socket, which)

  defp heard(socket, {:toast_undo, {:check_set, which, id, before}}),
    do:
      changed(
        socket,
        which,
        &Scope.update(&1, :set_check, Map.put(before, :check_id, id), &2),
        :check_set_back
      )

  defp heard(socket, _message), do: socket

  # Which pack a press or an answer names: its site, the page's own unless it says another, and its key.
  defp which(%{"key" => key} = said, %{assigns: %{context: %{site_id: own}}}),
    do: {Helpers.uuid(said["site"]) || own, key}

  # What was made opens: on the page of its site once it is read, else at once, with its site.
  defp opens(%{assigns: %{context: context}} = socket, %{key: key, site_id: site_id}) do
    new_socket =
      case context do
        %{site_id: ^site_id} ->
          assign(socket, :made, key)

        _every_site ->
          Section.go_page(%{"new" => nil, "check" => nil, "pack" => key, "at" => site_id})
          socket
      end

    Refresh.refresh(new_socket, &read/1, now: true)
  end

  # One person's own, or the question to a second one, as `PackRule` says of what it makes weaker.
  defp together(socket, _which, nil, _actions, _given, _done), do: gone(socket)

  defp together(socket, which, what, {alone, ask}, given, done) do
    case {PackRule.two_people?(what), done} do
      {true, _done} ->
        changed(socket, which, &Scope.update(&1, ask, given, &2), {:asked, what})

      {false, :check_removed} ->
        changed(socket, which, &Scope.update(&1, alone, Map.delete(given, :reason), &2), done)

      {false, _done} ->
        changed(socket, which, &Scope.update(&1, alone, given, &2), done)
    end
  end

  # What makes a check do less is asked first, with why. The rest is done, and can be taken back.
  defp set(%{assigns: %{may?: false}} = socket, _which, _id, _change), do: socket

  defp set(socket, {site_id, key} = which, id, change) do
    case check(socket, which, id) do
      nil ->
        gone(socket)

      {pack, check} ->
        case {change in PackDrawer.changes(check), PackDrawer.weaker?(change)} do
          {false, _weaker?} ->
            Refresh.refresh(socket, &read/1, now: true)

          {true, true} ->
            asked = %{"key" => key, "site" => site_id, "id" => id, "change" => change}
            confirm = pack |> PackDrawer.set(check, change) |> named_site(socket, site_id)
            Section.ask(socket, confirm, "check_set", asked)

          {true, false} ->
            set(socket, which, check, change, nil)
        end
    end
  end

  defp set(socket, which, %{id: id} = check, change, reason) do
    two? = PackRule.two_people?(check) and PackDrawer.weaker?(change)
    action = if two?, do: :ask_check, else: :set_check
    given = Map.merge(%{check_id: id, reason: reason}, given(change))
    done = if two?, do: {:asked, check}, else: {:check, change, check, undone(check, change)}
    changed(socket, which, &Scope.update(&1, action, given, &2), done)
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
    Toast.send_toast(:error, gettext("It is not there any more."))
    Refresh.refresh(socket, &read/1, now: true)
  end

  defp check(socket, which, id) do
    with %{checks: checks} = pack <- pack(socket, which),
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
  defp switch_on(socket, which) do
    done = if match?(%{off: nil}, pack(socket, which)), do: :kept_on, else: :on
    changed(socket, which, &Scope.update(&1, :switch_on, %{}, &2), done)
  end

  # On the site it is of, as who the person is there.
  defp changed(%{assigns: %{context: %{actor: actor}}} = socket, which, change, done) do
    {site_id, key} = which
    pack = pack(socket, which)

    with %{} = there <- Scope.at(actor, site_id),
         {:ok, row} <- Packs.row(key, there),
         {:ok, _changed} <- change.(row, there) do
      tell(said(done, (pack && pack.name) || "", which), socket, site_id)
      if done == :removed, do: Section.window(:close, @drawer)
      if done == :check_removed, do: Section.go_page(%{"check" => nil})
      Refresh.refresh(socket, &read/1, now: true)
    else
      nil ->
        gone(socket)

      {:error, error} ->
        Toast.send_toast(:error, FormWindow.sentence(error))
        Refresh.refresh(socket, &read/1, now: true)
    end
  end

  # Where the page shows more than that site, what was done and what is asked say which one it is.
  defp tell({tone, text}, socket, site_id), do: tell({tone, text, []}, socket, site_id)

  defp tell({tone, text, more}, socket, site_id),
    do: Toast.send_toast(tone, join(text, site(socket, site_id)), more)

  defp named_site(confirm, socket, site_id),
    do: Keyword.update!(confirm, :body, &join(&1, site(socket, site_id)))

  defp join(text, nil), do: text
  defp join(text, site), do: text <> " " <> gettext("Site: {$site}.", site: site)

  defp site(%{assigns: %{context: %{site_id: site_id}}}, site_id), do: nil
  defp site(_every_site, site_id), do: Knowledge.site_name(site_id)

  defp said(:off, name, which),
    do:
      {:warn, gettext("The pack \"{$pack}\" is off.", pack: name), undo: {:check_pack_on, which}}

  defp said(:on, name, which) do
    Section.forget(&(&1 == {:check_pack_on, which}))
    {:ok, gettext("The pack \"{$pack}\" is on again.", pack: name)}
  end

  defp said(:kept_on, name, _which),
    do: {:ok, gettext("The question was taken back. The pack \"{$pack}\" stays on.", pack: name)}

  defp said(:removed, name, _which),
    do: {:ok, gettext("The pack \"{$pack}\" was removed.", pack: name)}

  defp said(:check_removed, name, _which),
    do: {:ok, gettext("The check left the pack \"{$pack}\".", pack: name)}

  defp said(:check_set_back, _name, _which), do: {:ok, gettext("The check is as it was.")}

  defp said({:asked, what}, _name, _which) do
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

    {:info, says, navigate: Routes.decisions_path(), link_label: gettext("Decisions")}
  end

  defp said({:check, change, check, undo}, _name, which) do
    Section.forget(&match?({:check_set, ^which, _id, _before}, &1))
    undo = if undo, do: [undo: {:check_set, which, check.id, undo}], else: []
    {:ok, set_to(change, PackDrawer.name(check), check), undo}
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

  # Of the page's site as it is read; of another one it is read now, where the person has a say.
  defp pack(%{assigns: %{context: %{site_id: site_id}, packs: packs}}, {site_id, key})
       when is_binary(site_id),
       do: Enum.find(packs || [], &(&1.key == key))

  defp pack(%{assigns: %{context: %{actor: actor}}}, {site_id, key}) do
    with %{} <- Scope.at(actor, site_id), do: Packs.fetch([key], site_id)[key]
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

  def handle_event("page", %{"page" => page}, socket) do
    case Integer.parse(to_string(page)) do
      {number, ""} when number in 1..10_000 ->
        {:noreply, socket |> assign(:page, number) |> Refresh.refresh(&read/1, now: true)}

      _bad ->
        {:noreply, socket}
    end
  end

  def handle_event("on", %{"key" => _key} = pressed, socket),
    do: {:noreply, switch_on(socket, which(pressed, socket))}

  def handle_event("off", %{"key" => _key} = pressed, socket),
    do: {:noreply, ask(socket, which(pressed, socket), &PackDrawer.off/1, "pack_off")}

  def handle_event("set", %{"key" => _key, "id" => id, "change" => change} = pressed, socket),
    do: {:noreply, set(socket, which(pressed, socket), id, change)}

  def handle_event("remove", %{"key" => _key} = pressed, socket),
    do: {:noreply, ask(socket, which(pressed, socket), &PackDrawer.remove/1, "pack_remove")}

  def handle_event("check_remove", %{"key" => _key, "id" => id} = pressed, socket) do
    which = which(pressed, socket)

    new_socket =
      case check(socket, which, id) do
        {_pack, check} ->
          confirm = &PackDrawer.take_out(&1, check)
          ask(socket, which, confirm, "check_remove", %{"id" => id})

        nil ->
          gone(socket)
      end

    {:noreply, new_socket}
  end

  defp ask(socket, {site_id, key} = which, confirm, event, more \\ %{}) do
    case pack(socket, which) do
      nil ->
        gone(socket)

      pack ->
        asked = Map.merge(more, %{"key" => key, "site" => site_id})
        Section.ask(socket, pack |> confirm.() |> named_site(socket, site_id), event, asked)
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

  def handle_async(
        :details,
        {:ok, {{drawer, at}, read}},
        %{assigns: %{drawer: drawer, at: at}} = socket
      ),
      do: {:noreply, assign(socket, read)}

  def handle_async(:details, {:ok, _of_another}, socket), do: {:noreply, socket}

  def handle_async(:details, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :details, :failed)}

  # The pack that was made, or that a check joined, opens once it is read.
  defp made(%{assigns: %{made: nil}} = socket), do: socket

  defp made(%{assigns: %{made: key, packs: packs}} = socket) do
    case Enum.any?(packs, &(&1.key == key)) do
      false ->
        socket

      true ->
        Section.go_page(%{"new" => nil, "check" => nil, "pack" => key, "at" => nil})
        assign(socket, :made, nil)
    end
  end

  ## What it shows

  @impl true
  def render(assigns) do
    %{context: %{all_sites: all?} = context, packs: packs, q: q} = assigns
    listed = listed(packs, q, assigns.sites)

    assigns =
      assign(assigns,
        listed: if(all?, do: listed, else: Enum.take(listed, assigns.cards)),
        more?: !all? and length(listed) > assigns.cards,
        pages: pages(assigns.count),
        many?: q != nil or length(packs || []) > @cards or assigns.count > @cards,
        numbers: numbers(context.numbers, assigns.month),
        drawn: drawn(assigns)
      )

    ~H"""
    <div>
      <section id="packs" class="flex scroll-mt-20 flex-col gap-3.5" data-testid="checks-packs">
        <Section.head title={gettext("Check packs")}>
          <:sub>
            {gettext(
              "A pack is a set of checks a step uses together. Press a pack or a check to open it."
            )}
            <span :if={@context.all_sites}>
              {gettext("One that every site has opens to its sites. One that a site made says which.")}
            </span>
          </:sub>
          <div class="flex flex-wrap items-center gap-x-3 gap-y-2">
            <Find.box
              :if={@many?}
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
            :for={pack <- @listed}
            pack={pack}
            site_id={@sites[pack.key]}
            spread={@spread[pack.key]}
            numbers={@numbers}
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
        <div :if={@context.all_sites and @pages > 1} class="flex justify-center">
          <Components.pager
            page={@page}
            pages={@pages}
            target={@myself}
            testid="checks-packs-pages"
          />
        </div>
        <div :if={@more?} class="flex justify-center">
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
        {@drawn}
        finds?={@finds?}
        details={@details}
        profile={@profile}
        may?={@may?}
        myself={@myself}
      />
      <FormWindow.window
        :if={@window}
        id="checks-packs-window"
        form={"checks-packs-form-#{@round}"}
        user={@context.actor}
        {window(@window, @context, @packs || [])}
      />
    </div>
    """
  end

  # Nine at once of those sites made; before the first read there is one page.
  defp pages(count), do: max(1, ceil(count / @cards))

  # The page's numbers of the packs plugins bring, with those of the made ones on the page.
  defp numbers(%{month: %{} = month} = numbers, more),
    do: %{numbers | month: Map.merge(month, more)}

  defp numbers(numbers, _more), do: numbers

  # What the drawer is drawn of: the page's own site, another one, or every site.
  defp drawn(%{at: site, context: %{site_id: site}} = assigns) when is_binary(site),
    do: assigns |> Map.take([:context, :packs, :used, :gates, :found, :place?]) |> Map.to_list()

  defp drawn(%{there: %{context: _context} = there}), do: Map.to_list(there)

  defp drawn(%{at: nil, there: nil, context: %{all_sites: true}} = assigns) do
    %{packs: packs, spread: spread, sites: sites, drawer: drawer} = assigns
    shipped = if packs, do: Enum.reject(packs, &is_map_key(sites, &1.key))
    gone? = drawer != nil and shipped != nil and not Enum.any?(shipped, &(&1.key == key(drawer)))

    [
      context: assigns.context,
      packs: if(gone?, do: nil, else: shipped),
      used: assigns.used,
      gates: %{},
      found: assigns.found,
      place?: true,
      across: %{
        spread: spread[key(drawer)],
        words: assigns.find_site,
        round: assigns.site_round
      }
    ]
  end

  defp drawn(%{there: there, context: context}),
    do: [
      context: context,
      packs: there && there.packs,
      used: %{},
      gates: %{},
      found: %{},
      place?: true
    ]

  defp window({:check, key, at}, %{site_id: own}, packs),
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
      defaults:
        if(at != nil and at == own,
          do: %{site_id: at, packs: Enum.map(packs, &{&1.name, &1.key}), pack: key},
          else: %{site_id: at, pack: key}
        )
    ]

  defp window({:pack, at}, _context, _packs),
    do: [
      resource: PackForm,
      icon: "layers",
      title: gettext("New pack"),
      sub: gettext("A set of checks that steps can use together."),
      width: "sm:w-[min(720px,calc(100vw-48px))]",
      note: gettext("A plugin can bring a pack too. This form makes one by hand, for one site."),
      submit: gettext("Create the pack"),
      save: "checks-new-pack-save",
      defaults: %{site_id: at}
    ]

  attr(:pack, :map, required: true)
  attr(:site_id, :string, default: nil, doc: "the site that made it, where every one is shown")
  attr(:spread, :map, default: nil, doc: "on how many sites it is on, `t:EverySite.spread/0`")
  attr(:numbers, :map, default: nil)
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
        at: if(assigns.site_id, do: %{"at" => assigns.site_id}, else: %{"at" => nil}),
        on: if(off?, do: 0, else: Enum.count(pack.checks, &Packs.on?(&1, profile))),
        sum: PackDrawer.sum(assigns.numbers, Enum.map(pack.checks, &{pack.key, &1.id})),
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
        patch={Section.path(@context, Map.merge(@at, %{"pack" => @pack.key, "check" => nil}))}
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
          <Components.site_label
            :if={@site_id}
            name={Knowledge.site_name(@site_id)}
            testid="checks-pack-site"
          />
        </span>
        <Components.chip testid="checks-pack-many">
          {cond do
            @spread -> PackSites.on(@spread.sites - @spread.off, @spread.sites)
            @off? -> gettext("Off")
            true -> gettext("{$on} of {$count} on", on: @on, count: length(@pack.checks))
          end}
        </Components.chip>
      </.link>
      <PackDrawer.place
        :if={Packs.of_code?(@pack) and is_nil(@spread)}
        place?={@place?}
        class="mt-2.5 px-2"
        testid="checks-pack-place"
      />
      <div class="mt-3 flex flex-col gap-[5px]">
        <.check
          :for={check <- @pack.checks}
          check={check}
          opens={Section.path(@context, Map.merge(@at, %{"pack" => @pack.key, "check" => check.id}))}
          spread={@spread}
          profile={@profile}
          on?={!@off? and Packs.on?(check, @profile)}
          unsteady?={MapSet.member?(@unsteady, PackDrawer.entry(@pack, check))}
          found={@found[PackDrawer.entry(@pack, check)] || %{found: 0, new: 0}}
        />
        <p :if={@pack.checks == []} class="m-0 px-2 text-xs font-medium text-[#6f6d68]">
          {gettext("It has no check yet.")}
        </p>
        <p
          :if={@spread && @spread.added > 0}
          class="m-0 px-2 text-xs font-medium text-[#6f6d68]"
          data-testid="checks-pack-added"
        >
          {gettext(
            ".input {$count :number}\n.match $count\none {{1 site added checks of its own}}\n* {{{$count} sites added checks of their own}}",
            count: @spread.added
          )}
        </p>
      </div>
      <div class="mt-3 border-t border-[#f0efea] pt-3">
        <div :if={@spread} class="text-[11.5px] font-semibold text-[#3a382f]">
          {PackSites.asked(@sum)}
        </div>
        <div :if={is_nil(@spread)} class="flex items-center justify-between gap-2">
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
        <div
          :if={is_nil(@spread)}
          class="mt-1.5 flex h-4 gap-0.5"
          aria-hidden="true"
          data-testid="checks-pack-gates"
        >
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
            patch={Section.path(@context, Map.merge(@at, %{"pack" => @pack.key, "check" => nil}))}
            class="font-bold text-[#4f4bcc] no-underline hover:underline"
          >
            {gettext("Used by {$workflows}", workflows: Words.used(@used))}
          </.link>
          <span :if={(is_nil(@spread) and @sum) && @sum.failed > 0} data-testid="checks-pack-failed">
            · {gettext("{$count} failed first in {$days} days",
              count: Localized.number(@sum.failed),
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

  # Those a site made came from a search of their own.
  defp listed(packs, q, sites),
    do:
      for(
        pack <- packs || [],
        is_map_key(sites, pack.key) or
          Find.match?(q, [pack.name | Enum.map(pack.checks, &PackDrawer.name/1)]),
        do: pack
      )

  defp padded(gates), do: List.duplicate(nil, PackGates.most() - length(gates)) ++ gates

  defp bar(:pass), do: "bg-[#1f9d6b]"
  defp bar(:fail), do: "bg-[#c8546d]"
  defp bar(:unknown), do: "bg-[#e0a23a]"
  defp bar(nil), do: "bg-[#f0efea]"

  attr(:check, :map, required: true)
  attr(:opens, :string, required: true)
  attr(:spread, :map, default: nil)
  attr(:profile, :atom, required: true)
  attr(:on?, :boolean, required: true)
  attr(:unsteady?, :boolean, required: true)

  attr(:found, :map,
    required: true,
    doc: "how many of its findings stand, and how many are `new`"
  )

  defp check(assigns) do
    assigns = assign(assigns, :less, less(assigns))

    ~H"""
    <.link
      patch={@opens}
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
        <span :if={@less} class="font-medium text-[#6f6d68]" data-testid="checks-pack-check-sites">
          · {PackSites.on(@less, @spread.sites)}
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

  # On how many sites it is on, when that is not every one.
  defp less(%{spread: %{sites: sites} = spread, check: check, on?: true, profile: profile}) do
    on = EverySite.on(spread, check, profile)
    if on < sites, do: on
  end

  defp less(_one_site), do: nil
end
