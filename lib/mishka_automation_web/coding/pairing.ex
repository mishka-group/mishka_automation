# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Coding.Pairing do
  @moduledoc """
  Pairing a machine from a page (#40, #71): the window "Pair a machine", the drawer that shows the
  new code once with the command to run, and what both pages do with them.

  A page keeps `pairing` (the defaults of an open window, or nil) and `new_code` (what the drawer
  shows, or nil; `shown/2`). The code is in the socket only while the drawer is open: closing it
  drops the code, and nothing can read it again, so "Show the command" makes a new one.

  For a machine whose agent a person starts, the drawer is numbered steps (`steps/1`), from the key to the
  first task; what a step copies is only what goes in the terminal, the file or the agent. They say first
  whose key the agent must use, since a machine that has an owner is paired by nobody else's agent. Once the
  code was used the drawer says so by itself (`heard/2`), with the way to the machine.

  For a runner it is one command, and once a runner is released (`MishkaAutomation.Coding.Machines.Download`)
  the steps from its download to its start.

  ## Test ids

  `coding-pair-window`, `coding-pair-save`, `coding-code-drawer`, `coding-code`, `coding-command`,
  `coding-key-command`, `coding-login`, `coding-tell`, `coding-work`, each `coding-step`,
  `coding-download`, `coding-unpack`, `coding-start`, `coding-guide`, `coding-runner-later`,
  `coding-code-copy`, `coding-code-open`, `coding-code-close`, `coding-key-note`, `coding-owner`,
  `coding-paired`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Coding.Machines.{Download, PairForm}
  alias MishkaAutomation.CodingMachine
  alias MishkaAutomation.Hub
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Plugins
  alias MishkaAutomationWeb.{Components, Pickers, Routes, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.{LivePage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.JS

  @window "coding-pair-window"
  @drawer "coding-code-drawer"
  # The address of the hub with the tools of a coding agent.
  @group "dev"

  @doc "What a page starts with."
  @spec attach(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def attach(socket), do: assign(socket, pairing: nil, new_code: nil)

  @doc "Opens the window for a machine of `kind`, whose owner is the person on the page."
  @spec open(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open(%{assigns: %{current_user: user}} = socket, kind) do
    socket
    |> assign(
      :pairing,
      user |> defaults(kind) |> Map.merge(%{kind: kind, server: holder(user, kind)})
    )
    |> Windows.open(@window)
  end

  # The name of the server runner of the person's site, nil for none or for All sites, where the site is not known.
  defp holder(_user, "server"), do: nil
  defp holder(%{site_id: nil}, _kind), do: nil

  defp holder(%{site_id: site_id} = user, _kind) do
    CodingMachine
    |> Ash.Query.for_read(:list, %{}, actor: user, tenant: site_id)
    |> Ash.Query.filter(kind == :server)
    |> Ash.read_one!()
    |> then(&(&1 && to_string(&1.name)))
  end

  defp defaults(user, "server"),
    do: Map.merge(%{name: gettext("Server runner"), at_once: 6}, place(user))

  defp defaults(user, _kind), do: user |> place() |> Map.put(:owner_id, user.id)

  # A master on All sites picks the site first, so nothing of one is offered.
  defp place(%{site_id: nil}), do: %{}

  defp place(%{site_id: site_id} = user) do
    case Pickers.default_project(user, site_id) do
      nil -> %{project_ids: []}
      project -> %{project_ids: [project.id]}
    end
    |> Map.merge(%{site_id: site_id, wait_hours: Coding.settings(site_id).wait})
  end

  @doc "The machine was made: the window closes and the drawer shows its code."
  @spec made(Phoenix.LiveView.Socket.t(), CodingMachine.t()) :: Phoenix.LiveView.Socket.t()
  def made(socket, machine) do
    socket
    |> cancelled()
    |> show(machine)
    |> Toast.push(
      :ok,
      gettext("\"{$name}\" is waiting for its first call.", name: machine.name)
    )
  end

  @doc "The window was closed."
  @spec cancelled(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def cancelled(socket), do: socket |> Windows.close(@window) |> assign(:pairing, nil)

  @doc "Opens the drawer over the new code of `machine`, in its metadata."
  @spec show(Phoenix.LiveView.Socket.t(), CodingMachine.t()) :: Phoenix.LiveView.Socket.t()
  def show(%{assigns: %{current_user: user}} = socket, machine) do
    new_code =
      machine |> shown(machine.__metadata__.code) |> Map.put(:owner, owner(machine, user))

    socket
    |> assign(:new_code, new_code)
    |> Windows.open(@drawer, :drawer)
  end

  # Whose agent alone may use the code, by name; nil for a shared machine.
  defp owner(%{owner_id: nil}, _user), do: nil

  defp owner(machine, user) do
    %{owner_text: name} =
      Ash.load!(machine, :owner_text, actor: user, tenant: machine.site_id, authorize?: false)

    %{name: name, me?: machine.owner_id == user.id}
  end

  @doc """
  The page heard `message`: once the machine of the open drawer is paired its code is worth nothing, so the
  drawer drops it and says who was paired.
  """
  @spec heard(Phoenix.LiveView.Socket.t(), Phoenix.Socket.Broadcast.t()) ::
          Phoenix.LiveView.Socket.t()
  def heard(%{assigns: %{new_code: %{id: id} = new_code}} = socket, %{
        payload: %{data: %CodingMachine{id: id, paired_at: %DateTime{}}}
      }),
      do: assign(socket, :new_code, Map.merge(new_code, %{code: nil, tell: nil, paired?: true}))

  def heard(socket, _message), do: socket

  @doc "Closes the drawer and forgets the code."
  @spec done(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def done(socket), do: socket |> Windows.close(@drawer) |> assign(:new_code, nil)

  @doc """
  What the drawer shows of `machine` and its clear `code`: the `command` to run, `where` it goes,
  `key?`, whether the person makes a key for it first, `login`, what signs it in with the browser
  (`connect/1`), its `agent`, `server`, what the site is called there, and `tell`, the words that is told after
  that, nil for a runner. The words stand apart, since a command may be a whole file. `release` is the runner to
  download first (`MishkaAutomation.Coding.Machines.Download`), nil for an agent and while none is released.
  """
  @spec shown(CodingMachine.t(), String.t()) :: map()
  def shown(machine, code) do
    origin = machine.site_id |> Facts.origin() |> String.trim_trailing("/")

    Map.merge(
      %{
        id: machine.id,
        name: to_string(machine.name),
        kind: machine.kind,
        code: code,
        owner: nil,
        paired?: false,
        release: if(machine.kind != :mcp, do: Download.released())
      },
      command(machine, origin, code)
    )
  end

  @doc """
  What adds the hub of `site_id` to the first agent a person starts: its `command`, `where` that goes,
  `key?`, whether it takes a key from `MISHKA_MCP_KEY`, and `login`, the command that signs it in, nil when
  it needs none; nil with no site or no such agent.

  An agent signs in with the browser only where agents may register themselves, which a site has
  off until somebody turns it on (`MishkaAutomation.Hub.Settings.registration?/1`).
  """
  @spec connect(String.t() | nil) :: map() | nil
  def connect(nil), do: nil

  def connect(site_id) do
    address = site_id |> Facts.origin() |> Facts.address(@group)

    :coding_agents
    |> Plugins.all()
    |> Enum.filter(&(:pull in &1.info().ways))
    |> Enum.find_value(&connect(&1, address, site_id))
  end

  defp command(%{kind: :mcp, site_id: site_id} = machine, origin, code) do
    with {:ok, module} <- Plugins.fetch(:coding_agents, machine.agent),
         %{} = line <- connect(module, Facts.address(origin, @group), site_id) do
      Map.merge(line, %{
        tell: tell(code, server(site_id)),
        agent: module.info().label,
        server: server(site_id)
      })
    else
      _gone ->
        %{
          command: nil,
          where: nil,
          key?: false,
          login: nil,
          tell: tell(code, server(site_id)),
          agent: gettext("the agent"),
          server: server(site_id)
        }
    end
  end

  defp command(_runner, origin, code) do
    %{
      command: "mishka-runner pair --site #{origin} --code #{code}",
      where: gettext("Install the runner first, then:"),
      key?: false,
      login: nil,
      tell: nil,
      agent: nil,
      server: nil
    }
  end

  # What the site is called in the settings of the agent, as the hub's own lines name it.
  defp server(site_id), do: Hub.Connect.client_name(site_id, @group)

  # An agent looks its tools up by their server, so it finds none for a sentence that names no server.
  defp tell(code, server),
    do:
      gettext("Pair this machine with the code {$code} on the {$server} server.",
        code: code,
        server: server
      )
      |> copied()

  # What is copied goes without the marks that keep a value's own writing direction.
  defp copied(text), do: String.replace(text, ["\u2068", "\u2069"], "")

  defp connect(module, address, site_id) do
    registration? = Hub.Settings.registration?(site_id)

    setup = %{
      address: address,
      name: server(site_id),
      way: if(registration?, do: :browser, else: :key),
      registration?: registration?
    }

    # With a key the lines after the first are other places for the same thing.
    case Enum.split_with(module.connect(setup), &(!&1[:note])) do
      {[%{text: text} = line | others], notes} ->
        %{
          command: text,
          where: line[:sub] || line.title,
          key?: not registration?,
          login: if(registration?, do: List.first(others)[:text]),
          notes: Enum.map(notes, & &1.text)
        }

      _no_line ->
        nil
    end
  end

  attr(:class, :any, default: nil)

  @doc "Where the key of a command is made, for a site whose agents don't sign in with the browser."
  def key_note(assigns) do
    assigns = assign(assigns, group: @group, variable: Hub.Connect.key_variable())

    ~H"""
    <p
      class={["m-0 text-[11.5px] font-bold leading-[1.55]", @class]}
      data-testid="coding-key-note"
    >
      {gettext(
        "It needs a key of its own that may change things: make it with Read only off, and set it on the machine as {$name} before this.",
        name: @variable
      )}
      <.link navigate={Routes.hub_mcp_path(@group)} class="text-inherit underline">
        {gettext("Make a key for it in the hub")}
      </.link>
    </p>
    """
  end

  attr(:pairing, :map, default: nil)
  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)

  @doc "The window \"Pair a machine\", while `pairing` holds its defaults."
  def window(assigns) do
    assigns = assign(assigns, form_id: "coding-pair-form-#{assigns.round}", resource: PairForm)

    ~H"""
    <UIAdapter.window
      :if={@pairing}
      id="coding-pair-window"
      icon="laptop"
      title={gettext("Pair a machine")}
      sub={
        gettext(
          "The machine calls this site, never the other way. It ends with a code that works once."
        )
      }
      request_close={Windows.ask_close("coding-pair-window")}
      class="sm:w-[min(760px,calc(100vw-48px))]"
      steady
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@pairing}
        notify_dirty
      />
      <p
        :if={@pairing.kind != "server"}
        class="m-0 mt-3 text-[11.5px] font-medium text-[#6f6d68]"
        data-testid="coding-pair-server"
      >
        {server_line(@pairing.server)}
      </p>
      <:footer>
        <span class="min-w-0 flex-1 basis-[220px] text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "The code ends in 10 minutes. Nothing runs on the machine until its agent or runner has used it."
          )}
        </span>
        <Components.action_button phx-click={Windows.ask_close("coding-pair-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="coding-pair-save"
        >
          {gettext("Make the pairing code")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end

  defp server_line(nil),
    do:
      gettext(
        "A site has one server runner, the first row of \"Where agents run\". It is paired from there."
      )

  defp server_line(name),
    do:
      gettext(
        "A site has one server runner, and the row \"{$name}\" holds its place. To pair another, unpair that one on its page.",
        name: name
      )

  attr(:new_code, :map, default: nil)
  attr(:here, :string, default: nil, doc: "the machine whose page this is: no way to open it")

  @doc "The drawer that shows a new code once, with the command to run and what happens next."
  def drawer(assigns) do
    ~H"""
    <UIAdapter.drawer
      id="coding-code-drawer"
      title={title(@new_code)}
      sub={sub(@new_code)}
      icon="laptop"
      request_close={JS.push("coding_code_done")}
      data-testid="coding-code-drawer"
    >
      <div
        :if={@new_code && @new_code.paired?}
        class="flex flex-col gap-4"
        role="status"
        data-testid="coding-paired"
      >
        <Components.drawer_section title={gettext("What happens next")}>
          <Components.drawer_list items={[
            %{
              title: gettext("It shows as \"Connected\""),
              note: gettext("Then it can take work."),
              tone: :ok
            }
          ]} />
        </Components.drawer_section>
        <Components.drawer_section :if={@new_code.release} title={gettext("On the machine")}>
          <.numbered steps={[{start_step(@new_code.release), 1}]} />
        </Components.drawer_section>
        <Components.drawer_section :if={@new_code.server} title={gettext("Give it the work")}>
          <p class="m-0 mb-2 text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]">
            {work_step(@new_code).note}
          </p>
          <Components.drawer_code
            id="coding-work"
            title={gettext("To the agent")}
            code={work_step(@new_code).code}
          />
        </Components.drawer_section>
      </div>
      <div :if={@new_code && !@new_code.paired?} class="flex flex-col gap-4">
        <div class="flex flex-wrap gap-1.5">
          <Components.chip testid="coding-code">
            {gettext("Code {$code}", code: @new_code.code)}
          </Components.chip>
          <Components.chip>{gettext("ends in 10 min")}</Components.chip>
        </div>
        <Components.drawer_section title={gettext("On the machine")}>
          <.steps :if={@new_code.tell} new_code={@new_code} />
          <.runner_steps :if={@new_code.release} new_code={@new_code} />
          <Components.drawer_code
            :if={is_nil(@new_code.tell) and is_nil(@new_code.release)}
            id="coding-command"
            title={@new_code.where}
            code={@new_code.command}
          />
          <p
            :if={@new_code.kind != :mcp and is_nil(@new_code.release)}
            class="mt-2 mb-0 text-[11.5px] font-bold text-[#6f6d68]"
            data-testid="coding-runner-later"
          >
            {gettext("The runner's download is not released yet.")}
          </p>
        </Components.drawer_section>
        <Components.drawer_section title={gettext("What happens next")}>
          <Components.drawer_list items={next(@new_code)} />
        </Components.drawer_section>
        <Components.drawer_note>
          {gettext(
            "Until then it shows as \"Waiting for its first call\". If nobody uses the code in time, it shows as \"Not paired yet\" for a day, where you can make a new code. Then it is gone."
          )}
        </Components.drawer_note>
      </div>
      <:actions>
        <Components.action_button
          :if={@new_code && @new_code.command && !@new_code.paired?}
          phx-click={@new_code.command |> LivePage.copy() |> JS.push("coding_copied")}
          data-testid="coding-code-copy"
        >
          {gettext("Copy the command")}
        </Components.action_button>
        <Components.action_button
          :if={@new_code && @new_code.id != @here}
          variant={:primary}
          navigate={Routes.machine_path(@new_code.id)}
          data-testid="coding-code-open"
        >
          {gettext("Open the machine")}
        </Components.action_button>
        <Components.action_button
          :if={@new_code && @new_code.id == @here}
          variant={:primary}
          phx-click="coding_code_done"
          data-testid="coding-code-close"
        >
          {gettext("Close")}
        </Components.action_button>
      </:actions>
    </UIAdapter.drawer>
    """
  end

  defp title(nil), do: ""
  defp title(%{paired?: true, name: name}), do: gettext("Paired: {$name}", name: name)
  defp title(%{name: name}), do: gettext("Pair \"{$name}\"", name: name)

  defp sub(%{paired?: true}), do: gettext("The code was used and is worth nothing now.")

  defp sub(_open),
    do: gettext("Do this on the machine. The code works once and ends in 10 minutes.")

  attr(:new_code, :map, required: true)

  defp steps(assigns) do
    steps = assigns.new_code |> steps_of() |> Enum.with_index(1)
    {_step, starts} = Enum.find(steps, fn {step, _number} -> step.key == :tell end)
    assigns = assign(assigns, steps: steps, starts: starts)

    ~H"""
    <p
      class="m-0 mb-2 text-[12px] font-bold leading-[1.5] text-[#3a382f]"
      data-testid="coding-owner"
    >
      {whose(@new_code.owner)}
    </p>
    <p class="m-0 mb-3 text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]">
      {gettext("Did you add this site to {$agent} before? Then start at step {$number}.",
        agent: @new_code.agent,
        number: @starts
      )}
      {gettext("If it has another name there than {$server}, say that one to the agent.",
        server: @new_code.server
      )}
    </p>
    <.numbered steps={@steps} />
    """
  end

  attr(:new_code, :map, required: true)

  defp runner_steps(%{new_code: %{release: release} = new_code} = assigns) do
    steps = download_steps(release) ++ [pair_step(new_code), start_step(release)]
    assigns = assign(assigns, :steps, Enum.with_index(steps, 1))
    ~H"<.numbered steps={@steps} />"
  end

  attr(:release, :map,
    required: true,
    doc: "`MishkaAutomation.Coding.Machines.Download.released/0`"
  )

  @doc "The numbered steps that put the released runner over an older one, which keeps its key."
  def update_steps(assigns) do
    # The window with the pairing code is on the same page, so these have ids of their own.
    steps =
      (download_steps(assigns.release) ++ [again_step()])
      |> Enum.map(&%{&1 | id: "new-" <> &1.id})
      |> Enum.with_index(1)

    assigns = assign(assigns, :steps, steps)
    ~H"<.numbered steps={@steps} />"
  end

  attr(:steps, :list, required: true, doc: "each step with its number")

  defp numbered(assigns) do
    assigns = assign(assigns, :group, @group)

    ~H"""
    <ol class="m-0 flex list-none flex-col gap-3.5 p-0">
      <li
        :for={{step, number} <- @steps}
        class="flex gap-2.5"
        data-testid="coding-step"
        data-step={step.key}
      >
        <span
          class="flex h-6 w-6 flex-none items-center justify-center rounded-full bg-[#eeedfb] text-[11px] font-extrabold text-[#4f4bcc]"
          aria-hidden="true"
        >
          {number}
        </span>
        <div class="min-w-0 flex-1" data-testid={step.key == :key && "coding-key-note"}>
          <div class="text-[12.5px] font-bold leading-6 text-[#17161a]">{step.title}</div>
          <p class="m-0 text-[11.5px] font-medium leading-[1.5] text-[#6f6d68]">
            {step.note}
            <.link
              :if={step.key == :key}
              navigate={Routes.hub_mcp_path(@group)}
              class="font-bold text-inherit underline"
            >
              {gettext("Make a key for it in the hub")}
            </.link>
            <.link
              :if={step[:link]}
              href={elem(step.link, 1)}
              target="_blank"
              rel="noopener noreferrer"
              class="font-bold text-inherit underline"
              data-testid="coding-guide"
            >
              {elem(step.link, 0)}
            </.link>
          </p>
          <div :if={step[:code]} class="mt-2">
            <Components.drawer_code id={step.id} title={step.where} code={step.code} />
          </div>
        </div>
      </li>
    </ol>
    """
  end

  # The hub refuses every other agent with the words of a wrong code, so it is said before.
  defp whose(nil),
    do: gettext("It is a shared machine: the agent of any person of the site may use the code.")

  defp whose(%{me?: true, name: name}),
    do:
      gettext(
        "The machine is yours, so the agent must act as you, {$name}. An agent that acts as anybody else is refused.",
        name: name
      )

  defp whose(%{name: name}),
    do:
      gettext(
        "The machine belongs to {$name}, so the agent must act as {$name}. An agent that acts as anybody else is refused.",
        name: name
      )

  defp steps_of(%{key?: key?, login: login} = new_code) do
    keyed = if key?, do: [key_step(), terminal_step()], else: []
    login = if login, do: [login_step(login)], else: []

    keyed ++
      [add_step(new_code)] ++ login ++ [tell_step(new_code), see_step(), work_step(new_code)]
  end

  defp download_steps(release),
    do: [
      %{
        key: :download,
        title: gettext("Download the runner {$version}", version: release.version),
        note:
          gettext(
            "On a computer with Docker and a Linux as new as Ubuntu 22.04 or Debian 12, x86_64 or arm64. It needs no Elixir, only the packages of OpenSSL 3 and of the certificates, which most computers have."
          ),
        id: "coding-download",
        where: gettext("In the terminal"),
        code: release.get
      },
      %{
        key: :unpack,
        title: gettext("Check it and unpack it"),
        note:
          gettext(
            "It says \"OK\" behind the name of the file. If it does not, nothing is unpacked: delete both files and download them again."
          ),
        id: "coding-unpack",
        where: gettext("In the same terminal"),
        code: release.unpack
      }
    ]

  defp pair_step(new_code),
    do: %{
      key: :pair,
      title: gettext("Pair it with this site"),
      note:
        gettext("Within the ten minutes of the code. A line about libsctp.so.1 does no harm."),
      id: "coding-command",
      where: gettext("In the same terminal"),
      code: new_code.command
    }

  defp start_step(release),
    do: %{
      key: :start,
      title: gettext("Start it"),
      note:
        gettext(
          "It works as long as this command runs. Before its first task it needs the image of its sandbox, and to run an agent a model and its key."
        ),
      link: {gettext("How to set these up"), release.guide},
      id: "coding-start",
      where: gettext("In the same terminal"),
      code: "mishka-runner run"
    }

  defp again_step,
    do: %{
      key: :again,
      title: gettext("Stop the old one and start the new one"),
      note:
        gettext(
          "Stop the runner where it runs, then start it there again with its settings. It keeps its key, so it needs no new code."
        ),
      id: "coding-start",
      where: gettext("In the terminal"),
      code: "mishka-runner run"
    }

  defp key_step,
    do: %{
      key: :key,
      title: gettext("Make a key, with Read only off"),
      note:
        gettext(
          "A key that only reads can take no task. It is shown once, so copy it. Use it for this machine alone."
        )
    }

  defp terminal_step,
    do: %{
      key: :terminal,
      title: gettext("Open a terminal and set the key there"),
      note: Hub.Connect.key_note(),
      id: "coding-key-command",
      where: gettext("In the terminal"),
      code: Hub.Connect.key_line()
    }

  defp add_step(new_code),
    do: %{
      key: :add,
      title: gettext("Add this site to {$agent}", agent: new_code.agent),
      note: new_code |> added() |> Enum.reject(&is_nil/1) |> Enum.join(" "),
      id: "coding-command",
      where: new_code.where,
      code: new_code.command
    }

  defp added(%{key?: key?, where: where}) do
    [
      if(!key?,
        do:
          gettext(
            "It has no key in it: agents may register themselves on this site, so you sign in with the browser."
          )
      ),
      file(where)
    ]
  end

  # A command is said to go in a terminal; anything else is the name of the file it goes in.
  defp file("~" <> _path = where),
    do: gettext("Put it in the file {$file}, and make the file if there is none.", file: where)

  defp file(where) do
    if is_binary(where) and Path.extname(where) in [".json", ".toml"],
      do:
        gettext(
          "Put it in the file {$file} of the folder you start the agent in, and make the file if there is none.",
          file: where
        )
  end

  defp login_step(login),
    do: %{
      key: :login,
      title: gettext("Sign in"),
      note:
        gettext("A browser opens on this site. The agent then acts as whoever signs in there."),
      id: "coding-login",
      where: gettext("In the terminal"),
      code: login
    }

  defp tell_step(new_code),
    do: %{
      key: :tell,
      title: gettext("Start {$agent} in the same terminal and tell it", agent: new_code.agent),
      note:
        Enum.join(
          (new_code[:notes] || []) ++
            [gettext("It asks whether it may use the tool machines.pair: say yes.")],
          " "
        ),
      id: "coding-tell",
      where: gettext("To the agent"),
      code: new_code.tell
    }

  defp see_step,
    do: %{
      key: :see,
      title: gettext("See that it worked"),
      note:
        gettext(
          ~s(The agent says that it is paired, and here the machine turns from "Waiting for its first call" to "Connected".)
        )
    }

  defp work_step(new_code),
    do: %{
      key: :work,
      title: gettext("Give it the work"),
      note:
        gettext(
          "Name one task, by its title on the page Coding agents. A task that waits for any agent may be meant for somebody else's."
        ),
      id: "coding-work",
      where: gettext("To the agent"),
      code:
        gettext("On the {$server} server, do only the task \"{$title}\".",
          server: new_code.server,
          title: gettext("paste its title here")
        )
        |> copied()
    }

  defp next(new_code),
    do: [
      %{
        title: gettext("The machine calls this site with the code"),
        note: gettext("Only outbound. Nothing has to be opened on its network."),
        tone: :info
      },
      key_text(new_code),
      %{
        title: gettext("It shows as \"Connected\""),
        note: gettext("Then it can take work."),
        tone: :ok
      }
    ]

  defp key_text(%{key?: true}),
    do: %{
      title: gettext("The machine is tied to its agent's key"),
      note:
        gettext(
          "The code is thrown away. Unpairing the machine ends that key, so use a key for this machine alone."
        ),
      tone: :info
    }

  defp key_text(%{kind: :mcp}),
    do: %{
      title: gettext("The machine is tied to its agent's own sign-in"),
      note: gettext("The code is thrown away. The sign-in can be ended here at any time."),
      tone: :info
    }

  defp key_text(_runner),
    do: %{
      title: gettext("It gets its own key, sealed"),
      note: gettext("The code is thrown away. The key can be revoked here at any time."),
      tone: :info
    }

  @doc "The presses of the window and the drawer; any other answers nil."
  @spec press(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          Phoenix.LiveView.Socket.t() | nil
  def press("coding_pair", %{"kind" => kind}, socket) when kind in ~w(mcp runner server),
    do: when_may_write(socket, &open(&1, kind))

  def press("coding_pair", _params, socket), do: when_may_write(socket, &open(&1, "mcp"))
  def press("coding_code_done", _params, %{assigns: %{new_code: nil}} = socket), do: socket
  def press("coding_code_done", _params, socket), do: done(socket)

  def press("coding_copied", _params, socket),
    do: Toast.push(socket, :info, gettext("Copied."))

  def press(_event, _params, _socket), do: nil

  defp when_may_write(socket, open) do
    case may_write?(socket.assigns.current_user) do
      true -> open.(socket)
      false -> socket
    end
  end

  @doc "Whether `user` may make and change machines."
  @spec may_write?(map()) :: boolean()
  def may_write?(user) do
    MishkaCmsCore.Accounts.Checks.AccessPermissions.match?(user, %{},
      permissions: CodingMachine.writers()
    )
  end
end
