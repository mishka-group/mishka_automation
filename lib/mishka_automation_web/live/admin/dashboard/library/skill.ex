# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Library.Skill do
  @moduledoc """
  One skill's page (#65) at `/admin/dashboard/automation/library/skills/:slug`, its tab in the
  address (`?tab=overview|files|versions|used`; an unknown one opens the first). It opens from a
  skill's card in the Library and keeps Library marked.

  The skill is read with the page (`MishkaAutomation.Skills.Page.read/2`, one query); how much it is
  used and what the tab holds once the page connects, with a skeleton until then and **Try again**
  when the read failed (`MishkaAutomationWeb.PageRead`). Lists are read twenty at a time.

  A site admin reads their site's skills and the global ones, a master those of the picked site. On
  All sites a master reads the global ones, and opens a site's as that site's admin: the site
  `?site=` names, as New skill opens it; without it the page asks whose.

  What can be done is real and goes through the skill's own actions as the person, so its rules and
  policies decide: write the draft (`MishkaAutomation.Library.SkillVersionForm`), make it live or
  discard it, go back to an older version (a copy of it, live at once), turn it off and on, remove
  one no step names. A plugin's skill and, for who is not a master on All sites, a global one are
  read only and say who changes them. Before a draft goes live the examples of the workflows that use
  the skill try it (`MishkaAutomation.Evals.OnSkill`, `MishkaAutomationWeb.Evals.SkillCheck`): the
  drawer says what they answered, before and now, and the draft's row how far they are.

  Who may write skills can **Test it on a draft** (`MishkaAutomation.Skills.Trial`): a piece of work
  answered with one version and, beside it, with another one or none, shown in the drawer with
  their cost. Both are real calls of the site's model; no run is started and nothing is kept. A
  master on All sites says in the form whose model answers.

  A change of the skill, of the workflows that name it and a new use of it are read again in place
  (`MishkaAutomation.Topics.skills/1`, `skill_categories/1`, `skill_uses/1`, `workflows/1`), once for a burst.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.library.skill")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :skill})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{EvalRun, Scope, Skill, SkillCategory, SkillUse, Topics, Workflow}
  alias MishkaAutomation.Evals.OnSkill
  alias MishkaAutomation.Library.{SkillFiles, SkillTrialForm, SkillVersionForm}
  alias MishkaAutomation.Skills.{Page, Trial}
  alias MishkaAutomationWeb.{Components, PageRead, RecordSite, Routes, UIAdapter, Undo}
  alias MishkaAutomationWeb.Evals.SkillCheck
  alias MishkaAutomationWeb.Library.SkillParts
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers, as: Params
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, RecordPage, Windows}
  alias MishkaGervaz.Errors
  alias MishkaGervaz.Toast
  alias Phoenix.Socket.Broadcast

  @tabs ~w(overview files versions used)
  @window "skill-version-window"
  @trial "skill-trial-window"
  @drawer "skill-drawer"
  @live "skill-live-drawer"
  @none %{steps: 0, runs: 0, loaded: 0, workflows: 0}

  @impl true
  def mount(params, _session, socket) do
    socket = on_its_site(socket, params)

    new_socket =
      socket
      |> assign(page_title: gettext("Skill"), site_id: socket.assigns.current_user.site_id)
      |> assign(params: %{}, tab: "overview", slug: nil, skill: nil, sites: nil)
      |> assign(writer?: Page.writer?(socket.assigns.current_user))
      |> assign(shown: Page.per(), fresh: [], open: nil, form: nil, trial: nil, round: 0)
      |> assign(live_number: nil, live_choice: %{}, tried: nil, standing: nil)
      |> assign(counts: @none, uses: [], files: [], versions: [], used: %{steps: [], count: 0})
      |> Ask.attach()
      |> Windows.attach(start_over: :round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(&skill_topics/1)

    {:ok, new_socket}
  end

  # A site's skill is one site's, so a master on All sites reads and changes it as that site's
  # admin (`AdminSite.acting/2`, no query).
  defp on_its_site(%{assigns: %{current_user: %{site_id: nil} = master}} = socket, params) do
    with id when is_binary(id) <- Params.uuid(params["site"]),
         {:ok, site} <-
           Ash.get(MishkaCmsCore.Runtime.Site, id, action: :read_any, authorize?: false) do
      assign(socket,
        current_user: %{AdminSite.acting(master, site.id) | site: site},
        all_sites: false,
        whose: site.name
      )
    else
      _no_site -> assign(socket, :whose, nil)
    end
  end

  defp on_its_site(socket, _params), do: assign(socket, :whose, nil)

  # A global skill's changes are told on every site's topic, so a page of one site follows both.
  defp skill_topics(site_id),
    do:
      Enum.uniq(Topics.skills(site_id) ++ Topics.skills(nil)) ++
        Enum.uniq(Topics.skill_categories(site_id) ++ Topics.skill_categories(nil)) ++
        Topics.skill_uses(site_id) ++ Topics.workflows(site_id) ++ Topics.eval_runs(site_id)

  @impl true
  def handle_params(%{"slug" => slug} = params, _uri, socket) do
    slug = String.slice(slug, 0, 40)
    tab = if params["tab"] in @tabs, do: params["tab"], else: "overview"
    opened? = socket.assigns.slug == slug

    new_socket =
      socket
      |> assign(params: Map.take(params, ["tab", "site"]), tab: tab, slug: slug)
      |> assign(shown: Page.per(), fresh: [])
      |> then(&if opened?, do: &1, else: &1 |> read() |> start_counts())
      |> start_tab()

    {:noreply, new_socket}
  end

  ## Reading

  defp read(socket) do
    case Page.read(socket.assigns.slug, socket.assigns.current_user) do
      {:ok, skill} -> assign(socket, skill: skill, sites: nil, page_title: skill.title)
      {:sites, sites} -> assign(socket, skill: nil, sites: sites)
      :none -> assign(socket, skill: nil, sites: nil)
    end
  end

  defp start_counts(%{assigns: %{skill: nil}} = socket), do: socket

  defp start_counts(socket) do
    %{skill: skill, current_user: user} = socket.assigns
    PageRead.start(socket, :counts_read, fn -> Page.counts(skill, user) end)
  end

  defp start_tab(%{assigns: %{skill: nil}} = socket), do: socket
  defp start_tab(socket), do: PageRead.start(socket, :tab_read, tab_read(socket.assigns))

  # What a tab reads, tagged with the tab: an answer that comes after another was opened is not
  # drawn there.
  defp tab_read(%{tab: tab, skill: skill, current_user: user, shown: shown}) do
    fn ->
      {tab,
       case tab do
         "overview" -> %{uses: Page.lately(skill, user), standing: Page.standing(skill)}
         "files" -> %{files: Page.files(skill, user)}
         "versions" -> %{versions: Page.versions(skill, user, shown), tried: Page.tried(skill)}
         "used" -> %{used: Page.used_by(skill, user, shown)}
       end}
    end
  end

  # Read again in place, with no skeleton.
  defp reread(socket), do: socket |> read() |> recount() |> retab()

  defp recount(%{assigns: %{skill: nil}} = socket), do: socket

  defp recount(socket) do
    %{skill: skill, current_user: user} = socket.assigns
    MishkaGervaz.Messages.start_async(socket, :counts_read, fn -> Page.counts(skill, user) end)
  end

  defp retab(%{assigns: %{skill: nil}} = socket), do: socket

  defp retab(socket),
    do: MishkaGervaz.Messages.start_async(socket, :tab_read, tab_read(socket.assigns))

  @impl true
  def handle_async(:counts_read, {:ok, counts}, socket),
    do: {:noreply, socket |> assign(:counts, counts) |> PageRead.ok(:counts_read)}

  def handle_async(:tab_read, {:ok, {tab, read}}, %{assigns: %{tab: tab}} = socket) do
    new_socket =
      socket
      |> assign(:fresh, fresh(socket.assigns, read))
      |> assign(read)
      |> PageRead.ok(:tab_read)

    {:noreply, new_socket}
  end

  def handle_async(:tab_read, {:ok, _another_tab}, socket), do: {:noreply, socket}

  # Shown only while its drawer still waits for it.
  def handle_async(:trial, {:ok, {:ok, tried}}, %{assigns: %{open: {:trial, _waits}}} = socket),
    do: {:noreply, assign(socket, :open, {:trial, tried})}

  def handle_async(:trial, {:ok, {:error, sentence}}, socket),
    do: {:noreply, socket |> Windows.close(@drawer) |> Toast.push(:error, sentence, ms: 7000)}

  def handle_async(:trial, {:exit, _reason}, socket) do
    new_socket =
      socket
      |> Windows.close(@drawer)
      |> Toast.push(:error, gettext("The test could not be run. Try again."), ms: 7000)

    {:noreply, new_socket}
  end

  def handle_async(:trial, _no_longer_shown, socket), do: {:noreply, socket}

  def handle_async(:asked, {:ok, :ok}, socket), do: {:noreply, retab(socket)}

  def handle_async(:asked, _refused, socket) do
    text =
      gettext("The draft is saved, but the examples could not be asked. Try them from its row.")

    {:noreply, Toast.push(socket, :warn, text, ms: 7000)}
  end

  def handle_async(part, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, part, __MODULE__, reason)}

  defp number(number) when is_integer(number), do: number

  defp number(number) when is_binary(number) do
    case Integer.parse(number) do
      {number, ""} when number in 1..1_000_000 -> number
      _no_version -> 0
    end
  end

  # The uses that came while the page is open, each marked for a moment as its row is drawn.
  defp fresh(%{tab_read: %{ok?: true}, uses: before}, %{uses: uses}),
    do: for(%{id: id} <- uses, not Enum.any?(before, &(&1.id == id)), do: id)

  defp fresh(_first_read, _read), do: []

  ## What the person presses

  @impl true
  def handle_event("read_retry", %{"key" => "counts"}, socket),
    do: {:noreply, start_counts(socket)}

  def handle_event("read_retry", %{"key" => "tab"}, socket), do: {:noreply, start_tab(socket)}

  def handle_event("more", _params, socket),
    do: {:noreply, socket |> update(:shown, &(&1 + Page.per())) |> retab()}

  def handle_event("file", %{"path" => path}, socket) do
    case Enum.find(socket.assigns.files, &(&1.path == path)) do
      nil -> {:noreply, socket}
      file -> {:noreply, drawer(socket, {:file, file}, file.path)}
    end
  end

  def handle_event("show", %{"number" => number}, %{assigns: %{skill: %{} = skill}} = socket) do
    number = number(number)
    files = Page.files(skill, number, socket.assigns.current_user)
    {:noreply, drawer(socket, {:version, files}, gettext("Version {$n :number}", n: number))}
  end

  def handle_event("compare", %{"number" => number}, %{assigns: %{skill: %{} = skill}} = socket) do
    case SkillParts.compared(%{number: number(number)}, skill) do
      nil ->
        {:noreply, socket}

      {older, newer} = pair ->
        user = socket.assigns.current_user
        changes = Page.compare(skill, pair, user)
        versions = Page.pair(skill, pair, user)

        title =
          gettext("Version {$older :number} and version {$newer :number}",
            older: older,
            newer: newer
          )

        {:noreply, drawer(socket, {:changes, %{files: changes, versions: versions}}, title)}
    end
  end

  def handle_event("test", _params, %{assigns: %{writer?: true, skill: %{} = skill}} = socket),
    do: {:noreply, test(socket, skill)}

  # Only who may write the skill is asked anything; the action checks it again.
  def handle_event(event, params, %{assigns: %{skill: %{editable?: true}}} = socket),
    do: {:noreply, change(event, params, socket)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp drawer(socket, open, title),
    do: socket |> assign(open: open, open_title: title) |> Windows.open(@drawer, :drawer)

  # The draft that waits is what is tried first, beside the live version; else the live one, beside
  # the step without the skill.
  defp test(socket, skill) do
    %{current_user: user, site_id: site_id} = socket.assigns

    form = %{
      versions: SkillParts.version_options(skill, Page.versions(skill, user)),
      offers: site_id && Trial.offers(site_id, user),
      asked: gettext("Rewrite this text so it is ready to use."),
      version: skill.draft || skill.live,
      beside: if(skill.draft && skill.live, do: to_string(skill.live), else: "none")
    }

    socket
    |> assign(:trial, form)
    |> update(:round, &(&1 + 1))
    |> Windows.open(@trial)
  end

  # The form opens on what is saved now, not on what the page read when it was opened.
  defp change("write", _params, socket) do
    case Page.read(socket.assigns.slug, socket.assigns.current_user) do
      {:ok, skill} -> write(socket, skill)
      _removed_meanwhile -> reread(socket)
    end
  end

  # What the examples of the workflows that use it say is read in the drawer, which holds the button.
  defp change("go_live", %{"number" => number}, socket) do
    socket
    |> assign(live_number: number(number), live_choice: %{})
    |> update(:round, &(&1 + 1))
    |> Windows.open(@live, :drawer)
  end

  defp change("do_live", _params, %{assigns: %{live_choice: %{ready?: true} = choice}} = socket) do
    number = socket.assigns.live_number

    act(
      socket,
      :go_live,
      choice |> Map.take([:unchecked, :anyway]) |> Map.put(:number, number),
      fn read ->
        read
        |> Windows.close(@live)
        |> assign(:live_number, nil)
        |> Toast.push(
          :ok,
          gettext("Version {$n :number} of \"{$title}\" is live.",
            n: number,
            title: read.assigns.skill.title
          )
        )
      end
    )
  end

  defp change("discard", _params, socket) do
    confirm = [
      title: gettext("Discard the draft?"),
      body:
        gettext(
          "Version {$n :number} and its files are removed. The live version is not touched. This cannot be taken back.",
          n: socket.assigns.skill.draft
        ),
      tone: :danger,
      confirm_label: gettext("Discard it")
    ]

    Ask.ask(socket, confirm, socket.assigns.skill, "do_discard")
  end

  defp change("do_discard", _params, socket) do
    act(socket, :discard_draft, %{}, &Toast.push(&1, :info, gettext("The draft was discarded.")))
  end

  defp change("go_back", %{"number" => number}, socket) do
    number = number(number)

    confirm = [
      title: gettext("Go back to version {$n :number}?", n: number),
      body:
        gettext(
          "A copy of version {$n :number} is live at once, as a new version. The steps that name the skill get it on their next run. Nothing is deleted.",
          n: number
        ),
      tone: :info,
      confirm_label: gettext("Go back"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The new rule made posts too short"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, socket.assigns.skill, "do_back", %{"number" => number})
  end

  defp change("do_back", %{"number" => number} = params, socket) do
    number = number(number)

    act(socket, :go_back, %{number: number, reason: params["reason"]}, fn read ->
      Toast.push(
        read,
        :ok,
        gettext("A copy of version {$n :number} is live as version {$live :number}.",
          n: number,
          live: read.assigns.skill.live
        )
      )
    end)
  end

  defp change("turn_off", _params, socket) do
    %{skill: skill, counts: counts} = socket.assigns

    confirm = [
      title: gettext("Turn \"{$title}\" off?", title: skill.title),
      body:
        gettext(
          "No step loads it until it is on again, the runs going on now too. {$named}. A step that names it goes on without its rules, so its results may change.",
          named: SkillParts.named(counts.workflows)
        ),
      tone: :danger,
      confirm_label: gettext("Turn it off"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("Its rules are out of date"),
        required: true
      ]
    ]

    Ask.ask(socket, confirm, skill, "do_off")
  end

  defp change("do_off", params, socket) do
    act(socket, :turn_off, %{off_reason: params["reason"]}, fn read ->
      Toast.push(read, :warn, gettext("\"{$title}\" is off.", title: read.assigns.skill.title),
        undo: :turn_on
      )
    end)
  end

  defp change("turn_on", _params, socket) do
    act(socket, :turn_on, %{}, fn read ->
      read
      |> Undo.forget(&(&1 == :turn_on))
      |> Toast.push(:ok, gettext("\"{$title}\" loads again.", title: read.assigns.skill.title))
    end)
  end

  defp change("remove", _params, %{assigns: %{counts: %{workflows: used}}} = socket)
       when used > 0 do
    socket
    |> push_patch(to: tab_path(socket.assigns, "used"))
    |> Toast.push(
      :warn,
      gettext(
        "{$named}, listed here. Take it out of these steps first, or turn it off.",
        named: SkillParts.named(used)
      ),
      ms: 6000
    )
  end

  defp change("remove", _params, socket) do
    %{skill: skill} = socket.assigns

    confirm = [
      title: gettext("Remove \"{$title}\"?", title: skill.title),
      body:
        gettext(
          "Its versions, its files and the record of its uses are deleted for good. The runs that used it stay."
        ),
      tone: :danger,
      confirm_label: gettext("Remove it")
    ]

    Ask.ask(socket, confirm, skill, "do_remove")
  end

  defp change("do_remove", _params, socket) do
    %{skill: %{row: row, title: title}, current_user: user} = socket.assigns

    case Scope.destroy(row, :destroy, user) do
      :ok ->
        socket
        |> put_flash(:info, gettext("\"{$title}\" was removed.", title: title))
        |> push_navigate(to: Routes.library_path() <> "#skills")

      {:error, error} ->
        socket |> reread() |> refused(error)
    end
  end

  defp change(_event, _params, socket), do: socket

  defp write(socket, skill) do
    user = socket.assigns.current_user
    files = Page.files(skill, skill.draft || skill.live, user)
    [newest] = Page.versions(skill, user, 1)

    form = %{
      skill_id: skill.row.id,
      opened: newest.id,
      md: Enum.find_value(files, &(&1.path == "SKILL.md" and &1.text)),
      files: SkillFiles.rows(files),
      note: if(skill.draft, do: newest.note),
      title: skill.title,
      category: skill.category,
      who: Atom.to_string(skill.row.who),
      project_ids: skill.row.project_ids,
      examples: Page.standing(skill).parts,
      try: true
    }

    socket
    |> assign(form: form, skill: skill)
    |> update(:round, &(&1 + 1))
    |> Windows.open(@window)
  end

  defp act(socket, action, params, said) do
    %{skill: %{row: row}, current_user: user} = socket.assigns

    case Scope.update(row, action, params, user) do
      {:ok, _skill} -> socket |> reread() |> said.()
      {:error, error} -> socket |> reread() |> refused(error)
    end
  end

  defp refused(socket, error),
    do: Toast.push(socket, :error, Errors.extract_error_message(error, Skill), ms: 7000)

  ## What the page hears

  @impl true
  def handle_info({:form_saved, :create, %SkillVersionForm{try: try?}}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> read()
      |> tried_at_once(try? == true)
      |> recount()
      |> to_versions()

    text =
      gettext("Version {$n :number} is saved as a draft. The live version keeps working.",
        n: new_socket.assigns.skill.draft
      )

    {:noreply, Toast.push(new_socket, :info, text)}
  end

  def handle_info({:form_cancelled, SkillVersionForm}, socket),
    do: {:noreply, Windows.close(socket, @window)}

  def handle_info(
        {:form_saved, :create, %SkillTrialForm{} = form},
        %{assigns: %{skill: %{} = skill}} = socket
      ) do
    %{current_user: user, site_id: site_id} = socket.assigns
    work = SkillTrialForm.work(form, site_id)

    new_socket =
      socket
      |> Windows.close(@trial)
      |> drawer({:trial, nil}, gettext("Test \"{$title}\" on a draft", title: skill.title))
      |> MishkaGervaz.Messages.start_async(:trial, fn -> Trial.run(skill, work, user) end)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, SkillTrialForm}, socket),
    do: {:noreply, Windows.close(socket, @trial)}

  def handle_info({:toast_undo, :turn_on}, %{assigns: %{skill: %{editable?: true}}} = socket),
    do: {:noreply, change("turn_on", %{}, socket)}

  def handle_info(%Broadcast{payload: %{data: %Skill{slug: slug}}}, socket) do
    case socket.assigns.slug do
      ^slug -> {:noreply, LivePage.soon(socket, &reread/1)}
      _another -> {:noreply, socket}
    end
  end

  # Its category got another name, or its skills went to another one.
  def handle_info(%Broadcast{payload: %{resource: SkillCategory}}, socket),
    do: {:noreply, LivePage.soon(socket, &reread/1)}

  def handle_info(%Broadcast{payload: %{data: %SkillUse{skill_slug: slug}}}, socket) do
    case socket.assigns.slug do
      ^slug -> {:noreply, LivePage.soon(socket, &(&1 |> recount() |> retab()))}
      _another -> {:noreply, socket}
    end
  end

  # How far the examples are with the draft, on its row.
  def handle_info(%Broadcast{payload: %{data: %EvalRun{}}}, %{assigns: %{tab: tab}} = socket) do
    case tab in ["overview", "versions"] and socket.assigns.skill != nil do
      true -> {:noreply, LivePage.soon(socket, &examined/1)}
      false -> {:noreply, socket}
    end
  end

  def handle_info({:skill_choice, choice}, socket),
    do: {:noreply, assign(socket, :live_choice, choice)}

  def handle_info(%Broadcast{payload: %{data: %Workflow{}}}, socket),
    do: {:noreply, LivePage.soon(socket, &reused/1)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp reused(%{assigns: %{tab: "used"}} = socket), do: socket |> recount() |> retab()
  defp reused(socket), do: recount(socket)

  defp examined(%{assigns: %{live_number: nil}} = socket), do: retab(socket)

  defp examined(%{assigns: %{round: round}} = socket) do
    send_update(SkillCheck, id: "skill-check-#{round}", changed: true)
    retab(socket)
  end

  # "Try the examples first": its row says how far they are.
  defp tried_at_once(socket, false), do: socket

  defp tried_at_once(
         %{assigns: %{skill: %{row: row, draft: number}, current_user: user}} = socket,
         true
       ) do
    MishkaGervaz.Messages.start_async(socket, :asked, fn ->
      row |> OnSkill.look(number) |> OnSkill.ask(row, number, user)
    end)
  end

  defp to_versions(%{assigns: %{tab: "versions"}} = socket), do: retab(socket)
  defp to_versions(socket), do: push_patch(socket, to: tab_path(socket.assigns, "versions"))

  defp tab_path(assigns, key),
    do: RecordPage.tab_path(Routes.skill_path(assigns.slug), assigns.params, key)

  ## The page

  @impl true
  def render(%{skill: nil} = assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="skill-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.head title={gettext("Skill")} title_class={Components.serif_font()} trail={trail()} />
      <Components.block
        :if={@sites}
        title={gettext("Which site's skill?")}
        sub={
          gettext("Several sites may keep a skill of this name, each its own. Pick one to open it.")
        }
        testid="skill-which-site"
      >
        <div class="flex flex-wrap gap-2 px-5 pb-4">
          <Components.action_button
            :for={site <- @sites}
            navigate={Routes.skill_path(@slug, nil, site.id)}
            data-testid="skill-site"
          >
            {site.name}
          </Components.action_button>
        </div>
      </Components.block>
      <RecordPage.not_here
        :if={!@sites}
        title={gettext("This skill is not here")}
        text={RecordSite.why(@current_user, gettext("It was removed, or it is another site's."))}
        back={gettext("Open the Library")}
        navigate={Routes.library_path()}
        testid="skill-not-here"
      />
      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, tabs: tabs(assigns), state: SkillParts.state(assigns.skill))

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="skill-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.head
        title={@skill.title}
        title_class={[Components.serif_font(), "[overflow-wrap:anywhere]"]}
        trail={trail()}
      >
        <:pill>
          <Frame.pill tone={elem(@state, 0)} label={elem(@state, 1)} big testid="skill-state" />
          <Components.chip>{@skill.slug}</Components.chip>
          <Components.chip :if={@skill.live} testid="skill-live-version">
            {gettext("version {$n :number}", n: @skill.live)}
          </Components.chip>
          <Components.chip>{@skill.category_name}</Components.chip>
        </:pill>
        <:sub>
          <span class="[overflow-wrap:anywhere]" data-testid="skill-head-when">{@skill.summary}</span>
          <Components.site_label :if={@whose} name={@whose} testid="skill-site-name" />
        </:sub>
        <:actions>
          <MishkaAutomationWeb.Live.switch held={@live_held} />
        </:actions>
        <:actions :if={@writer?}>
          <Components.action_button
            icon="play"
            phx-click="test"
            class="h-10"
            data-testid="skill-test"
          >
            {gettext("Test it on a draft")}
          </Components.action_button>
        </:actions>
        <:actions :if={@skill.editable?}>
          <Components.action_button
            icon="upload"
            phx-click="write"
            class="h-10"
            data-testid="skill-write"
          >
            {SkillParts.write_label(@skill)}
          </Components.action_button>
          <Components.action_button
            :if={@skill.off}
            icon="play"
            phx-click="turn_on"
            class="h-10"
            data-testid="skill-turn-on"
          >
            {gettext("Turn it on")}
          </Components.action_button>
          <Components.action_button
            :if={!@skill.off}
            icon="stop"
            phx-click="turn_off"
            class="h-10 border-[#f0d5dc]! text-[#a23a52]!"
            data-testid="skill-turn-off"
          >
            {gettext("Turn it off")}
          </Components.action_button>
          <Components.action_button
            icon="trash"
            phx-click="remove"
            class="h-10 border-[#f0d5dc]! text-[#a23a52]!"
            data-testid="skill-remove"
          >
            {gettext("Remove")}
          </Components.action_button>
        </:actions>
      </RecordPage.head>
      <LivePage.live_band held={@live_held} testid="page-live-band" />

      <SkillParts.band skill={@skill} writer?={@writer?} />

      <Components.read_state
        read={@counts_read}
        key="counts"
        title={gettext("How much this skill is used could not be read")}
        testid="skill-counts-read"
        rows={2}
      >
        <SkillParts.stats skill={@skill} counts={@counts} />
      </Components.read_state>

      <RecordPage.tabs tabs={@tabs} tab={@tab} />

      <Components.read_state
        read={@tab_read}
        key="tab"
        title={gettext("This part of the skill could not be read")}
        testid="skill-tab-read"
      >
        <SkillParts.overview
          :if={@tab == "overview"}
          skill={@skill}
          uses={@uses}
          fresh={@fresh}
          standing={@standing}
        />
        <SkillParts.files :if={@tab == "files"} skill={@skill} files={@files} />
        <SkillParts.versions
          :if={@tab == "versions"}
          skill={@skill}
          versions={@versions}
          tried={@tried}
        />
        <SkillParts.used
          :if={@tab == "used"}
          used={@used}
          workflows={@shown}
          sites?={is_nil(@current_user.site_id)}
          off?={@skill.off != nil}
        />
      </Components.read_state>

      <UIAdapter.window
        :if={@skill.editable?}
        id="skill-version-window"
        icon="upload"
        title={SkillParts.write_label(@skill)}
        sub={gettext("It stays a draft until you make it live. The live version keeps working.")}
        request_close={Windows.ask_close("skill-version-window")}
        class="sm:w-[min(760px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@form}
          module={MishkaGervaz.Form.Web.Live}
          id={"skill-version-#{@round}"}
          resource={SkillVersionForm}
          current_user={@current_user}
          defaults={@form}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click={Windows.ask_close("skill-version-window")}
            data-testid="skill-version-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={"skill-version-#{@round}-form"}
            data-testid="skill-version-save"
          >
            {gettext("Save as a draft")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <UIAdapter.window
        :if={@writer?}
        id="skill-trial-window"
        icon="play"
        title={gettext("Test \"{$title}\" on a draft", title: @skill.title)}
        sub={
          gettext(
            "Give it a piece of work. You see what the step would do with the skill and without."
          )
        }
        request_close={Windows.ask_close("skill-trial-window")}
        class="sm:w-[min(680px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@trial}
          module={MishkaGervaz.Form.Web.Live}
          id={"skill-trial-#{@round}"}
          resource={SkillTrialForm}
          current_user={@current_user}
          defaults={@trial}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
            {gettext("Two real calls of the site's model. Nothing outside is changed.")}
          </span>
          <Components.action_button
            phx-click={Windows.ask_close("skill-trial-window")}
            data-testid="skill-trial-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={"skill-trial-#{@round}-form"}
            data-testid="skill-trial-run"
          >
            {gettext("Run the test")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <Windows.drawer
        id="skill-drawer"
        title={assigns[:open_title] || gettext("Skill")}
        sub={@skill.title}
        icon="doc"
        tone={:info}
        ui={UIAdapter}
      >
        <SkillParts.file :if={match?({:file, _file}, @open)} file={elem(@open, 1)} />
        <SkillParts.version_files :if={match?({:version, _files}, @open)} files={elem(@open, 1)} />
        <SkillParts.changes
          :if={match?({:changes, _changes}, @open)}
          changes={elem(@open, 1).files}
          versions={elem(@open, 1).versions}
          tried={@tried}
        />
        <SkillParts.trial :if={match?({:trial, _tried}, @open)} tried={elem(@open, 1)} />
      </Windows.drawer>

      <SkillParts.live_drawer
        :if={@skill.editable?}
        skill={@skill}
        number={@live_number}
        round={@round}
        workflows={@counts.workflows}
        user={@current_user}
        ready?={@live_choice[:ready?] == true}
      />

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  defp trail,
    do: [
      %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
      %{label: gettext("Library"), navigate: Routes.library_path()},
      %{label: gettext("Skill")}
    ]

  defp tabs(assigns) do
    for {key, label, count} <- [
          {"overview", gettext("Overview"), nil},
          {"files", gettext("Files"), assigns.skill.files},
          {"versions", gettext("Versions"), assigns.skill.versions},
          {"used", gettext("Used by"), assigns.counts.workflows}
        ],
        do: %{key: key, label: label, count: count, patch: tab_path(assigns, key)}
  end
end
