# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Calls do
  @moduledoc """
  One line of the MCP hub's call log in a drawer (#173), the same on every page that lists calls:
  the hub page, One client and an MCP's Calls tab. A press on a line (`hub_call_open` with its
  `id`) is `open/2`; the page draws `drawer/1` once.

  `read_one/2` reads the call as the reader may see it, in one query with its client, person and
  site (three small reads, no loop):

    * a master on All sites (no `site_id`) reads it with `HubCall :master_get` and its client with
      `HubClient :master_of_calls`, as the call log's rows do
      (`MishkaAutomation.Resources.Preparations.HubCallRows`), with the person and the site;
    * anyone else, a master on one site included, reads it on their site, with whom it acted as
      (`user_text`).

  A call the reader may not see, or one that is gone, is `{:error, :gone}` and the page says so in
  a toast; any other error is logged as a warning first, so a bug never hides behind that toast.

  The drawer shows what the row keeps: the tool, how it ended, how long it took, when it was made
  and when it ran (a call that asked first), whom it acted as, which key (name, kind, prefix and a
  link to its page), the site on All sites, the rule's word (`reason`), the run and the decision
  card it belongs to, and the call's id. A code-mode script (`lua_eval`) shows its text and the
  calls it made, each a line that opens it, and a call a script made opens that script; `read_one/2`
  reads them in one more query, only for such a call. Its input and answer are only what the log keeps
  (`MishkaAutomation.HubCall`: short identifiers, never a title, a body or a secret).

  ## Test ids

  `hub-call-drawer`, `hub-drawer-call`, `hub-call-refusal`, `hub-call-refused-note`, `hub-call-key`,
  `hub-call-run`, `hub-call-card`, `hub-call-script`, `hub-call-inner` (each line
  `hub-call-inner-line`), `hub-call-of-script`, and on the rows `hub-call-who`, `hub-call-site`,
  `hub-call-reason`,
  `hub-call-id`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query
  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.{HubCall, HubClient}
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Hub.Cells
  alias MishkaAutomationWeb.Run.Words
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @drawer "hub-call-drawer"
  # The lines of one script the drawer lists.
  @inner 50
  @client [:id, :site_id, :name, :kind, :prefix, :read_only]

  @doc "The id of the call drawer."
  @spec id() :: String.t()
  def id, do: @drawer

  @doc """
  The call `id` as `user` may see it, with its client, person and site (see the moduledoc). One
  query and its loads.
  """
  @spec read_one(map(), String.t()) :: {:ok, HubCall.t()} | {:error, :gone}
  def read_one(%{site_id: nil} = user, id) do
    client =
      HubClient
      |> Ash.Query.for_read(:master_of_calls, %{}, actor: user)
      |> Ash.Query.select(@client)

    HubCall
    |> Ash.get(id,
      action: :master_get,
      actor: user,
      load: [client: client, user: [:email, :name], site: [:name]]
    )
    |> gone(id)
    |> with_script(user)
  end

  def read_one(user, id) do
    HubCall
    |> Ash.get(id,
      actor: user,
      tenant: user.site_id,
      load: [:user_text, client: Ash.Query.select(HubClient, @client)]
    )
    |> gone(id)
    |> with_script(user)
  end

  # A script's row takes the calls it made, and a call a script made the script's own row, as the
  # reader may see them: one query.
  defp with_script({:ok, %{script_id: nil}} = read, _user), do: read

  defp with_script({:ok, %{script_id: script_id} = call}, user) do
    rows =
      HubCall
      |> Ash.Query.filter(script_id == ^script_id and id != ^call.id)
      |> Ash.Query.select([:tool, :outcome, :reason, :client_id, :args, :answer])
      |> beside(call)
      |> Ash.read!(actor: user, tenant: call.site_id)

    {:ok, Ash.Resource.put_metadata(call, :script_rows, rows)}
  end

  defp with_script(gone, _user), do: gone

  defp beside(query, %{script: nil}),
    do: query |> Ash.Query.filter(not is_nil(script)) |> Ash.Query.limit(1)

  defp beside(query, _script),
    do: query |> Ash.Query.sort(inserted_at: :asc, id: :asc) |> Ash.Query.limit(@inner + 1)

  defp gone({:ok, call}, _id), do: {:ok, call}
  defp gone({:error, %Ash.Error.Forbidden{}}, _id), do: {:error, :gone}

  defp gone({:error, %Ash.Error.Invalid{errors: errors} = error}, id) do
    case Enum.all?(errors, &missing?/1) do
      true -> {:error, :gone}
      false -> logged(error, id)
    end
  end

  defp gone({:error, error}, id), do: logged(error, id)

  defp missing?(%Ash.Error.Query.NotFound{}), do: true
  defp missing?(%Ash.Error.Invalid.InvalidPrimaryKey{}), do: true
  defp missing?(_error), do: false

  defp logged(error, id) do
    Logger.warning("The hub call #{id} could not be read: " <> Raised.kinds(error))
    {:error, :gone}
  end

  @doc """
  Opens the drawer on the call `id` for the page's person (`current_user`), or says in a toast that
  it could not be read. The page keeps it in its `call` assign.
  """
  @spec open(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def open(socket, id) do
    case read_one(socket.assigns.current_user, id) do
      {:ok, call} ->
        socket
        |> assign(:call, call)
        |> Windows.open(@drawer, :drawer)

      {:error, :gone} ->
        Toast.push(socket, :error, gettext("This call could not be read."))
    end
  end

  @doc "The call drawer, drawn once by each page that lists calls (see the moduledoc)."
  attr(:call, :any, default: nil)

  attr(:refused_note, :string,
    default: nil,
    doc: "what the page adds to a call the hub refused, such as who decides that"
  )

  def drawer(assigns) do
    ~H"""
    <Windows.drawer
      id="hub-call-drawer"
      title={gettext("A call through the hub")}
      icon="data"
      ui={UIAdapter}
    >
      <.body :if={@call} call={@call} refused_note={@refused_note} />
      <:actions>
        <Components.action_button variant={:primary} phx-click={Windows.ask_close(id())}>
          {gettext("Close")}
        </Components.action_button>
      </:actions>
    </Windows.drawer>
    """
  end

  attr(:call, HubCall, required: true)
  attr(:refused_note, :string, required: true)

  defp body(assigns) do
    assigns = assign(assigns, script_parts(assigns.call))

    ~H"""
    <div class="flex flex-col gap-4" data-testid="hub-drawer-call">
      <Components.drawer_section title={gettext("The call")}>
        <Components.drawer_rows rows={rows(@call)} mono={[gettext("Tool"), gettext("Call id")]} />
      </Components.drawer_section>
      <Components.drawer_section
        :if={HubCall.refusal(@call)}
        title={gettext("What the hub answered")}
        testid="hub-call-refusal"
      >
        <p class="m-0 min-w-0 text-[12.5px] font-medium leading-[1.55] text-[#3a382f] [overflow-wrap:anywhere]">
          {HubCall.refusal(@call)}
        </p>
      </Components.drawer_section>
      <Components.drawer_note
        :if={@refused_note && @call.outcome == :refused}
        tone={:danger}
        testid="hub-call-refused-note"
      >
        {@refused_note}
      </Components.drawer_note>
      <Components.drawer_section
        :if={key?(@call)}
        title={gettext("Which key")}
        testid="hub-call-key"
      >
        <Components.drawer_rows rows={key_rows(@call.client)} mono={[gettext("Prefix")]} />
        <.link
          navigate={Routes.hub_client_path(@call.client.id)}
          class="mt-2 inline-block text-xs font-extrabold text-[#4f4bcc] no-underline"
        >
          {gettext("Open its page")}
        </.link>
      </Components.drawer_section>
      <Components.drawer_section :if={@script} title={gettext("The script")} testid="hub-call-script">
        <Components.drawer_code code={@script} />
      </Components.drawer_section>
      <Components.drawer_section
        :if={@inner != []}
        title={gettext("The calls it made")}
        testid="hub-call-inner"
      >
        <div class="overflow-hidden rounded-xl border border-[#ecebe6]">
          <button
            :for={row <- @inner}
            type="button"
            phx-click="hub_call_open"
            phx-value-id={row.id}
            class="flex w-full cursor-pointer items-baseline justify-between gap-3.5 border-0 border-b border-[#f4f3ef] bg-transparent px-3 py-[9px] text-left text-[12.5px] leading-[1.45] hover:bg-[#faf9f6]"
            data-testid="hub-call-inner-line"
          >
            <span class={[Components.mono_font(), "min-w-0 text-[12px] font-bold wrap-anywhere"]}>
              {row.tool}
            </span>
            <span class="flex-none font-semibold text-[#5c5a54]">{Cells.outcome_text(row)}</span>
          </button>
        </div>
        <p :if={@more?} class="m-0 mt-2 text-[12px] font-medium text-[#5c5a54]">
          {gettext("The first {$count} calls. The call log has them all.", count: length(@inner))}
        </p>
      </Components.drawer_section>
      <Components.drawer_section :if={@call.args != %{}} title={gettext("What it asked")}>
        <Components.drawer_rows rows={kept_rows(@call.args)} />
      </Components.drawer_section>
      <Components.drawer_section
        :if={@call.answer != %{} and !HubCall.refusal(@call)}
        title={gettext("What it kept of the answer")}
      >
        <Components.drawer_rows rows={kept_rows(@call.answer)} />
      </Components.drawer_section>
      <Components.drawer_note tone={:mute}>
        {kept_words(@script)}
      </Components.drawer_note>
      <div class="flex flex-wrap gap-4">
        <.link
          :if={@call.run_id}
          navigate={Routes.run_path(@call.run_id)}
          class="text-xs font-extrabold text-[#4f4bcc] no-underline"
          data-testid="hub-call-run"
        >
          {gettext("Open the run that made it")}
        </.link>
        <button
          :if={@of_script}
          type="button"
          phx-click="hub_call_open"
          phx-value-id={@of_script}
          class="cursor-pointer border-0 bg-transparent p-0 text-xs font-extrabold text-[#4f4bcc]"
          data-testid="hub-call-of-script"
        >
          {gettext("Open the script that made it")}
        </button>
        <.link
          :if={@call.card_id}
          navigate={Routes.decisions_path(@call.card_id)}
          class="text-xs font-extrabold text-[#4f4bcc] no-underline"
          data-testid="hub-call-card"
        >
          {gettext("Open its decision card")}
        </.link>
      </div>
    </div>
    """
  end

  defp script_parts(%{script: nil} = call) do
    of_script =
      case call.__metadata__[:script_rows] do
        [%{id: id} | _none] -> id
        _no_script -> nil
      end

    [script: nil, inner: [], more?: false, of_script: of_script]
  end

  defp script_parts(call) do
    rows = call.__metadata__[:script_rows] || []

    [
      script: HubCall.script_text(call),
      inner: Enum.take(rows, @inner),
      more?: length(rows) > @inner,
      of_script: nil
    ]
  end

  defp kept_words(nil),
    do:
      gettext(
        "The log keeps only short identifiers, never a title, a body or a secret. It is kept {$days} days.",
        days: HubCall.keep_days()
      )

  defp kept_words(_script),
    do:
      gettext(
        "The script is kept sealed, with keys, phone numbers and real email addresses written over. It is kept {$days} days.",
        days: HubCall.keep_days()
      )

  defp rows(call) do
    [
      {gettext("Tool"), call.tool},
      {gettext("Client"), Cells.client_name(call)},
      who_row(call),
      site_row(call),
      {gettext("Tool group"), Facts.group_label(call.group)},
      {gettext("How it ended"), Cells.outcome_text(call)},
      reason_row(call),
      took_row(call),
      {gettext("At"), at(call.inserted_at, call.site_id)},
      ran_row(call),
      {gettext("Call id"), call.id, "hub-call-id"}
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp who_row(%{user_id: nil}), do: nil
  defp who_row(call), do: {gettext("It acted as"), Cells.who(call), "hub-call-who"}

  defp site_row(%{site: %{name: name}}) when is_binary(name),
    do: {gettext("Site"), name, "hub-call-site"}

  defp site_row(_call), do: nil

  defp reason_row(%{reason: reason}) when is_binary(reason),
    do: {gettext("The rule's word"), reason, "hub-call-reason"}

  defp reason_row(_call), do: nil

  # How long it took, or that it waits: a call refused before it ran has no time, and no row.
  defp took_row(%{outcome: :asked, ran_at: nil} = call),
    do: {gettext("Took"), Cells.ms_text(call), "hub-call-took"}

  defp took_row(%{ms: ms} = call) when is_integer(ms),
    do: {gettext("Took"), Cells.ms_text(call), "hub-call-took"}

  defp took_row(_call), do: nil

  defp ran_row(%{ran_at: %DateTime{} = ran_at} = call),
    do: {gettext("Ran at"), at(ran_at, call.site_id)}

  defp ran_row(_call), do: nil

  # In the time zone of the call's own site, named.
  defp at(time, site_id) do
    zone = RunList.zone(site_id)
    local = Words.local(time, zone)

    gettext("{$time} ({$zone})",
      time: Calendar.strftime(local, "%-d %b %Y, %H:%M:%S"),
      zone: zone
    )
  end

  defp key?(%{client: %HubClient{}}), do: true
  defp key?(_call), do: false

  defp key_rows(client) do
    [
      {gettext("Name"), client.name},
      {gettext("Kind"), Cells.kind_text(client)},
      client.prefix && {gettext("Prefix"), client.prefix}
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp kept_rows(map) do
    map
    |> Enum.sort()
    |> Enum.map(fn {key, value} -> {to_string(key), to_string(value)} end)
  end
end
