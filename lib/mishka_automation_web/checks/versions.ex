# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Versions do
  @moduledoc """
  "Prompt versions" (#41, #339, design board Checks): the versions of one step's prompt
  (`MishkaAutomation.Learning.Prompts`), each with how many of its workflow's examples passed, a dark
  mark where the live version stands, and how far it came: its examples, in shadow, on a share of runs, live. A press
  opens what it changed. Nothing goes live here: a publish is a person's, on the workflow's own page.

  A version that went live without running in shadow or on a share of runs shows those two as passed
  over.

  It is a section of Checks and learning (`MishkaAutomationWeb.Checks.Section`) and reads `prompt`
  (`workflow:step`, the one published last when it names none) and `versions` (`all` for every one)
  from the address.

  ## Test ids

  `checks-versions`, `checks-versions-<pick|sites|role|empty|error|loading|more|foot>`, each
  `checks-version` (`data-number`, `data-state`) with its `checks-version-<count|mark|track|says>`, and in the
  drawer `checks-version-<drawer|lines|others|evals>`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Learning.{PromptPick, Prompts}
  alias MishkaAutomation.{People, Topics}
  alias MishkaAutomationWeb.Checks.Section
  alias MishkaAutomationWeb.{Components, Routes, SidebarMenu, UIAdapter}
  alias MishkaAutomationWeb.Live.Refresh
  alias MishkaAutomationWeb.Trust.When
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @drawer "checks-version-drawer"
  @few 4
  @all 200

  @pills %{
    draft: %{bg: "bg-[#f2f1ec]", fg: "text-[#5c5a54]", dot: "bg-[#8a877f]"},
    examples: %{
      bg: "bg-[#f2f1fc]",
      fg: "text-[#4f4bcc]",
      dot: "bg-[#5b57d6]",
      pulse: "mk-pulse-i"
    },
    stopped: %{bg: "bg-[#fbeaee]", fg: "text-[#a3324a]", dot: "bg-[#c8455f]"},
    live: %{bg: "bg-[#e7f5ed]", fg: "text-[#1d7a4c]", dot: "bg-[#2f9e68]"},
    replaced: %{bg: "bg-[#f2f1ec]", fg: "text-[#6f6d68]", dot: "bg-[#b9b6ad]"}
  }

  @doc "What it follows beside the page's own: the workflows of the site, and the runs of their examples."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id), do: Topics.workflows(site_id) ++ Topics.eval_runs(site_id)

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, read: nil, open: nil, failed?: false, asked: nil, refresh_due: nil)}

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(%{context: context} = assigns, socket) do
    new_socket =
      socket
      |> assign(id: assigns.id, context: context, reads?: reads?(context.actor))
      |> first()

    {:ok, new_socket}
  end

  defp reads?(actor),
    do:
      AccessPermissions.match?(actor, %{},
        permissions: SidebarMenu.permissions("automation.workflows")
      )

  # The first read, and one more when the address names another prompt or asks for every version.
  defp first(%{assigns: %{reads?: true, context: %{site_id: id} = context}} = socket)
       when is_binary(id) do
    asked = Map.take(context.params, ["prompt", "versions"])

    another? = socket.assigns[:started?] == true and socket.assigns.asked != asked
    new_socket = assign(socket, :asked, asked)

    case another? do
      true -> Refresh.refresh(new_socket, &read/1, now: true)
      false -> Section.first(new_socket, &read/1)
    end
  end

  defp first(socket), do: socket

  defp read(%{assigns: %{context: %{actor: actor, params: params}}}) do
    limit = if params["versions"] == "all", do: @all, else: @few

    fn ->
      prompts = Prompts.prompts(actor)
      picked = Enum.find(prompts, &(&1.id == params["prompt"])) || List.first(prompts)
      Map.merge(%{prompts: prompts, picked: picked}, versions(picked, actor, limit))
    end
  end

  defp versions(nil, _actor, _limit), do: %{versions: [], more?: false}

  defp versions(prompt, actor, limit) do
    {versions, more?} =
      prompt |> Prompts.workflow(actor) |> Prompts.versions(prompt.step_id, limit)

    %{versions: versions, more?: more?}
  end

  ## What it hears

  defp heard(%{assigns: %{started?: true}} = socket, {:moved, topics}) do
    case Section.moved?(topics, topics(socket.assigns.context.site_id)) do
      true -> Refresh.refresh(socket, &read/1)
      false -> socket
    end
  end

  defp heard(%{assigns: %{refresh_due: due}} = socket, :refresh_due) when is_reference(due),
    do: Refresh.due(socket, &read/1)

  defp heard(socket, _message), do: socket

  @impl true
  def handle_async(:refresh, {:ok, read}, socket) do
    new_socket =
      socket
      |> assign(read: read, failed?: false)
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

  @impl true
  def handle_event("retry", _params, socket),
    do: {:noreply, socket |> assign(:failed?, false) |> Refresh.refresh(&read/1, now: true)}

  def handle_event("open", %{"number" => number}, socket) do
    open = Enum.find(socket.assigns.read.versions, &(to_string(&1.number) == number))
    if open, do: Section.drawer(@drawer)
    {:noreply, assign(socket, :open, open)}
  end

  ## Drawing

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        one_site?: is_binary(assigns.context.site_id),
        live: assigns.read && Enum.find(assigns.read.versions, &(&1.state == :live)),
        picked: assigns.read && assigns.read.picked
      )

    ~H"""
    <div id="prompt-versions" class="scroll-mt-20">
      <Section.card data-testid="checks-versions">
        <Section.head title={gettext("Prompt versions")}>
          <:sub>
            {gettext(
              "Each time a step's prompt changed, with what its examples said. A person publishes it."
            )}
          </:sub>
          <div
            :if={@picked}
            class={[
              "relative w-[230px] max-[640px]:w-full [&_label]:sr-only [&_[data-role=gervaz-field-error]]:hidden [&_form]:m-0 [&_.grid]:block [&_.grid]:gap-0",
              "[&_input]:h-[34px] [&_input]:rounded-[11px] [&_input]:border-[#ecebe6] [&_input]:text-xs [&_input]:font-semibold [&_input]:text-[#3a382f]"
            ]}
            data-testid="checks-versions-pick"
          >
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id="checks-prompt-pick-form"
              resource={PromptPick}
              current_user={@context.actor}
              submit={:external}
              defaults={%{prompt: @picked.id, prompts: choices(@read.prompts)}}
            />
          </div>
        </Section.head>

        <.line :if={!@one_site?} testid="checks-versions-sites">
          {gettext("A prompt is one site's own. Pick a site at the top to see its versions.")}
        </.line>
        <.line :if={@one_site? and !@reads?} testid="checks-versions-role">
          {gettext("A prompt belongs to a workflow, and your role does not open Workflows.")}
        </.line>

        <div :if={@one_site? and @reads?} class="mt-[13px]" aria-busy={is_nil(@read) && "true"}>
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
          <.line :if={@read && !@picked} testid="checks-versions-empty">
            {gettext("No live workflow has a step that asks a model yet.")}
          </.line>
          <ul :if={@picked} class="m-0 flex list-none flex-col gap-2 p-0">
            <li :for={version <- @read.versions}>
              <.version version={version} live={@live} site_id={@context.site_id} myself={@myself} />
            </li>
          </ul>
          <.link
            :if={@read && @read.more?}
            patch={Section.path(@context, %{"versions" => "all"}) <> "#prompt-versions"}
            class="mt-2.5 inline-flex text-[12px] font-bold text-[#4f4bcc] no-underline hover:underline"
            data-testid="checks-versions-more"
          >
            {gettext("Show the older ones")}
          </.link>
          <p
            :if={@live && @live.evals}
            class="m-0 mt-3 flex items-center gap-2 text-[11.5px] font-medium text-[#6f6d68]"
            data-testid="checks-versions-foot"
          >
            <span class="h-3 w-[3px] flex-none rounded-full bg-[#17161a]"></span>
            {gettext("where the live version stands: {$passing} of {$of}",
              passing: @live.evals["passing"],
              of: @live.evals["cases"]
            )}
          </p>
        </div>
      </Section.card>

      <Windows.drawer
        id="checks-version-drawer"
        title={(@open && title(@open, @picked)) || gettext("Version")}
        sub={@open && @picked && @picked.workflow}
        icon="clock"
        ui={UIAdapter}
      >
        <.details :if={@open} version={@open} live={@live} site_id={@context.site_id} />
        <:actions>
          <Components.action_button phx-click={Windows.ask_close("checks-version-drawer")}>
            {gettext("Close")}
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
        "mk-card flex w-full cursor-pointer flex-col gap-2 rounded-xl border bg-white px-3.5 py-3 text-start",
        (@version.state == :examples && "border-[#c3c1f0]") || "border-[#ecebe6]"
      ]}
      data-testid="checks-version"
      data-number={@version.number}
      data-state={@version.state}
    >
      <span class="flex w-full flex-wrap items-center gap-x-3 gap-y-1.5">
        <span class="text-[13px] font-bold text-[#17161a]">v{@version.number}</span>
        <.count version={@version} live={@live} />
        <.track state={@version.state} tried?={is_map(@version.evals)} />
        <Components.pill entry={pill(@version)} class="ms-auto" />
      </span>
      <span
        class="text-[12px] font-medium leading-[1.5] text-[#5c5a54] [overflow-wrap:anywhere]"
        data-testid="checks-version-says"
      >
        {says(@version, @site_id)}
      </span>
    </button>
    """
  end

  attr(:version, :map, required: true)
  attr(:live, :map, default: nil)

  defp count(%{version: %{evals: nil}} = assigns) do
    ~H"""
    <span class="text-[11.5px] font-medium text-[#8a877f]" data-testid="checks-version-count">
      {gettext("no example asked")}
    </span>
    """
  end

  defp count(assigns) do
    ~H"""
    <span class="flex min-w-[150px] flex-1 items-center gap-2 max-[640px]:order-last max-[640px]:w-full max-[640px]:flex-none">
      <span class="relative h-1.5 flex-1 rounded-full bg-[#f2f1ec]">
        <span
          class={[
            "absolute inset-y-0 start-0 rounded-full",
            (@version.state == :stopped && "bg-[#c8455f]") || "bg-[#5b57d6]"
          ]}
          style={"width: #{share(@version.evals)}%"}
        ></span>
        <span
          :if={@live && @live.evals}
          class="absolute -top-[3px] h-3 w-[3px] rounded-full bg-[#17161a]"
          style={"inset-inline-start: calc(#{share(@live.evals)}% - 3px)"}
          title={gettext("where the live version stands")}
          data-testid="checks-version-mark"
        ></span>
      </span>
      <span
        class="whitespace-nowrap text-[12px] font-bold text-[#3a382f]"
        data-testid="checks-version-count"
      >
        {passed(@version.evals)}
      </span>
    </span>
    """
  end

  attr(:state, :atom, required: true)
  attr(:tried?, :boolean, required: true)

  defp track(assigns) do
    assigns = assign(assigns, :dots, dots(assigns.state, assigns.tried?))

    ~H"""
    <span class="flex items-center gap-1" data-testid="checks-version-track">
      <span
        :for={{name, class, said} <- @dots}
        class={["h-2 w-2 rounded-full", class]}
        title={"#{name}: #{said}"}
      >
        <span class="sr-only">{name}: {said}.</span>
      </span>
    </span>
    """
  end

  defp dots(state, tried?) do
    [
      dot(gettext("Examples"), examples(state, tried?)),
      dot(gettext("Shadow"), later(state)),
      dot(gettext("A share of runs"), later(state)),
      dot(gettext("Live"), if(state in [:live, :replaced], do: :reached, else: :ahead))
    ]
  end

  defp examples(:examples, _tried?), do: :now
  defp examples(:stopped, _tried?), do: :stopped
  defp examples(_state, true), do: :reached
  defp examples(:draft, false), do: :ahead
  defp examples(_published, false), do: :over

  # Shadow and a share of runs are not built, so no version was ever there.
  defp later(state) when state in [:live, :replaced], do: :over
  defp later(_not_live), do: :ahead

  defp dot(name, :reached), do: {name, "bg-[#2f9e68]", gettext("reached")}
  defp dot(name, :now), do: {name, "mk-pulse-i bg-[#5b57d6]", gettext("now")}
  defp dot(name, :stopped), do: {name, "bg-[#c8455f]", gettext("stopped here")}
  defp dot(name, :over), do: {name, "border border-[#cfccc3] bg-white", gettext("passed over")}
  defp dot(name, :ahead), do: {name, "bg-[#e4e2db]", gettext("not yet")}

  attr(:version, :map, required: true)
  attr(:live, :map, default: nil)
  attr(:site_id, :string, required: true)

  defp details(assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="checks-version-drawer">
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
          {gettext("No example was asked before it was published.")}
        </p>
        <Components.drawer_note
          :for={why <- (@version.evals && @version.evals["why"]) || @version.why}
          tone={if @version.state == :stopped, do: :danger, else: :info}
          class="mt-2"
        >
          {why}
        </Components.drawer_note>
      </Components.drawer_section>
      <Components.drawer_section :if={published?(@version)} title={gettext("Since then")}>
        <Components.drawer_rows rows={[
          {gettext("Published"), When.title(@version.at, @site_id)},
          {gettext("Published by"), person(@version.by)},
          {gettext("Runs"), to_string(@version.runs)}
        ]} />
      </Components.drawer_section>
    </div>
    """
  end

  ## Words

  defp choices(prompts), do: Enum.map(prompts, &{"#{&1.step} · #{&1.workflow}", &1.id})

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
  defp state(%{state: :stopped}), do: gettext("Not promoted")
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

  defp stands(%{state: :examples}, _site_id), do: gettext("Its examples are asked now.")
  defp stands(%{evals: nil}, _site_id), do: gettext("Written, and used by no run yet.")
  defp stands(%{why: [_one | _more] = why}, _site_id), do: Enum.join(why, " ")

  defp stands(_tried, _site_id),
    do: gettext("Its examples are fine with it. A person publishes it.")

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
  defp person(user), do: People.display(user)
end
