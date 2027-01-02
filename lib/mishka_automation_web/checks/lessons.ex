# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Lessons do
  @moduledoc """
  "Lessons" on Checks and learning (#338, design board Checks): what people refused, as lessons. The
  night proposes them (`MishkaAutomation.Learning.Proposals`), a person approves one and picks how far
  it reaches, and one that stopped helping is retired and can come back.

  The section of the tab Lessons (`MishkaAutomationWeb.Checks.Section`), of one site or of every site. Its
  address parameters are `lessons`: `proposed` (the first), `active` or `retired`; `q`, the words of its search box; `workflow`, `step`
  (`MishkaAutomation.Learning.LessonPick.step/2`), `check` and `kind` (what the lessons rest on) and `worse`, what the list is kept to, each a chip whose × takes it
  away (`MishkaAutomationWeb.Checks.Find`). `lesson` (its id) is the one whose drawer is
  open: a press puts it there, and the address opens it again on whichever tab it stands. The rows are a gervaz table
  (`MishkaAutomation.LessonRow`), one a tab; the counts are read off the first paint and again when a
  note or a share request of the site moves, and the table with them.

  What waits is shown to who may share notes, since they decide; anyone else who reads Knowledge has
  the other two tabs. A master who shows every site has every site's here, each with its site, and what is pressed
  on one is done on its own site; one that is opened by its address opens for them whatever site is picked. Every answer is the person's own (`MishkaAutomation.Learning.Lessons`), so it
  shows on Knowledge and in Decisions as well, and each has its Undo.

  An open drawer follows its lesson: when somebody else answers it, the drawer shows it as it stands
  then (`stands`, one of the tabs), and closes when it is on none.

  An active lesson becomes part of the prompt of the step it came from ("Make it part of the prompt",
  `MishkaAutomation.Learning.Rewrite`): a window holds the step's instructions with the lesson in them, and
  saving them changes the draft of its workflow alone. Prompt versions shows it from there.

  ## Test ids

  `checks-lessons`, `checks-lessons-tabs`, `checks-lessons-role`, `checks-lessons-knowledge`,
  `checks-find-lessons`, `checks-lessons-<workflow|step|worse>` (the chips), `checks-lessons-pick-worse`,
  `checks-lessons-note`, `checks-lessons-runs`,
  `checks-lessons-many`, `checks-lessons-drawer`, `checks-lessons-site`, `checks-lessons-from`, `checks-lessons-effect`,
  `checks-lessons-retire`, `checks-lessons-undo`, `checks-lessons-tried`, `checks-lessons-untried`,
  `checks-lessons-examples`, `checks-lessons-prompt`,
  `checks-lessons-prompt-says`, `checks-lessons-prompt-adds`, `checks-lessons-prompt-save`; the rows' in `MishkaAutomationWeb.Templates.LessonRows`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias Ash.Error.Query.NotFound
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Knowledge.Capture

  alias MishkaAutomation.Learning.{
    Effect,
    LessonPick,
    LessonReach,
    Lessons,
    PromptForm,
    Prompts,
    Rewrite,
    Trial,
    Wording
  }

  alias MishkaAutomation.{KnowledgeNote, LessonEvidence, LessonRow, Scope, Topics, Workflow}
  alias MishkaAutomation.Spend.AnsweredBy, as: Facts
  alias MishkaAutomationWeb.AnsweredBy
  alias MishkaAutomationWeb.Checks.{Find, FormWindow, LessonBasis, Path, Section, WriterLine}
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaAutomationWeb.Knowledge.Words, as: Knowledge
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaAutomationWeb.Templates.LessonRows
  alias MishkaAutomationWeb.Trust.When
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @drawer "checks-lesson-drawer"
  @window "checks-lesson-prompt"
  @chips ~w(workflow step check kind worse)

  @doc "What it follows beside the page's own: the trials of what was proposed."
  @spec topics(String.t()) :: [String.t()]
  defdelegate topics(site_id), to: Topics, as: :eval_runs

  @doc "Whether the Undo of a message is its own."
  @spec undoes?(term()) :: boolean()
  def undoes?(undo), do: match?({:checks_lesson, _step, _id, _site}, undo)

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       counts: nil,
       lesson: nil,
       shown: nil,
       address: nil,
       stands: nil,
       judged: [],
       tried: nil,
       examples?: nil,
       basis: nil,
       basis_most: LessonBasis.step(),
       rewrite: :none,
       prompt: nil,
       wording: nil,
       round: 0,
       started?: false,
       refresh_due: nil,
       approved_at: nil,
       workflow: nil,
       step: nil,
       check: nil,
       kind: nil,
       worse: false,
       named: %{},
       pick: nil,
       choices: nil
     )}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: %{params: params} = context} = assigns, socket) do
    before = kept(socket)

    new_socket =
      socket
      |> assign(assigns)
      |> assign(:reads?, Lessons.may_read?(context.actor))
      |> assign(:tab, tab(params["lessons"], Lessons.tabs(context.actor)))
      |> Find.follow(params["q"])
      |> assign(
        workflow: Helpers.uuid(params["workflow"]),
        step: step(params["step"]),
        check: check(params["check"]),
        kind: kind_of(params["kind"]),
        worse: params["worse"] == "1"
      )
      |> kept_anew(before)
      |> first()
      |> opened(Helpers.uuid(params["lesson"]))

    {:ok, new_socket}
  end

  defp tab(given, [first | _others] = tabs),
    do: Enum.find(tabs, first, &(Atom.to_string(&1) == given))

  defp step(given) when is_binary(given) do
    with {workflow_id, step_id} <- given |> String.slice(0, 200) |> LessonPick.parts(),
         id when is_binary(id) <- Helpers.uuid(workflow_id),
         do: LessonPick.step(id, step_id)
  end

  defp step(_none), do: nil

  defp check(given) when is_binary(given) and given != "", do: String.slice(given, 0, 120)
  defp check(_none), do: nil

  defp kind_of(given), do: Enum.find(LessonEvidence.kinds(), &(Atom.to_string(&1) == given))

  # What the list is kept to; what a smaller part was approved of since is asked of the active ones alone.
  defp kept(%{assigns: assigns}),
    do: %{
      q: assigns[:q],
      workflow: assigns.workflow,
      step: assigns.step,
      check: assigns.check,
      kind: assigns.kind,
      worse: assigns.worse and assigns[:tab] == :active
    }

  # Another list than `before`: the views are counted again, and the chips named.
  defp kept_anew(%{assigns: %{started?: started?}} = socket, before) do
    case kept(socket) do
      ^before ->
        socket

      kept ->
        new_socket = names(socket, Map.take(kept, [:workflow, :step, :check]))
        if started?, do: Refresh.refresh(new_socket, &read/1, now: true), else: new_socket
    end
  end

  # The names of the chips, as the person may read them.
  defp names(%{assigns: %{named: %{of: of}}} = socket, of), do: socket

  defp names(socket, %{workflow: nil, step: nil, check: nil} = of),
    do: assign(socket, :named, %{of: of})

  defp names(%{assigns: %{context: %{actor: actor}}} = socket, of) do
    socket
    |> assign(:named, %{of: of})
    |> MishkaGervaz.Messages.start_async(:names, fn -> named(of, actor) end)
  end

  defp named(of, actor),
    do:
      of
      |> workflow_named(actor)
      |> Map.put(:check, of.check && LessonPick.check_name(of.check, actor))

  defp workflow_named(%{workflow: nil, step: nil} = of, _actor),
    do: %{of: of, workflow: nil, step: nil}

  defp workflow_named(%{workflow: workflow_id, step: step} = of, %{site_id: site_id} = actor) do
    every = if site_id, do: :read, else: :read_any
    {step_of, step_id} = (step && LessonPick.parts(step)) || {nil, nil}
    ids = [workflow_id, step_of] |> Enum.filter(& &1) |> Enum.uniq()

    workflows =
      Workflow
      |> Ash.Query.for_read(every, %{}, actor: actor, tenant: site_id)
      |> Ash.Query.filter(id in ^ids)
      |> Ash.Query.select([:id, :name, :draft])
      |> Ash.read!()
      |> Map.new(&{&1.id, &1})

    %{
      of: of,
      workflow: workflows[workflow_id] && workflows[workflow_id].name,
      step: LessonPick.step_name(workflows[step_of], step_id)
    }
  end

  defp first(%{assigns: %{reads?: true}} = socket), do: Section.first(socket, &read/1)

  defp first(socket), do: socket

  # The address names another lesson than before: its drawer opens once it is read, and closes when
  # the address names none (the browser's Back).
  defp opened(%{assigns: %{address: id}} = socket, id), do: socket

  defp opened(%{assigns: %{started?: true, shown: shown}} = socket, id),
    do: socket |> assign(:address, id) |> follow(shown, id)

  defp opened(socket, _id), do: socket

  defp follow(socket, shown, shown), do: socket

  defp follow(socket, _shown, nil) do
    Section.window(:close, @drawer)
    assign(socket, :shown, nil)
  end

  defp follow(%{assigns: %{tab: tab}} = socket, _shown, id) do
    actor = actor(socket)
    MishkaGervaz.Messages.start_async(socket, :lesson, fn -> open(id, tab, actor) end)
  end

  defp read(%{assigns: %{context: %{actor: actor}, lesson: lesson, stands: stands}} = socket) do
    kept = kept(socket)
    most = socket.assigns.basis_most

    fn ->
      %{counts: Lessons.counts(actor, kept), open: lesson && open(lesson.id, stands, actor, most)}
    end
  end

  # The lesson `id` with what its drawer shows, from the tab it stands on, `first` looked at first: of any
  # site for a master, whatever site is picked, and read there as who they are on its own.
  defp open(id, first, actor, most \\ LessonBasis.step()) do
    [first | Lessons.tabs(actor)]
    |> Enum.uniq()
    |> Enum.find_value({:gone, id}, &on_tab(id, &1, actor, most))
  end

  defp on_tab(id, tab, actor, most) do
    case actor |> Scope.everywhere() |> Lessons.rows(tab, ids: [id]) do
      [%{site_id: site_id} = lesson] ->
        there = Scope.at(actor, site_id)

        %{
          lesson: lesson,
          stands: tab,
          judged: Lessons.judged(id, there),
          basis: LessonBasis.read(lesson, there, most),
          basis_most: most,
          tried: Trial.of([id], site_id)[id],
          examples?: lesson.workflow_id && Prompts.examples?(lesson.workflow_id, site_id),
          rewrite: if(tab == :active, do: Rewrite.offer(id, there), else: :none)
        }

      [] ->
        nil
    end
  end

  ## What it hears

  defp heard(%{assigns: %{started?: false}} = socket, _message), do: socket

  defp heard(socket, {:checks_find, text}), do: Find.typed(socket, text)

  # The drawer closed, so the address names no lesson any more.
  defp heard(%{assigns: %{shown: id}} = socket, {:closed, @drawer}) when is_binary(id) do
    Section.go_page(%{"lesson" => nil})
    assign(socket, :shown, nil)
  end

  # A person let the held page go and looks now.
  defp heard(socket, {:moved, :all}),
    do: socket |> rows_again() |> Refresh.refresh(&read/1, now: true)

  defp heard(socket, {:moved, topics}) do
    site_id = socket.assigns.context.site_id

    case Section.moved?(topics, &(Topics.lessons(&1) ++ topics(&1)), site_id) do
      true -> socket |> rows_again() |> Refresh.refresh(&read/1)
      false -> socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  defp heard(socket, {:toast_undo, {:checks_lesson, step, id, site}}),
    do: undo(socket, step, id, site)

  defp heard(socket, {:answer, "dismiss", %{"id" => id} = params}) do
    done = there(socket, params, &Lessons.dismiss(id, words(params), &1))

    decided(socket, done, fn request ->
      Toast.send_toast(:info, gettext("Dismissed: {$lesson}", lesson: Lessons.name(request)),
        undo: {:checks_lesson, :undo, request.id, request.site_id}
      )
    end)
  end

  defp heard(socket, {:answer, "retire", %{"id" => id} = params}) do
    done = there(socket, params, &Lessons.retire(id, words(params), &1))

    decided(socket, done, fn note ->
      Section.window(:close, @drawer)

      Toast.send_toast(:info, gettext("Retired: {$lesson}", lesson: Lessons.name(note)),
        undo: {:checks_lesson, :back, note.id, note.site_id}
      )
    end)
  end

  defp heard(socket, {:form_saved, :create, %PromptForm{} = saved}) do
    Section.window(:close, @window)
    Section.window(:close, @drawer)

    Toast.send_toast(
      :ok,
      in_draft(saved.kept, Prompts.examples?(saved.workflow_id, saved.kept.site_id)),
      navigate: Routes.prompt_versions_path(saved.workflow_id, saved.step_id),
      link_label: gettext("Prompt versions")
    )

    socket
  end

  defp heard(socket, _message), do: socket

  defp in_draft(%{name: name}, true),
    do:
      gettext("The draft of \"{$workflow}\" has it. Its examples say next whether it is better.",
        workflow: name
      )

  defp in_draft(%{name: name}, false),
    do:
      gettext(
        "The draft of \"{$workflow}\" has it. It has no examples to try it on, so read it before you publish it.",
        workflow: name
      )

  defp undo(socket, :undo, id, site) do
    decided(socket, there(socket, site, &Lessons.undo(id, &1)), fn request ->
      Section.window(:close, @drawer)
      Section.forget(&stale?(&1, request))

      Toast.send_toast(
        :ok,
        gettext("The answer was taken back. It waits again: {$lesson}",
          lesson: Lessons.name(request)
        )
      )
    end)
  end

  defp undo(socket, :back, id, site),
    do: decided(socket, there(socket, site, &Lessons.bring_back(id, &1)), &active_again(&1, []))

  defp undo(socket, :retire, {id, why}, site) do
    decided(socket, there(socket, site, &Lessons.retire(id, why, &1)), fn note ->
      Toast.send_toast(:ok, gettext("Retired again: {$lesson}", lesson: Lessons.name(note)))
    end)
  end

  # The lesson waits again, so an earlier message about it has nothing left to undo.
  defp stale?({:checks_lesson, :undo, id, _site}, request), do: id == request.id
  defp stale?({:checks_lesson, :retire, {id, _why}, _site}, request), do: id == request.note_id
  defp stale?(_undo, _request), do: false

  defp active_again(note, opts),
    do:
      Toast.send_toast(
        :ok,
        gettext("Active again, and the next run in its reach reads it: {$lesson}",
          lesson: Lessons.name(note)
        ),
        opts
      )

  defp words(params) do
    case String.trim(params["reason"] || "") do
      "" -> nil
      why -> why
    end
  end

  defp actor(%{assigns: %{context: %{actor: actor}}}), do: actor

  # Does `act` as who the person is on the lesson's own site, which its row names. One of a site they have no say
  # on is as gone as one that is not there, and an event that names no site is of the page's own.
  defp there(%{assigns: %{context: context}} = socket, %{} = params, act),
    do: there(socket, params["site"] || context.site_id, act)

  defp there(socket, site, act) do
    case socket |> actor() |> Scope.at(Helpers.uuid(site)) do
      nil -> {:error, Ash.Error.to_error_class(NotFound.exception(resource: KnowledgeNote))}
      there -> act.(there)
    end
  end

  # The page reads what moved at once; a refusal is said in the action's own words.
  defp decided(socket, {:ok, done}, tell) do
    tell.(done)
    socket |> rows_again() |> Refresh.refresh(&read/1, now: true)
  end

  defp decided(socket, {:error, error}, _tell) do
    message = Capture.sentence(error)
    Logger.warning("[mishka_automation] a step on a lesson was refused: " <> Raised.kinds(error))
    Toast.send_toast(:error, message)
    rows_again(socket)
  end

  defp rows_again(%{assigns: %{tab: tab, context: context}} = socket) do
    send_update(MishkaGervaz.Table.Web.Live, id: table(tab, context), gervaz_refresh: true)
    socket
  end

  defp table(tab, context), do: Section.of(context, "checks-lessons-#{tab}")

  ## What a person presses

  # An approved row makes room for the next, right under the pointer, so a late second click is not an
  # answer to a lesson nobody read.
  @impl true
  def handle_event("approve", %{"request" => id} = params, socket) do
    case just_approved?(socket.assigns.approved_at) do
      true ->
        Toast.send_toast(
          :info,
          gettext("The list just moved. Press again on the lesson you mean.")
        )

        {:noreply, socket}

      false ->
        done = there(socket, params, &Lessons.approve(id, params["to"], &1))

        new_socket =
          decided(socket, done, fn request ->
            undo = {:checks_lesson, :undo, request.id, request.site_id}
            Toast.send_toast(:ok, approved(request), undo: undo)
          end)

        {:noreply, assign(new_socket, :approved_at, now())}
    end
  end

  def handle_event("dismiss", %{"id" => _id, "site" => site} = params, socket) do
    confirm = [
      title: gettext("Dismiss this lesson?"),
      body:
        gettext(
          "It is not used. The nightly job will not propose it again from the same rejections."
        ) <> on_site(site, socket),
      confirm_label: gettext("Dismiss it"),
      reason: [
        label: gettext("Why (kept with it)"),
        placeholder: gettext("It is already in the house style"),
        required: true
      ]
    ]

    {:noreply, Section.ask(socket, confirm, "dismiss", Map.take(params, ["id", "site"]))}
  end

  def handle_event("retire", %{"id" => _id, "site" => site} = params, socket) do
    confirm = [
      title: gettext("Retire this lesson?"),
      body:
        gettext("The next run stops reading it. It can come back from Retired.") <>
          on_site(site, socket),
      confirm_label: gettext("Retire it"),
      tone: :danger,
      reason: [
        label: gettext("Why"),
        placeholder: gettext("It made posts longer without making them better"),
        required: true
      ]
    ]

    {:noreply, Section.ask(socket, confirm, "retire", Map.take(params, ["id", "site"]))}
  end

  # Its Undo retires it with the reason it had.
  def handle_event("back", %{"id" => id, "site" => site}, socket) do
    done =
      there(socket, site, fn there ->
        why = there |> Lessons.rows(:retired, ids: [id]) |> Enum.find_value(& &1.why)
        with {:ok, note} <- Lessons.bring_back(id, there), do: {:ok, {note, why}}
      end)

    new_socket =
      decided(socket, done, fn {note, why} ->
        active_again(note, undo: {:checks_lesson, :retire, {note.id, why}, note.site_id})
      end)

    {:noreply, new_socket}
  end

  def handle_event("lessons", %{"tab" => tab}, socket),
    do: {:noreply, Section.go(socket, %{"lessons" => tab})}

  def handle_event("every", _params, socket),
    do: {:noreply, Section.go(socket, Map.from_keys(["q" | @chips], nil))}

  # The same button again puts its picker away.
  def handle_event("pick", %{"key" => key}, %{assigns: %{pick: key}} = socket),
    do: {:noreply, assign(socket, pick: nil, choices: nil)}

  def handle_event("pick", %{"key" => key}, %{assigns: %{reads?: true, tab: tab}} = socket)
      when key in ["workflow", "step", "check"] do
    actor = actor(socket)
    of = %{"workflow" => :workflow, "step" => :step, "check" => :check}[key]

    new_socket =
      socket
      |> assign(pick: key, choices: nil)
      |> MishkaGervaz.Messages.start_async(:choices, fn ->
        {key, of |> LessonPick.choices(tab, actor) |> Enum.sort()}
      end)

    {:noreply, new_socket}
  end

  def handle_event("pick", %{"key" => "kind"}, %{assigns: %{reads?: true}} = socket),
    do: {:noreply, assign(socket, pick: "kind", choices: LessonPick.kinds())}

  # More of what the open lesson rests on.
  def handle_event("basis", _params, socket) do
    new_socket =
      socket
      |> update(:basis_most, &(&1 + LessonBasis.step()))
      |> Refresh.refresh(&read/1, now: true)

    {:noreply, new_socket}
  end

  def handle_event("undo", %{"id" => id, "site" => site}, socket),
    do: {:noreply, undo(socket, :undo, id, site)}

  def handle_event("open", %{"id" => id}, %{assigns: %{tab: tab}} = socket) do
    case open(id, tab, actor(socket)) do
      %{stands: ^tab} = open ->
        Section.drawer(@drawer)
        {:noreply, socket |> assign(open) |> assign(:shown, id) |> Section.go(%{"lesson" => id})}

      _moved ->
        Toast.send_toast(:info, gettext("This lesson moved to another tab."))
        {:noreply, rows_again(socket)}
    end
  end

  # Asked again, since the draft may have changed while the drawer was open.
  def handle_event("prompt", _params, %{assigns: %{lesson: %{id: id, site_id: site}}} = socket) do
    there = socket |> actor() |> Scope.at(site)

    case Rewrite.offer(id, there) do
      {:ok, offer} ->
        Section.window(:open, @window)
        ready? = Wording.available?(site)
        prompt = Map.merge(offer, %{id: id, there: there})
        {:noreply, shown(socket, prompt, ready? && %{state: :ready})}

      other ->
        {:noreply, assign(socket, :rewrite, other)}
    end
  end

  def handle_event("wording", _params, %{assigns: %{prompt: %{} = prompt, round: round}} = socket) do
    %{id: id, there: there} = prompt

    new_socket =
      socket
      |> assign(:wording, %{state: :asked})
      |> MishkaGervaz.Messages.start_async({:wording, round}, fn -> Wording.propose(id, there) end)

    {:noreply, new_socket}
  end

  def handle_event("retry", _params, socket),
    do: {:noreply, Refresh.refresh(socket, &read/1, now: true)}

  # The window with `offer` in its form, a new form each time.
  defp shown(socket, offer, wording),
    do: socket |> assign(prompt: offer, wording: wording) |> update(:round, &(&1 + 1))

  # The site a question is about, where the page shows more than one.
  defp on_site(_site, %{assigns: %{context: %{site_id: id}}}) when is_binary(id), do: ""

  defp on_site(site, _every_site),
    do: " " <> gettext("Site: {$site}.", site: Knowledge.site_name(site))

  defp just_approved?(nil), do: false
  defp just_approved?(at), do: now() - at < Press.guard_ms()

  defp now, do: System.monotonic_time(:millisecond)

  defp approved(%{decided_scope: scope} = request) do
    gettext("Approved for {$place}. The next run there reads it. {$lesson}",
      place: MishkaAutomation.Knowledge.Share.shared_with(scope),
      lesson: Lessons.name(request)
    )
  end

  @impl true
  def handle_async(:refresh, {:ok, %{counts: counts, open: open}}, socket) do
    new_socket =
      socket
      |> assign(:counts, counts)
      |> followed(open)
      |> Refresh.refreshed(&read/1)

    {:noreply, new_socket}
  end

  def handle_async(
        :lesson,
        {:ok, %{lesson: %{id: id}} = open},
        %{assigns: %{address: id}} = socket
      ) do
    Section.drawer(@drawer)
    {:noreply, socket |> assign(open) |> assign(:shown, id)}
  end

  def handle_async(:lesson, {:ok, {:gone, id}}, %{assigns: %{address: id}} = socket) do
    Section.go_page(%{"lesson" => nil})
    Toast.send_toast(:info, gettext("This lesson is not here any more."))
    {:noreply, socket}
  end

  def handle_async(:lesson, _of_another, socket), do: {:noreply, socket}

  def handle_async(:names, {:ok, %{of: of} = named}, %{assigns: %{named: %{of: of}}} = socket),
    do: {:noreply, assign(socket, :named, named)}

  def handle_async(:names, _of_another, socket), do: {:noreply, socket}

  def handle_async(:choices, {:ok, {key, choices}}, %{assigns: %{pick: key}} = socket),
    do: {:noreply, assign(socket, :choices, choices)}

  def handle_async(:choices, {:ok, _of_another}, socket), do: {:noreply, socket}

  def handle_async(:choices, {:exit, _reason}, socket) do
    Toast.send_toast(:error, gettext("They could not be read. Press it again."))
    {:noreply, assign(socket, pick: nil, choices: nil)}
  end

  def handle_async(:refresh, {:exit, _reason}, socket),
    do: {:noreply, Refresh.refreshed(socket, &read/1)}

  # The window it was asked for is still the one that is open.
  def handle_async({:wording, round}, result, %{assigns: %{round: round}} = socket) do
    case result do
      {:ok, {:ok, %{offer: offer} = worded}} ->
        found = worded |> Map.take([:lines, :repeats, :wrote]) |> Map.put(:state, :written)
        kept = Map.take(socket.assigns.prompt, [:id, :there])
        {:noreply, shown(socket, Map.merge(offer, kept), found)}

      {:ok, {:error, sentence}} ->
        {:noreply, assign(socket, :wording, %{state: :refused, said: sentence})}

      {:exit, _reason} ->
        said = gettext("The model gave no answer. Write it yourself, or try again.")
        {:noreply, assign(socket, :wording, %{state: :refused, said: said})}
    end
  end

  def handle_async({:wording, _older}, _result, socket), do: {:noreply, socket}

  # Another lesson was opened while this one was read, or none is open.
  defp followed(%{assigns: %{lesson: %{id: id}}} = socket, %{lesson: %{id: id}} = open),
    do: assign(socket, open)

  defp followed(%{assigns: %{lesson: %{id: id}}} = socket, {:gone, id}) do
    Section.window(:close, @drawer)
    assign(socket, lesson: nil, stands: nil, rewrite: :none)
  end

  defp followed(socket, _other), do: socket

  ## Drawing

  @impl true
  def render(assigns) do
    chips = chips(assigns)

    assigns =
      assign(assigns, chips: chips, offers: offers(chips), kept: kept(%{assigns: assigns}))

    ~H"""
    <div id="lessons" class="scroll-mt-20">
      <Section.card data-testid="checks-lessons">
        <Section.head title={gettext("Lessons")}>
          <:sub>{sub(@tab)}</:sub>
          <Components.segmented
            :if={@reads?}
            label={gettext("Which lessons")}
            value={@tab}
            options={options(@counts, @context)}
            testid="checks-lessons-tabs"
          />
        </Section.head>

        <p
          :if={!@reads?}
          class="m-0 mt-3 text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="checks-lessons-role"
        >
          {gettext("Lessons are notes of Knowledge, which your role does not open.")}
        </p>
        <div :if={@reads?} class="mt-3 flex max-w-full flex-wrap items-center gap-2">
          <Find.box of={:lessons} q={@q} round={@find_round} user={@context.actor} />
          <Section.only
            :for={{key, text, title} <- @chips}
            to={Section.path(@context, %{key => nil})}
            title={title}
            testid={"checks-lessons-" <> key}
          >
            {text}
          </Section.only>
          <Components.action_button
            :if={@tab == :active and !@worse}
            patch={Section.path(@context, %{"worse" => "1"})}
            title={gettext("Those since which a smaller part of the answers was approved")}
            data-testid="checks-lessons-pick-worse"
          >
            {gettext("Got worse")}
          </Components.action_button>
          <Find.picks
            offers={@offers}
            pick={@pick}
            choices={@choices}
            user={@context.actor}
            target={@myself}
          />
          <.link
            :if={SidebarMenu.opens?(@context.actor, "automation.knowledge")}
            navigate={Routes.knowledge_path(kind: "les")}
            class="ms-auto text-xs font-bold text-[#4f4bcc] no-underline hover:underline max-[640px]:ms-0 max-[640px]:py-3"
            data-testid="checks-lessons-knowledge"
          >
            {gettext("Open in Knowledge")}
          </.link>
        </div>
        <div :if={@reads?} class="mt-[13px]">
          <Components.drawer_note
            :if={@tab == :active and !@context.all_sites and many?(@counts)}
            class="mb-2"
            testid="checks-lessons-many"
          >
            {gettext(
              "A step reads {$count} lessons at most, the nearest to it first. Retire those it no longer needs.",
              count: LessonReach.most()
            )}
          </Components.drawer_note>
          <.live_component
            :if={@tab == :proposed}
            module={WriterLine}
            id={Section.of(@context, "checks-writer")}
            context={@context}
          />
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id={table(@tab, @context)}
            resource={LessonRow}
            current_user={@context.actor}
            url_state={url_state(@tab, @kept)}
          />
        </div>
      </Section.card>

      <Windows.drawer
        id="checks-lesson-drawer"
        title={(@lesson && @lesson.text) || gettext("Lesson")}
        sub={drawer_sub(@lesson, @stands)}
        icon="book"
        ui={UIAdapter}
      >
        <div :if={@lesson} class="flex flex-col gap-4" data-testid="checks-lessons-drawer">
          <div :if={@lesson.site_id != @context.site_id} class="-mb-1">
            <Components.site_label
              name={Knowledge.site_name(@lesson.site_id)}
              testid="checks-lessons-site"
            />
          </div>
          <Components.drawer_section title={gettext("How far it came")}>
            <Path.marks path={Path.lesson(@stands, @tried)} />
          </Components.drawer_section>
          <.facts :if={@stands == :active} lesson={@lesson} />
          <LessonBasis.section
            :if={@basis}
            basis={@basis}
            context={@context}
            more="basis"
            named?={is_nil(@lesson.writer)}
            target={@myself}
          >
            <AnsweredBy.line
              :if={@lesson.writer}
              id={"checks-lesson-by-#{@lesson.id}"}
              by={Facts.one(%{model: @lesson.writer})}
              at={@lesson.kept_at}
              site_id={@lesson.site_id}
              testid="checks-lesson-by"
              class="mb-2"
            />
          </LessonBasis.section>
          <Components.drawer_section
            :if={@judged != []}
            title={gettext("The answers it comes from")}
          >
            <Components.drawer_list items={Enum.map(@judged, &said(&1, @lesson.site_id))} />
          </Components.drawer_section>
          <Components.drawer_section
            :if={@tried}
            title={gettext("Tried on the workflow's examples")}
            testid="checks-lessons-tried"
          >
            <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
              {@tried.line || gettext("It is being tried now.")}
              {LessonRows.trial_cost(@tried)}
            </p>
            <Components.action_button
              :if={SidebarMenu.opens?(@context.actor, "automation.evals")}
              class="mt-2"
              navigate={Routes.eval_suite_path(@tried.suite_id, "runs") <> "&run=" <> @tried.run_id}
            >
              {gettext("Open the run")}
            </Components.action_button>
          </Components.drawer_section>
          <Components.drawer_section
            :if={@stands == :proposed and is_nil(@tried)}
            title={gettext("Tried on the workflow's examples")}
            testid="checks-lessons-untried"
          >
            <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
              {untried(@lesson, @examples?)}
            </p>
            <Components.action_button
              :if={@lesson.workflow_id && SidebarMenu.opens?(@context.actor, "automation.evals")}
              class="mt-2"
              navigate={Routes.workflow_path(@lesson.workflow_id, "checks")}
              data-testid="checks-lessons-examples"
            >
              {(@examples? && gettext("See its examples")) || gettext("Make its first examples")}
            </Components.action_button>
          </Components.drawer_section>
          <Components.drawer_section
            :if={@stands == :proposed}
            title={gettext("How far it can reach")}
          >
            <Components.drawer_list items={
              Enum.map(@lesson.places, &%{title: &1.name, note: &1.line})
            } />
          </Components.drawer_section>
          <Components.drawer_note
            :if={@stands == :active and is_tuple(@rewrite)}
            tone={:info}
            testid="checks-lessons-prompt-says"
          >
            {rewrite(@rewrite)}
          </Components.drawer_note>
          <Components.drawer_section
            :if={SidebarMenu.opens?(@context.actor, "automation.knowledge")}
            title={gettext("The same record in Knowledge")}
          >
            <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
              {gettext(
                "A lesson is a note: its versions, who shared it and the runs that read it are there."
              )}
            </p>
            <div class="mt-2 flex flex-wrap gap-2">
              <Components.action_button
                navigate={Routes.knowledge_note_path(@lesson.id)}
                data-testid="checks-lessons-note"
              >
                {gettext("Open the note")}
              </Components.action_button>
              <Components.action_button
                :if={@stands == :active and @lesson.read_by > 0}
                navigate={Routes.knowledge_note_path(@lesson.id, "runs")}
                data-testid="checks-lessons-runs"
              >
                {gettext("The runs that read it")}
              </Components.action_button>
            </div>
          </Components.drawer_section>
          <Components.drawer_note :if={@stands == :proposed} tone={:info}>
            {gettext("An approved lesson is read by the next run in its reach at once.")}
          </Components.drawer_note>
        </div>
        <:actions>
          <Components.action_button phx-click={Windows.ask_close("checks-lesson-drawer")}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@lesson && @lesson[:undo]}
            phx-click="undo"
            phx-value-id={@lesson.undo}
            phx-value-site={@lesson.site_id}
            phx-target={@myself}
            title={gettext("For ten minutes after you approved it")}
            data-testid="checks-lessons-undo"
          >
            {gettext("Undo the approval")}
          </Components.action_button>
          <Components.action_button
            :if={@lesson && @stands == :active && Lessons.may_decide?(@context.actor)}
            variant={:danger}
            phx-click="retire"
            phx-value-id={@lesson.id}
            phx-value-site={@lesson.site_id}
            phx-target={@myself}
            data-testid="checks-lessons-retire"
          >
            {gettext("Retire it")}
          </Components.action_button>
          <Components.action_button
            :if={@lesson && @stands == :active && match?({:ok, _offer}, @rewrite)}
            variant={:primary}
            phx-click="prompt"
            phx-target={@myself}
            data-testid="checks-lessons-prompt"
          >
            {gettext("Make it part of the prompt")}
          </Components.action_button>
          <Components.action_button
            :if={@lesson && @stands == :proposed && @lesson.workflow_id}
            variant={:primary}
            navigate={Routes.workflow_path(@lesson.workflow_id)}
          >
            {gettext("Open the workflow")}
          </Components.action_button>
        </:actions>
      </Windows.drawer>
      <FormWindow.window
        :if={@prompt}
        id="checks-lesson-prompt"
        form={"checks-lesson-prompt-form-#{@round}"}
        resource={PromptForm}
        user={@prompt.there}
        defaults={Map.take(@prompt, [:workflow_id, :step_id, :stamp, :instructions])}
        icon="doc"
        title={gettext("Make it part of the prompt")}
        sub={"#{@prompt.step} · #{@prompt.workflow}"}
        width="sm:w-[min(720px,calc(100vw-48px))]"
        note={gettext("Only the draft changes. Its examples decide, then a person publishes it.")}
        submit={gettext("Save it in the draft")}
        save="checks-lessons-prompt-save"
      >
        <Components.drawer_lines
          lines={(@wording && @wording[:lines]) || [{:ins, @prompt.lesson}]}
          testid="checks-lessons-prompt-adds"
        />
        <.wording
          :if={@wording}
          wording={@wording}
          site_id={@prompt.there.site_id}
          target={@myself}
        />
        <p class="mb-3.5 mt-2 text-[12px] font-medium leading-[1.55] text-[#6f6d68]">
          {gettext(
            "The runs keep reading the lesson too. Retire it once the new version is live, so the model is not told twice."
          )}
        </p>
      </FormWindow.window>
    </div>
    """
  end

  attr(:wording, :map, required: true)
  attr(:site_id, :string, required: true)
  attr(:target, :any, required: true)

  defp wording(assigns) do
    ~H"""
    <div class="mt-2.5 flex flex-wrap items-center gap-2.5" data-testid="checks-lessons-wording">
      <Components.action_button
        phx-click="wording"
        phx-target={@target}
        disabled={@wording.state == :asked}
        data-testid="checks-lessons-wording-ask"
      >
        {wording_button(@wording.state)}
      </Components.action_button>
      <span class="min-w-0 flex-1 text-[12px] font-medium leading-[1.55] text-[#6f6d68]">
        {wording_says(@wording.state)}
      </span>
    </div>
    <AnsweredBy.line
      :if={@wording[:wrote]}
      id="checks-lessons-wording-by"
      by={@wording.wrote.by}
      at={@wording.wrote.at}
      cost={@wording.wrote.cost}
      site_id={@site_id}
      testid="checks-lessons-wording-by"
    />
    <Components.drawer_note :if={@wording[:repeats] || @wording[:said]} tone={:warn} class="mt-2">
      {@wording[:repeats] || @wording[:said]}
    </Components.drawer_note>
    """
  end

  defp wording_button(:asked), do: gettext("The model is writing…")
  defp wording_button(:written), do: gettext("Let it write again")
  defp wording_button(_not_asked), do: gettext("Let a model work it in")

  defp wording_says(:written),
    do: gettext("The model wrote this. Read it and change what you like before you save it.")

  defp wording_says(_state),
    do:
      gettext(
        "It rewrites the instructions so that they say the lesson, and replaces what stands below. Nothing is saved."
      )

  defp untried(%{workflow_id: nil}, _examples?),
    do: gettext("Its workflow is not known, so there are no examples to try it on.")

  defp untried(_lesson, true),
    do:
      gettext("Not tried yet. The night tries what it proposes, one lesson a workflow at a time.")

  defp untried(_lesson, _none),
    do:
      gettext(
        "Not tried: its workflow has no examples yet. With some, a lesson shows what it changes before you say yes."
      )

  defp rewrite({:ok, offer}),
    do:
      gettext(
        "A lesson that holds belongs in the prompt: {$step} of \"{$workflow}\" then says it itself.",
        step: offer.step,
        workflow: offer.workflow
      )

  defp rewrite({:error, sentence}), do: sentence

  attr(:lesson, :map, required: true)

  defp facts(assigns) do
    assigns =
      assign(assigns,
        verdict: Effect.verdict(assigns.lesson.effect),
        rows: [
          {gettext("Reaches"), assigns.lesson.place},
          {gettext("Approved by"), assigns.lesson.by || gettext("someone")},
          {gettext("Active since"), When.title(assigns.lesson.since, assigns.lesson.site_id)},
          {gettext("Read by"), read_by(assigns.lesson.read_by)}
        ]
      )

    ~H"""
    <Components.drawer_section title={gettext("The lesson")}>
      <Components.drawer_rows rows={@rows} />
    </Components.drawer_section>
    <Components.drawer_section title={gettext("What changed since")} testid="checks-lessons-effect">
      <p class="m-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f]">
        {Effect.sentence(@lesson.effect)}
      </p>
      <Components.drawer_note :if={@verdict == :less} tone={:warn} class="mt-2">
        {gettext(
          "Fewer answers were approved the first time since. That may have other reasons: a person decides whether to retire it."
        )}
      </Components.drawer_note>
    </Components.drawer_section>
    """
  end

  defp read_by(0), do: gettext("no run yet")

  defp read_by(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 run so far}}\n* {{{$count} runs so far}}",
        count: count
      )

  defp said(answer, site_id),
    do: %{
      title: answer.note || gettext("No reason was given"),
      note: "#{kind(answer.kind)} · #{When.title(answer.at, site_id)}",
      tone: :danger
    }

  defp kind(:changes), do: gettext("Sent back")
  defp kind(_refused), do: gettext("Refused")

  defp drawer_sub(nil, _tab), do: nil
  defp drawer_sub(lesson, :active), do: gettext("Active · reaches {$place}", place: lesson.place)
  defp drawer_sub(%{source: source}, _tab), do: source

  defp sub(:proposed),
    do:
      gettext("Proposed each night from rejections. You approve one and pick how far it reaches.")

  defp sub(:active),
    do: gettext("What every run in their reach reads. Press one to see what changed since.")

  defp sub(:retired),
    do: gettext("No run reads these any more. A retired lesson can come back.")

  defp options(counts, context) do
    for tab <- Lessons.tabs(context.actor) do
      %{
        value: tab,
        label: tab_name(tab),
        count: counts && counts[tab],
        patch: Section.path(context, %{"lessons" => Atom.to_string(tab)})
      }
    end
  end

  defp tab_name(:proposed), do: gettext("Waiting for a yes")
  defp tab_name(:active), do: gettext("Active")
  defp tab_name(:retired), do: gettext("Retired")

  defp many?(nil), do: false
  defp many?(%{active: active}), do: active > LessonReach.most()

  # A filter of the table is a word, as an address has it.
  defp url_state(tab, kept) do
    worse = if kept.worse, do: "true"
    kind = kept.kind && Atom.to_string(kept.kind)
    %{filters: Map.merge(kept, %{tab: Atom.to_string(tab), worse: worse, kind: kind})}
  end

  # What the list is not kept to yet. A step is one of a workflow's, so either one is enough.
  defp offers(chips) do
    for {key, words} <- [
          {"workflow", gettext("Workflow")},
          {"step", gettext("Step")},
          {"check", gettext("Check")},
          {"kind", gettext("Came from")}
        ],
        not List.keymember?(chips, key, 0),
        do: {key, words}
  end

  # What the list is kept to, each with the words of its chip and of its ×.
  defp chips(assigns), do: for(key <- @chips, chip = chip(key, assigns), do: chip)

  defp chip("workflow", %{workflow: "" <> _id, named: named}),
    do:
      {"workflow",
       gettext("Workflow: {$workflow}", workflow: named[:workflow] || gettext("one workflow")),
       gettext("Show every workflow again")}

  defp chip("step", %{step: "" <> _id, named: named}),
    do:
      {"step", gettext("Step: {$step}", step: named[:step] || gettext("one step")),
       gettext("Show every step again")}

  defp chip("check", %{check: "" <> _key, named: named}),
    do:
      {"check", gettext("Check: {$check}", check: named[:check] || gettext("one check")),
       gettext("Show every check again")}

  defp chip("kind", %{kind: kind}) when not is_nil(kind),
    do: {"kind", kind_name(kind), gettext("Show those of every kind again")}

  defp chip("worse", %{worse: true, tab: :active}),
    do: {"worse", gettext("Got worse"), gettext("Show every active lesson again")}

  defp chip(_key, _not_kept), do: nil

  defp kind_name(kind) do
    value = Atom.to_string(kind)
    Enum.find_value(LessonPick.kinds(), fn {words, of} -> of == value && words end)
  end
end
