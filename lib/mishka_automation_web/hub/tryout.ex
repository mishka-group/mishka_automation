# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.Tryout do
  @moduledoc """
  "Find, describe, call" (#181), a `:panel` part of the MCP hub page
  (`MishkaAutomation.Hooks.HubPage`): the three tools an agent gets on `/mcp/all`, tried here as an
  agent would, as the person on the page, read only.

    * `find_tools` searches the tools the person may use (group `all`), the best first, at most
      three shown: by words while they type (`MishkaAutomation.Hub.Catalog.find/3`), and on Enter as an
      agent's search does (`MishkaAutomation.Hub.Catalog.search/4`), by meaning too on a site with an
      embedding model, so no letter typed asks the model. The box says which;
    * pressing one describes it (`MishkaAutomation.Hub.Catalog.describe/3`): what it takes, its
      risk and what this site lets it do alone;
    * a tool that asks first opens a decision card, and the box shows the answer once it is
      approved. The card ends with the box: when the page is left, or another tool is picked
      (`MishkaAutomationWeb.Hub.Tried`);
    * `call_tool` runs it through the hub's door (`MishkaAutomation.Hub.Call.run/3`) as a
      read-only caller named "Try it": only a tool that reads can be found, and the call is a line
      of the call log like an agent's. What the tool takes is a form drawn from its input schema
      (`MishkaAutomation.Hub.Page.ToolArgs`, #321): the needed fields are marked, and a refused one
      is said under it with nothing called. The page hands the checked form back (`called/1`).

  Its count ("You may find N tools here") is the page's facts' `findable`: the tools of `all` the
  person may find read only, as this caller does (`MishkaAutomation.Hub.Page.Facts`).

  A tool's own page opens the hub with `?try=<name>` (its Try it): the tool comes described, ready
  to call, and once the page's facts are drawn the search field, which holds its name, takes the
  focus, so the page opens at this box. A tool that cannot be called here says why
  (`why_not/1`): it is off, set to Never, a person's, changes things, or its server is paused or
  wants the person's own sign-in. One the person could not use anyway is only "not a tool you may
  use here", whether it exists or not.

  A call is always one site's: on All sites a master picks it here ("Site"), and finds and calls what it
  offers as on that site's own page. Under it, the ways in,
  each counted from the page's facts: Access keys (the Clients page), OAuth clients (#175),
  per-user sign-ins of outside servers (#183) and how long answers are kept short, the last three
  a drawer of the page (`hub_more`) with what the site has.

  ## Test ids

  `hub-tryout`, `hub-tryout-query`, `hub-tryout-found` (each `hub-tryout-tool`),
  `hub-tryout-none`, `hub-tryout-why`, `hub-tryout-way`, `hub-tryout-arrived`, `hub-tryout-picked`, `hub-tryout-call`, `hub-tryout-result`, `hub-tryout-card`,
  `hub-tryout-site`, `hub-tryout-count`, `hub-more-<keys|oauth|sign_ins|long>`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Error}
  alias MishkaAutomation.Hub.Page.{ToolArgs, ToolInputs}
  alias MishkaAutomation.Hub.{Rules, ToolVectors}
  alias MishkaAutomation.{Scope, Tools}
  alias MishkaAutomationWeb.{Components, Helpers, Routes}
  alias MishkaAutomationWeb.Hub.{Cells, Tried}
  alias MishkaCmsCore.Localized
  alias Phoenix.LiveView.JS

  @shown 3
  @group "all"
  @id "hub-part-automation-hub-tryout"

  @doc """
  The page's answer to a saved form (`{:form_saved, :create, %ToolArgs{}}`): the tool it is of is
  called with the checked arguments.
  """
  @spec called(ToolArgs.t()) :: :ok
  def called(%ToolArgs{} = form) do
    Phoenix.LiveView.send_update(__MODULE__, id: @id, form: form)
    :ok
  end

  @doc "This component, for `MishkaAutomationWeb.Hub.Tried.changed/2`."
  @spec component() :: {module(), String.t()}
  def component, do: {__MODULE__, @id}

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       q: "",
       found: [],
       picked: nil,
       result: nil,
       searched?: false,
       by: :words,
       asked?: false,
       tried: nil,
       why: nil,
       way: nil,
       keys: [],
       typed: %{},
       pick: nil,
       pick?: false
     )}
  end

  @impl true
  def update(%{form: %ToolArgs{tool: name} = form}, socket) do
    new_socket =
      case socket.assigns.picked do
        %{name: ^name} -> socket |> assign(:typed, form.args) |> call(form.checked)
        _another -> socket
      end

    {:ok, new_socket}
  end

  def update(%{card_changed: id}, %{assigns: %{result: %{card: id}}} = socket),
    do: {:ok, answered(socket)}

  def update(%{card_changed: _another}, socket), do: {:ok, socket}

  # Another site is another search: what the box showed goes, and a card it waited for ends.
  def update(%{site_picked: site_id}, %{assigns: %{pick?: true} = assigns} = socket) do
    new_socket =
      socket
      |> put(nil)
      |> assign(pick: site_id, context: on(assigns.context, assigns.master, site_id))
      |> assign(q: "", found: [], picked: nil, searched?: false, by: :words, asked?: false)
      |> assign(tried: nil, why: nil, way: nil, keys: [], typed: %{})
      |> try_named()

    {:ok, new_socket}
  end

  def update(%{site_picked: _site_id}, socket), do: {:ok, socket}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record]))
      |> assign(at(assigns.context, socket.assigns.pick))
      |> try_named()

    {:ok, new_socket}
  end

  # Where it is tried and as whom: the page's site, or on All sites the one the master picked here.
  defp at(%{site_id: nil, actor: %{site_id: nil} = master} = context, pick),
    do: %{pick?: true, master: master, context: on(context, master, pick)}

  defp at(context, _pick), do: %{pick?: false, master: nil, context: context}

  defp on(context, _master, nil), do: context

  defp on(context, master, site_id),
    do: Map.merge(context, %{site_id: site_id, actor: Scope.on_site(master, site_id)})

  defp answered(socket) do
    case caller(socket) do
      {:ok, caller} -> Tried.answered(socket, caller, &shown/1)
      _no_site -> socket
    end
  end

  defp put(socket, result), do: Tried.put(socket, result, socket.assigns.context[:site_id])

  # The page's `try` (a tool's own page sends its name): described once, as a press on it would.
  defp try_named(
         %{assigns: %{context: %{try: name, site_id: "" <> _site}, tried: tried}} = socket
       )
       when is_binary(name) and name != tried do
    socket = assign(socket, tried: name, q: name, searched?: true)

    case standing(socket, name) do
      {:ok, tool, _rule} -> socket |> assign(:found, [tool]) |> picked(tool)
      kept -> assign(socket, why: why_not(kept), way: way(kept))
    end
  end

  defp try_named(socket), do: socket

  @impl true
  def handle_event("find", %{"q" => q}, socket) do
    q = String.slice(String.trim(q), 0, 120)

    new_socket =
      socket
      |> put(nil)
      |> assign(
        q: q,
        found: found(socket, q),
        picked: nil,
        why: nil,
        way: nil,
        searched?: q != "",
        by: :words,
        asked?: false
      )

    {:noreply, new_socket}
  end

  def handle_event("search", params, socket) do
    {:noreply, %{assigns: %{q: q}} = found} = handle_event("find", params, socket)

    case {found_by(found), q != "" and caller(found)} do
      {:meaning, {:ok, caller}} ->
        {:noreply,
         MishkaGervaz.Messages.start_async(found, :search, fn ->
           {q, Catalog.search(caller, @group, q)}
         end)}

      _by_words ->
        {:noreply, found}
    end
  end

  def handle_event("pick", %{"name" => name}, socket),
    do: {:noreply, picked(socket, described(socket, name))}

  def handle_event("call", _params, %{assigns: %{picked: %{}}} = socket),
    do: {:noreply, call(socket, %{})}

  def handle_event("call", _params, socket), do: {:noreply, socket}

  defp picked(socket, tool) do
    socket
    |> put(nil)
    |> assign(
      picked: tool,
      typed: %{},
      keys: (tool && ToolInputs.keys(tool)) || []
    )
  end

  defp call(%{assigns: %{picked: %{name: name} = tool}} = socket, args) do
    result =
      case caller(socket) do
        {:ok, caller} ->
          caller
          |> Call.run(name, args, tried_on: :hub)
          |> Tried.told(caller, tool, args)
          |> shown()

        _no_site ->
          nil
      end

    socket |> put(result) |> to_result(@id, "hub-tryout-result")
  end

  @doc """
  Brings the person to the answer of the call they just made, `result` the id of its box, once it is
  drawn: a long form leaves it below what the window shows.
  """
  @spec to_result(Phoenix.LiveView.Socket.t(), String.t(), String.t()) ::
          Phoenix.LiveView.Socket.t()
  def to_result(socket, target, result),
    do: Helpers.after_submit(socket, target, JS.focus(to: "#" <> result))

  defp standing(socket, name) do
    case caller(socket) do
      {:ok, caller} -> Catalog.standing(caller, @group, name)
      _no_site -> {:error, :not_found}
    end
  end

  @doc """
  Why a tool a person opened by its name cannot be called, in words, from
  `MishkaAutomation.Hub.Catalog.standing/3` (also `MishkaAutomationWeb.Hub.ToolTry`).
  """
  @spec why_not(tuple()) :: String.t()
  def why_not({:off, _tool}), do: gettext("It is turned off in the Library, so nobody calls it.")

  def why_not({:sign_in, _tool, server}),
    do:
      gettext(
        "\"{$server}\" wants your own sign-in, and you have none there. Sign in on the server's page, then try it.",
        server: server
      )

  def why_not({:paused, _tool, server}),
    do: gettext("\"{$server}\" is paused, so its tools wait.", server: server)

  def why_not({:needs, _tool, permissions}),
    do:
      gettext("It needs {$needs}, and you do not hold it.", needs: Tools.needs_words(permissions))

  def why_not({:person, _tool, _rule}),
    do: gettext("Only a person does this, in the admin. No agent may call it.")

  def why_not({:hidden, _tool, %{source: source, id: id}})
      when source == :hub or (source in [:key, :mcp] and is_nil(id)),
      do:
        gettext("It changes things, and this box only reads. Its own page has a Try it that can.")

  def why_not({:hidden, _tool, _rule}),
    do: gettext("It is set to Never on this site, so no agent may call it.")

  def why_not({:error, :not_found}), do: gettext("It is not a tool you may use here.")

  defp found(socket, q) do
    case caller(socket) do
      {:ok, caller} -> caller |> Catalog.find(@group, q) |> Enum.take(@shown)
      _no_site -> []
    end
  end

  defp found_by(socket), do: ToolVectors.found_by(socket.assigns.context[:site_id])

  defp by_text(false, _asked?, _by),
    do: gettext("It finds by words: this site has no embedding model.")

  defp by_text(true, false, _by),
    do: gettext("It finds by words as you type. Press Enter to find by meaning too.")

  defp by_text(true, true, :meaning), do: gettext("Found by words and by meaning.")

  defp by_text(true, true, :words),
    do: gettext("Found by words. The model reads the tools now: press Enter again in a moment.")

  defp described(socket, name) do
    with {:ok, caller} <- caller(socket),
         {:ok, tool} <- Catalog.describe(caller, @group, name) do
      tool
    else
      _not_found -> nil
    end
  end

  defp caller(%{assigns: %{context: %{actor: actor, site_id: site_id}}}) when is_binary(site_id),
    do:
      Caller.builder(%{
        user: actor,
        site_id: site_id,
        client_name: gettext("Try it"),
        group: @group,
        read_only: true
      })

  defp caller(_socket), do: :no_site

  @doc """
  What the door answered, as the result panel draws it: `%{tone: :ok | :asked | :refused, title:,
  body:}`, with the `card:` of a call that waits for a person (also the tool page's Try it, `MishkaAutomationWeb.Hub.ToolTry`).
  """
  @spec shown(Call.answer() | {:done, atom()}) :: %{
          required(:tone) => atom(),
          required(:title) => String.t(),
          required(:body) => String.t(),
          optional(:card) => String.t()
        }
  def shown({:ok, answer}),
    do: %{tone: :ok, title: gettext("call_tool · answered"), body: pretty(answer)}

  def shown({:asked, %{call: call, card: card}}),
    do: %{
      tone: :asked,
      card: card,
      title: gettext("call_tool · it waits for a person"),
      body:
        gettext(
          "A decision card went to you in Decisions. Once it is approved, the call {$id} runs once and its answer shows here. Keep this window open: when it is closed, the question ends and nothing runs.",
          id: call
        )
    }

  def shown({:done, :ok}),
    do: %{
      tone: :ok,
      title: gettext("call_tool · it ran already"),
      body: gettext("A yes runs it once. Its line is in the calls of the tool.")
    }

  def shown({:done, _refused_or_failed}),
    do: %{
      tone: :refused,
      title: gettext("call_tool · it ended already"),
      body: gettext("It does not run any more. Its line is in the calls of the tool.")
    }

  def shown({:refused, reason}),
    do: %{tone: :refused, title: gettext("call_tool · refused"), body: refused(reason)}

  def shown({:failed, message}),
    do: %{tone: :refused, title: gettext("call_tool · failed"), body: to_string(message)}

  defp refused(:not_found), do: gettext("It is not a tool you may use here.")

  defp refused(:site),
    do: gettext("Only a master names a site. Leave site out: you act on this site.")

  defp refused({:check, sentence}), do: sentence
  defp refused({:person, sentence}), do: sentence
  defp refused({:never, sentence}), do: sentence
  defp refused({:blocked, sentence}), do: sentence
  defp refused({:invalid, sentence, _table}), do: sentence

  defp refused({:slow_down, ms}),
    do: gettext("Too many calls a minute. Try again in {$s} s.", s: div(ms, 1000) + 1)

  defp refused(other), do: {:refused, other} |> Error.of() |> Error.sentence_of()

  defp pretty(answer) do
    answer
    |> JSON.encode!()
    |> String.slice(0, 1200)
  end

  # The page where the person can do something about it; none for a tool they are told nothing of.
  defp way({why, tool, _server}) when why in [:sign_in, :paused],
    do: {gettext("Open the server"), Routes.hub_server_path(tool.server_id)}

  defp way({:error, :not_found}), do: nil

  defp way(kept),
    do: {gettext("Open the tool"), kept |> elem(1) |> Map.fetch!(:name) |> Routes.tool_path()}

  @doc "What a tool takes, by name, as the form below asks for it: the needed ones first."
  @spec takes(MishkaAutomation.Hub.Tool.t()) :: String.t()
  def takes(tool) do
    case ToolInputs.of(tool) do
      [] -> gettext("nothing")
      inputs -> Enum.map_join(inputs, ", ", & &1.name)
    end
  end

  # The page counted the tools of its own site, so none on All sites.
  defp findable(%{pick?: true}), do: nil
  defp findable(%{record: %{ok?: true, result: facts}}), do: facts[:findable]
  defp findable(_not_read), do: nil

  @doc "The words of what the site lets a tool do alone."
  @spec policy_text(atom()) :: String.t()
  def policy_text(:alone), do: gettext("Runs alone")
  def policy_text(:ask), do: gettext("Asks a person first")
  def policy_text(:person), do: gettext("Only a person")
  def policy_text(:never), do: gettext("Never")

  # The words the search ran for still stand in the field.
  @impl true
  def handle_async(:search, {:ok, {q, %{tools: tools, by: by}}}, %{assigns: %{q: q}} = socket),
    do: {:noreply, assign(socket, found: Enum.take(tools, @shown), by: by, asked?: true)}

  def handle_async(:search, _late_or_lost, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:site?, is_binary(assigns.context[:site_id]))
      |> assign(:meaning?, ToolVectors.found_by(assigns.context[:site_id]) == :meaning)
      |> assign(:tools, findable(assigns))
      |> assign(
        :policy,
        assigns.picked &&
          assigns.context[:site_id]
          |> Rules.of()
          |> Rules.verdict(assigns.picked, nil)
          |> Map.fetch!(:cap)
      )

    ~H"""
    <section
      id={@id}
      class="min-w-0 rounded-2xl border border-[#ecebe6] bg-white p-5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      aria-labelledby={@id <> "-title"}
      data-testid="hub-tryout"
    >
      <h2
        id={@id <> "-title"}
        class={["m-0 text-base font-semibold text-[#17161a]", Components.space_font()]}
      >
        {gettext("Find, describe, call")}
      </h2>
      <p class="m-0 text-xs font-medium text-[#6f6d68]">
        {gettext(
          "An agent on /mcp/all does not get every tool. It gets a few and searches the rest. Try it as an agent would, as you, read only."
        )}
        <span data-testid="hub-tryout-by" data-by={@by}>{by_text(@meaning?, @asked?, @by)}</span>
        <span :if={@tools} data-testid="hub-tryout-count">{gettext(
          ".input {$count :number}\n.match $count\none {{You may find 1 tool here.}}\n* {{You may find {$count} tools here.}}",
          count: @tools
        )}</span>
      </p>

      <Tried.site
        :if={@pick?}
        id="hub-tryout-site"
        user={@master}
        chosen={@context[:site_id]}
        told={component()}
        class="mt-3"
      />

      <form
        :if={@site?}
        id={@id <> "-find"}
        phx-change="find"
        phx-submit="search"
        phx-target={@myself}
        class="mt-3"
      >
        <label class="flex items-center gap-2">
          <span class={[Components.mono_font(), "flex-none text-xs font-semibold text-[#4f4bcc]"]}>
            find_tools
          </span>
          <input
            id={@id <> "-q"}
            type="text"
            name="q"
            value={@q}
            phx-debounce="250"
            aria-label={gettext("What the agent wants to do")}
            placeholder={gettext("what you want to do, like: list workflows")}
            autocomplete="off"
            class="mk-in h-[38px] w-full rounded-[10px] border border-[#e3e1da] bg-white px-3 text-[13px] font-medium text-[#17161a]"
            data-testid="hub-tryout-query"
          />
        </label>
        <span
          :if={@tried && @record.ok?}
          id={@id <> "-arrived"}
          class="hidden"
          phx-mounted={JS.focus(to: "#" <> @id <> "-q")}
          data-testid="hub-tryout-arrived"
        ></span>
      </form>

      <div :if={@site?} class="mt-2 flex flex-col gap-1.5" data-testid="hub-tryout-found">
        <button
          :for={tool <- @found}
          type="button"
          phx-click="pick"
          phx-value-name={tool.name}
          phx-target={@myself}
          aria-pressed={to_string(@picked != nil and @picked.name == tool.name)}
          class={[
            "mk-card flex w-full cursor-pointer items-center gap-2.5 rounded-[11px] border px-[11px] py-2 text-left",
            ((@picked != nil and @picked.name == tool.name) && "border-[#5b57d6] bg-[#faf9ff]") ||
              "border-[#ecebe6] bg-[#faf9f6]"
          ]}
          data-testid="hub-tryout-tool"
        >
          <span class="min-w-0 flex-[0_1_45%]"><Cells.tool_name name={tool.name} /></span>
          <span class="min-w-0 flex-auto truncate text-xs font-medium text-[#5c5a54]">
            {tool.summary}
          </span>
        </button>
        <div
          :if={@found == []}
          class="rounded-xl border border-[#ecebe6] bg-[#faf9f6] p-3 text-center"
          data-testid="hub-tryout-none"
        >
          <div class="text-[12.5px] font-bold text-[#17161a] [overflow-wrap:anywhere]">
            {(@why && gettext("\"{$name}\" cannot be tried here", name: @tried)) ||
              (@searched? && gettext("No tool fits \"{$q}\"", q: @q)) ||
              gettext("Say what you want to do")}
          </div>
          <div
            class="mt-0.5 text-[11.5px] font-medium text-[#6f6d68]"
            data-testid={(@why && "hub-tryout-why") || nil}
          >
            {@why ||
              (@searched? && gettext("An agent would try other words, or ask you.")) ||
              gettext("For example: list workflows, read a run, find a post.")}
          </div>
          <.link
            :if={@why && @way}
            navigate={elem(@way, 1)}
            class="mt-1.5 inline-block text-xs font-extrabold text-[#4f4bcc] no-underline"
            data-testid="hub-tryout-way"
          >
            {elem(@way, 0)}
          </.link>
        </div>
      </div>

      <div
        :if={@picked}
        class="mk-in mt-3 rounded-xl border border-[#ecebe6] p-3"
        data-testid="hub-tryout-picked"
      >
        <div class="flex flex-wrap items-center gap-2">
          <span class={[Components.mono_font(), "text-xs font-semibold text-[#4f4bcc]"]}>
            describe_tool
          </span>
          <span class={[Components.mono_font(), "text-xs font-semibold text-[#17161a]"]}>
            {@picked.name}
          </span>
          <span class="flex-auto"></span>
          <span class="rounded-full bg-[#f2f1ec] px-[9px] py-0.5 text-[11px] font-bold text-[#5c5a54]">
            {policy_text(@policy)}
          </span>
        </div>
        <div class="mt-2 grid grid-cols-[70px_minmax(0,1fr)] gap-x-2.5 gap-y-1 text-xs">
          <span class="font-medium text-[#6f6d68]">{gettext("Does")}</span>
          <span class="font-semibold text-[#3a382f]">{@picked.summary || "—"}</span>
          <span class="font-medium text-[#6f6d68]">{gettext("Takes")}</span>
          <span class="font-semibold text-[#3a382f]">{takes(@picked)}</span>
          <span class="font-medium text-[#6f6d68]">{gettext("From")}</span>
          <span class="font-semibold text-[#3a382f]">{@picked.source || "—"}</span>
        </div>
        <div :if={@keys != []} class="mt-2.5" data-testid="hub-tryout-args">
          <.args_form
            id={args_id(@picked)}
            tool={@picked.name}
            site_id={@context.site_id}
            user={@context.actor}
            keys={@keys}
            typed={@typed}
          />
        </div>
        <div class="mt-2.5 flex flex-wrap items-center gap-2">
          <Components.action_button
            :if={@keys == []}
            variant={:primary}
            phx-click="call"
            phx-target={@myself}
            data-testid="hub-tryout-call"
          >
            call_tool
          </Components.action_button>
          <Components.action_button
            :if={@keys != []}
            variant={:primary}
            type="submit"
            form={args_id(@picked) <> "-form"}
            data-testid="hub-tryout-call"
          >
            call_tool
          </Components.action_button>
          <.link
            navigate={Routes.tool_path(@picked.name)}
            class="text-xs font-extrabold text-[#4f4bcc] no-underline"
          >
            {gettext("Open the tool")}
          </.link>
        </div>
        <div
          :if={@result}
          id="hub-tryout-result"
          tabindex="-1"
          class={["mk-in mt-2.5 rounded-[10px] px-3 py-2.5", Components.dark_block_class()]}
          data-testid="hub-tryout-result"
          data-tone={@result.tone}
        >
          <div class={[
            "text-[10.5px] font-bold",
            (@result.tone == :ok && "text-[#4fd39f]") ||
              (@result.tone == :asked && "text-[#f0b453]") || "text-[#f08aa0]"
          ]}>
            {@result.title}
          </div>
          <div class={[
            Components.mono_font(),
            "mt-[5px] whitespace-pre-wrap text-[11px] leading-[1.55] text-[#e8e6f0] [overflow-wrap:anywhere]"
          ]}>
            {@result.body}
          </div>
          <Tried.card_link
            result={@result}
            class="mt-1.5 inline-block text-xs font-extrabold text-[#b9b6ff] no-underline"
            testid="hub-tryout-card"
          />
        </div>
      </div>

      <div class="mt-3 flex flex-wrap gap-1.5">
        <button
          :for={{key, label, count} <- more(@record)}
          type="button"
          phx-click="hub_more"
          phx-value-what={key}
          class="mk-b2 cursor-pointer rounded-[7px] border-0 bg-[#f2f1ec] px-2 py-0.5 text-[11px] font-bold text-[#5c5a54]"
          data-testid={"hub-more-" <> key}
        >
          {label}
          <span :if={is_integer(count)} class="ml-0.5 text-[#8a877f]">{Localized.number(count)}</span>
        </button>
      </div>
    </section>
    """
  end

  # One form per tool, so the fields of one never keep what was typed for another.
  defp args_id(%{name: name}), do: "hub-tryout-args-" <> String.replace(name, ~r/[^\w-]/, "-")

  attr(:id, :string, required: true)
  attr(:tool, :string, required: true)
  attr(:site_id, :string, required: true)
  attr(:user, :map, required: true)
  attr(:keys, :list, required: true)
  attr(:typed, :map, default: %{})
  attr(:key, :string, default: nil, doc: "The kind of key to call with, when the page asks.")

  attr(:notify_dirty, :boolean,
    default: false,
    doc: "In a window: typed fields are asked about before it closes."
  )

  @doc """
  The fields of what `tool` takes (`MishkaAutomation.Hub.Page.ToolArgs`). Its buttons stand
  outside it, as `<id>-form`'s submits.
  """
  def args_form(assigns) do
    ~H"""
    <.live_component
      module={MishkaGervaz.Form.Web.Live}
      id={@id}
      resource={ToolArgs}
      current_user={@user}
      submit={:external}
      notify_failed
      notify_dirty={@notify_dirty}
      defaults={
        %{tool: @tool, site_id: @site_id, keys: @keys, args: @typed}
        |> Map.merge((@key && %{key: @key}) || %{})
      }
    />
    """
  end

  # The ways in besides Try it, each counted from the page's facts once they are read: the access
  # keys, the agents signed in through OAuth and the outside servers where each person signs in.
  defp more(%{ok?: true, result: facts}) do
    [
      {"keys", gettext("Access keys"), facts.clients.keys},
      {"oauth", gettext("OAuth clients"), facts.clients.agents},
      {"sign_ins", gettext("Per-user sign-ins"), facts.per_person},
      {"long", gettext("Long results"), nil}
    ]
  end

  defp more(_not_read) do
    [
      {"keys", gettext("Access keys"), nil},
      {"oauth", gettext("OAuth clients"), nil},
      {"sign_ins", gettext("Per-user sign-ins"), nil},
      {"long", gettext("Long results"), nil}
    ]
  end
end
