# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Versions do
  @moduledoc """
  "Prompt versions" (#41, #339, design board Checks): the versions of one step's prompt
  (`MishkaAutomation.Learning.Prompts`), each with how many of its workflow's examples passed, a dark
  mark where the live version stands, and how far it came: its examples, in shadow, on a share of runs, live. A press
  opens what it changed. Under them stands what a change is tried on: what its eval set holds, how many runs wait to
  be read for it and what evals cost this month. Nothing goes live here: a publish is a person's, on the workflow's own page.

  Whoever edits the workflow runs a draft in shadow from its drawer, for as many runs as they say, and stops it
  there (`MishkaAutomation.PromptShadow`). Whoever publishes it lets it answer a share of the runs, and takes it
  back with a reason (`MishkaAutomation.VersionShare`). A version that went live without a stage shows it as
  passed over.

  For a master who shows every site it is a list of the prompts of every site first, each with its site, searched by
  the names of its step and its workflow, ten workflows a page. A press opens the versions of one, and what is done
  there is done on its own site. One that the address names opens for a master whatever site is picked.

  It is the section of the tab Prompts (`MishkaAutomationWeb.Checks.Section`), and reads `prompt`
  (`workflow:step`; when it names none, the one published last, or the list of every site's), `q`, `versions` (`all` for every one) and
  `version` (the number of the one whose drawer is open, which a press puts there) from the address.

  ## Test ids

  `checks-prompts`, each `checks-prompts-row` (`data-prompt`) with `checks-prompts-site`, `checks-prompts-pages`,
  `checks-prompts-none`, `checks-prompts-back`; `checks-versions`, `checks-versions-site`, `checks-versions-<pick|role|empty|error|loading|more|foot|set|worn|suite>`, `checks-tried-on` with
  `checks-tried-on-<examples|sets|met|waiting|spent>`, each
  `checks-version` (`data-number`, `data-state`) with its `checks-version-<count|mark|track|says>`, and in the
  drawer `checks-version-<drawer|gone|lines|others|evals|shadow|shadow-start|shadow-stop|share|share-start|share-stop>`
  and the windows `checks-shadow` and `checks-share` (`checks-share-<acts|steps|pace|over|over-press>`).
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Sealed
  alias MishkaAutomation.Learning.{PromptPick, Prompts, Shadow, ShadowForm, Share, ShareForm}
  alias MishkaAutomation.{People, PromptShadow, Topics, VersionShare}
  alias MishkaAutomation.Spend.Words, as: Spend
  alias MishkaAutomation.Workflow.States
  alias MishkaAutomationWeb.Checks.{Find, FormWindow, Path, Section}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Evals.Words
  alias MishkaAutomationWeb.Knowledge.Words, as: Knowledge
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaAutomationWeb.Trust.When
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  # The version, its count and its track, as the board has them; on a phone the track goes under them.
  @row "grid grid-cols-[46px_minmax(0,1fr)_150px] gap-3 max-[640px]:grid-cols-[46px_minmax(0,1fr)]"

  @drawer "checks-version-drawer"
  @window "checks-shadow"
  @share_window "checks-share"
  @few 4
  # How many workflows a page of every site's prompts has.
  @per_page 10
  @all 200

  @pills %{
    draft: %{bg: "bg-[#f2f1ec]", fg: "text-[#5c5a54]", dot: "bg-[#8a877f]"},
    examples: %{
      bg: "bg-[#f2f1fc]",
      fg: "text-[#4f4bcc]",
      dot: "bg-[#5b57d6]",
      pulse: "mk-pulse-i"
    },
    shadow: %{bg: "bg-[#f2f1fc]", fg: "text-[#4f4bcc]", dot: "bg-[#5b57d6]", pulse: "mk-pulse-i"},
    stopped: %{bg: "bg-[#fbeaee]", fg: "text-[#a3324a]", dot: "bg-[#c8455f]"},
    share: %{bg: "bg-[#f2f1fc]", fg: "text-[#4f4bcc]", dot: "bg-[#5b57d6]", pulse: "mk-pulse-i"},
    taken_back: %{bg: "bg-[#fbeaee]", fg: "text-[#a3324a]", dot: "bg-[#c8455f]"},
    live: %{bg: "bg-[#e7f5ed]", fg: "text-[#1d7a4c]", dot: "bg-[#2f9e68]"},
    replaced: %{bg: "bg-[#f2f1ec]", fg: "text-[#6f6d68]", dot: "bg-[#b9b6ad]"}
  }

  @doc "What it follows beside the page's own: the workflows of the site, the runs of their examples, the prompts in shadow and those on a share of the runs."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id),
    do:
      Topics.workflows(site_id) ++
        Topics.eval_runs(site_id) ++ Topics.shadows(site_id) ++ Topics.shares(site_id)

  @impl true
  def mount(socket),
    do:
      {:ok,
       assign(socket,
         read: nil,
         open: nil,
         address: nil,
         shadow_of: nil,
         share_of: nil,
         round: 0,
         page: 1,
         failed?: false,
         asked: nil,
         refresh_due: nil
       )}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: context} = assigns, socket) do
    new_socket =
      socket
      |> assign(
        id: assigns.id,
        context: context,
        reads?: opens?(context.actor, "automation.workflows"),
        evals?: opens?(context.actor, "automation.evals")
      )
      |> Find.follow(context.params["q"])
      |> first()
      |> opened()

    {:ok, new_socket}
  end

  # The address names another version than before, or none (the browser's Back): its drawer opens, once the
  # versions are read, or closes.
  defp opened(%{assigns: %{reads?: true, context: %{params: params}, address: before}} = socket) do
    case {connected?(socket), number(params["version"])} do
      {false, _number} ->
        socket

      {true, ^before} ->
        socket

      {true, nil} ->
        Section.window(:close, @drawer)
        assign(socket, address: nil, open: nil)

      {true, number} ->
        socket |> assign(address: number, open: nil) |> drawn()
    end
  end

  defp opened(socket), do: socket

  defp number(given) when is_binary(given) do
    case Integer.parse(given) do
      {number, ""} when number in 1..999_999 -> number
      _other_words -> nil
    end
  end

  defp number(_none), do: nil

  defp drawn(%{assigns: %{address: number, open: nil, read: %{versions: versions}}} = socket)
       when is_integer(number) do
    Section.drawer(@drawer)
    assign(socket, :open, Enum.find(versions, :gone, &(&1.number == number)))
  end

  defp drawn(socket), do: socket

  defp opens?(actor, page),
    do: AccessPermissions.match?(actor, %{}, permissions: SidebarMenu.permissions(page))

  # The first read, and one more when the address names another prompt or other words, or asks for every version.
  defp first(%{assigns: %{reads?: true, context: context, asked: before}} = socket) do
    asked = Map.take(context.params, ["prompt", "versions", "q"])

    another? = socket.assigns[:started?] == true and before != asked
    page = if before && before["q"] != asked["q"], do: 1, else: socket.assigns.page
    new_socket = socket |> assign(asked: asked, page: page) |> emptied(before, asked)

    case another? do
      true -> Refresh.refresh(new_socket, &read/1, now: true)
      false -> Section.first(new_socket, &read/1)
    end
  end

  defp first(socket), do: socket

  # From the list of every site's prompts to one of them, and back: neither stands for the other while it is read.
  defp emptied(%{assigns: %{context: %{site_id: nil}}} = socket, before, asked)
       when is_map(before),
       do: if(before["prompt"] == asked["prompt"], do: socket, else: assign(socket, :read, nil))

  defp emptied(socket, _before, _asked), do: socket

  defp read(%{assigns: assigns}),
    do: if(every?(assigns.context), do: read_every(assigns), else: read_one(assigns))

  defp every?(%{all_sites: all?, params: params}), do: all? and is_nil(params["prompt"])

  defp read_every(assigns) do
    %{q: q, page: page, context: %{actor: actor}} = assigns

    fn ->
      {prompts, count} = Prompts.every(actor, q, page, @per_page)
      pages = max(ceil(count / @per_page), 1)
      every = %{prompts: prompts, page: page, pages: pages}
      Map.merge(none(), %{every: every, prompts: [], picked: nil, suite: nil, there: nil})
    end
  end

  defp read_one(%{context: %{actor: actor, params: params}, evals?: evals?}) do
    limit = if params["versions"] == "all", do: @all, else: @few
    asked = number(params["version"])

    fn ->
      there = if id = params["prompt"], do: Prompts.there(id, actor), else: actor
      prompts = if there, do: Prompts.prompts(there), else: []
      picked = picked(prompts, params["prompt"])
      suite = if evals? && picked, do: Prompts.suite(picked, there)

      picked
      |> versions(there, limit, asked)
      |> Map.merge(%{
        every: nil,
        there: there,
        prompts: prompts,
        picked: picked,
        suite: suite,
        asked?: params["prompt"] != nil
      })
    end
  end

  # A prompt that was asked for and has no version is said so, never another one shown for it.
  defp picked(prompts, nil), do: List.first(prompts)
  defp picked(prompts, id), do: Enum.find(prompts, &(&1.id == id))

  defp none, do: %{versions: [], more?: false, edits?: false, publishes?: false, asked?: false}

  defp versions(nil, _actor, _limit, _asked), do: none()

  defp versions(prompt, actor, limit, asked) do
    workflow = Prompts.workflow(prompt, actor)
    {versions, more?} = with_asked(workflow, prompt, limit, asked)

    %{
      versions: named(versions, actor),
      more?: more?,
      edits?: Prompts.edits?(workflow, actor),
      publishes?: Prompts.publishes?(workflow, actor)
    }
  end

  # An older one that the address names is read with every one before it.
  defp with_asked(workflow, %{step_id: step_id}, limit, asked) do
    {versions, more?} = newest = Prompts.versions(workflow, step_id, limit)

    if more? and asked != nil and asked < List.last(versions).number,
      do: Prompts.versions(workflow, step_id, @all),
      else: newest
  end

  # Who published each version (`by`), and who ended or passed over its share of the runs (`share_by`), by name.
  defp named(versions, actor) do
    versions
    |> Enum.flat_map(&[%{who: &1.by, who_id: &1.by_id}, sharer(&1.share)])
    |> People.names(:who, actor)
    |> Enum.chunk_every(2)
    |> Enum.zip_with(versions, fn [by, share_by], version ->
      Map.merge(version, %{by: by, share_by: share_by})
    end)
  end

  defp sharer(%{state: :passed_over} = share), do: %{who: share.by, who_id: share.by_id}
  defp sharer(%{} = share), do: %{who: share.ended_by, who_id: share.ended_by_id}
  defp sharer(nil), do: %{who: nil, who_id: nil}

  ## What it hears

  # A person let the held page go and looks now.
  defp heard(%{assigns: %{started?: true}} = socket, {:moved, :all}),
    do: Refresh.refresh(socket, &read/1, now: true)

  # The drawer closed, so the address names no version any more.
  defp heard(%{assigns: %{address: number}} = socket, {:closed, @drawer})
       when is_integer(number) do
    Section.go_page(%{"version" => nil})
    assign(socket, address: nil, open: nil)
  end

  defp heard(%{assigns: %{read: %{every: %{}}}} = socket, {:checks_find, text}),
    do: Find.typed(socket, text)

  defp heard(socket, {:form_saved, :create, %ShadowForm{kept: shadow}}) do
    Section.window(:close, @window)

    Toast.send_toast(
      :ok,
      gettext(
        ".input {$count :number}\n.match $count\none {{v{$number} answers beside the live version in its next run. Nobody sees its answer.}}\n* {{v{$number} answers beside the live version in its next {$count} runs. Nobody sees its answers.}}",
        number: to_string(shadow.number),
        count: shadow.wanted
      )
    )

    Refresh.refresh(socket, &read/1, now: true)
  end

  defp heard(socket, {:answer, "shadow_stop", %{"id" => id}}), do: stopped(socket, id)

  defp heard(socket, {:form_saved, :create, %ShareForm{kept: share}}) do
    Section.window(:close, @share_window)

    Toast.send_toast(
      :ok,
      gettext("It answers {$share}% of the new runs now. The others stay on the live version.",
        share: share.share
      )
    )

    Refresh.refresh(socket, &read/1, now: true)
  end

  defp heard(socket, {:answer, "share_stop", %{"id" => id} = params}),
    do: taken_back(socket, id, params["reason"])

  defp heard(%{assigns: %{started?: true}} = socket, {:moved, topics}) do
    case Section.moved?(topics, &topics/1, followed(socket.assigns)) do
      true -> Refresh.refresh(socket, &read/1)
      false -> socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  defp heard(socket, _message), do: socket

  # The site of the prompt that is shown, every one while the list of them is.
  defp followed(%{read: %{there: %{site_id: site_id}}}), do: site_id
  defp followed(%{context: %{site_id: site_id}}), do: site_id

  defp taken_back(%{assigns: %{read: %{there: %{} = actor}}} = socket, id, why) do
    opts = [actor: actor, tenant: actor.site_id]

    with {:ok, share} <- Ash.get(VersionShare, id, opts),
         {:ok, _ended} <- MishkaAutomation.take_share_back(share, why, opts) do
      Toast.send_toast(:ok, gettext("It is taken back. Every new run is on the live version."))
    else
      {:error, _gone_or_ended} ->
        Toast.send_toast(:info, gettext("Nothing was changed: it had ended already."))
    end

    Refresh.refresh(socket, &read/1, now: true)
  end

  defp stopped(%{assigns: %{read: %{there: %{} = actor}}} = socket, id) do
    opts = [actor: actor, tenant: actor.site_id]

    with {:ok, shadow} <- Ash.get(PromptShadow, id, opts),
         {:ok, _stopped} <- MishkaAutomation.stop_shadow(shadow, %{}, opts) do
      Toast.send_toast(:ok, gettext("It runs in shadow no more. What it found stays."))
    else
      {:error, _gone_or_ended} ->
        Toast.send_toast(:info, gettext("Nothing was changed: it had ended already."))
    end

    Refresh.refresh(socket, &read/1, now: true)
  end

  @impl true
  def handle_async(:refresh, {:ok, read}, socket) do
    new_socket =
      socket
      |> assign(read: read, failed?: false, open: again(socket.assigns.open, read))
      |> drawn()
      |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  def handle_async(:refresh, {:exit, _reason}, socket) do
    new_socket =
      socket
      |> assign(failed?: is_nil(socket.assigns.read))
      |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  # The open drawer follows its version.
  defp again(open, _read) when open in [nil, :gone], do: nil

  defp again(%{number: number} = open, read),
    do: Enum.find(read.versions, open, &(&1.number == number))

  @impl true
  def handle_event("retry", _params, socket),
    do: {:noreply, socket |> assign(:failed?, false) |> Refresh.refresh(&read/1, now: true)}

  def handle_event("page", %{"page" => page}, %{assigns: %{read: %{every: %{}}}} = socket) do
    case Integer.parse(to_string(page)) do
      {number, ""} when number in 1..10_000 ->
        {:noreply, socket |> assign(:page, number) |> Refresh.refresh(&read/1, now: true)}

      _other_words ->
        {:noreply, socket}
    end
  end

  def handle_event("open", %{"number" => number}, %{assigns: %{read: %{}}} = socket) do
    %{read: %{versions: versions, picked: picked}, asked: asked} = socket.assigns

    case Enum.find(versions, &(to_string(&1.number) == number)) do
      nil ->
        {:noreply, socket}

      version ->
        # The address names the prompt too: another may be published before the link is opened.
        new_socket =
          socket
          |> assign(asked: Map.put(asked, "prompt", picked.id))
          |> assign(address: version.number, open: nil)
          |> drawn()
          |> Section.go(%{"prompt" => picked.id, "version" => number})

        {:noreply, new_socket}
    end
  end

  def handle_event("shadow", _params, %{assigns: %{open: open, read: %{picked: picked}}} = socket)
      when is_map(open) do
    Section.window(:open, @window)

    {:noreply,
     socket
     |> assign(:shadow_of, Map.put(picked, :number, open.number))
     |> update(:round, &(&1 + 1))}
  end

  def handle_event("shadow_stop", _params, %{assigns: %{open: %{shadow: %{id: id}}}} = socket) do
    confirm = [
      title: gettext("Stop running it in shadow?"),
      body: gettext("What it found so far stays. The live version goes on as it is."),
      confirm_label: gettext("Stop it")
    ]

    {:noreply, Section.ask(socket, confirm, "shadow_stop", %{"id" => id})}
  end

  def handle_event("share", _params, %{assigns: %{open: open, read: %{} = read}} = socket)
      when is_map(open) do
    %{picked: picked, there: there} = read
    workflow = Prompts.workflow(picked, there)
    Section.window(:open, @share_window)

    {:noreply,
     socket
     |> assign(
       :share_of,
       picked |> Map.put(:number, open.number) |> Map.merge(Share.before(workflow))
     )
     |> update(:round, &(&1 + 1))}
  end

  def handle_event("share_over", _params, %{assigns: %{share_of: %{workflow_id: id}}} = socket) do
    %{there: actor} = socket.assigns.read
    Section.window(:close, @share_window)

    case MishkaAutomation.pass_share_over(id, %{}, actor: actor, tenant: actor.site_id) do
      {:ok, _passed} ->
        Toast.send_toast(:ok, gettext("Passed over. Publish it when you are ready."))

      {:error, error} ->
        Toast.send_toast(:info, States.message(error))
    end

    {:noreply, Refresh.refresh(socket, &read/1, now: true)}
  end

  def handle_event("share_stop", _params, %{assigns: %{open: %{share: %{id: id}}}} = socket) do
    confirm = [
      title: gettext("Take it back?"),
      body:
        gettext(
          "Every new run is on the live version again. The runs that are going end on the version they began on."
        ),
      confirm_label: gettext("Take it back"),
      tone: :danger,
      reason: [
        label: gettext("Why"),
        placeholder: gettext("Editors found its drafts too long"),
        required: true
      ]
    ]

    {:noreply, Section.ask(socket, confirm, "share_stop", %{"id" => id})}
  end

  # It ended while the drawer was open.
  def handle_event(event, _params, socket)
      when event in ["open", "page", "shadow", "shadow_stop", "share", "share_over", "share_stop"],
      do: {:noreply, Refresh.refresh(socket, &read/1, now: true)}

  ## Drawing

  # The site of the prompt that is shown, when it is not the one the page shows alone.
  defp elsewhere(%{read: %{there: %{site_id: of}}, context: %{site_id: site_id}})
       when of != site_id,
       do: Knowledge.site_name(of)

  defp elsewhere(_their_own), do: nil

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        gone?: assigns.open == :gone,
        open: if(assigns.open != :gone, do: assigns.open),
        live: assigns.read && Enum.find(assigns.read.versions, &(&1.state == :live)),
        picked: assigns.read && assigns.read.picked,
        every?: every?(assigns.context),
        elsewhere: elsewhere(assigns)
      )

    ~H"""
    <div id="prompt-versions" class="scroll-mt-20">
      <.every
        :if={@every? and @reads?}
        every={@read && @read.every}
        q={@q}
        round={@find_round}
        failed?={@failed?}
        context={@context}
        myself={@myself}
      />
      <div
        :if={@elsewhere && !@every?}
        class="mb-2.5 flex flex-wrap items-center gap-x-3 gap-y-1.5"
      >
        <.link
          :if={@context.all_sites}
          patch={Section.path(@context, %{"prompt" => nil, "versions" => nil})}
          class="inline-flex text-[12.5px] font-bold text-[#4f4bcc] no-underline hover:underline max-[640px]:min-h-11 max-[640px]:items-center"
          data-testid="checks-prompts-back"
        >
          {gettext("Every site's prompts")}
        </.link>
        <Components.site_label name={@elsewhere} testid="checks-versions-site" />
      </div>
      <Section.card :if={!@every? or !@reads?} data-testid="checks-versions">
        <Section.head title={gettext("Prompt versions")}>
          <:sub>
            {gettext(
              "A stable lesson becomes a new version. It must win on the eval set, and a person publishes it."
            )}
          </:sub>
          <div
            :if={@read && @read.prompts != []}
            class={[
              "relative w-[min(400px,100%)] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden [&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0",
              "[&_input]:h-[34px] [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:text-xs [&_input]:font-semibold [&_input]:text-[#3a382f]"
            ]}
            title={@picked && words(@picked)}
            data-testid="checks-versions-pick"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={Section.of(@context, "checks-prompt-pick-form")}
              resource={PromptPick}
              current_user={@context.actor}
              submit={:external}
              defaults={%{prompt: @picked && @picked.id, prompts: choices(@read.prompts)}}
            />
          </div>
        </Section.head>

        <.line :if={!@reads?} testid="checks-versions-role">
          {gettext("A prompt belongs to a workflow, and your role does not open Workflows.")}
        </.line>

        <div :if={@reads?} class="mt-[13px]" aria-busy={is_nil(@read) && "true"}>
          <Section.failed
            :if={@failed?}
            title={gettext("The versions could not be read")}
            target={@myself}
            testid="checks-versions-error"
          />
          <div
            :if={!@failed? and !@read}
            class="flex flex-col gap-2"
            data-testid="checks-versions-loading"
          >
            <div :for={_row <- 1..3} class="mk-skel h-[86px] rounded-xl"></div>
          </div>
          <.line :if={@read && !@picked && @read.asked?} testid="checks-versions-none">
            {gettext(
              "This prompt has no version yet. It gets its first one when its workflow is published with it."
            )}
          </.line>
          <.line :if={@read && !@picked && !@read.asked?} testid="checks-versions-empty">
            {gettext("No live workflow has a step that asks a model yet.")}
            <.link navigate={Routes.workflows_path()} class="font-bold text-[#4f4bcc]">
              {gettext("Open Workflows")}
            </.link>
          </.line>
          <div
            :if={@picked}
            class={[row(), "px-3 pb-[7px] text-[10.5px] font-bold text-[#6f6d68]"]}
            aria-hidden="true"
          >
            <span>{gettext("Version")}</span>
            <span>{gettext("Passed on the eval set")}</span>
            <span class="flex justify-between max-[640px]:hidden">
              <span :for={
                name <- [gettext("Eval"), gettext("Shadow"), gettext("5%"), gettext("Live")]
              }>
                {name}
              </span>
            </span>
          </div>
          <ul :if={@picked} class="m-0 flex list-none flex-col gap-2 p-0">
            <li :for={version <- @read.versions}>
              <.version
                version={version}
                live={@live}
                site_id={@picked.site_id}
                myself={@myself}
              />
            </li>
          </ul>
          <.link
            :if={@read && @read.more?}
            patch={Section.path(@context, %{"versions" => "all"})}
            class="mt-2.5 inline-flex text-[12px] font-bold text-[#4f4bcc] no-underline hover:underline"
            data-testid="checks-versions-more"
          >
            {gettext("Show the older ones")}
          </.link>
          <p
            :if={@live && @live.evals}
            class="m-0 mt-2 flex items-center gap-[7px] text-[11px] font-medium text-[#6f6d68]"
            data-testid="checks-versions-foot"
          >
            <span class="h-3 w-0.5 flex-none bg-[#17161a]"></span>
            {gettext(
              "where the live version stands, {$passing} of {$of}. A version that is proven worse is not promoted.",
              passing: @live.evals["passing"],
              of: @live.evals["cases"]
            )}
          </p>
        </div>
      </Section.card>
      <div :if={@picked && @evals?} class="mt-4">
        <.set
          suite={@read.suite}
          workflow_id={@picked.workflow_id}
          workflow={@picked.workflow}
        />
      </div>

      <Windows.drawer
        id="checks-version-drawer"
        title={(@open && title(@open, @picked)) || gettext("Version")}
        sub={@open && @picked && @picked.workflow}
        icon="clock"
        ui={UIAdapter}
      >
        <p
          :if={@gone?}
          class="m-0 text-[13px] font-medium text-[#5c5a54]"
          data-testid="checks-version-gone"
        >
          {gettext("This version is not there any more.")}
        </p>
        <.details :if={@open} version={@open} live={@live} site_id={@picked.site_id} />
        <:actions>
          <Components.action_button phx-click={Windows.ask_close("checks-version-drawer")}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@open && @open.state == :shadow && @read.edits?}
            phx-click="shadow_stop"
            phx-target={@myself}
            data-testid="checks-version-shadow-stop"
          >
            {gettext("Stop it")}
          </Components.action_button>
          <Components.action_button
            :if={@open && @open.state == :draft && @read.edits?}
            phx-click="shadow"
            phx-target={@myself}
            data-testid="checks-version-shadow-start"
          >
            {gettext("Run it in shadow")}
          </Components.action_button>
          <Components.action_button
            :if={@open && @open.state == :draft && @read.publishes?}
            phx-click="share"
            phx-target={@myself}
            data-testid="checks-version-share-start"
          >
            {gettext("Try it on 5% of runs")}
          </Components.action_button>
          <Components.action_button
            :if={@open && @open.state == :share && @read.publishes?}
            phx-click="share_stop"
            phx-target={@myself}
            data-testid="checks-version-share-stop"
          >
            {gettext("Take it back")}
          </Components.action_button>
          <Components.action_button
            :if={@open && @picked}
            variant={:primary}
            navigate={Routes.workflow_path(@picked.workflow_id, tab(@open))}
          >
            {opens(@open)}
          </Components.action_button>
        </:actions>
      </Windows.drawer>
      <FormWindow.window
        :if={@shadow_of}
        id="checks-shadow"
        form={"checks-shadow-form-#{@round}"}
        resource={ShadowForm}
        user={@read.there}
        defaults={Map.take(@shadow_of, [:workflow_id, :step_id])}
        icon="eye"
        title={gettext("Run v{$number} in shadow", number: to_string(@shadow_of.number))}
        sub={"#{@shadow_of.step} · #{@shadow_of.workflow}"}
        width="sm:w-[min(560px,calc(100vw-48px))]"
        note={gettext("The live version stays the one that counts.")}
        submit={gettext("Start it")}
        save="checks-shadow-save"
      >
        <p class="mb-3.5 mt-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          {gettext(
            "After each run of the live version, the draft's step is asked the same, and the step's checks read both answers. Nothing is sent and nothing is changed. It asks the model once more a run, paid from what evals may spend in a month."
          )}
        </p>
      </FormWindow.window>
      <FormWindow.window
        :if={@share_of}
        id="checks-share"
        form={"checks-share-form-#{@round}"}
        resource={ShareForm}
        user={@read.there}
        defaults={
          %{
            workflow_id: @share_of.workflow_id,
            share: picked_share(@share_of.days),
            acts: @share_of.acts != [],
            steps: @share_of.unshadowed != []
          }
        }
        icon="users"
        title={gettext("Try v{$number} on a share of the runs", number: to_string(@share_of.number))}
        sub={@share_of.workflow}
        width="sm:w-[min(560px,calc(100vw-48px))]"
        note={gettext("Nothing goes live by itself.")}
        submit={gettext("Start it")}
        save="checks-share-save"
      >
        <div class="mb-3.5 flex flex-col gap-2 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          <p class="m-0">
            {gettext(
              "Those runs answer with it for real; the others stay on the live version. It is taken back by itself when a check that must hold fails, when people refuse two of its cards as wrong, when a run of it fails and none of the live version's does, or when it is worse and that is unlikely to be luck."
            )}
          </p>
          <Components.drawer_note :if={@share_of.acts != []} tone={:warn} testid="checks-share-acts">
            {gettext("Its runs do what cannot be taken back: {$steps}.",
              steps: Enum.join(@share_of.acts, ", ")
            )}
          </Components.drawer_note>
          <Components.drawer_note
            :if={@share_of.unshadowed != []}
            tone={:warn}
            testid="checks-share-steps"
          >
            {gettext("It did not run in shadow yet: {$steps}.",
              steps: Enum.join(@share_of.unshadowed, ", ")
            )}
          </Components.drawer_note>
          <ul class="m-0 flex list-none flex-col gap-1 p-0" data-testid="checks-share-pace">
            <li :if={@share_of.days[5] == :never}>{Share.pace(:never)}</li>
            <li :for={share <- Share.shares()} :if={@share_of.days[5] != :never}>
              {gettext("On {$share}%: {$pace}", share: share, pace: Share.pace(@share_of.days[share]))}
            </li>
          </ul>
          <div
            :if={Share.long?(@share_of.days[50])}
            class="flex flex-wrap items-center justify-between gap-2"
            data-testid="checks-share-over"
          >
            <span>{gettext("Its runs come too seldom for this. Pass over it?")}</span>
            <Components.action_button
              phx-click="share_over"
              phx-target={@myself}
              data-testid="checks-share-over-press"
            >
              {gettext("Pass over it")}
            </Components.action_button>
          </div>
        </div>
      </FormWindow.window>
    </div>
    """
  end

  attr(:testid, :string, required: true)
  slot(:inner_block, required: true)

  defp line(assigns) do
    ~H"""
    <p class="m-0 mt-3 text-[12.5px] font-medium text-[#6f6d68]" data-testid={@testid}>
      {render_slot(@inner_block)}
    </p>
    """
  end

  attr(:suite, :map, default: nil)
  attr(:workflow_id, :string, required: true)

  attr(:workflow, :string, required: true)

  defp set(assigns) do
    assigns = assign(assigns, :any?, match?(%{cases_count: count} when count > 0, assigns.suite))

    ~H"""
    <Section.card data-testid="checks-tried-on">
      <Section.head title={gettext("What a change is tried on")}>
        <:sub>
          {gettext(
            "The examples of \"{$workflow}\". A lesson, a prompt or a model is tried on them before a person decides.",
            workflow: @workflow
          )}
        </:sub>
        <Components.action_button
          :if={@any?}
          navigate={Routes.eval_suite_path(@suite.id)}
          data-testid="checks-versions-suite"
        >
          {gettext("Open its eval set")}
        </Components.action_button>
      </Section.head>
      <div :if={@any?} data-testid="checks-versions-set">
        <Section.facts facts={facts(@suite)} testid="checks-tried-on" />
        <p class="m-0 mt-2.5 text-[12px] font-medium leading-[1.55] text-[#6f6d68]">
          {gettext(
            "They are asked {$when} and before a publish. A proposal may see only those for training.",
            when: String.downcase(Words.runs_on(@suite.runs_on))
          )}
        </p>
      </div>
      <Components.drawer_note
        :if={worn = @any? && Sealed.worn(@suite.worn_count)}
        tone={:warn}
        class="mt-2"
        testid="checks-versions-worn"
      >
        {worn}
      </Components.drawer_note>
      <.line :if={!@any?} testid="checks-versions-set">
        {gettext("Its workflow has no example yet, so nothing says whether a new version is better.")}
        <.link
          navigate={Routes.workflow_path(@workflow_id, "checks")}
          class="font-bold text-[#4f4bcc] no-underline hover:underline"
        >
          {gettext("Make its first examples")}
        </.link>
      </.line>
    </Section.card>
    """
  end

  defp facts(%{cases_count: count, tried_on: kept, aggregates: %{held: held}} = suite) do
    [
      %{
        key: "examples",
        value: Localized.number(count),
        says: gettext("examples with a known answer")
      },
      %{
        key: "sets",
        value: gettext("{$training} + {$held}", training: count - held, held: held),
        says: gettext("for training, and held back")
      },
      %{
        key: "met",
        value: Localized.number(kept.met),
        says: gettext("came from findings and refused answers")
      },
      %{
        key: "waiting",
        value: Localized.number(kept.waiting),
        says:
          (kept.waiting > 0 && gettext("runs wait to be read")) ||
            gettext("no run waits to be read"),
        to: kept.waiting > 0 && [navigate: Routes.eval_suite_path(suite.id)]
      },
      %{
        key: "spent",
        value: Spend.cost(kept.spent, 0),
        says: gettext("spent on evals this month, of {$limit}", limit: Spend.cost(kept.limit, 0))
      }
    ]
  end

  attr(:every, :any,
    required: true,
    doc: "the page of every site's prompts, nil while it is read"
  )

  attr(:q, :string, default: nil)
  attr(:round, :integer, required: true)
  attr(:failed?, :boolean, required: true)
  attr(:context, :map, required: true)
  attr(:myself, :any, required: true)

  # The prompts of every site.
  defp every(assigns) do
    ~H"""
    <Section.card data-testid="checks-prompts">
      <Section.head title={gettext("Prompts")}>
        <:sub>
          {gettext("Each step that asks a model, of every site. Press one for its versions.")}
        </:sub>
        <Find.box of={:prompts} q={@q} round={@round} user={@context.actor} />
      </Section.head>
      <div class="mt-[13px]" aria-busy={is_nil(@every) && "true"}>
        <Section.failed
          :if={@failed?}
          title={gettext("The prompts could not be read")}
          target={@myself}
          testid="checks-prompts-error"
        />
        <span :if={!@failed? and is_nil(@every)} class="mk-late flex flex-col gap-2">
          <span :for={_row <- 1..3} class="mk-skel h-[52px] rounded-xl"></span>
        </span>
        <.line :if={@every && @every.prompts == [] && @q} testid="checks-prompts-none">
          {gettext("No prompt has \"{$words}\" in the name of its step or its workflow.", words: @q)}
        </.line>
        <.line :if={@every && @every.prompts == [] && !@q} testid="checks-prompts-none">
          {gettext("No live workflow has a step that asks a model yet.")}
        </.line>
        <ul
          :if={@every && @every.prompts != []}
          class="m-0 flex list-none flex-col gap-2 p-0"
        >
          <li :for={prompt <- @every.prompts}>
            <.link
              patch={Section.path(@context, %{"prompt" => prompt.id})}
              class="mk-row flex items-center gap-x-3 gap-y-1.5 rounded-xl border border-[#f0efea] bg-[#faf9f6] px-3 py-2.5 no-underline max-[640px]:flex-wrap"
              data-testid="checks-prompts-row"
              data-prompt={prompt.id}
            >
              <span class="min-w-0 flex-auto max-[640px]:basis-full">
                <span class="block truncate text-[12.5px] font-bold text-[#17161a]">{prompt.step}</span>
                <span class="block truncate text-[11.5px] font-medium text-[#6f6d68]">
                  {prompt.workflow}
                </span>
              </span>
              <Components.site_label
                name={Knowledge.site_name(prompt.site_id)}
                testid="checks-prompts-site"
              />
              <span
                class="flex-none whitespace-nowrap text-[11.5px] font-semibold text-[#5c5a54]"
                title={When.title(prompt.published_at, prompt.site_id)}
              >
                {gettext("v{$number} is live", number: to_string(prompt.number))}
              </span>
            </.link>
          </li>
        </ul>
        <div :if={@every && @every.pages > 1} class="mt-3">
          <Components.pager
            page={@every.page}
            pages={@every.pages}
            target={@myself}
            testid="checks-prompts-pages"
          />
        </div>
      </div>
    </Section.card>
    """
  end

  attr(:version, :map, required: true)
  attr(:live, :map, default: nil)
  attr(:site_id, :string, required: true)
  attr(:myself, :any, required: true)

  defp version(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="open"
      phx-value-number={@version.number}
      phx-target={@myself}
      class={[
        "mk-card block w-full cursor-pointer rounded-[13px] border px-3 py-[11px] text-start",
        (@version.state in [:examples, :shadow, :share] && "border-[#c3c1f0] bg-[#faf9ff]") ||
          "border-[#ecebe6] bg-white"
      ]}
      data-testid="checks-version"
      data-number={@version.number}
      data-state={@version.state}
    >
      <span class={[row(), "items-center"]}>
        <span class={["text-[13px] font-bold text-[#17161a]", Components.mono_font()]}>
          v{@version.number}
        </span>
        <.count version={@version} live={@live} />
        <.track version={@version} />
      </span>
      <span class="mt-[7px] flex flex-wrap items-center justify-between gap-2">
        <span
          class="flex-[1_1_240px] text-[11.5px] font-medium leading-[1.5] text-[#6f6d68] [overflow-wrap:anywhere]"
          data-testid="checks-version-says"
        >
          {says(@version, @site_id)}
        </span>
        <Components.pill entry={pill(@version)} />
      </span>
    </button>
    """
  end

  defp row, do: @row

  attr(:version, :map, required: true)
  attr(:live, :map, default: nil)

  defp count(assigns) do
    ~H"""
    <span class="flex items-center gap-[9px]">
      <span class="relative h-2.5 flex-1 rounded-[5px] bg-[#f0efea]">
        <span
          :if={@version.evals}
          class={["absolute inset-y-0 start-0 rounded-[5px]", bar(@version.state)]}
          style={"width: #{share(@version.evals)}%"}
        ></span>
        <span
          :if={@live && @live.evals}
          class="absolute -inset-y-[3px] w-0.5 bg-[#17161a]"
          style={"inset-inline-start: calc(#{share(@live.evals)}% - 2px)"}
          title={gettext("where the live version stands")}
          data-testid="checks-version-mark"
        ></span>
      </span>
      <span
        class={[
          "whitespace-nowrap font-semibold tracking-[-0.02em]",
          (@version.evals && "text-[14px] text-[#17161a]") || "text-[11.5px] text-[#8a877f]",
          Components.space_font()
        ]}
        data-testid="checks-version-count"
      >
        {(@version.evals && passed(@version.evals)) || gettext("not asked")}
      </span>
    </span>
    """
  end

  defp bar(state) when state in [:stopped, :taken_back], do: "bg-[#c8546d]"
  defp bar(:live), do: "bg-[#2f9e68]"
  defp bar(:replaced), do: "bg-[#cfccc3]"
  defp bar(_moving), do: "bg-[#5b57d6]"

  attr(:version, :map, required: true)

  defp track(assigns) do
    assigns = assign(assigns, :dots, dots(assigns.version))

    ~H"""
    <span
      class="flex items-center max-[640px]:col-span-2"
      data-testid="checks-version-track"
    >
      <span
        :for={{{name, line, dot, said}, at} <- Enum.with_index(@dots)}
        class={["flex items-center", at > 0 && "flex-1"]}
        title={"#{name}: #{said}"}
      >
        <span :if={at > 0} class={["h-0.5 flex-1", line]}></span>
        <span class={["box-border h-3.5 w-3.5 flex-none rounded-full border-2", dot]}></span>
        <span class="sr-only">{name}: {said}.</span>
      </span>
    </span>
    """
  end

  defp dots(%{state: state} = version) do
    [
      dot(gettext("Eval"), examples(state, is_map(version.evals))),
      dot(gettext("Shadow"), shadow(state, version.shadow)),
      dot(share_name(version.share), some(state, version.share)),
      dot(gettext("Live"), if(state in [:live, :replaced], do: :reached, else: :ahead))
    ]
  end

  defp examples(:examples, _tried?), do: :now
  defp examples(:stopped, _tried?), do: :stopped
  defp examples(_state, true), do: :reached
  defp examples(:draft, false), do: :ahead
  defp examples(:shadow, false), do: :over
  defp examples(_published, false), do: :over

  defp shadow(:shadow, _shadow), do: :now
  defp shadow(_state, %{compared: compared}) when compared > 0, do: :reached
  defp shadow(state, _none), do: later(state)

  defp some(:share, _share), do: :now
  defp some(:taken_back, _share), do: :stopped
  defp some(_state, %{state: :passed_over}), do: :over
  defp some(_state, %{version_id: id}) when is_binary(id), do: :reached
  defp some(state, _none), do: later(state)

  defp share_name(%{share: share, version_id: id}) when is_binary(id),
    do: gettext("{$share}%", share: share)

  defp share_name(_none), do: gettext("5%")

  defp later(state) when state in [:live, :replaced, :share, :taken_back], do: :over
  defp later(_not_live), do: :ahead

  # Its name, the line to it, its dot and what a reader hears.
  defp dot(name, :reached),
    do: {name, "bg-[#2f9e68]", "border-[#2f9e68] bg-[#2f9e68]", gettext("reached")}

  defp dot(name, :now),
    do: {name, "bg-[#2f9e68]", "mk-pulse-i border-[#5b57d6] bg-[#5b57d6]", gettext("now")}

  defp dot(name, :stopped),
    do: {name, "bg-[#e4e2dc]", "border-[#c8546d] bg-[#c8546d]", gettext("stopped here")}

  defp dot(name, :over),
    do: {name, "bg-[#e4e2dc]", "border-dashed border-[#b9b6ad] bg-white", gettext("passed over")}

  defp dot(name, :ahead),
    do: {name, "bg-[#e4e2dc]", "border-[#dcdbf5] bg-white", gettext("not yet")}

  attr(:version, :map, required: true)
  attr(:live, :map, default: nil)
  attr(:site_id, :string, required: true)

  defp details(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-version-drawer">
      <Components.drawer_section title={gettext("How far it came")}>
        <Path.marks path={Path.version(@version)} />
      </Components.drawer_section>
      <Components.drawer_section title={gettext("What changed")}>
        <p :if={!@version.change} class="m-0 text-[12.5px] font-medium text-[#6f6d68]">
          {gettext("It is the first one.")}
        </p>
        <Components.drawer_lines
          :if={@version.change && @version.change.lines != []}
          lines={@version.change.lines}
          testid="checks-version-lines"
        />
        <p
          :if={@version.change && @version.change.others != []}
          class="m-0 mt-2 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]"
          data-testid="checks-version-others"
        >
          {gettext("Changed beside its words: {$settings}.",
            settings: Enum.join(@version.change.others, ", ")
          )}
        </p>
      </Components.drawer_section>
      <Components.drawer_section title={gettext("Its examples")} testid="checks-version-evals">
        <Components.drawer_rows
          :if={@version.evals}
          rows={[
            {gettext("This version"), passed(@version.evals)},
            {gettext("The live version"),
             (@live && @live.evals && passed(@live.evals)) || gettext("not asked")}
          ]}
        />
        <p :if={!@version.evals} class="m-0 text-[12.5px] font-medium text-[#6f6d68]">
          {not_asked(@version.state)}
        </p>
        <Components.drawer_note
          :for={why <- (@version.evals && @version.evals["why"]) || @version.why}
          tone={if @version.state == :stopped, do: :danger, else: :info}
          class="mt-2"
        >
          {why}
        </Components.drawer_note>
      </Components.drawer_section>
      <Components.drawer_section
        :if={@version.shadow}
        title={gettext("Beside the live version, in shadow")}
        testid="checks-version-shadow"
      >
        <p class="m-0 mb-2 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          {Shadow.says(@version.shadow)}
        </p>
        <Components.drawer_rows rows={shadow_rows(@version.shadow)} />
        <Components.drawer_note :if={@version.shadow.why} tone={:warn} class="mt-2">
          {@version.shadow.why}
        </Components.drawer_note>
      </Components.drawer_section>
      <Components.drawer_section
        :if={@version.share}
        title={gettext("On a share of the runs")}
        testid="checks-version-share"
      >
        <p class="m-0 mb-2 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
          {share_says(@version, @site_id)}
        </p>
        <Components.drawer_rows :if={@version.counts} rows={share_rows(@version)} />
        <Components.drawer_note :if={@version.share.why} tone={:warn} class="mt-2">
          {@version.share.why}
        </Components.drawer_note>
      </Components.drawer_section>
      <Components.drawer_section :if={published?(@version)} title={gettext("Since then")}>
        <Components.drawer_rows rows={[
          {gettext("Published"), When.title(@version.at, @site_id)},
          {gettext("Published by"), person(@version.by)},
          {gettext("Runs"), Localized.number(@version.runs)}
        ]} />
      </Components.drawer_section>
    </div>
    """
  end

  ## Words

  # The smallest share whose runs come in good time, 5% for a workflow with few runs.
  defp picked_share(days), do: Enum.find(Share.shares(), 5, &(not Share.long?(days[&1])))

  defp share_says(%{share: %{state: :passed_over} = share, share_by: by}, site_id),
    do:
      gettext("Passed over {$when}, by {$person}: its runs come too seldom.",
        when: When.text(share.inserted_at, site_id),
        person: person(by)
      )

  defp share_says(%{share: %{state: :taken_back} = share, share_by: by, counts: counts}, site_id),
    do:
      gettext("Taken back {$when}, by {$person}. {$found}",
        when: When.text(share.finished_at, site_id),
        person: if(share.by_itself, do: gettext("itself"), else: person(by)),
        found: found(counts)
      )

  defp share_says(%{share: %{state: :running}, counts: counts}, _site_id), do: Share.says(counts)
  defp share_says(%{counts: counts}, _site_id), do: found(counts)

  # What a share that is over came to.
  defp found(%{its: %{ended: 0}}), do: gettext("No run of it ended.")
  defp found(counts), do: Share.says(counts)

  # Each line of the version, with the same line of the live one after it.
  defp share_rows(%{share: share, counts: %{its: its, live: live}}) do
    beside = &gettext("{$its}, live {$live}", its: &1, live: &2)
    of = &gettext("{$some} of {$all}", some: &1, all: &2)

    [
      {gettext("Share"), gettext("{$share}% of the new runs", share: share.share)},
      {gettext("Runs"), beside.(its.started, live.started)},
      {gettext("Went well"), beside.(of.(its.well, its.ended), of.(live.well, live.ended))},
      {gettext("Approved the first time"),
       beside.(of.(its.approved, its.answered), of.(live.approved, live.answered))},
      {gettext("Refused as wrong"), beside.(its.wrong, live.wrong)}
    ] ++
      if(share.acts == [],
        do: [],
        else: [{gettext("Cannot be taken back"), Enum.join(share.acts, ", ")}]
      )
  end

  defp shadow_rows(shadow) do
    [
      {gettext("Runs"),
       gettext("{$asked} of {$wanted}", asked: shadow.asked, wanted: shadow.wanted)},
      shadow.cost && {gettext("Cost"), Words.cost(shadow.cost)}
    ]
    |> Enum.filter(& &1)
  end

  defp choices(prompts), do: Enum.map(prompts, &{words(&1), &1.id})

  defp words(prompt), do: "#{prompt.step} · #{prompt.workflow}"

  defp title(version, nil), do: "v#{version.number}"
  defp title(version, prompt), do: "#{prompt.step}, v#{version.number}"

  defp published?(%{state: state}), do: state in [:live, :replaced]

  defp tab(version), do: if(published?(version), do: "versions")

  defp opens(version),
    do:
      if(published?(version),
        do: gettext("Open its versions"),
        else: gettext("Open the workflow")
      )

  defp share(%{"passing" => passing, "cases" => cases}), do: round(passing * 100 / cases)

  defp passed(%{"passing" => passing, "cases" => cases}),
    do: gettext("{$passing} of {$of}", passing: passing, of: cases)

  defp pill(version), do: Map.put(@pills[version.state], :label, state(version))

  defp state(%{state: :draft}), do: gettext("Draft")
  defp state(%{state: :examples}), do: gettext("On the examples")

  defp state(%{state: :shadow, shadow: shadow}),
    do: gettext("In shadow · {$asked} of {$wanted}", asked: shadow.asked, wanted: shadow.wanted)

  defp state(%{state: :stopped}), do: gettext("Not promoted")

  defp state(%{state: :share, share: %{share: share}, counts: %{its: its, live: live}}),
    do:
      gettext("On {$share}% of runs · {$count} of {$all} so far",
        share: share,
        count: its.ended,
        all: its.ended + live.ended
      )

  defp state(%{state: :taken_back}), do: gettext("Taken back")
  defp state(%{state: :live, runs: runs}), do: gettext("Live · {$runs}", runs: runs(runs))
  defp state(%{state: :replaced, runs: runs}), do: gettext("Replaced · {$runs}", runs: runs(runs))

  defp runs(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\n0 {{no run}}\none {{1 run}}\n* {{{$count} runs}}",
        count: count
      )

  defp says(version, site_id),
    do:
      [stands(version, site_id), adds(version.change)]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")

  defp stands(%{state: :live} = version, site_id),
    do:
      gettext("Live since {$when}, published by {$person}.",
        when: When.text(version.at, site_id),
        person: person(version.by)
      )

  defp stands(%{state: :replaced} = version, site_id),
    do:
      gettext("Replaced by v{$number} {$when}.",
        number: to_string(version.next),
        when: When.text(version.replaced_at, site_id)
      )

  defp stands(%{state: :share, counts: counts}, _site_id), do: Share.says(counts)

  defp stands(%{state: :taken_back, share: share} = version, site_id),
    do: Enum.join([share_says(version, site_id) | closed(share.why)], " ")

  defp stands(%{state: :examples}, _site_id), do: gettext("Its examples are asked now.")

  defp stands(%{shadow: %{asked: asked} = shadow}, _site_id) when asked > 0,
    do: Shadow.says(shadow)

  defp stands(%{state: :shadow, shadow: shadow}, _site_id), do: Shadow.says(shadow)
  defp stands(%{evals: nil}, _site_id), do: gettext("Written, and used by no run yet.")
  defp stands(%{why: [_one | _more] = why}, _site_id), do: Enum.join(why, " ")

  defp stands(_tried, _site_id),
    do: gettext("Its examples are fine with it. A person publishes it.")

  # A person's reason stands before another sentence, so it ends as one.
  defp closed(nil), do: []
  defp closed(why), do: [if(why =~ ~r/[[:punct:]]\s*$/u, do: why, else: why <> ".")]

  # A version that is or was live, then one that no publish made live yet.
  defp not_asked(state) when state in [:live, :replaced],
    do: gettext("No example was asked before it was published.")

  defp not_asked(_not_published), do: gettext("No example was asked yet.")

  defp adds(nil), do: nil

  defp adds(%{lines: lines, others: others}) do
    case {List.keyfind(lines, :ins, 0), List.keyfind(lines, :del, 0), others} do
      {{:ins, line}, _lost, _others} -> gettext("Adds: {$line}", line: cut(line))
      {nil, {:del, line}, _others} -> gettext("Takes out: {$line}", line: cut(line))
      {nil, nil, []} -> nil
      {nil, nil, others} -> gettext("Changed: {$settings}.", settings: Enum.join(others, ", "))
    end
  end

  defp cut(line) do
    case String.slice(line, 0, 120) do
      ^line -> line
      cut -> String.trim_trailing(cut) <> "…"
    end
  end

  defp person(nil), do: gettext("someone")
  defp person(name), do: name
end
