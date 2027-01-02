# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.AssistantTab do
  @moduledoc """
  The Assistant tab of the workflow builder (#324) and of the page editor (#327), as the board Editor
  draws it: the talk about what is open, what each answer did to the draft, and the box to ask in. The engine is
  `MishkaAutomation.AI.Assistant`; the pieces it draws are `MishkaAutomationWeb.AI.Assistant.Head`,
  `MishkaAutomationWeb.AI.Assistant.Talk` and the box, `MishkaAutomationWeb.AI.Assistant.AskField`. The head
  and the box stay where they are; the talk between them scrolls, and stands at its newest message.

  ## The talk

  It belongs to the workflow, so everyone who may edit it reads the same one, each message with who
  wrote it, the newest 20 first read when the tab opens and older ones by "Show earlier". A person who
  may not change the workflow is told so instead.

  An answer says, in this order, what the model wrote, what changed in the draft (a press chooses the
  part on the canvas), what it could not do and why, and what the person does next: what still stops a
  publish, each line on the part it is about. A question back has its own answer box, and one about
  pictures shows them small: a press on one answers it. An answer that looked for a picture and placed none
  has a button that opens the media library beside the page.

  The sentence a workflow was made with ("Describe it", #325) is its first message, and it waits there:
  the tab sends it when the person who wrote it opens the page, and an answer follows it from then on,
  so a page loaded again sends nothing.

  A fix of a changed answer (#358, `MishkaAutomation.Builder.AnswerFix`) waits here as that sentence does.
  Its answer lists apart what it may not do by itself, with a press that says yes to it, and says that the
  step's good answers are still the old ones.

  An answer that changed the draft is a revision, numbered from the talk's first (`r14`). It has one
  Restore, which takes back all it made (`MishkaAutomationWeb.AI.Assistant.Open.take_back/2`). When something was changed after it, that goes too, so
  the tab says how much and asks first.

  ## What it follows

  The builder's page hears `automation:assistant:<workflow id>` and, while an answer works, this tab
  has it hear the run's `automation:agent:<run id>` too. The tab names itself to the page once
  (`{:automation_listens, {module, id}}`, `MishkaAutomationWeb.Builder.Live.overlay/3`), which hands
  it each such message, so a second person's page shows the talk and the work live. A message heard
  reads nothing, but a name the tab has not read yet.

  In the page editor an answer may wait for a person (`MishkaAutomation.AI.Assistant.Card`): the tab hears
  the cards of the run too, and draws the one it waits on with Yes and No, or who it waits for. Answered
  in Decisions or on another page, it goes here as well. A page loaded again while its own answer works
  takes it up, so what it still changes lands there.

  In the page editor the tab hears the same: it subscribes itself, and the page hands it what it hears
  (`MishkaAutomationWeb.AI.Assistant.Open.listens/3`). A page that goes on to another document shows
  that one's talk.

  ## Queries

  Opening reads who answers (three queries, `MishkaAutomation.AI.Assistant.standing/1`), a page of
  the talk (the workflow, the messages, their writers), how many revisions it has, and the turns of an
  answer that works, and in the page editor the card it waits on. All of
  it off the page.

  ## Test ids

  `assistant-tab`, `assistant-head`, `assistant-revisions`, `assistant-advanced`, `assistant-connected`
  (`data-state`), `assistant-model`, `assistant-model-set`, `assistant-revision`, `assistant-loading`, `assistant-refused`, `assistant-missing`,
  `assistant-empty`, `assistant-earlier`, `assistant-message` (`data-role`, `data-state`),
  `assistant-changed`, `assistant-tried`, `assistant-apart`, `assistant-apart-yes`, `assistant-remember`, `assistant-pictures`, `assistant-picture`, `assistant-library`, `assistant-next`, `assistant-to-do`, `assistant-try`, `assistant-undo`,
  `assistant-undo-sure`, `assistant-undone`, `assistant-draft`, `assistant-draft-undo`, `assistant-draft-back`, `assistant-budget`, `assistant-by` with `assistant-by-model`, `assistant-by-more`, `assistant-by-time`, `assistant-by-cost`, `assistant-by-took` and `assistant-by-details`, `assistant-doing`,
  `assistant-slow`, `assistant-stop`, `assistant-card`, `assistant-card-yes`, `assistant-card-no`, `assistant-card-who`, `assistant-card-open`, `assistant-about`, `assistant-held`, `assistant-box`,
  `assistant-chip`, `assistant-room`, `assistant-send`, `assistant-clear`, `assistant-clear-sure`.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{
    AgentTurn,
    AssistantMessage,
    ModelJob,
    People,
    Scope,
    StepRun,
    Topics,
    Wait
  }

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Assistant.Card
  alias MishkaAutomation.Builder.{AnswerFix, OtherDocument, PageDetails}
  alias MishkaAutomation.Resources.Actions.EndAnswer
  alias MishkaAutomation.Spend.Gate
  alias MishkaAutomationWeb.AI.Assistant.{Head, Open, Talk}
  alias MishkaAutomationWeb.Builder.Parts
  alias MishkaAutomationWeb.Decisions.Press
  alias MishkaAutomationWeb.Run.Page
  alias MishkaAutomationWeb.SidebarMenu
  alias MishkaCmsCore.Localized
  alias MishkaGervaz.Messages
  alias Phoenix.Socket.Broadcast

  # An answer that takes longer than most says so, and that it ends by itself.
  @slow_after 30_000

  # A talk not read yet.
  @fresh [
    read: :loading,
    standing: nil,
    site_id: nil,
    messages: [],
    more?: false,
    revisions: 0,
    may_set?: false,
    names: %{},
    turns: %{},
    writes: nil,
    follows: nil,
    card: nil,
    slow: nil,
    budgets: %{},
    sure: nil,
    whole: nil,
    round: 0
  ]

  @impl true
  # The page editor does not hand on `editable?`: whoever has it open may change the document.
  def mount(socket), do: {:ok, socket |> assign(@fresh) |> assign(:editable?, true)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{saved: _asked}, socket), do: {:ok, update(socket, :round, &(&1 + 1))}

  def update(%{slow: run_id}, %{assigns: %{follows: run_id}} = socket),
    do: {:ok, assign(socket, :slow, run_id)}

  def update(%{slow: _ended}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    new_socket =
      socket
      |> another(assigns.session)
      |> assign(Map.take(assigns, [:id, :session, :current_user, :editable?, :locked]))
      |> open()
      |> stand()

    {:ok, new_socket}
  end

  # The page editor goes from one document to another in one page: each has its own talk.
  defp another(%{assigns: %{session: %{resource_id: was}}} = socket, %{resource_id: now})
       when was != now do
    if socket.assigns.follows, do: unfollow(socket.assigns.follows)
    assign(socket, @fresh)
  end

  defp another(socket, _session), do: socket

  ## Reading

  defp open(%{assigns: %{read: :loading}} = socket) do
    case connected?(socket) do
      true ->
        %{id: id, session: session, current_user: person} = socket.assigns
        :ok = Open.listens(session, __MODULE__, id)

        socket
        |> assign(:read, :reading)
        |> Messages.start_async(:open, fn -> opened(Open.document(session), person) end)

      false ->
        socket
    end
  end

  defp open(socket), do: socket

  defp opened(document, person) do
    with {:ok, talk} <- Assistant.talk(document, person) do
      working = Enum.find(talk.messages, &(&1.state == :working))

      {:ok,
       Map.merge(talk, %{
         standing: Assistant.standing(talk.site_id),
         revisions: Assistant.revisions(document, talk.site_id),
         may_set?: Scope.may?(ModelJob, :set, person, talk.site_id),
         turns: turns(working, person),
         budgets: budgets(talk.messages, document, person)
       })}
    end
  end

  defp turns(nil, _person), do: %{}

  defp turns(%{run_id: run_id, site_id: site_id}, person) do
    AgentTurn
    |> Ash.Query.for_read(:of_step, %{run_id: run_id, step_id: EndAnswer.step_id()},
      actor: person,
      tenant: site_id
    )
    |> Ash.read()
    |> case do
      {:ok, turns} -> Map.new(turns, &{&1.turn, &1.calls})
      {:error, _refused} -> %{}
    end
  end

  # Where the budget is that held the newest answer, for who may read it.
  defp budgets(messages, document, person) do
    case Enum.find(messages, &(&1.role == :assistant)) do
      nil -> %{}
      newest -> held(newest, document, person)
    end
  end

  defp held(%{state: :failed, run_id: "" <> _id} = answer, document, person) do
    case answer
         |> failed_step()
         |> stop(answer, document, actor: person, tenant: answer.site_id) do
      %{path: path} -> %{answer.id => path}
      nil -> %{}
    end
  end

  defp held(_answer, _document, _person), do: %{}

  # Only what stopped its call is read, never the run: whose budget it is, its own read decides.
  defp failed_step(%{run_id: run_id, site_id: site_id}) do
    StepRun
    |> Ash.Query.for_read(:of_run, %{run_id: run_id}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(state == :failed)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.Query.select([:error, :call_stopped_by])
    |> Ash.read_one!()
  end

  defp stop(%{call_stopped_by: %{} = by}, _answer, _document, opts), do: Page.holder_of(by, opts)

  # An answer from before its step kept what stopped the call.
  defp stop(_step_run, %{note: note, person_id: person_id}, document, opts) do
    if Gate.refusal?(note), do: Page.refused_by(note, [document.id, person_id], opts)
  end

  @impl true
  def handle_async(:open, {:ok, {:ok, opened}}, socket) do
    new_socket =
      socket
      |> assign(
        read: :ok,
        standing: opened.standing,
        site_id: opened.site_id,
        more?: opened.more?,
        revisions: opened.revisions,
        may_set?: opened.may_set?,
        turns: opened.turns,
        budgets: opened.budgets
      )
      |> older(opened)
      |> stand()
      |> follow()
      |> take_up()
      |> send_kept()

    {:noreply, new_socket}
  end

  def handle_async(:open, {:ok, {:error, sentence}}, socket),
    do: {:noreply, assign(socket, :read, {:refused, sentence})}

  def handle_async(:open, {:exit, _why}, socket), do: {:noreply, assign(socket, :read, :failed)}

  def handle_async(:earlier, {:ok, {:ok, talk}}, socket),
    do: {:noreply, socket |> assign(:more?, talk.more?) |> older(talk)}

  def handle_async(:earlier, _failed, socket) do
    {:noreply, Parts.say(socket, :error, gettext("The earlier messages could not be read."))}
  end

  def handle_async({:budget, _id}, {:ok, budgets}, socket),
    do: {:noreply, update(socket, :budgets, &Map.merge(&1, budgets))}

  def handle_async({:budget, _id}, _failed, socket), do: {:noreply, socket}

  def handle_async(:card, {:ok, nil}, socket), do: {:noreply, assign(socket, :card, nil)}

  def handle_async(:card, {:ok, card}, %{assigns: %{current_user: person}} = socket) do
    link? = SidebarMenu.opens?(person, "automation.decisions")
    {:noreply, assign(socket, :card, Map.put(card, :decisions?, link?))}
  end

  def handle_async(:card, _failed, socket), do: {:noreply, socket}

  # A page that was loaded again while its own answer works goes on with it. Why it can't is said once the
  # person answers a card of it.
  defp take_up(%{assigns: %{messages: messages} = assigns} = socket) do
    with %{} = working <- Enum.find(messages, &(&1.state == :working)),
         do: Assistant.take_up(Open.document(assigns.session), working, assigns.current_user)

    socket
  end

  # The sentence a workflow was started with ("Describe it") is sent once, by the page of who wrote it
  # that holds the draft. The answer that then follows it is heard as any other.
  defp send_kept(%{assigns: %{messages: messages, session: session} = assigns} = socket) do
    %{current_user: %{id: me} = person} = assigns

    with %{role: :person, person_id: ^me} <- List.last(messages),
         {:ok, _model} <- assigns.standing,
         nil <- Open.locked(assigns),
         {:error, sentence} when is_binary(sentence) <-
           Assistant.ask_kept(Open.document(session), person) do
      Parts.say(socket, :error, sentence)
    else
      _sent_or_not_to_send -> socket
    end
  end

  # What was taken back is known from the history of the page, which goes with the page. So the page
  # that edits keeps it on the answers, whoever pressed Undo or Redo and wherever.
  defp stand(%{assigns: %{read: :ok} = assigns} = socket) do
    %{messages: messages, session: session, site_id: site_id} = assigns

    if is_nil(Open.locked(assigns)) do
      for back? <- [true, false] do
        messages
        |> Enum.filter(&(&1.taken_back != back? and stood?(&1, session, back?)))
        |> Enum.map(& &1.id)
        |> AssistantMessage.stands(site_id, back?)
      end
    end

    socket
  end

  defp stand(socket), do: socket

  defp stood?(%{step_ids: [first | _rest]}, %{past: past, future: future}, back?),
    do: Enum.any?(if(back?, do: future, else: past), &(&1.id == first))

  defp stood?(_no_change, _session, _back?), do: false

  # Messages read. One heard while they were read is newer and stays.
  defp older(socket, %{messages: read, names: names}) do
    socket
    |> update(:names, &Map.merge(names, &1))
    |> update(:messages, fn heard ->
      known = MapSet.new(heard, & &1.id)
      read |> Enum.reject(&(&1.id in known)) |> Kernel.++(heard) |> Enum.sort_by(& &1.id)
    end)
  end

  ## Hearing

  defp heard(socket, %Broadcast{payload: %{data: %AssistantMessage{} = message} = told}) do
    case told.action.type do
      :destroy ->
        socket |> revised(message, nil) |> update(:messages, &without(&1, message))

      _kept ->
        was = Enum.find(socket.assigns.messages, &(&1.id == message.id))

        socket
        |> revised(was, message)
        |> kept(message)
        |> named(message)
        |> follow()
        |> why_held(message)
    end
  end

  defp heard(%{assigns: %{follows: run_id}} = socket, %Broadcast{
         payload: %{data: %AgentTurn{run_id: run_id} = turn}
       })
       when is_binary(run_id) do
    socket
    |> update(:turns, &Map.put(&1, turn.turn, turn.calls))
    |> assign(:writes, nil)
  end

  defp heard(%{assigns: %{follows: run_id}} = socket, {:agent_text, %{turn: turn, text: text}})
       when is_binary(run_id) do
    update(socket, :writes, fn
      %{turn: ^turn} = writes -> %{writes | text: writes.text <> text}
      _none_or_before -> %{turn: turn, text: text}
    end)
  end

  defp heard(%{assigns: %{follows: run_id}} = socket, %Broadcast{
         payload: %{data: %Wait{run_id: run_id}}
       })
       when is_binary(run_id),
       do: read_card(socket)

  defp heard(socket, _message), do: socket

  # What the answer that works asks a person, as this one may answer it.
  defp read_card(%{assigns: %{messages: messages, current_user: person}} = socket) do
    case Enum.find(messages, &(&1.state == :working)) do
      nil -> socket
      working -> Messages.start_async(socket, :card, fn -> Card.read(working, person) end)
    end
  end

  # An answer is one revision more from its first change on, and one less once it is cleared.
  defp revised(socket, was, now),
    do: update(socket, :revisions, &max(&1 + revision(now) - revision(was), 0))

  defp revision(%{changed: [_one | _more]}), do: 1
  defp revision(_no_change), do: 0

  defp kept(socket, message),
    do:
      update(
        socket,
        :messages,
        &(&1 |> without(message) |> Kernel.++([message]) |> Enum.sort_by(fn one -> one.id end))
      )

  defp without(messages, %{id: id}), do: Enum.reject(messages, &(&1.id == id))

  # A second person's first message: their name is read once.
  defp named(%{assigns: %{names: names, current_user: me}} = socket, %{person_id: id})
       when is_binary(id) and id != me.id and not is_map_key(names, id) do
    assign(socket, :names, [id] |> People.by_id(me) |> Enum.into(names))
  end

  defp named(socket, _message), do: socket

  defp why_held(%{assigns: assigns} = socket, %{id: id, state: :failed} = message) do
    document = Open.document(assigns.session)
    person = assigns.current_user
    Messages.start_async(socket, {:budget, id}, fn -> held(message, document, person) end)
  end

  defp why_held(socket, _message), do: socket

  # The page hears the turns of the answer that works, once however often the tab was opened.
  defp follow(%{assigns: %{messages: messages, follows: follows}} = socket) do
    case Enum.find(messages, &(&1.state == :working)) do
      %{run_id: ^follows} ->
        socket

      nil ->
        if follows, do: unfollow(follows)
        assign(socket, follows: nil, writes: nil, turns: %{}, slow: nil, card: nil)

      %{run_id: run_id} ->
        if follows, do: unfollow(follows)
        unfollow(run_id)
        Enum.each(topics(run_id), &(:ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1)))
        send_update_after(__MODULE__, [id: socket.assigns.id, slow: run_id], @slow_after)
        new_socket = assign(socket, follows: run_id, card: nil)
        if Open.page?(socket.assigns.session), do: read_card(new_socket), else: new_socket
    end
  end

  defp unfollow(run_id),
    do: Enum.each(topics(run_id), &Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, &1))

  # Its turns, and the card it waits on.
  defp topics(run_id), do: [Topics.agent(run_id) | Topics.cards_of_run(run_id)]

  ## Presses

  @impl true
  def handle_event("again", _params, socket),
    do: {:noreply, socket |> assign(:read, :loading) |> open()}

  def handle_event("earlier", _params, %{assigns: assigns} = socket) do
    document = Open.document(assigns.session)
    [oldest | _newer] = assigns.messages
    person = assigns.current_user

    {:noreply,
     Messages.start_async(socket, :earlier, fn -> Assistant.talk(document, person, oldest) end)}
  end

  def handle_event("show", %{"part" => part, "id" => id}, socket),
    do: {:noreply, shown(socket, part, id)}

  def handle_event("stop", _params, %{assigns: assigns} = socket) do
    case Assistant.stop(Open.document(assigns.session), assigns.current_user) do
      :ok -> {:noreply, socket}
      {:error, sentence} -> {:noreply, Parts.say(socket, :error, sentence)}
    end
  end

  # The card the answer waits on, answered here as in Decisions: only as it was read.
  def handle_event("card", %{"id" => id} = pressed, %{assigns: %{card: card}} = socket) do
    new_socket =
      case card do
        %{card: %{id: ^id} = card} -> pressed(socket, card, pressed)
        _answered -> Parts.say(socket, :error, gettext("This card was answered already."))
      end

    {:noreply, new_socket}
  end

  # The chip under an answer says it as the person: the assistant tries, and tells what each step did.
  # A fix of a changed answer is tried with that answer again.
  def handle_event("try", _params, %{assigns: %{messages: messages}} = socket) do
    fix = messages |> List.last() |> AnswerFix.of()
    {:noreply, asked(socket, gettext("Try it in the sandbox."), fix)}
  end

  # A picture the question shows: the answer to it, as the person's words.
  def handle_event("picture", %{"id" => id, "picture" => picture}, socket) do
    %{messages: messages} = socket.assigns
    {before, asked} = Enum.split_while(messages, &(&1.id != id))

    with [%{pictures: pictures} | _newer] <- asked,
         %{"name" => name} <- Enum.find(pictures, &(&1["id"] == picture)) do
      text = gettext("Use this picture: {$name}", name: name) |> Localized.unmark()
      said = before |> Enum.reverse() |> Enum.find(&(&1.role == :person))
      about = Map.take((said && said.about) || %{}, ["step", "name", "tag"])
      {:noreply, asked(socket, text, Map.put(about, "picture", picture))}
    else
      _gone -> {:noreply, socket}
    end
  end

  # What a fix may not do by itself, said yes to: a message as any other.
  def handle_event("apart", %{"id" => id}, %{assigns: %{messages: messages}} = socket) do
    case Enum.find(messages, &(&1.id == id)) do
      %{about: %{"apart" => [_one | _more] = apart} = about} ->
        text = gettext("Yes, do this too: {$changes}", changes: Enum.join(apart, " "))
        {:noreply, asked(socket, Localized.unmark(text), Map.take(about, ["step", "name"]))}

      _none ->
        {:noreply, socket}
    end
  end

  # The message an answer that did nothing was for, said again as it was.
  def handle_event("ask_again", %{"id" => id}, %{assigns: %{messages: messages}} = socket) do
    messages
    |> Enum.take_while(&(&1.id != id))
    |> Enum.reverse()
    |> Enum.find(&(&1.role == :person))
    |> case do
      nil -> {:noreply, socket}
      said -> {:noreply, asked(socket, said.text, said.about)}
    end
  end

  def handle_event("undo", %{"id" => id}, socket) do
    case after_it(socket.assigns, id) do
      0 -> {:noreply, undone(socket, id)}
      more when is_integer(more) -> {:noreply, assign(socket, :sure, {:undo, id, more})}
      nil -> {:noreply, socket}
    end
  end

  def handle_event("undo_all", %{"id" => id}, socket),
    do: {:noreply, socket |> assign(:sure, nil) |> undone(id)}

  def handle_event("draft_back", %{"id" => id, "draft" => draft_id}, socket) do
    %{messages: messages, current_user: me} = socket.assigns

    new_socket =
      with %{} = message <- Enum.find(messages, &(&1.id == id)),
           :ok <- taken_back(message, draft_id, me) do
        Parts.say(socket, :info, gettext("What the assistant made is taken back."))
      else
        {:error, sentence} -> Parts.say(socket, :error, sentence)
        nil -> socket
      end

    {:noreply, new_socket}
  end

  def handle_event("ask_clear", _params, socket),
    do: {:noreply, assign(socket, :sure, :clear)}

  def handle_event("keep", _params, socket), do: {:noreply, assign(socket, :sure, nil)}

  def handle_event("clear", _params, %{assigns: assigns} = socket) do
    socket = assign(socket, :sure, nil)

    case Assistant.clear(Open.document(assigns.session), assigns.current_user) do
      :ok -> {:noreply, assign(socket, :more?, false)}
      {:error, sentence} -> {:noreply, Parts.say(socket, :error, sentence)}
    end
  end

  def handle_event("whole", %{"step" => step}, socket),
    do: {:noreply, socket |> assign(:whole, step) |> update(:round, &(&1 + 1))}

  defp asked(%{assigns: %{session: session, current_user: me}} = socket, text, about) do
    case Assistant.ask(Open.document(session), text, me, about: about) do
      {:ok, _answer} -> socket
      {:error, :not_available} -> Parts.say(socket, :error, no_model())
      {:error, sentence} -> Parts.say(socket, :error, sentence)
    end
  end

  defp pressed(socket, card, %{"version" => version, "answer" => answer}) do
    case Press.read?(card, version) do
      true -> answer_card(socket, card, if(answer == "yes", do: :yes, else: :no))
      false -> socket |> Parts.say(:error, Press.changed_text()) |> read_card()
    end
  end

  defp answer_card(%{assigns: %{current_user: me}} = socket, card, answer) do
    with :ok <- ready_for(answer, socket.assigns),
         {:ok, _answered} <- Card.answer(card, answer, me) do
      assign(socket, :card, nil)
    else
      {:error, sentence} -> socket |> Parts.say(:error, sentence) |> read_card()
    end
  end

  # What a yes lets through lands on this page, when the answer is the person's own.
  defp ready_for(:no, _assigns), do: :ok

  defp ready_for(:yes, %{session: session, messages: messages, current_user: me} = assigns) do
    case {Open.locked(assigns), Enum.find(messages, &(&1.state == :working))} do
      {nil, %{} = working} -> Assistant.take_up(Open.document(session), working, me)
      {nil, nil} -> :ok
      {sentence, _working} -> {:error, sentence}
    end
  end

  defp no_model, do: gettext("The assistant can't answer on this site now.")

  defp shown(%{assigns: %{session: session}} = socket, part, id) do
    case Open.show(session, part, id) do
      :ok -> socket
      :gone -> Parts.say(socket, :error, gettext("This part is not in the draft any more."))
    end
  end

  # How many undo steps were made after the first one of the answer `id`, its own left out; nil when
  # the history has it no more.
  defp after_it(%{messages: messages, session: session}, id) do
    with %{step_ids: [first | _rest] = own} <- Enum.find(messages, &(&1.id == id)),
         {newer, [_first | _older]} <- Enum.split_while(session.past, &(&1.id != first)) do
      Enum.count(newer, &(&1.id not in own))
    else
      _gone -> nil
    end
  end

  defp taken_back(%{drafts: drafts} = message, draft_id, me) do
    case Enum.find(drafts, &(&1["draft_id"] == draft_id)) do
      %{"name" => _of_another} -> OtherDocument.take_back(message, draft_id, me)
      _the_open_page -> PageDetails.take_back(message, draft_id, me)
    end
  end

  defp undone(%{assigns: %{messages: messages, session: session}} = socket, id) do
    %{step_ids: [first | _rest]} = Enum.find(messages, &(&1.id == id))

    case Open.take_back(session, first) do
      {:ok, _session} ->
        Parts.say(socket, :info, gettext("What the assistant made is taken back."))

      {:error, sentence} when is_binary(sentence) ->
        Parts.say(socket, :error, sentence)

      _gone ->
        Parts.say(
          socket,
          :error,
          gettext("The draft moved on, so this can't be taken back here.")
        )
    end
  end

  ## Drawing

  @impl true
  def render(assigns) do
    assigns = assign(assigns, drawn(assigns))

    ~H"""
    <div
      id={@id}
      data-testid="assistant-tab"
      class="flex h-full min-h-full flex-col bg-(--pb-float) [:where(&)_p]:m-0"
    >
      <Head.head
        id={@id}
        editor={@editor}
        page?={@page?}
        standing={@standing}
        revisions={@revisions}
        saved={Open.saved(@session)}
        may_set?={@may_set?}
        clearable?={@clearable? and is_nil(@locked)}
        clears?={@sure == :clear}
        target={@myself}
      />

      <div
        id={"#{@id}-scroll"}
        tabindex="0"
        class="flex min-h-[160px] flex-1 flex-col-reverse overflow-y-auto overscroll-contain outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-(--pb-focus-line-3)"
      >
        <div class="mb-auto flex flex-col gap-3 p-3.5">
          <div
            :if={@read in [:loading, :reading]}
            data-testid="assistant-loading"
            class="flex flex-col gap-2"
          >
            <span class="sr-only">{gettext("Reading the talk.")}</span>
            <span class="h-14 w-4/5 animate-pulse self-end rounded-[12px] bg-(--pb-subtle)" />
            <span class="h-20 w-11/12 animate-pulse rounded-[12px] bg-(--pb-subtle)" />
          </div>

          <Talk.notice :if={match?({:refused, _sentence}, @read)} testid="assistant-refused">
            {elem(@read, 1)}
          </Talk.notice>

          <Talk.notice :if={@read == :failed} testid="assistant-refused">
            {gettext("The talk could not be read.")}
            <:way>
              <Parts.small id="assistant-again" click="again" target={@myself}>
                {gettext("Read it again")}
              </Parts.small>
            </:way>
          </Talk.notice>

          <%= if @read == :ok do %>
            <button
              :if={@more?}
              type="button"
              phx-click="earlier"
              phx-target={@myself}
              data-testid="assistant-earlier"
              class="self-center rounded-[20px] border border-(--pb-border) bg-(--pb-float) px-3 py-1.5 text-[11.5px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle) max-md:min-h-11"
            >
              {gettext("Show earlier")}
            </button>

            <Talk.empty :if={@messages == [] and match?({:ok, _model}, @standing)} page?={@page?} />

            <ol
              id={"#{@id}-talk"}
              class="m-0 flex list-none flex-col gap-3 p-0"
              aria-live="polite"
              aria-label={gettext("The talk with the assistant")}
            >
              <Talk.message
                :for={message <- @messages}
                :key={message.id}
                message={message}
                writer={writer(message, @names, @current_user)}
                about={@abouts[message.id]}
                revision={@numbers[message.id]}
                newest?={message.id == @newest}
                undo={undo(message, @session)}
                may_undo?={is_nil(@locked)}
                may_ask?={@form?}
                sure={@sure}
                budget={@budgets[message.id]}
                turns={@turns}
                writes={@writes}
                slow?={@slow != nil}
                may_stop?={@locked == nil}
                card={@card}
                page?={@page?}
                target={@myself}
              >
                <:answer :if={message.id == @question and @form?}>
                  <.box {assigns} />
                </:answer>
              </Talk.message>
            </ol>
          <% end %>
        </div>
      </div>

      <div
        :if={@read == :ok and (@held? or (@form? and is_nil(@question)))}
        class="flex flex-none flex-col gap-2 border-t border-(--pb-divider) px-3.5 pb-3.5 pt-3 [@media(max-height:760px)_or_(max-width:767px)]:pb-2.5 [@media(max-height:760px)_or_(max-width:767px)]:pt-2"
      >
        <Talk.missing
          :if={match?({:error, _why, _sentence}, @standing)}
          standing={@standing}
          person={@current_user}
          site_id={@site_id}
        />

        <Talk.notice :if={@locked && match?({:ok, _model}, @standing)} testid="assistant-held">
          {gettext("You see the talk here, and can't ask from this page now.")}
          {@locked}
        </Talk.notice>

        <.box :if={@form? and is_nil(@question)} {assigns} />
      </div>
    </div>
    """
  end

  defp box(assigns) do
    ~H"""
    <.live_component
      module={MishkaGervaz.Form.Web.Live}
      id={"#{@id}-ask-#{@round}"}
      resource={MishkaAutomation.AI.Builder.AskAssistant}
      current_user={@current_user}
      submit={:external}
      defaults={
        %{
          document: Map.put(Open.document(@session), :site_id, @site_id),
          about: @about,
          answers?: @question != nil,
          tab: @id,
          started?: @messages != [],
          notify: {__MODULE__, @id}
        }
      }
    />
    """
  end

  defp drawn(%{messages: messages, session: session} = assigns) do
    locked = Open.locked(assigns)
    newest = Enum.find(Enum.reverse(messages), &(&1.role == :assistant))
    working? = Enum.any?(messages, &(&1.state == :working))

    %{
      locked: locked,
      newest: newest && newest.id,
      question: if(match?(%{state: :asks}, newest), do: newest.id),
      form?: is_nil(locked) and not working? and match?({:ok, _model}, assigns.standing),
      about: Open.about(session, assigns.whole),
      page?: Open.page?(session),
      editor: Open.document(session).kind,
      held?: is_binary(locked) or not match?({:ok, _model}, assigns.standing),
      abouts: abouts(messages),
      numbers: numbers(messages, assigns.revisions),
      clearable?: messages != [] and not working?
    }
  end

  # An answer is about what the message before it is about.
  defp abouts(messages) do
    {abouts, _last} =
      Enum.map_reduce(messages, nil, fn
        %{role: :person} = said, _before -> {{said.id, said.about}, said.about}
        answer, asked -> {{answer.id, asked}, asked}
      end)

    for {id, %{"name" => _name} = about} <- abouts, into: %{}, do: {id, about}
  end

  # The newest revision has the number of all there are; the older ones count down from it.
  defp numbers(messages, revisions) do
    messages
    |> Enum.reverse()
    |> Enum.filter(&(revision(&1) == 1))
    |> Enum.with_index(fn answer, newer -> {answer.id, revisions - newer} end)
    |> Map.new()
  end

  defp writer(%{role: :assistant}, _names, _me), do: gettext("Assistant")
  defp writer(%{person_id: id}, _names, %{id: id} = me), do: People.shown(me, me)
  defp writer(%{person_id: id}, names, _me), do: get_in(names, [id, :name]) || gettext("Someone")

  # Whether the answer's change can be taken back: it is in the history, was taken back already, or
  # neither, since the history of the page that made it is gone: then the answer itself says it.
  defp undo(%{step_ids: [first | _rest]} = message, session) do
    cond do
      Enum.any?(session.past, &(&1.id == first)) -> :there
      Enum.any?(session.future, &(&1.id == first)) or message.taken_back -> :undone
      true -> :gone
    end
  end

  defp undo(_no_change, _session), do: nil
end
