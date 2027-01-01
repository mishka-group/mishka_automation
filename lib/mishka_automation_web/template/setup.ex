# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Template.Setup do
  @moduledoc """
  The setup panel of the Templates page (#34): "Set up · step {n} of 4", the four marks (Pick,
  Connect, Fill in, Try it) and the body of the step, for the template chosen. One
  LiveComponent: the answers, the connections made, the sandbox try and the workflow made stay
  in it while the person moves between steps, and choosing another card starts it over (a try
  that was not kept is dropped, `MishkaAutomation.Template.Page.Try.drop/2`). A try ends with the page
  too (`Try.watch/2`), so the link to its run opens in a new tab.

  The page gives it `entry` (`MishkaAutomation.Template.Page.Entry`), `step` (from the address),
  `context` (`%{actor:, site_id:}`) and `setup_parts` (the `automation.templates` `:setup_step`
  parts), and hands it what its forms and the try's run say as
  `send_update(Setup, id: "template-setup", heard: message)`:

    * `{:template_answers, form_id, answers}` while the questions are typed;
    * `{:form_saved, :create, %MishkaAutomation.Template.Page.AnswersForm{}}`: the answers are good;
    * `{:form_saved, :create, %MishkaAutomation.Connection{}}`: a connection was made, after its
      check passed: "Connect" saves with `check: true`, so a refused or failed check keeps the form
      open with "The check failed: " and what the service said under the secret, and saves
      nothing (`MishkaAutomation.Resources.Changes.TestConnection`);
    * a broadcast of the try's run or its step runs (`MishkaAutomation.Topics.run/1`);
    * a broadcast of the site's connections (`MishkaAutomation.Topics.connections/1`): the needs
      are read again, so a connection made or deleted elsewhere shows at once.

  It asks the page to put a step in the address with `{:templates_step, key, step}`, to open or
  close its windows with `{:templates_window, :open | :close, id}` and to follow a run with
  `{:templates_follow, run_id}`.

  The Pick step says what the template does with the answers so far
  (`MishkaAutomation.Template.describe/2`), what the person may not do that a step of it does
  (`Parts.lacking/1`, #318), and shows what its workflow begins with (`Parts.begins/1`):
  the template's usual cost (`Parts.cost_of/2`: what its last runs on the site cost, else what its
  developer declared, `usual_cost`, else that its steps call no model), and the level it starts at. It also reads, once,
  the projects the person may add a workflow to
  (`MishkaAutomation.Resources.Changes.FromTemplate.projects/3`): with none, it says to make one
  there and goes no further, as the workflow could not be made at the end.

  The Fill in step holds the workflow's name and project beside the template's questions
  (`MishkaAutomation.Template.Page.AnswersForm`), and another job for an AI step whose job has no
  model on the site (`MishkaAutomation.Template.Need.keys/1`). An answer, name or project changed after a try
  drops that try (`MishkaAutomation.Template.Page.Try.drop/2`): "Create the workflow" only ever
  keeps a workflow made from the answers shown.

  A master on All sites picks the site last in the Pick step (`MishkaAutomation.Template.Page.SiteForm`), as the
  Connect step after it lists that site's connections; the page hears the pick and gives the panel
  the `context` of that site. Until a site is picked the panel stays on Pick, and the later steps
  say "On {site}". When the site changes, the panel reads the needs again and drops a try made on
  the site before. The try is made through `:master_create_from_template` on that site
  (`MishkaAutomation.Template.Page.Try`). A site admin, or a master with one site picked in the
  top bar, has no Site field and works on that site through the site's own actions.

  What was typed in the questions, here or in the Use window, opens with the panel after a reload
  (`MishkaAutomation.Template.Page.Kept`), until the workflow is made or another card is chosen.
  While the panel holds anything typed it says so to the page as a form does
  (`{:form_dirty, "template-setup", true}`), so a link off the page asks first
  (`MishkaCmsCoreWeb.Live.Admin.Leave`); `heard: :start_over` puts the template's own answers back.

  The order rule: a mark before or at the current step goes back to it, the next one is the main
  button (the questions are checked), one further on says `Finish "{step}" first.`
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Connection, Template}
  alias MishkaAutomation.Engine.Sandbox.Ready
  alias MishkaAutomation.Project.Own
  alias MishkaAutomation.Resources.Changes.FromTemplate
  alias MishkaAutomation.Template.Need
  alias MishkaAutomation.Template.Page.{AnswersForm, Kept, SiteForm, Try}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Template.Parts
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.{PageParts, Windows}
  alias MishkaGervaz.Toast

  @connect "template-connect-window"
  @panel "template-setup"
  @settings ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  @doc "The id of the \"Connect {name}\" window."
  @spec connect_window() :: String.t()
  def connect_window, do: @connect

  @doc "The id of the panel, and the name it says under whether it holds anything typed."
  @spec panel() :: String.t()
  def panel, do: @panel

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       entry: nil,
       typed?: false,
       first_project: nil,
       step: 1,
       done: [],
       answers: %{},
       first: %{},
       level: 1,
       why: nil,
       meta: %{},
       projects: [],
       round: 0,
       connecting: nil,
       needs: [],
       lacking: [],
       workflow: nil,
       run: nil,
       try_steps: [],
       created: false,
       try_error: nil
     )}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, socket |> heard(message) |> tell_typed()}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :setup_parts, :usual]))
      |> placed(assigns.context)
      |> chosen(assigns.entry)
      |> stepped(assigns.step)
      |> tell_typed()

    {:ok, new_socket}
  end

  defp tell_typed(%{assigns: %{typed?: was} = assigns} = socket) do
    case typed?(assigns) do
      ^was ->
        socket

      now ->
        send(self(), {:form_dirty, @panel, now})
        assign(socket, :typed?, now)
    end
  end

  defp typed?(%{created: true}), do: false

  defp typed?(%{entry: %{} = entry, answers: answers, meta: meta} = assigns),
    do:
      answers != assigns.first or meta[:name] != entry.name or
        meta[:instead] != Need.picked(assigns.needs, %{}) or
        meta[:project_id] != assigns.first_project

  defp typed?(_no_template), do: false

  # Another site drops the try made on the site before and reads the needs for the new one.
  defp placed(
         %{assigns: %{context: %{site_id: site_id}}} = socket,
         %{site_id: site_id} = context
       ),
       do: assign(socket, :context, context)

  defp placed(%{assigns: %{entry: %{} = entry}} = socket, context) do
    Try.drop(socket.assigns.workflow, opts(socket))

    new_socket =
      assign(socket,
        context: context,
        workflow: nil,
        run: nil,
        created: false,
        try_error: nil,
        try_steps: Try.steps(entry, nil, [])
      )

    new_socket
    |> assign(:meta, Map.put(socket.assigns.meta, :instead, %{}))
    |> follow_site()
    |> read_needs()
    |> assign(:lacking, Template.lacking(entry, context[:site_id], context.actor))
    |> projects()
  end

  defp placed(socket, context), do: assign(socket, :context, context)

  # Another card starts the panel over; the try that was not kept is dropped.
  defp chosen(%{assigns: %{entry: %{key: key}}} = socket, %{key: key}), do: socket

  defp chosen(socket, entry), do: started(socket, entry, typed(socket, entry))

  defp started(socket, entry, typed) do
    Try.drop(socket.assigns.workflow, opts(socket))
    actor = socket.assigns.context.actor
    first = Template.default_answers(entry, socket.assigns.context)

    socket
    |> assign(
      entry: entry,
      done: [],
      first: first,
      answers: Kept.answers(typed, entry, first),
      round: socket.assigns.round + 1,
      workflow: nil,
      run: nil,
      created: false,
      try_error: nil
    )
    |> put_level()
    |> assign(:lacking, Template.lacking(entry, site_id(socket), actor))
    |> assign(:try_steps, Try.steps(entry, nil, []))
    |> assign(:meta, %{
      name: typed.meta["name"] || entry.name,
      project_id: typed.meta["project_id"],
      instead: typed.meta["instead"]
    })
    |> read_needs()
    |> projects()
  end

  # What was typed in it before, as the Use window shows it; a card chosen in place of another
  # drops what was typed in that one.
  defp typed(%{assigns: %{entry: before, context: %{actor: %{id: id}}}}, entry) do
    if before, do: Kept.drop(id, before.key)
    Kept.get(id, entry.key)
  end

  # The projects the person may add the workflow to, read once per template and site; the one
  # picked so far stays when it is still one of them.
  defp projects(%{assigns: %{entry: %{} = entry, context: context, meta: meta}} = socket) do
    {projects, first} = FromTemplate.projects(context[:site_id], entry, context.actor)
    kept = Enum.find_value(projects, fn {_name, id} -> id == meta[:project_id] && id end)

    assign(socket,
      projects: projects,
      first_project: first,
      meta: Map.put(meta, :project_id, kept || first)
    )
  end

  defp projects(socket), do: socket

  # A step opened from the address counts the steps before it as done; with no site yet, the
  # panel goes back to Pick, where a master picks one.
  defp stepped(%{assigns: %{context: %{site_id: nil}}} = socket, step)
       when step in 2..4,
       do: go(socket, 1)

  defp stepped(socket, step) when step in 1..4 do
    done = Enum.uniq(socket.assigns.done ++ Enum.to_list(1..(step - 1)//1))
    assign(socket, step: step, done: done)
  end

  defp stepped(socket, _step), do: assign(socket, :step, 1)

  ## What the page hands on

  defp heard(%{assigns: %{entry: %{} = entry}} = socket, :start_over),
    do: started(socket, entry, Kept.nothing())

  defp heard(socket, {:template_answers, _form_id, answers}),
    do: answered(socket, Map.merge(socket.assigns.answers, answers))

  defp heard(socket, {:template_meta, _form_id, given}) do
    meta = %{
      name: Map.get(given, "name", socket.assigns.meta[:name]),
      project_id: blank_nil(Map.get(given, "project_id", socket.assigns.meta[:project_id])),
      instead: Map.get(given, "instead", socket.assigns.meta[:instead])
    }

    socket |> stale(meta != socket.assigns.meta) |> assign(:meta, meta)
  end

  defp heard(socket, {:form_saved, :create, %AnswersForm{} = form}) do
    meta = %{
      name: form.name,
      project_id: blank_nil(form.project_id),
      instead: form.instead || %{}
    }

    socket
    |> stale(meta != socket.assigns.meta)
    |> assign(:meta, meta)
    |> answered(AnswersForm.merged(form.answers, form.more))
    |> go(4)
  end

  defp heard(socket, {:form_saved, :create, %Connection{name: name}}) do
    send(self(), {:templates_window, :close, @connect})

    Toast.send_toast(
      :ok,
      gettext("{$name} is connected. The check passed.", name: to_string(name))
    )

    socket |> assign(:connecting, nil) |> follow_site() |> read_needs()
  end

  defp heard(socket, {:form_cancelled, Connection}) do
    send(self(), {:templates_window, :close, @connect})
    assign(socket, :connecting, nil)
  end

  # The questions on the screen keep what they show.
  defp heard(%{assigns: %{entry: %{}, step: 3}} = socket, %Phoenix.Socket.Broadcast{
         payload: %Ash.Notifier.Notification{resource: Connection}
       }),
       do: read_needs(socket)

  defp heard(%{assigns: %{entry: %{}}} = socket, %Phoenix.Socket.Broadcast{
         payload: %Ash.Notifier.Notification{resource: Connection}
       }),
       do: socket |> follow_site() |> read_needs()

  defp heard(socket, %Phoenix.Socket.Broadcast{
         payload: %Ash.Notifier.Notification{resource: Connection}
       }),
       do: socket

  defp heard(%{assigns: %{run: %{id: id}}} = socket, %Phoenix.Socket.Broadcast{}),
    do: read_try(socket, id)

  defp heard(socket, _message), do: socket

  # The answers change what the template needs when they name another connection: the needs are
  # read again then, once, and not on every keystroke.
  defp answered(socket, answers) do
    wanted = fn answers ->
      socket.assigns.entry |> Template.wanted(answers) |> Enum.map(& &1.name)
    end

    renewed = wanted.(answers) != wanted.(socket.assigns.answers)

    new_socket =
      socket
      |> stale(answers != socket.assigns.answers)
      |> assign(:answers, answers)
      |> put_level()

    case renewed do
      true -> read_needs(new_socket)
      false -> new_socket
    end
  end

  defp put_level(%{assigns: %{entry: entry, answers: answers}} = socket) do
    {level, why} = Template.start(entry, answers, site_id(socket))
    assign(socket, level: level, why: why)
  end

  # A try made from other answers, name or project is dropped, so the workflow kept at the end is
  # always made from what the form shows; one already created stays.
  defp stale(%{assigns: %{workflow: %{}, created: false}} = socket, true) do
    Try.drop(socket.assigns.workflow, opts(socket))

    assign(socket,
      workflow: nil,
      run: nil,
      try_error: nil,
      try_steps: Try.steps(socket.assigns.entry, nil, [])
    )
  end

  defp stale(socket, _changed), do: socket

  defp blank_nil(""), do: nil
  defp blank_nil(value), do: value

  # The connection nobody picked follows the site and its connections.
  defp follow_site(%{assigns: %{entry: entry, answers: answers, first: was}} = socket) do
    first = Template.default_answers(entry, socket.assigns.context)
    assign(socket, first: first, answers: Kept.moved(answers, was, first))
  end

  # What the template needs with its answers, and what is picked in place of what the site lacks.
  defp read_needs(%{assigns: %{entry: entry, meta: meta, context: context}} = socket) do
    needs = Template.needs(entry, site_id(socket), context.actor, socket.assigns.answers)
    assign(socket, needs: needs, meta: %{meta | instead: Need.picked(needs, meta.instead)})
  end

  defp read_try(socket, run_id) do
    opts = opts(socket)

    case MishkaAutomation.get_run(run_id, opts) do
      {:ok, run} ->
        assign(socket, run: run, try_steps: Try.steps(socket.assigns.entry, run, opts))

      {:error, _gone} ->
        socket
    end
  end

  ## What the person presses

  @impl true
  def handle_event("mark", %{"step" => step}, socket) do
    wanted = String.to_integer(step)
    %{step: now, created: created} = socket.assigns

    cond do
      created -> {:noreply, socket}
      wanted <= now -> {:noreply, go(socket, wanted)}
      wanted == now + 1 and now < 3 -> {:noreply, next(socket)}
      wanted == now + 1 -> {:noreply, submit_hint(socket)}
      true -> {:noreply, finish_first(socket)}
    end
  end

  def handle_event("next", _params, socket), do: {:noreply, next(socket)}

  def handle_event("back", _params, socket),
    do: {:noreply, go(socket, max(socket.assigns.step - 1, 1))}

  def handle_event("connect", %{"name" => name}, socket) do
    send(self(), {:templates_window, :open, @connect})
    {:noreply, assign(socket, connecting: name, round: socket.assigns.round + 1)}
  end

  def handle_event("try", _params, socket), do: {:noreply, start_try(socket)}

  def handle_event("try_not_well", _params, socket), do: {:noreply, try_not_well(socket)}

  def handle_event("create", _params, socket), do: {:noreply, create(socket)}

  defp next(%{assigns: %{context: %{site_id: nil}}} = socket) do
    Toast.send_toast(:info, gettext("Pick the site to set it up on first."))
    socket
  end

  defp next(%{assigns: %{projects: [], context: context}} = socket) do
    Toast.send_toast(:info, Own.missing(context.actor, context.site_id))
    socket
  end

  defp next(%{assigns: %{step: 1, entry: %{needs: []}}} = socket),
    do: socket |> assign(:done, Enum.uniq([1, 2 | socket.assigns.done])) |> go(3)

  defp next(%{assigns: %{step: step}} = socket) when step in [1, 2], do: go(socket, step + 1)

  defp next(%{assigns: %{step: 3, entry: %{questions: nil}}} = socket), do: go(socket, 4)
  defp next(socket), do: socket

  # The questions are checked by their form: the mark asks for its submit button.
  defp submit_hint(socket) do
    Toast.send_toast(:info, gettext("Press \"Next: try it once\" to check the answers."))
    socket
  end

  defp finish_first(socket) do
    name = Enum.at(Parts.mark_names(), socket.assigns.step - 1)
    Toast.send_toast(:info, gettext("Finish \"{$step}\" first.", step: name))
    socket
  end

  defp go(socket, step) do
    done = Enum.uniq(socket.assigns.done ++ Enum.to_list(1..(step - 1)//1))

    send(self(), {:templates_step, socket.assigns.entry.key, step})
    assign(socket, step: step, done: done)
  end

  defp start_try(%{assigns: %{entry: entry, answers: answers, workflow: workflow}} = socket) do
    entry
    |> Try.start(answers, workflow, [meta: socket.assigns.meta] ++ opts(socket))
    |> tried(socket)
  end

  defp try_not_well(%{assigns: %{entry: entry, workflow: workflow}} = socket)
       when workflow != nil do
    entry
    |> Try.again(workflow, %{stand_ins: Try.not_well(workflow)}, opts(socket))
    |> tried(socket)
  end

  defp try_not_well(socket), do: socket

  defp tried({:ok, workflow, run}, socket) do
    send(self(), {:templates_follow, run.id})

    socket
    |> assign(workflow: workflow, run: run, try_error: nil)
    |> read_try(run.id)
  end

  defp tried({:error, workflow, error}, socket),
    do: assign(socket, workflow: workflow, try_error: sentence(error, MishkaAutomation.Run))

  defp create(%{assigns: %{workflow: workflow, entry: entry}} = socket) when workflow != nil do
    case Try.create(workflow, opts(socket)) do
      {:ok, kept} ->
        Kept.drop(socket.assigns.context.actor.id, entry.key)

        message =
          gettext("\"{$name}\" was created as a draft from the template.", name: kept.name)

        socket
        |> assign(workflow: kept, created: true)
        |> put_flash(:info, message)
        |> Routes.open_editor(kept.id)

      {:error, error} ->
        assign(socket, :try_error, sentence(error, MishkaAutomation.Workflow))
    end
  end

  defp create(socket), do: socket

  # The sentences of a refused action; gervaz's sentence for an error that carries none.
  defp sentence(%{errors: [_ | _] = errors} = error, resource) do
    case errors |> Enum.map(&Map.get(&1, :message)) |> Enum.filter(&is_binary/1) do
      [] -> MishkaGervaz.Errors.extract_error_message(error, resource)
      messages -> messages |> Enum.uniq() |> Enum.join(" ")
    end
  end

  defp sentence(error, resource), do: MishkaGervaz.Errors.extract_error_message(error, resource)

  defp site_id(socket), do: socket.assigns.context[:site_id]

  defp opts(%{assigns: %{context: %{actor: actor, site_id: site_id}}}) when is_binary(site_id),
    do: [actor: actor, tenant: site_id]

  defp opts(_socket), do: []

  defp may_connect?(%{context: %{actor: actor}}),
    do: AccessPermissions.match?(actor, %{}, permissions: @settings)

  ## Drawing

  @doc "The id of the panel's head, which takes the focus when a person comes to the panel."
  @spec title_id() :: String.t()
  def title_id, do: "template-setup-title"

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        outcome: outcome(assigns),
        for_real: for_real(assigns),
        unwell: Enum.find(assigns.try_steps, &(&1.status == :not_well)),
        missing: length(Need.open(assigns.needs, assigns.meta[:instead])),
        asks: assigns.entry.questions != nil or Need.keys(assigns.needs) != [],
        master: is_nil(assigns.context.actor.site_id),
        parts:
          Enum.filter(assigns.setup_parts || [], &((&1.area || "pick") == area(assigns.step)))
      )

    ~H"""
    <div class="contents">
      <section
        class="sticky top-4 rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
        data-testid="template-setup"
        data-step={@step}
      >
        <div class="text-[10.5px] font-bold uppercase tracking-[0.1em] text-[#5c5a54]">
          {gettext("Set up · step {$n} of 4", n: @step)}
        </div>
        <h2
          id={title_id()}
          tabindex="-1"
          class={[
            "m-0 mt-1.5 scroll-mt-16 text-lg font-semibold tracking-[-0.01em] text-[#17161a] outline-none",
            Components.space_font()
          ]}
        >
          {@entry.name}
        </h2>
        <Parts.site_line :if={@step > 1} context={@context} class="mt-1" />

        <Parts.marks step={@step} done={@done} created={@created} target={@myself} />

        <div :if={@step == 1} class="mk-in" data-testid="template-step-pick">
          <p
            class="mt-4 mb-0 text-[12.5px] font-medium leading-[1.6] text-[#3a382f]"
            data-testid="template-describe"
          >
            {Template.describe(@entry, @answers)}
          </p>
          <div class="mt-3.5 text-[10.5px] font-bold text-[#6f6d68]">{gettext("Its steps")}</div>
          <div class="mt-2 flex flex-col gap-1.5" data-testid="template-steps">
            <Parts.step_row :for={{step, n} <- Enum.with_index(@entry.steps, 1)} step={step} n={n} />
          </div>
          <Parts.lacking sentences={@lacking} class="mt-3.5" />
          <Parts.begins level={@level} why={@why} cost={Parts.cost_of(@entry, @usual)} class="mt-3.5" />
          <div
            :if={@projects == [] and @context.site_id != nil}
            class="mt-3.5 rounded-[10px] border border-[#f3e3b8] bg-[#fdf8ea] px-[11px] py-2 text-[11.5px] font-semibold leading-normal text-[#6b4a00]"
            data-testid="template-no-project"
          >
            <%= if Own.may_make?(@context.actor, @context.site_id) do %>
              {gettext("A workflow belongs to a project, and you have none here yet.")}
              <.link navigate={Routes.projects_path()} class="font-extrabold text-[#4f4bcc]">
                {gettext("Make a project first")}
              </.link>
            <% else %>
              {Own.no_role()}
            <% end %>
          </div>
          <div :if={@master} class="mt-3.5" data-testid="template-site-picker">
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="template-site-form"
              resource={SiteForm}
              current_user={@context.actor}
              submit={:external}
              defaults={%{site_id: @context.site_id}}
            />
          </div>
        </div>

        <div :if={@step == 2} class="mk-in" data-testid="template-step-connect">
          <div class="mt-[18px] text-[10.5px] font-bold text-[#6f6d68]">
            {gettext("It needs these connections")}
          </div>
          <div class="mt-2 flex flex-col gap-2">
            <Parts.need_row
              :for={need <- @needs}
              need={need}
              picked={@meta[:instead]}
              may_connect={may_connect?(assigns) and @context.site_id != nil}
              target={@myself}
            />
            <Components.soft :if={@needs == []} class="px-3 py-2.5 text-xs font-medium text-[#3a382f]">
              {gettext("It needs nothing. Go on to the questions.")}
            </Components.soft>
          </div>
          <div
            :if={@missing > 0}
            class="mt-2.5 rounded-[10px] border border-[#f3e3b8] bg-[#fdf8ea] px-[11px] py-2 text-[11.5px] font-semibold leading-normal text-[#6b4a00]"
            data-testid="template-needs-warning"
          >
            {gettext(
              ".input {$count :number}\n.match $count\none {{One connection is missing. Connect it now, or go on: the workflow is created as a draft and asks again before its first run.}}\n* {{{$count} connections are missing. Connect them now, or go on: the workflow is created as a draft and asks again before its first run.}}",
              count: @missing
            )}
          </div>
        </div>

        <div :if={@step == 3} class="mk-in" data-testid="template-step-fill">
          <div
            :if={!@asks}
            class="mt-4 text-[10.5px] font-bold text-[#6f6d68]"
          >
            {gettext("A few questions")}
          </div>
          <div :if={@asks} class="mt-4" data-testid="template-questions">
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={answers_form_id(assigns)}
              resource={AnswersForm}
              current_user={@context.actor}
              submit={:external}
              notify_failed
              defaults={
                %{
                  template: @entry.key,
                  site_id: @context[:site_id],
                  actor: @context.actor,
                  answers: @answers,
                  more: @answers,
                  name: @meta[:name],
                  project_id: @meta[:project_id],
                  instead: @meta[:instead],
                  instead_keys: Need.keys(@needs),
                  projects: @projects
                }
              }
            />
          </div>
          <Components.soft
            :if={!@asks}
            class="mt-2 px-3 py-2.5 text-xs font-medium text-[#3a382f]"
            testid="template-no-questions"
          >
            {gettext("This template has no question. It is plain automation with fixed steps.")}
          </Components.soft>
          <Components.soft class="mt-2.5 px-3 py-2.5 text-xs font-medium text-[#3a382f]">
            {starts(@level)}
          </Components.soft>
        </div>

        <div :if={@step == 4} class="mk-in" data-testid="template-step-try">
          <p class="mt-4 mb-0 text-[12.5px] font-medium leading-[1.6] text-[#3a382f]">
            {try_text(@outcome, @for_real)}
          </p>
          <div class="mt-3 flex flex-col gap-1.5" data-testid="template-try-steps">
            <Parts.try_row :for={step <- @try_steps} step={step} target={@myself} />
          </div>
          <Parts.next_start :if={@workflow} next={Try.next_start(@workflow)} />
          <.link
            :if={@run}
            href={Routes.run_path(@run.id)}
            target="_blank"
            rel="noopener"
            class="mt-2 inline-block text-[11.5px] font-extrabold text-[#4f4bcc] no-underline"
            data-testid="template-try-run"
          >
            {gettext("Open the whole run in a new tab")}
          </.link>
          <div
            :if={@outcome in [:ok, :warned, :failed] and not @created and not_well?(@run)}
            class="mk-in mt-2.5 rounded-xl border border-[#f2dfb8] bg-[#fdf7ea] px-3 py-2.5 text-[12.5px] font-semibold leading-normal text-[#8a5a12]"
            data-testid="template-try-not-well-done"
          >
            {gettext(
              "This try took the not-well path: the step marked \"stand-in\" answered as if it went wrong, and the rest ran as it would."
            )}
          </div>
          <button
            :if={
              @outcome in [:ok, :warned, :failed] and not @created and not not_well?(@run) and
                Try.not_well(@workflow) != %{}
            }
            type="button"
            phx-click="try_not_well"
            phx-target={@myself}
            data-testid="template-try-not-well"
            class="mt-2.5 inline-flex h-9 items-center gap-2 rounded-[10px] border border-[#ecebe6] bg-white px-3 text-[12px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
          >
            {gettext("Try the not-well path")}
          </button>
          <div
            :if={
              @outcome in [:ok, :warned] and not @created and not not_well?(@run) and
                @unwell == nil
            }
            class="mk-in mt-2.5 rounded-xl border border-[#cfe9dc] bg-[#f3f8f4] px-3 py-2.5 text-[12.5px] font-semibold leading-normal text-[#177a53]"
            data-testid="template-try-worked"
          >
            {worked_text(@for_real)}
          </div>
          <div
            :if={
              @outcome in [:ok, :warned] and not @created and not not_well?(@run) and
                @unwell != nil
            }
            class="mk-in mt-2.5 rounded-xl border border-[#f2dfb8] bg-[#fdf7ea] px-3 py-2.5 text-[12.5px] font-semibold leading-normal text-[#8a5a12]"
            data-testid="template-try-unwell"
          >
            {gettext(
              "The run came to its end, but \"{$step}\" did not go well: it answered \"{$outcome}\". Look at its row above before you create the workflow.",
              step: @unwell.name,
              outcome: @unwell.outcome
            )}
          </div>
          <div
            :if={@outcome == :failed and not @created and not not_well?(@run)}
            class="mk-in mt-2.5 rounded-xl border border-[#f0c9d2] bg-[#fbeef1] px-3 py-2.5 text-[12.5px] font-semibold leading-normal text-[#a23a52]"
            data-testid="template-try-failed"
          >
            {gettext(
              "It failed its first try. You can still create the draft and fix it in the builder."
            )}
          </div>
          <p
            :if={@try_error}
            class="mt-2.5 mb-0 text-[11.5px] font-bold text-[#a23a52]"
            role="alert"
            data-testid="template-try-refused"
          >
            {@try_error}
          </p>
          <div
            :if={@created}
            class="mk-in mt-2.5 rounded-xl border border-[#dcdaf7] bg-[#faf9ff] px-3 py-2.5 text-[12.5px] font-semibold leading-normal text-[#3b37a8]"
            data-testid="template-created"
          >
            {gettext(
              "The workflow was created as a draft at level {$level}. Publish it from its page when you are ready.",
              level: @workflow.level
            )}
          </div>
        </div>

        <PageParts.part
          :for={part <- @parts}
          part={part}
          id={"template-setup-part-" <> part.key}
          record={@entry}
          context={@context}
        />

        <div class="mt-4 flex gap-2.5">
          <Components.action_button
            :if={@step > 1 and not @created}
            phx-click="back"
            phx-target={@myself}
            class="h-10 flex-1"
            data-testid="template-back"
          >
            {gettext("Back")}
          </Components.action_button>
          <.main
            step={@step}
            entry={@entry}
            asks={@asks}
            outcome={@outcome}
            created={@created}
            workflow={@workflow}
            form={answers_form_id(assigns)}
            target={@myself}
          />
        </div>
      </section>

      <.connect_window
        :if={@connecting}
        name={@connecting}
        kind={need_kind(@needs, @connecting)}
        round={@round}
        actor={@context.actor}
      />
    </div>
    """
  end

  # A try that could not start leaves its draft: it failed, and may still be created.
  defp outcome(%{run: nil, workflow: %{}, try_error: error}) when is_binary(error), do: :failed
  defp outcome(%{run: run}), do: Try.outcome(run)

  defp area(1), do: "pick"
  defp area(2), do: "connect"
  defp area(3), do: "fill"
  defp area(4), do: "try"

  defp not_well?(%{stand_ins: stand_ins}) when map_size(stand_ins) > 0, do: true
  defp not_well?(_run), do: false

  # The steps the try runs for real, from its draft, else from the one the answers so far make.
  defp for_real(%{step: 4, workflow: %{draft: draft}}), do: Ready.for_real(draft)

  defp for_real(%{step: 4, entry: entry, answers: answers}) do
    case Template.answers(entry, answers) do
      {:ok, built} -> entry |> Template.draft(built) |> Ready.for_real()
      {:error, _errors} -> Ready.for_real(%{})
    end
  end

  defp for_real(_assigns), do: Ready.for_real(%{})

  defp worked_text(%{model: [], outside: []}),
    do: gettext("It worked. Nothing left the site: the outside actions were only written down.")

  defp worked_text(for_real),
    do:
      gettext("It worked.") <> " " <> MishkaAutomationWeb.Builder.Parts.sandbox_promise(for_real)

  defp starts(1),
    do:
      gettext(
        "It starts at level 1: every step asks you. It earns more freedom from its own record."
      )

  defp starts(_level),
    do:
      gettext(
        "Starts at level 2: its own approval step asks you before anything is saved or sent. At level 1 every step asks: you can lower it on its page."
      )

  defp try_text(:none, for_real),
    do:
      gettext("Try it once before you create it. It uses a sample input.") <>
        " " <> MishkaAutomationWeb.Builder.Parts.sandbox_promise(for_real)

  defp try_text(:running, _for_real),
    do: gettext("Running once in the sandbox with a sample input…")

  defp try_text(_ended, _for_real),
    do: gettext("The sandbox run is done. Look at what each step did, then create the workflow.")

  defp answers_form_id(assigns),
    do: "template-answers-#{:erlang.phash2(assigns.entry.key)}-#{assigns.round}"

  attr(:step, :integer, required: true)
  attr(:entry, :map, required: true)
  attr(:asks, :boolean, required: true)
  attr(:outcome, :atom, required: true)
  attr(:created, :boolean, required: true)
  attr(:workflow, :any, required: true)
  attr(:form, :string, required: true)
  attr(:target, :any, required: true)

  defp main(%{created: true} = assigns) do
    ~H"""
    <Components.action_button
      variant={:primary}
      navigate={Routes.workflow_path(@workflow.id)}
      class="flex-[2_1_0]"
      data-testid="template-open"
    >
      {gettext("Open the workflow")}
    </Components.action_button>
    """
  end

  defp main(%{step: 3, asks: true} = assigns) do
    ~H"""
    <Components.action_button
      variant={:primary}
      type="submit"
      form={@form <> "-form"}
      class="flex-[2_1_0]"
      data-testid="template-next"
    >
      {gettext("Next: try it once")}
    </Components.action_button>
    """
  end

  defp main(%{step: 4} = assigns) do
    ~H"""
    <Components.action_button
      variant={:primary}
      phx-click={(@outcome in [:none, :running] && "try") || "create"}
      phx-target={@target}
      disabled={@outcome == :running}
      class="flex-[2_1_0]"
      data-testid="template-next"
    >
      {main_word(@outcome)}
    </Components.action_button>
    """
  end

  defp main(assigns) do
    ~H"""
    <Components.action_button
      variant={:primary}
      phx-click="next"
      phx-target={@target}
      class="flex-[2_1_0]"
      data-testid="template-next"
    >
      {next_word(@step, @entry)}
    </Components.action_button>
    """
  end

  defp main_word(:none), do: gettext("Run it once in the sandbox")
  defp main_word(:running), do: gettext("Running…")
  defp main_word(_ended), do: gettext("Create the workflow")

  defp next_word(1, %{needs: []}), do: gettext("Next: fill in")
  defp next_word(1, _entry), do: gettext("Next: connect")
  defp next_word(2, _entry), do: gettext("Next: fill in")
  defp next_word(_three, _entry), do: gettext("Next: try it once")

  # The kind a need signs in with, so "Connect" opens the form for it.
  defp need_kind(needs, name) do
    Enum.find_value(needs, "bearer", fn need ->
      need[:name] == name && need[:connection_kind]
    end)
  end

  attr(:name, :string, required: true)
  attr(:kind, :string, required: true)
  attr(:round, :integer, required: true)
  attr(:actor, :map, required: true)

  defp connect_window(assigns) do
    assigns = assign(assigns, id: @connect, form_id: "template-connect-form-#{assigns.round}")

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="plug"
      title={gettext("Connect {$name}", name: @name)}
      sub={gettext("The secret is sealed when you save it and is never shown again.")}
      request_close={Windows.ask_close(@id)}
      class="sm:w-[min(560px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={Connection}
        current_user={@actor}
        submit={:external}
        defaults={%{name: @name, kind: @kind, check: true}}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button
          phx-click={Windows.ask_close(@id)}
          data-testid="template-connect-cancel"
        >
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          phx-disable-with={gettext("Checking…")}
          data-testid="template-connect-save"
        >
          {gettext("Connect")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
