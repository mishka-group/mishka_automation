# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ToolTry do
  @moduledoc """
  Try it of a tool that changes things, on its own page (#64): the tool called once through the
  MCP hub's door (`MishkaAutomation.Hub.Call.run/4`) as the person reading the page, so the door
  decides as it does for an agent and the call is a row of the hub's call log.

    * **What it takes**: one field for each thing the tool's own input schema names, the needed
      ones marked (`MishkaAutomation.Hub.Page.ToolArgs`, #321). A missing or wrong value is
      refused under its field and nothing is called.
    * **Call it as**: a key that may change things, or a read-only key. A read-only key, a person
      without the tool's permission, Never on this site or a check is refused by the door; Ask
      first opens a decision card for the person and the call waits for it. Once it is approved
      the call runs and its answer shows here. The card ends when the window is closed, so nothing
      changes after it (`MishkaAutomationWeb.Hub.Tried`).

  **Dry run** sends the same arguments to `MishkaAutomation.Hub.Call.dry_run/3` instead: the
  door's checks hold as for the call, then the action's inputs, validations and policies are
  checked as the person and what it would set is shown (`MishkaAutomation.Hub.DryRun`), with
  nothing saved and no row in the call log. Ask first does not ask for a dry run, since nothing
  runs; the real call still asks.

  A tool that only reads keeps the hub's own Try it (`MishkaAutomationWeb.Hub.Tryout`), which
  calls as the person, read only. The call goes through a hub group that holds the tool
  and may change things (`MishkaAutomation.Hub.Catalog.groups/0`). A call runs on one site: on All sites a
  master picks it in the window ("Site"), and the call is made as on that site's own page.

  The page hands the checked form back (`called/1`); the door is the one place that decides. A
  tool it does not find for the person says why, as the hub's Try it does.

  ## Test ids

  `tool-try-window` (the window's id), `tool-try-args-form` (the form's id),
  `tool-try-result` with `data-tone` `ok`, `asked`, `refused` or `dry` (a dry run that would
  run), `tool-try-card`, `tool-try-site`, `tool-try-call`, `tool-try-dry-run`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Group}
  alias MishkaAutomation.Hub.Page.{ToolArgs, ToolInputs}
  alias MishkaAutomation.Scope
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Hub.{Tried, Tryout}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @id "tool-try-window"
  @part "tool-try"

  @doc "The window's id, for `MishkaCmsCoreWeb.Live.Admin.Windows.open/2`."
  @spec id() :: String.t()
  def id, do: @id

  @doc """
  The page's answer to a saved form (`{:form_saved, :create, %ToolArgs{}}`): the tool is called, or
  only checked, with the checked arguments.
  """
  @spec called(ToolArgs.t()) :: :ok
  def called(%ToolArgs{} = form) do
    Phoenix.LiveView.send_update(__MODULE__, id: @part, form: form)
    :ok
  end

  @doc "This component, for `MishkaAutomationWeb.Hub.Tried.changed/2`."
  @spec component() :: {module(), String.t()}
  def component, do: {__MODULE__, @part}

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       typed: %{},
       key: "change",
       result: nil,
       tool: nil,
       held: nil,
       keys: [],
       pick: nil,
       pick?: false
     )}
  end

  @impl true
  def update(%{form: %ToolArgs{tool: name} = form}, %{assigns: %{tool: %{name: name}}} = socket) do
    read_only? = form.key == :read_only
    result = called(socket.assigns, form.checked, read_only?, form.run == :dry)
    key = Atom.to_string(form.key)

    new_socket =
      socket
      |> assign(typed: form.args, key: key)
      |> put(result)
      |> Tryout.to_result(@part, "tool-try-result")

    {:ok, new_socket}
  end

  def update(%{form: %ToolArgs{}}, socket), do: {:ok, socket}

  def update(%{card_changed: id}, %{assigns: %{result: %{card: id}}} = socket),
    do: {:ok, answered(socket)}

  def update(%{card_changed: _another}, socket), do: {:ok, socket}

  # Another site is another call: what the window showed goes, and a card it waited for ends.
  def update(%{site_picked: site_id}, %{assigns: %{pick?: true} = assigns} = socket) do
    new_socket =
      socket
      |> put(nil)
      |> assign(pick: site_id, site_id: site_id, actor: Scope.on_site(assigns.master, site_id))
      |> held(false)

    {:ok, new_socket}
  end

  def update(%{site_picked: _site_id}, socket), do: {:ok, socket}

  def update(%{tool: tool} = assigns, socket) do
    asked = {socket.assigns.tool && socket.assigns.tool.name, socket.assigns[:site_id]}
    %{site_id: site_id} = at = at(assigns, socket.assigns.pick)

    new_socket =
      socket
      |> assign(Map.merge(assigns, at))
      |> held(asked == {tool.name, site_id})
      |> closed()

    {:ok, new_socket}
  end

  # Where the call is made and as whom: the page's site, or on All sites the one the master picked here.
  defp at(%{site_id: nil, actor: %{site_id: nil} = master}, pick),
    do: %{pick?: true, master: master, site_id: pick, actor: Scope.on_site(master, pick)}

  defp at(%{site_id: site_id, actor: actor}, _pick),
    do: %{pick?: false, master: nil, site_id: site_id, actor: actor}

  # The window was closed: what it showed goes, and a card it waited for ends.
  defp closed(%{assigns: %{open?: false}} = socket), do: put(socket, nil)
  defp closed(socket), do: socket

  defp put(socket, result), do: Tried.put(socket, result, socket.assigns.site_id)

  defp answered(%{assigns: assigns} = socket) do
    case caller(assigns, false) do
      {:ok, caller} -> Tried.answered(socket, caller, &Tryout.shown/1)
      _no_site_or_group -> socket
    end
  end

  # The tool as the hub holds it and its fields, read once for a tool of a site.
  defp held(socket, true), do: socket

  defp held(%{assigns: %{tool: tool, site_id: site_id}} = socket, false) do
    held = site_id && Enum.find(Catalog.site_known(site_id), &(&1.name == tool.name))
    assign(socket, held: held, keys: (held && ToolInputs.keys(held)) || [])
  end

  defp called(assigns, args, read_only?, dry?) do
    tool = assigns.tool

    case {caller(assigns, read_only?), dry?} do
      {{:ok, caller}, true} ->
        caller
        |> Call.dry_run(tool.name, args)
        |> told(caller, tool)
        |> Tried.told(caller, assigns.held, args)
        |> dry_shown(read_only?)

      {{:ok, caller}, false} ->
        caller
        |> Call.run(tool.name, args, tried_on: :tool)
        |> told(caller, tool)
        |> Tried.told(caller, assigns.held, args)
        |> shown(read_only?)

      {nil, _dry?} ->
        %{
          tone: :refused,
          title: gettext("Not on the hub"),
          body: gettext("No group of the MCP hub holds this tool.")
        }

      {_invalid, _dry?} ->
        %{
          tone: :refused,
          title: gettext("Not called"),
          body: gettext("It could not be called as you.")
        }
    end
  end

  # The person of the page as the hub's caller; nil when no group of the hub holds the tool.
  defp caller(assigns, read_only?) do
    with %Group{key: group} <- group(assigns.held) do
      Caller.builder(%{
        user: assigns.actor,
        site_id: assigns.site_id,
        client_name: Localized.plain("default", gettext_noop("Try it")),
        group: group,
        read_only: read_only?
      })
    end
  end

  # The first group of the hub that holds the tool and may change things: a reads-only group never
  # offers a change, whoever calls.
  defp group(nil), do: nil

  defp group(tool),
    do: Enum.find(Catalog.groups(), &(Group.holds?(&1, tool) and not &1.reads_only))

  # Why the door did not find the tool for the person, as far as they may know.
  defp told({:refused, :not_found}, %Caller{read_only: false} = caller, tool) do
    case Catalog.standing(caller, caller.group, tool.name) do
      {:off, _tool} = kept ->
        {:refused, {:check, Tryout.why_not(kept)}}

      {why, _tool, _server} = kept when why in [:sign_in, :paused, :needs] ->
        {:refused, {:check, Tryout.why_not(kept)}}

      _no_word ->
        {:refused, :not_found}
    end
  end

  defp told(answer, _caller, _tool), do: answer

  # The door answers a read-only caller's change with "not found", as it answers a forged name;
  # here the reader picked read only, so the page names why.
  defp shown({:refused, :not_found}, true),
    do: %{
      tone: :refused,
      title: gettext("call_tool · refused"),
      body: gettext("A read-only key cannot call a tool that changes things.")
    }

  defp shown(answer, _read_only?), do: Tryout.shown(answer)

  defp dry_shown({:ok, preview}, _read_only?),
    do: %{
      tone: :dry,
      title: gettext("Dry run · it would run"),
      body:
        gettext(
          "Checked as you, nothing saved: {$preview}",
          preview: preview |> JSON.encode!() |> String.slice(0, 1200)
        )
    }

  defp dry_shown({:invalid, sentence}, _read_only?),
    do: %{tone: :refused, title: gettext("Dry run · it would be refused"), body: sentence}

  defp dry_shown({:refused, :forbidden}, _read_only?),
    do: %{
      tone: :refused,
      title: gettext("Dry run · it would be refused"),
      body: gettext("Your permissions do not let you do this to this record.")
    }

  defp dry_shown(answer, read_only?) do
    %{shown(answer, read_only?) | title: gettext("Dry run · it would be refused")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <UIAdapter.window
        id="tool-try-window"
        icon="beaker"
        title={gettext("Try \"{$name}\"", name: @tool.name)}
        sub={
          gettext(
            "It runs once through the MCP hub, as you, as an agent's call would: what it changes is real."
          )
        }
        request_close={Windows.ask_close("tool-try-window")}
        class="sm:w-[min(640px,calc(100vw-48px))]"
      >
        <Tried.site
          :if={@pick?}
          id="tool-try-site"
          user={@master}
          chosen={@site_id}
          told={component()}
        />
        <Tryout.args_form
          :if={@site_id}
          id="tool-try-args"
          tool={@tool.name}
          site_id={@site_id}
          user={@actor}
          keys={@keys}
          typed={@typed}
          key={@key}
          notify_dirty
        />
        <p :if={@site_id} class="m-0 mt-3 text-[12px] font-medium text-[#6f6d68]">
          {gettext(
            "Dry run checks the arguments, the action's rules and your permissions, and shows what it would set. Nothing is saved, and Ask first does not ask."
          )}
        </p>
        <div
          :if={@result}
          id="tool-try-result"
          tabindex="-1"
          class="mt-3 flex flex-col gap-1 rounded-[10px] border border-[#ecebe6] p-3"
          data-testid="tool-try-result"
          data-tone={@result.tone}
        >
          <span class="text-[12.5px] font-bold text-[#17161a]">{@result.title}</span>
          <pre class="m-0 whitespace-pre-wrap break-all text-[12px] text-[#5c5a54]">{@result.body}</pre>
          <Tried.card_link
            result={@result}
            class="text-xs font-extrabold text-[#4f4bcc] no-underline"
            testid="tool-try-card"
          />
        </div>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close("tool-try-window")}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@site_id}
            type="submit"
            form="tool-try-args-form"
            name="form[run]"
            value="dry"
            data-testid="tool-try-dry-run"
          >
            {gettext("Dry run")}
          </Components.action_button>
          <Components.action_button
            :if={@site_id}
            variant={:primary}
            type="submit"
            form="tool-try-args-form"
            name="form[run]"
            value="call"
            data-testid="tool-try-call"
          >
            {gettext("Call it")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>
    </div>
    """
  end
end
