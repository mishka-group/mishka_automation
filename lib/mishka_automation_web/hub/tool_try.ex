# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.ToolTry do
  @moduledoc """
  Try it of a tool that changes things, on its own page (#64): the tool called once through the
  MCP hub's door (`MishkaAutomation.Hub.Call.run/4`) as the person reading the page, so the door
  decides as it does for an agent and the call is a row of the hub's call log.

    * **Arguments**: one JSON object, as `describe_tool` names them (`"input"`, a record's `"id"`).
      Anything else is refused under the field and nothing is called.
    * **Call it as**: a key that may change things, or a read-only key. A read-only key, a person
      without the tool's permission, Never on this site or a check is refused by the door; Ask
      first opens a decision card for the person and the call waits for it.

  **Dry run** sends the same arguments to `MishkaAutomation.Hub.Call.dry_run/3` instead: the
  door's checks hold as for the call, then the action's inputs, validations and policies are
  checked as the person and what it would set is shown (`MishkaAutomation.Hub.DryRun`), with
  nothing saved and no row in the call log. Ask first does not ask for a dry run, since nothing
  runs; the real call still asks.

  A tool that only reads keeps the hub's own Try it (`MishkaAutomationWeb.Hub.Tryout`), which
  calls as the person, read only. The call goes through a hub group that holds the tool
  and may change things (`MishkaAutomation.Hub.Catalog.groups/0`); a master picks a site first.

  The form is a plain LiveView form, like the hub's Try it: what it sends is not a record of any
  resource, and the door is the one place that decides.

  ## Test ids

  `tool-try-window` (the window's id), `tool-try-form` (the form's id), `tool-try-args-error`,
  `tool-try-result` with `data-tone` `ok`, `asked`, `refused` or `dry` (a dry run that would
  run), `tool-try-no-site`, `tool-try-call`, `tool-try-dry-run`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Group}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Hub.Tryout
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @id "tool-try-window"

  @doc "The window's id, for `MishkaCmsCoreWeb.Live.Admin.Windows.open/2`."
  @spec id() :: String.t()
  def id, do: @id

  @impl true
  def mount(socket),
    do: {:ok, assign(socket, args: "{}", as: "change", args_error: nil, result: nil)}

  @impl true
  def handle_event("call", %{"try" => %{"args" => args, "as" => as} = form}, socket) do
    read_only? = as == "read_only"
    dry? = form["run"] == "dry"
    base = assign(socket, args: args, as: as)

    new_socket =
      case decoded(args) do
        {:ok, decoded} ->
          assign(base,
            args_error: nil,
            result: called(socket.assigns, decoded, read_only?, dry?)
          )

        :error ->
          assign(base,
            args_error: gettext("Write the arguments as one JSON object."),
            result: nil
          )
      end

    {:noreply, new_socket}
  end

  def handle_event("edit", %{"try" => %{"args" => args, "as" => as}}, socket),
    do: {:noreply, assign(socket, args: args, as: as)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp decoded(text) do
    case JSON.decode(String.trim(text)) do
      {:ok, %{} = args} -> {:ok, args}
      _not_an_object -> :error
    end
  end

  defp called(%{tool: tool, actor: actor, site_id: site_id}, args, read_only?, dry?) do
    with %Group{key: group} <- group(tool.name),
         {:ok, caller} <-
           Caller.builder(%{
             user: actor,
             site_id: site_id,
             client_name: Localized.plain("default", gettext_noop("Try it")),
             group: group,
             read_only: read_only?
           }) do
      case dry? do
        true -> caller |> Call.dry_run(tool.name, args) |> dry_shown(read_only?)
        false -> caller |> Call.run(tool.name, args) |> shown(read_only?)
      end
    else
      nil ->
        %{
          tone: :refused,
          title: gettext("Not on the hub"),
          body: gettext("No group of the MCP hub holds this tool.")
        }

      _invalid ->
        %{
          tone: :refused,
          title: gettext("Not called"),
          body: gettext("It could not be called as you.")
        }
    end
  end

  # The first group of the hub that holds the tool and may change things: a reads-only group never
  # offers a change, whoever calls.
  defp group(name) do
    case Enum.find(Catalog.tools(), &(&1.name == name)) do
      nil -> nil
      tool -> Enum.find(Catalog.groups(), &(Group.holds?(&1, tool) and not &1.reads_only))
    end
  end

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
        <p
          :if={is_nil(@site_id)}
          class="m-0 text-[13px] text-[#6f6d68]"
          data-testid="tool-try-no-site"
        >
          {gettext("Pick a site first: a call runs on one site.")}
        </p>
        <form
          :if={@site_id}
          id="tool-try-form"
          phx-change="edit"
          phx-submit="call"
          phx-target={@myself}
          class="flex flex-col gap-3"
        >
          <div class="flex flex-col gap-1">
            <label for="tool-try-args" class="text-[12.5px] font-semibold text-[#17161a]">
              {gettext("Arguments")}
            </label>
            <textarea
              id="tool-try-args"
              name="try[args]"
              rows="6"
              aria-invalid={(@args_error && "true") || nil}
              aria-describedby={(@args_error && "tool-try-args-error") || nil}
              class="rounded-[10px] border border-[#ecebe6] p-3 font-mono text-[12.5px]"
            >{@args}</textarea>
            <span
              :if={@args_error}
              id="tool-try-args-error"
              class="text-[12px] font-medium text-[#a1261d]"
              data-testid="tool-try-args-error"
            >
              {@args_error}
            </span>
          </div>
          <p class="m-0 text-[12px] font-medium text-[#6f6d68]">
            {gettext(
              "Dry run checks the arguments, the action's rules and your permissions, and shows what it would set. Nothing is saved, and Ask first does not ask."
            )}
          </p>
          <div class="flex flex-col gap-1">
            <label for="tool-try-as" class="text-[12.5px] font-semibold text-[#17161a]">
              {gettext("Call it as")}
            </label>
            <select
              id="tool-try-as"
              name="try[as]"
              class="h-10 rounded-[10px] border border-[#ecebe6] px-3 text-[13px]"
            >
              <option value="change" selected={@as == "change"}>
                {gettext("A key that may change things")}
              </option>
              <option value="read_only" selected={@as == "read_only"}>
                {gettext("A read-only key")}
              </option>
            </select>
          </div>
        </form>
        <div
          :if={@result}
          class="mt-3 flex flex-col gap-1 rounded-[10px] border border-[#ecebe6] p-3"
          data-testid="tool-try-result"
          data-tone={@result.tone}
        >
          <span class="text-[12.5px] font-bold text-[#17161a]">{@result.title}</span>
          <pre class="m-0 whitespace-pre-wrap break-all text-[12px] text-[#5c5a54]">{@result.body}</pre>
        </div>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close("tool-try-window")}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@site_id}
            type="submit"
            form="tool-try-form"
            name="try[run]"
            value="dry"
            data-testid="tool-try-dry-run"
          >
            {gettext("Dry run")}
          </Components.action_button>
          <Components.action_button
            :if={@site_id}
            variant={:primary}
            type="submit"
            form="tool-try-form"
            name="try[run]"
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
