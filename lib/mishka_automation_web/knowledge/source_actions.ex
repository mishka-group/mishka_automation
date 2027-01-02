# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Knowledge.SourceActions do
  @moduledoc """
  What the Knowledge page does with a source that captures by itself (#238, design board
  Knowledge, the source drawer), as the person on the page on the site they picked:

    * a row's press opens its drawer (`open/2`): What it keeps, Where it goes (memory, reach, cap,
      the last one, the next run), Last run and Last week, with Remove, Edit, Run it now and
      Close;
    * the switch turns it on or off (`switch/2`): off, it keeps nothing new;
    * Run it now (`run_now/2`) queues its job, or says it is off;
    * Remove asks first (`ask_remove/2`), keeps the notes, and its message has Undo
      (`remove/2`, `bring_back/2`).

  The drawer follows the source's broadcast while it is open (`heard/2`).

  ## Test ids

  `knowledge-source-drawer` with `knowledge-source-drawer-body` (`data-on`), `knowledge-source-last-run`,
  `knowledge-source-last-week`, `knowledge-source-remove`, `knowledge-source-edit`,
  `knowledge-source-run`, `knowledge-source-close`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.SiteClock

  alias MishkaAutomation.Knowledge.{SourceForm, Sources, Worth}
  alias MishkaAutomation.KnowledgeSource
  alias MishkaAutomationWeb.Knowledge.CaptureSection
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Windows}
  alias MishkaGervaz.Toast

  @drawer "knowledge-source-drawer"

  @doc "The id of the source drawer's window."
  @spec drawer_id() :: String.t()
  def drawer_id, do: @drawer

  @doc "Opens the drawer of source `id`, read as the person, with what it kept last week."
  @spec open(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open(socket, id) do
    case read(socket, id) do
      {:ok, source} ->
        socket
        |> assign(source_drawer: drawn(source))
        |> Windows.open(@drawer, :drawer)

      :error ->
        Toast.push(socket, :warn, gettext("This source is gone."))
    end
  end

  @doc "Reads the open drawer's source again when its row changed."
  @spec heard(Phoenix.LiveView.Socket.t(), KnowledgeSource.t()) :: Phoenix.LiveView.Socket.t()
  def heard(%{assigns: %{source_drawer: %{source: %{id: id}}}} = socket, %{id: id}) do
    case read(socket, id) do
      {:ok, %{archived_at: nil} = source} -> assign(socket, source_drawer: drawn(source))
      _gone -> socket |> assign(source_drawer: nil) |> Windows.close(@drawer)
    end
  end

  def heard(socket, _source), do: socket

  defp read(socket, id) do
    KnowledgeSource
    |> Ash.get(id,
      actor: socket.assigns.reader,
      tenant: socket.assigns.current_user.site_id,
      load: [:memory_name, memory: [:kind]]
    )
    |> case do
      {:ok, source} -> {:ok, source}
      {:error, _gone} -> :error
    end
  end

  defp drawn(source), do: %{source: source, week: Sources.last_week(source)}

  @doc "Turns source `id` on or off, and says so."
  @spec switch(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def switch(socket, id) do
    with {:ok, source} <- read(socket, id),
         {:ok, turned} <- write(socket, source, :turn, %{on: not source.on}) do
      case turned.on do
        true ->
          Toast.push(socket, :ok, gettext("\"{$name}\" is on again.", name: turned.name))

        false ->
          Toast.push(
            socket,
            :warn,
            gettext("\"{$name}\" is off. It keeps nothing new.", name: turned.name)
          )
      end
    else
      _refused -> Toast.push(socket, :error, gettext("It could not be done. Try again."))
    end
  end

  @doc "Runs source `id` now, or says it is off."
  @spec run_now(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def run_now(socket, id) do
    case read(socket, id) do
      {:ok, source} -> ran(socket, write(socket, source, :run_now, %{}))
      :error -> Toast.push(socket, :warn, gettext("This source is gone."))
    end
  end

  defp ran(socket, {:ok, ran}),
    do:
      Toast.push(
        socket,
        :info,
        gettext("\"{$name}\" is checking for something new.", name: ran.name)
      )

  defp ran(socket, {:error, error}),
    do: Toast.push(socket, :warn, MishkaAutomation.Knowledge.Capture.sentence(error))

  @doc "Asks \"Remove the source?\"; yes sends `knowledge_do_remove_source`."
  @spec ask_remove(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def ask_remove(socket, id) do
    case read(socket, id) do
      {:ok, source} ->
        confirm = [
          title: gettext("Remove the source \"{$name}\"?", name: source.name),
          body: gettext("It stops capturing. The notes it already made stay where they are."),
          tone: :danger,
          confirm_label: gettext("Remove it")
        ]

        Ask.ask(socket, confirm, source, "knowledge_do_remove_source", %{"id" => source.id})

      :error ->
        socket
    end
  end

  @doc "Removes source `id`; its message offers Undo."
  @spec remove(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def remove(socket, id) do
    with {:ok, source} <- read(socket, id),
         {:ok, removed} <- write(socket, source, :remove, %{}) do
      socket
      |> assign(source_drawer: nil)
      |> Windows.close(@drawer)
      |> Toast.push(:warn, gettext("The source \"{$name}\" was removed.", name: removed.name),
        undo: {:knowledge_source_back, removed.id}
      )
    else
      _refused -> Toast.push(socket, :error, gettext("It could not be done. Try again."))
    end
  end

  @doc "Brings removed source `id` back."
  @spec bring_back(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def bring_back(socket, id) do
    with {:ok, source} <- read(socket, id),
         {:ok, back} <- write(socket, source, :bring_back, %{}) do
      Toast.push(socket, :ok, gettext("The source \"{$name}\" is back.", name: back.name))
    else
      _refused -> Toast.push(socket, :error, gettext("It could not be undone. Try again."))
    end
  end

  defp write(socket, source, action, input) do
    source
    |> Ash.Changeset.for_update(action, input,
      actor: socket.assigns.reader,
      tenant: source.site_id
    )
    |> Ash.update()
    |> tap(fn
      {:error, error} ->
        Logger.info(
          "[mishka_automation] a source's #{action} was refused: " <>
            Raised.kinds(error)
        )

      _ok ->
        :ok
    end)
  end

  ## The drawer

  attr(:drawer, :map, required: true)
  attr(:settings?, :boolean, default: false)

  @doc "The drawer's body: what the source keeps, where it goes, its last run and last week."
  def drawer(assigns) do
    source = assigns.drawer.source
    assigns = assign(assigns, source: source, week: assigns.drawer.week, run: source.last_run)

    ~H"""
    <div
      class="flex flex-col gap-4"
      data-testid="knowledge-source-drawer-body"
      data-on={to_string(@source.on)}
    >
      <div class="flex flex-wrap gap-1.5">
        <span class={[
          "rounded-[20px] px-2.5 py-[3px] text-[10.5px] font-bold",
          (@source.on && "bg-[#edf7f1] text-[#177a53]") || "bg-[#f2f1ec] text-[#5c5a54]"
        ]}>
          {(@source.on && gettext("On")) || gettext("Off")}
        </span>
        <span class="rounded-[20px] bg-[#eef1fb] px-2.5 py-[3px] text-[10.5px] font-bold text-[#3d55b8]">
          {@source.memory_name}
        </span>
      </div>
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("What it keeps")}</h3>
        <p class="mt-1 text-[12.5px] font-medium leading-[1.55] text-[#5c5a54]">
          {keeps(@source)}
        </p>
      </section>
      <section>
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Where it goes")}</h3>
        <dl class="mt-2 grid grid-cols-[minmax(0,1fr)_auto] gap-x-4 gap-y-1.5 text-[12.5px]">
          <dt class="font-medium text-[#6f6d68]">{gettext("Memory")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]">{@source.memory_name}</dd>
          <dt class="font-medium text-[#6f6d68]">{gettext("Reaches")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]">{reaches(@source)}</dd>
          <dt class="font-medium text-[#6f6d68]">{gettext("At most")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]">
            {gettext(
              ".input {$count :number}\n.match $count\none {{1 note a day}}\n* {{{$count} notes a day}}",
              count: @source.cap
            )}
          </dd>
          <dt class="font-medium text-[#6f6d68]">{gettext("Last one")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]">
            {(@week.last_at && SiteClock.full(@week.last_at, @source)) || gettext("nothing yet")}
          </dd>
          <dt class="font-medium text-[#6f6d68]">{gettext("Next run")}</dt>
          <dd class="m-0 font-semibold text-[#17161a]">{next(@source)}</dd>
        </dl>
      </section>
      <section data-testid="knowledge-source-last-run">
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Last run")}</h3>
        <ul class="mt-2 flex list-none flex-col gap-2 p-0">
          <li :for={{text, note, tone} <- last_run(@source)} class="flex items-start gap-2.5">
            <span class={["mt-[5px] size-2 flex-none rounded-full", dot(tone)]}></span>
            <span>
              <span class="block text-[12.5px] font-bold text-[#17161a]">{text}</span>
              <span :if={note} class="block text-[11.5px] font-medium text-[#6f6d68]">
                {note}
                <CaptureSection.page_size sentence={note} may?={@settings?} />
              </span>
            </span>
          </li>
        </ul>
      </section>
      <section data-testid="knowledge-source-last-week">
        <h3 class="m-0 text-[13px] font-bold text-[#17161a]">{gettext("Last week")}</h3>
        <ul class="mt-2 flex list-none flex-col gap-2 p-0">
          <li :for={{text, note, tone} <- last_week(@week)} class="flex items-start gap-2.5">
            <span class={["mt-[5px] size-2 flex-none rounded-full", dot(tone)]}></span>
            <span>
              <span class="block text-[12.5px] font-bold text-[#17161a]">{text}</span>
              <span :if={note} class="block text-[11.5px] font-medium text-[#6f6d68]">{note}</span>
            </span>
          </li>
        </ul>
      </section>
    </div>
    """
  end

  attr(:drawer, :map, required: true)

  @doc "The drawer's buttons: Remove, Edit, Run it now and Close."
  def drawer_actions(assigns) do
    ~H"""
    <button
      type="button"
      phx-click="knowledge_remove_source"
      phx-value-id={@drawer.source.id}
      class="h-10 cursor-pointer rounded-[11px] border border-[#f0d5dc] bg-white px-3.5 text-[12.5px] font-bold text-[#a23a52] hover:bg-[#fbeef1]"
      data-testid="knowledge-source-remove"
    >
      {gettext("Remove")}
    </button>
    <span class="flex-auto"></span>
    <button
      type="button"
      phx-click="knowledge_edit_source"
      phx-value-id={@drawer.source.id}
      class="h-10 cursor-pointer rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6]"
      data-testid="knowledge-source-edit"
    >
      {gettext("Edit")}
    </button>
    <button
      type="button"
      phx-click="knowledge_run_source"
      phx-value-id={@drawer.source.id}
      class="h-10 cursor-pointer rounded-[11px] border border-[#ecebe6] bg-white px-3.5 text-[12.5px] font-bold text-[#3a382f] hover:bg-[#faf9f6] phx-click-loading:opacity-60"
      data-testid="knowledge-source-run"
    >
      {gettext("Run it now")}
    </button>
    <button
      type="button"
      phx-click={Windows.ask_close(drawer_id())}
      class="inline-flex h-10 cursor-pointer items-center rounded-[11px] border-0 bg-[linear-gradient(140deg,#625ee0,#4f4bcc)] px-[18px] text-[13px] font-bold text-white"
      data-testid="knowledge-source-close"
    >
      {gettext("Close")}
    </button>
    """
  end

  @doc "What a source keeps, as its drawer says it."
  @spec keeps(KnowledgeSource.t()) :: String.t()
  def keeps(%{kind: "crawl", depth: depth} = source),
    do:
      gettext(
        "Pages of {$address}: {$depth}. Each one goes through the same steps as a note you add by hand: read, clean, summarize, tag, embed.",
        address: source.name,
        depth: depth_text(depth)
      )

  def keeps(%{kind: "feed"} = source),
    do:
      gettext(
        "The entries of the feed {$address}. Each one goes through the same steps as a note you add by hand: read, clean, summarize, tag, embed.",
        address: source.name
      )

  def keeps(%{kind: "folder"} = source),
    do:
      gettext(
        "The files of {$folder}: PDF, text, Markdown and spreadsheets, at most 20 MB each. Each one goes through the same steps as a note you add by hand.",
        folder: source.name
      )

  def keeps(%{kind: "chat_room"} = source) do
    since =
      case source.told_at do
        nil -> gettext("The room is not told yet, so nothing is kept.")
        at -> gettext("The room was told on {$at}.", at: SiteClock.full(at, source))
      end

    Enum.join([kept_of_room(source), from_whom(source), since], " ")
  end

  def keeps(source),
    do:
      gettext(
        "What {$name} finds. Each one goes through the same steps as a note you add by hand.",
        name: source.name
      )

  defp kept_of_room(%{keeps: :marked, name: name}),
    do: gettext("What people mark with \"keep\" for the bot in {$room}.", room: name)

  defp kept_of_room(%{keeps: :links, name: name}),
    do: gettext("The pages behind the links people post in {$room}.", room: name)

  defp kept_of_room(%{name: name}),
    do: gettext("Every message the bot hears in {$room}.", room: name)

  defp from_whom(%{whose: :everybody}), do: gettext("From everybody there.")
  defp from_whom(_linked), do: gettext("Only from people who linked their account of the site.")

  defp depth_text(depth) do
    Enum.find_value(SourceForm.depth_options(), "", fn {label, value} ->
      if value == Atom.to_string(depth), do: String.downcase(label)
    end)
  end

  defp reaches(%{memory: %{kind: :project}}), do: gettext("The project")
  defp reaches(%{memory: %{kind: :shared}}), do: gettext("The site, after a person says yes")
  defp reaches(_source), do: gettext("Only the person who added it")

  defp next(%{on: false}), do: gettext("Off, it runs again once it is on")
  defp next(%{next_run_at: nil}), do: gettext("not planned")
  defp next(%{next_run_at: at} = source), do: SiteClock.full(at, source)

  defp last_run(%{last_run_at: nil}),
    do: [
      {gettext("It has not run yet"),
       gettext("It runs at its next time, or now with Run it now."), :mute}
    ]

  defp last_run(%{last_run: %{"sentence" => sentence} = run} = source),
    do: [
      {could_not(run, source), sentence <> " · " <> SiteClock.full(source.last_run_at, source),
       :bad}
    ]

  defp last_run(%{last_run: run} = source) do
    found = Map.get(run, "found", 0)
    kept = Map.get(run, "kept", 0)

    [
      {gettext("{$found} found, {$kept} new kept", found: found, kept: kept),
       SiteClock.full(source.last_run_at, source), :ok},
      line(run, "changed", :ok, &gettext("{$count} changed, kept as a new version", count: &1)),
      line(
        run,
        "unchanged",
        :mute,
        &gettext("{$count} the same as before, not kept again", count: &1)
      ),
      line(
        run,
        "waiting",
        :warn,
        &gettext("{$count} wait for the next day: the day's cap was reached", count: &1)
      ),
      line(
        run,
        "gone",
        :mute,
        &gettext("{$count} gone from the site; their notes stay", count: &1)
      ),
      line(
        run,
        "refused",
        :mute,
        &gettext("{$count} not read: robots.txt, another site or noindex", count: &1)
      ),
      left_out(run),
      line(run, "failed", :bad, &gettext("{$count} could not be read", count: &1))
    ]
    |> Enum.reject(&is_nil/1)
  end

  # "4 left out, not worth keeping: 3 × an error page, 1 × next to no words".
  defp left_out(%{"left_out" => left_out}) when left_out != %{} do
    reasons =
      left_out
      |> Enum.sort_by(&{-elem(&1, 1), elem(&1, 0)})
      |> Enum.map_join(", ", fn {why, count} -> "#{count} × #{Worth.text(why)}" end)

    {gettext("{$count} left out, not worth keeping",
       count: left_out |> Map.values() |> Enum.sum()
     ), reasons, :mute}
  end

  defp left_out(_run), do: nil

  defp could_not(%{"tries" => _tries}, %{on: true, next_run_at: %DateTime{} = at} = source),
    do:
      gettext("It could not be read, it tries again at {$time}",
        time: SiteClock.text(at, "%H:%M", source)
      )

  defp could_not(_run, _source), do: gettext("It could not run")

  defp line(run, key, tone, text) do
    case Map.get(run, key, 0) do
      count when is_integer(count) and count > 0 -> {text.(count), nil, tone}
      _none -> nil
    end
  end

  defp last_week(%{kept: 0, held: 0, failed: 0}),
    do: [{gettext("Nothing yet"), gettext("Nothing was kept over the last seven days."), :mute}]

  defp last_week(week) do
    [
      {gettext(
         ".input {$count :number}\n.match $count\none {{1 was kept}}\n* {{{$count} were kept}}",
         count: week.kept
       ), nil, :ok},
      week.held > 0 &&
        {gettext(
           ".input {$count :number}\n.match $count\none {{1 was held back}}\n* {{{$count} were held back}}",
           count: week.held
         ), gettext("It looked private, so it asks a person"), :warn},
      week.failed > 0 &&
        {gettext(
           ".input {$count :number}\n.match $count\none {{1 could not be kept}}\n* {{{$count} could not be kept}}",
           count: week.failed
         ), nil, :bad}
    ]
    |> Enum.filter(& &1)
  end

  defp dot(:ok), do: "bg-[#1f9d6b]"
  defp dot(:warn), do: "bg-[#d79a1e]"
  defp dot(:bad), do: "bg-[#c4506a]"
  defp dot(_mute), do: "bg-[#bdbab3]"
end
