# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Settings.Provider do
  @moduledoc """
  One model provider's page at `/admin/dashboard/automation/settings/providers/:id`, its tab in the
  address (`?tab=overview|models|keys|limits`). `id` is the slug of one of the site's providers
  (`MishkaAutomation.ModelProvider`), or the key of an installed kind the site has none of yet,
  whose page adds it with its first key or its address. It opens from a provider's card in the
  Settings page's Models and providers part, and keeps Settings marked. A provider is one site's,
  so a master on All sites is asked to pick a site.

  The head says whether the provider is connected, turned off or not connected yet, with All
  providers, Test it, Replace the key and Turn it off (or Turn it on, or Add a key). Four numbers
  follow, then the tabs:

    * **Overview**: the facts and the jobs whose model is one of its models;
    * **Models**: its models, each with what it is good at, its price and its calls today;
    * **Keys**: the site's connections that are its key, each opening its page;
    * **Limits**: requests and tokens a minute, a monthly cap and what happens at it, how long a
      call may take and how often a failed one is tried again, in a gervaz form
      (`MishkaAutomation.Settings.StandInForm`, `provider:<id>`).

  The provider, its keys, its models and the jobs are the site's rows, read and written through
  `MishkaAutomation.Settings.Providers` as the person: a key is a connection of the site
  (`MishkaAutomation.Connection`) linked to it, Turn it off and a model's switch are the rows' own
  updates, "Set it up" (its name, address and wire), "Add a model by its id" and the limits are
  small gervaz forms (`MishkaAutomation.Settings.StandInForm`). The four numbers and a model's
  calls are still samples (`MishkaAutomation.Settings.Sample`, #257). The page follows the site's
  provider rows (`MishkaAutomation.Topics.models/1`) and reads them again when they change,
  unless the limits hold changes.

  **Test it** asks the provider's conformance test (`MishkaAutomation.Settings.Providers.test/2`,
  #263), which runs in the background (its `:conform` job), never in this process. While it runs
  the head says "Testing…" and the band shows its three steps (checking the key, listing its
  models, running the conformance test) and each check as it ends, a stream heard on
  `MishkaAutomation.Topics.provider_tests/1`; at the end the band says whether every model passed,
  and the Overview's "Conformance test" reads the row's mark.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.settings.provider")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Connection, ModelProvider, Topics}
  alias MishkaAutomation.Settings.{Providers, StandInForm}
  alias MishkaAutomationWeb.{Components, Routes, UIAdapter}
  alias MishkaAutomationWeb.Settings.{ConnectionCells, Frame}
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, LivePage, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.JS

  @tabs ~w(overview models keys limits)
  @key_window "provider-key-window"
  @model_drawer "provider-model-drawer"
  @limits "provider-limits"
  @setup_window "provider-setup-window"
  @model_window "provider-model-window"

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(
        page_title: gettext("Provider"),
        provider: nil,
        tab: "overview",
        params: %{},
        round: 0,
        limits_dirty?: false,
        model: nil,
        key_name: nil,
        test: nil,
        following: nil,
        check_labels: Providers.check_labels()
      )
      |> stream_configure(:test_lines, dom_id: &"test-line-#{&1.model}-#{&1.key}")
      |> stream(:test_lines, [])
      |> Windows.attach(outside: [@limits], start_over: :round)
      |> Toast.attach()
      |> LivePage.follow(&Topics.models/1)

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "overview"

    new_socket =
      socket
      |> assign(tab: tab, params: Map.take(params, ["tab"]))
      |> load(id)
      |> follow_tests()

    {:noreply, new_socket}
  end

  # The site's conformance tests as they run, heard once the page is connected (#263).
  defp follow_tests(
         %{assigns: %{current_user: %{site_id: site_id}, following: site_id}} = socket
       ),
       do: socket

  defp follow_tests(%{assigns: %{current_user: %{site_id: site_id}}} = socket)
       when is_binary(site_id) do
    if connected?(socket),
      do:
        Enum.each(
          Topics.provider_tests(site_id),
          &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1)
        )

    assign(socket, :following, site_id)
  end

  defp follow_tests(socket), do: socket

  defp load(socket, id) do
    case Providers.find(socket.assigns.current_user.site_id, id) do
      nil -> assign(socket, provider: nil)
      provider -> socket |> assign(page_title: provider.name) |> shown(provider)
    end
  end

  defp fresh(%{assigns: %{provider: provider}} = socket), do: load(socket, provider.id)

  defp shown(socket, provider) do
    assign(socket,
      provider: provider,
      off?: provider.off?,
      keys: Enum.map(provider.keys, & &1.connection),
      jobs: Providers.jobs(socket.assigns.current_user.site_id, [provider]),
      models_off: for(%{off?: true, id: id} <- provider.models, do: id),
      limits: Providers.limits(provider),
      setup: Providers.setup(provider),
      model_keys: Providers.model_keys()
    )
    |> tested(provider.row)
  end

  # The test as the row says it, so a reload, a second tab and a missed message agree: a test
  # asked and not ended runs; one this page saw running that the row ended shows its end.
  defp tested(%{assigns: %{test: test}} = socket, row) do
    case {ModelProvider.testing?(row || %{}), test} do
      {true, %{state: :running}} -> socket
      {true, _none} -> assign(socket, :test, %{state: :running, step: :key})
      {false, %{state: :running}} -> assign(socket, :test, ended(row.last_test))
      {false, _test} -> socket
    end
  end

  defp ended(%{"outcome" => outcome} = last),
    do: %{
      state: :ended,
      outcome: String.to_existing_atom(outcome),
      sentence: last["sentence"],
      tested: last["tested"] || 0,
      passed: last["passed"] || 0
    }

  defp ended(_last),
    do: %{
      state: :ended,
      outcome: :failed,
      sentence: gettext("The test ended."),
      tested: 0,
      passed: 0
    }

  # A key's page; with a second key, it offers a switch between the provider's keys.
  defp key_path(key, [_, _ | _], provider),
    do: Routes.connection_path(key, from: "provider:" <> provider.id)

  defp key_path(key, _keys, _provider), do: Routes.connection_path(key)

  # What a provider still needs first: its address (before a key, for a kind that needs both).
  defp needs_address?(%{needs: :address}), do: true
  defp needs_address?(%{needs: :both, base_url: nil}), do: true
  defp needs_address?(_provider), do: false

  ## What the person presses

  @impl true
  def handle_event("test", _params, %{assigns: %{off?: true}} = socket),
    do:
      {:noreply,
       Toast.push(socket, :warn, gettext("It is turned off. Turn it on first, then test it."))}

  def handle_event("test", _params, %{assigns: %{test: %{state: :running}}} = socket),
    do:
      {:noreply,
       Toast.push(socket, :info, gettext("The test is still running. It takes a few seconds."))}

  def handle_event("test", _params, socket) do
    %{provider: provider, current_user: user} = socket.assigns

    new_socket =
      case Providers.test(user, provider) do
        {:ok, _row} ->
          socket
          |> assign(:test, %{state: :running, step: :key})
          |> stream(:test_lines, [], reset: true)

        {:error, sentence} when is_binary(sentence) ->
          Toast.push(socket, :warn, sentence)

        {:error, _refused} ->
          Toast.push(socket, :error, gettext("You may not test the providers of this site."))
      end

    {:noreply, new_socket}
  end

  def handle_event("key", _params, %{assigns: %{keys: [key | _rest] = keys}} = socket),
    do: {:noreply, push_navigate(socket, to: key_path(key, keys, socket.assigns.provider))}

  def handle_event("key", params, socket), do: handle_event("add_key", params, socket)

  def handle_event("add_key", _params, %{assigns: %{current_user: %{site_id: nil}}} = socket),
    do: {:noreply, Toast.push(socket, :warn, gettext("Pick a site in the top bar first."))}

  def handle_event("add_key", _params, socket) do
    %{provider: provider, current_user: user} = socket.assigns
    window = if needs_address?(provider), do: @setup_window, else: @key_window

    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:key_name, Providers.key_name(user.site_id, provider))
      |> Windows.open(window)

    {:noreply, new_socket}
  end

  def handle_event("setup", _params, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> Windows.open(@setup_window)

    {:noreply, new_socket}
  end

  def handle_event("off", _params, socket) do
    %{provider: provider, jobs: jobs} = socket.assigns
    ids = model_ids(provider)
    {mine, others} = Enum.split_with(jobs, &(&1.model in ids))
    {stops, falls} = Enum.split_with(mine, &(&1.fallback == "stop" or &1.fallback in ids))
    backups = Enum.filter(others, &(&1.fallback in ids))

    confirm = [
      title: gettext("Turn {$provider} off?", provider: provider.name),
      body: off_text(falls, stops, backups),
      tone: ((mine == [] and backups == []) && :warn) || :danger,
      confirm_label: gettext("Turn it off"),
      cancel_label: gettext("Cancel")
    ]

    {:noreply, Ask.ask(socket, confirm, nil, &switch(&1, false))}
  end

  def handle_event("on", _params, socket), do: {:noreply, switch(socket, true)}

  def handle_event("use_model", %{"id" => id}, socket) do
    case id in socket.assigns.models_off do
      true -> {:noreply, Toast.push(socket, :warn, gettext("Turn the model on first."))}
      false -> {:noreply, push_navigate(socket, to: Routes.settings_path("models"))}
    end
  end

  def handle_event("model", %{"id" => id}, socket) do
    case find_model(socket.assigns.provider, id) do
      nil ->
        {:noreply, socket}

      model ->
        new_socket =
          socket
          |> assign(:model, model)
          |> Windows.open(@model_drawer, :drawer)

        {:noreply, new_socket}
    end
  end

  def handle_event("model_off", %{"id" => id}, socket) do
    case find_model(socket.assigns.provider, id) do
      nil ->
        {:noreply, socket}

      model ->
        {users, others} = Enum.split_with(socket.assigns.jobs, &(&1.model == model.key))
        gone = ["stop" | for(%{off?: true, key: key} <- socket.assigns.provider.models, do: key)]
        {stops, falls} = Enum.split_with(users, &(&1.fallback in gone))
        backups = Enum.filter(others, &(&1.fallback == model.key))

        confirm = [
          title: gettext("Turn {$model} off?", model: model.name),
          body: model_off_text(falls, stops, backups),
          tone: ((users == [] and backups == []) && :warn) || :danger,
          confirm_label: gettext("Turn it off"),
          cancel_label: gettext("Cancel")
        ]

        {:noreply, Ask.ask(socket, confirm, nil, &flip_model(&1, model, false))}
    end
  end

  def handle_event("model_on", %{"id" => id}, socket) do
    case find_model(socket.assigns.provider, id) do
      nil -> {:noreply, socket}
      model -> {:noreply, flip_model(socket, model, true)}
    end
  end

  def handle_event("add_model", _params, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> Windows.open(@model_window)

    {:noreply, new_socket}
  end

  def handle_event("discard_limits", _params, socket) do
    text =
      case socket.assigns.limits_dirty? do
        true -> gettext("Your changes were discarded.")
        false -> gettext("There is nothing to discard.")
      end

    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:limits_dirty?, false)
      |> Toast.push(:info, text)

    {:noreply, new_socket}
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp price_text(%{price_in: price_in, price_out: price_out})
       when price_in in [nil, 0] and price_out in [nil, 0],
       do: gettext("your own hardware")

  defp price_text(model),
    do:
      gettext("${$in} in · ${$out} out",
        in: to_string(model.price_in),
        out: to_string(model.price_out)
      )

  defp dollars(price) when price in [nil, 0], do: gettext("none")
  defp dollars(price), do: "$" <> to_string(price)

  defp jobs_of(model, jobs) do
    case Enum.filter(jobs, &(&1.model == model.key)) do
      [] -> gettext("none")
      mine -> Enum.map_join(mine, ", ", & &1.name)
    end
  end

  defp model_chips(nil, _off), do: []

  defp model_chips(model, off) do
    case model.id in off do
      true -> [{:mute, gettext("Off")}, {:mute, model.good}]
      false -> [{:ok, gettext("On")}, {:mute, model.good}]
    end
  end

  # What the provider plugin says the model can do; nothing claimed for one it does not list.
  defp model_can(model) do
    [
      tools: gettext("Tool calls"),
      typed_output: gettext("Typed output"),
      thinking: gettext("Thinking set by effort"),
      prompt_cache: gettext("Prompt cache"),
      tool_search: gettext("Tool search")
    ]
    |> Enum.filter(fn {ability, _label} -> Map.get(model.abilities, ability) end)
    |> Enum.map(&elem(&1, 1))
    |> case do
      [] -> [gettext("Learned by its conformance test")]
      abilities -> abilities
    end
  end

  defp conformance_text(_provider, %{state: :ended, outcome: :passed}),
    do: gettext("Passed just now")

  defp conformance_text(provider, _test), do: conformance_text(provider)

  defp conformance_text(%{row: %{conformance_at: %DateTime{} = at}}),
    do: gettext("Passed on {$date}", date: Calendar.strftime(at, "%d %b"))

  defp conformance_text(%{row: %{last_test: %{"outcome" => outcome, "ended_at" => at}}})
       when outcome in ["failed", "stopped"],
       do: gettext("Did not pass on {$date}", date: String.slice(at, 0, 10))

  defp conformance_text(%{on?: true}), do: gettext("Not run yet")
  defp conformance_text(_provider), do: gettext("Runs when it is connected")

  defp kind_label(%{kind: kind}) do
    case MishkaAutomation.Plugins.fetch(:model_providers, kind) do
      {:ok, module} -> module.info().label
      :error -> kind
    end
  end

  defp off_text([], [], []),
    do:
      gettext(
        "No job uses its models. Its key stays sealed and nothing is deleted. You can turn it on again at any time."
      )

  defp off_text(falls, stops, backups),
    do:
      [
        falls != [] &&
          gettext(
            "These jobs use its models: {$jobs}. Each one uses its fallback until you change it.",
            jobs: Enum.map_join(falls, ", ", & &1.name)
          ),
        stops != [] &&
          gettext(
            "These jobs use its models and fall back to no other model: {$jobs}. Each one stops until you change it.",
            jobs: Enum.map_join(stops, ", ", & &1.name)
          ),
        backups != [] &&
          gettext(
            "These jobs fall back to its models: {$jobs}. Each one stops when its own model fails.",
            jobs: Enum.map_join(backups, ", ", & &1.name)
          ),
        gettext("Its key stays sealed and nothing is deleted.")
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(" ")

  defp find_model(provider, id), do: Enum.find(provider.models, &(&1.id == id))

  defp model_off_text([], [], []),
    do: gettext("No job uses it. No step can pick it until you turn it on again.")

  defp model_off_text(falls, stops, backups),
    do:
      [
        falls != [] &&
          gettext("The job {$jobs} uses it. From the next call it uses its fallback.",
            jobs: quoted(falls)
          ),
        stops != [] &&
          gettext(
            "The job {$jobs} uses it and has no fallback it can use. From the next call it stops.",
            jobs: quoted(stops)
          ),
        backups != [] &&
          gettext(
            "The job {$jobs} falls back to it. From the next call it stops when its own model fails.",
            jobs: quoted(backups)
          ),
        gettext("No step can pick it until you turn it on again.")
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(" ")

  defp quoted(jobs), do: Enum.map_join(jobs, " and ", &~s("#{&1.name}"))

  defp flip_model(socket, model, on?) do
    %{provider: provider, current_user: user} = socket.assigns

    case Providers.switch_model(user, provider, model.id, on?) do
      {:ok, _off} when on? ->
        socket
        |> fresh()
        |> Toast.push(:ok, gettext("{$model} can be picked again.", model: model.name))

      {:ok, _off} ->
        socket
        |> fresh()
        |> Toast.push(:warn, gettext("{$model} is off.", model: model.name),
          undo: {:model_on, model.id}
        )

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not change the models of this site."))
    end
  end

  defp switch(socket, on?) do
    %{provider: provider, current_user: user} = socket.assigns

    case Providers.switch(user, provider, on?) do
      {:ok, _off} when on? ->
        socket
        |> fresh()
        |> Toast.push(:ok, gettext("{$provider} is on again.", provider: provider.name))

      {:ok, _off} ->
        socket
        |> fresh()
        |> Toast.push(
          :warn,
          gettext("{$provider} is off for this site.", provider: provider.name),
          undo: :provider_on
        )

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not change the providers of this site."))
    end
  end

  @impl true
  def handle_info({:toast_undo, :provider_on}, socket), do: {:noreply, switch(socket, true)}

  def handle_info({:toast_undo, {:model_on, id}}, socket) do
    case find_model(socket.assigns.provider, id) do
      nil -> {:noreply, socket}
      model -> {:noreply, flip_model(socket, model, true)}
    end
  end

  def handle_info({:form_dirty, @limits <> _round, dirty?}, socket),
    do: {:noreply, assign(socket, :limits_dirty?, dirty?)}

  def handle_info({:form_saved, :create, %StandInForm{setting: "provider_setup:" <> _}}, socket) do
    new_socket =
      socket
      |> Windows.close(@setup_window)
      |> Toast.push(
        :ok,
        gettext("{$provider} is set up.", provider: socket.assigns.provider.name)
      )
      |> opened()

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %StandInForm{setting: "provider_model:" <> _}}, socket) do
    new_socket =
      socket
      |> Windows.close(@model_window)
      |> fresh()
      |> Toast.push(
        :ok,
        gettext("The model is added. It can take a job once its conformance test passes.")
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %StandInForm{}}, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:limits_dirty?, false)
      |> fresh()
      |> Toast.push(
        :ok,
        gettext("The limits of {$provider} are saved.", provider: socket.assigns.provider.name)
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %Connection{name: name} = connection}, socket) do
    %{provider: provider, current_user: user} = socket.assigns

    new_socket =
      case Providers.add_key(user, user.site_id, provider.id, connection) do
        {:ok, _row} ->
          socket
          |> Windows.close(@key_window)
          |> Toast.push(:ok, gettext("\"{$name}\" was saved.", name: to_string(name)))
          |> opened()

        {:error, _refused} ->
          socket
          |> Windows.close(@key_window)
          |> fresh()
          |> Toast.push(
            :error,
            gettext("\"{$name}\" was saved, but it could not become this provider's key.",
              name: to_string(name)
            )
          )
      end

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, Connection}, socket),
    do: {:noreply, Windows.close(socket, @key_window)}

  def handle_info(%Phoenix.Socket.Broadcast{topic: "automation:model" <> _}, socket) do
    case socket.assigns do
      %{provider: %{}, limits_dirty?: false} -> {:noreply, LivePage.soon(socket, &opened/1)}
      _held -> {:noreply, socket}
    end
  end

  def handle_info(
        {:automation_conformance, id, event},
        %{assigns: %{provider: %{row: %{id: id}}}} = socket
      ),
      do: {:noreply, heard(socket, event)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp heard(socket, {:step, step}), do: assign(socket, :test, %{state: :running, step: step})

  defp heard(socket, {:checked, result}),
    do:
      stream_insert(socket, :test_lines, %{
        model: result.model,
        key: result.key,
        name: result.name,
        label: Map.get(socket.assigns.check_labels, result.key, result.key),
        state: result.state,
        sentence: result.sentence
      })

  defp heard(socket, {:ended, outcome}) do
    test = %{
      state: :ended,
      outcome: outcome.outcome,
      sentence: outcome.sentence,
      tested: outcome.tested,
      passed: outcome.passed
    }

    socket
    |> assign(:test, test)
    |> told(test, socket.assigns.provider)
  end

  defp heard(socket, _event), do: socket

  defp told(socket, %{outcome: :passed, tested: tested}, provider),
    do:
      Toast.push(
        socket,
        :ok,
        gettext(
          ".input {$count :number}\n.match $count\none {{{$provider} answered. 1 model passed the conformance test.}}\n* {{{$provider} answered. {$count} models passed the conformance test.}}",
          provider: provider.name,
          count: tested
        )
      )

  defp told(socket, %{sentence: sentence}, _provider), do: Toast.push(socket, :warn, sentence)

  # The provider read again; a kind with no row that has one now moves to the row's address.
  defp opened(%{assigns: %{provider: %{row: nil, kind: kind}, current_user: user}} = socket) do
    case Providers.list(user.site_id) |> Enum.filter(&(&1.kind == kind)) |> List.last() do
      %{id: id} -> push_patch(socket, to: Routes.provider_path(id, socket.assigns.params["tab"]))
      nil -> fresh(socket)
    end
  end

  defp opened(socket), do: fresh(socket)

  ## Drawing

  @impl true
  def render(%{provider: nil} = assigns) do
    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="provider-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />
      <RecordPage.not_here
        title={gettext("This provider is not here")}
        text={
          (is_nil(@current_user.site_id) &&
             gettext("A provider is one site's. Pick a site in the top bar to open its providers.")) ||
            gettext("The model providers of this site are on the Settings page.")
        }
        back={gettext("All providers")}
        navigate={Routes.settings_path("models")}
      />
    </div>
    """
  end

  def render(assigns) do
    %{provider: provider, off?: off?} = assigns

    assigns =
      assign(assigns,
        state: state(provider, off?, assigns.test),
        testing?: match?(%{state: :running}, assigns.test),
        connected?: provider.on? and not off?,
        mine: Enum.filter(assigns.jobs, &(&1.model in model_ids(provider))),
        key_window: @key_window,
        model_drawer: @model_drawer,
        key_form: "provider-key-form-#{assigns.round}",
        setup_window: @setup_window,
        setup_form: "provider-setup-#{assigns.round}",
        model_window: @model_window,
        model_form: "provider-model-#{assigns.round}",
        limits_form: "#{@limits}-#{assigns.round}",
        tabs: tabs(assigns)
      )

    ~H"""
    <div class={["flex flex-col gap-4", Components.design_text()]} data-testid="provider-page">
      <Components.design_styles
        nonce={assigns[:csp_nonce]}
        page={__MODULE__}
        user={@current_user}
        counts={assigns[:sidebar_counts]}
      />

      <RecordPage.head
        title={@provider.name}
        title_class={Components.serif_font()}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Settings"), navigate: Routes.settings_path("models")},
          %{label: gettext("Provider")}
        ]}
      >
        <:pill>
          <Frame.pill
            tone={elem(@state, 0)}
            label={elem(@state, 1)}
            big
            pulse={@connected?}
            testid="provider-state"
          />
          <Components.chip :if={@provider.default? and @connected?} testid="provider-default">
            {gettext("the default")}
          </Components.chip>
        </:pill>
        <:sub>{sub(@provider, @off?)}</:sub>
        <:actions>
          <MishkaAutomationWeb.Live.switch held={@live_held} />
          <Components.action_button
            icon="back"
            navigate={Routes.settings_path("models")}
            class="h-10"
            data-testid="provider-all"
          >
            {gettext("All providers")}
          </Components.action_button>
          <Components.action_button
            :if={@connected?}
            id="provider-test"
            icon="pulse"
            phx-click={JS.push("test", loading: "#provider-test")}
            class={["h-10 [&.phx-click-loading]:opacity-60", @testing? && "opacity-60"]}
            aria-busy={to_string(@testing?)}
            data-testid="provider-test"
          >
            {(@testing? && gettext("Testing…")) || gettext("Test it")}
          </Components.action_button>
          <Components.action_button
            :if={@connected?}
            icon="key"
            phx-click="key"
            class="h-10"
            data-testid="provider-key"
          >
            {gettext("Replace the key")}
          </Components.action_button>
          <Components.action_button
            :if={@connected?}
            icon="pause"
            phx-click="off"
            class="h-10 border-[#f0d5dc]! text-[#a23a52]!"
            data-testid="provider-off"
          >
            {gettext("Turn it off")}
          </Components.action_button>
          <Components.action_button
            :if={@provider.on? and @off?}
            variant={:primary}
            icon="play"
            phx-click="on"
            data-testid="provider-on"
          >
            {gettext("Turn it on")}
          </Components.action_button>
          <Components.action_button
            :if={!@provider.on?}
            variant={:primary}
            icon="plus"
            phx-click="add_key"
            data-testid="provider-add"
          >
            {add_text(@provider)}
          </Components.action_button>
        </:actions>
      </RecordPage.head>
      <LivePage.live_band held={@live_held} testid="page-live-band" />

      <.band
        provider={@provider}
        off?={@off?}
        test={@test}
        lines={@streams.test_lines}
        models={length(@provider.models)}
      />

      <div class="grid grid-cols-2 gap-3 lg:grid-cols-4" data-testid="provider-stats">
        <Frame.stat
          label={gettext("Spend this month")}
          sample={sample_note()}
          testid="provider-stat-spend"
          value={(@provider.on? && @provider.spend) || "$0.00"}
          note={
            (@provider.on? && gettext("of {$cap} for all models", cap: @provider.cap)) ||
              gettext("nothing yet")
          }
        />
        <Frame.stat
          label={gettext("Calls today")}
          sample={sample_note()}
          testid="provider-stat-calls"
          value={Frame.number(@provider.calls)}
          note={calls_note(@provider)}
        />
        <Frame.stat
          label={gettext("Refused this week")}
          sample={sample_note()}
          testid="provider-stat-refused"
          value={@provider.refused}
          note={(@provider.refused > 0 && gettext("all fell back and finished")) || gettext("none")}
        />
        <Frame.stat
          label={gettext("Prompt cache hits")}
          sample={sample_note()}
          testid="provider-stat-cache"
          value={@provider.cache}
          note={(@provider.on? && gettext("of the input tokens")) || gettext("n/a")}
        />
      </div>

      <RecordPage.tabs tabs={@tabs} tab={@tab} />

      <div
        :if={@tab == "overview"}
        class="grid grid-cols-1 items-start gap-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.25fr)]"
        data-testid="provider-overview"
      >
        <Frame.part title={gettext("Facts")}>
          <Frame.facts
            mono={[gettext("Address")]}
            rows={[
              {gettext("Address"), @provider.address || gettext("not set")},
              {gettext("Its key"), (@keys != [] && to_string(hd(@keys).name)) || gettext("none yet")},
              {gettext("Runs that start by themselves"),
               (@connected? && gettext("May use it, with the API key")) || gettext("n/a")},
              {gettext("Conformance test"), conformance_text(@provider, @test)},
              {gettext("Comes from the plugin"), kind_label(@provider)}
            ]}
          />
          <div class="mt-3 flex flex-wrap gap-2">
            <Components.action_button
              :if={@provider.row}
              icon="edit"
              phx-click="setup"
              class="h-8!"
              data-testid="provider-setup"
            >
              {gettext("Change its setup")}
            </Components.action_button>
            <Components.action_button
              :if={@keys != []}
              icon="key"
              navigate={key_path(hd(@keys), @keys, @provider)}
              class="h-8!"
              data-testid="provider-connection"
            >
              {gettext("Open its connection")}
            </Components.action_button>
          </div>
        </Frame.part>

        <Frame.part
          flush
          flush_top={16}
          title={gettext("Jobs that use it")}
          sub={gettext("A step names a job. The job names a model. Change it in Settings.")}
          sample={gettext("A job's calls come with the AI steps. The counts are samples until then.")}
          testid="provider-jobs"
        >
          <:tools>
            <.link
              navigate={Routes.settings_path("models")}
              class="whitespace-nowrap text-xs font-extrabold text-[#4f4bcc] no-underline"
              data-testid="provider-jobs-link"
            >
              {gettext("Which model does which job")}
            </.link>
          </:tools>
          <div
            :for={job <- @mine}
            class="grid grid-cols-[minmax(0,1.2fr)_minmax(0,1.2fr)_90px_80px] items-center gap-3 border-b border-[#f0efea] px-5 py-[11px]"
            data-testid="provider-job"
          >
            <span>
              <span class="block text-[13px] font-bold text-[#17161a]">{job.name}</span>
              <span class="block text-[11.5px] font-medium text-[#6f6d68]">{job.sub}</span>
            </span>
            <span class={["text-[11px] font-semibold text-[#17161a]", Components.mono_font()]}>
              {job.model_name}
            </span>
            <span class="text-xs font-medium text-[#6f6d68]">
              {gettext("effort {$effort}", effort: Providers.effort(job.effort))}
            </span>
            <span class={[
              "text-right text-[13px] font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}>
              {Frame.number(job.calls)}
            </span>
          </div>
          <div :if={@mine == []} class="flex flex-col items-center gap-1.5 px-5 py-7 text-center">
            <div class="text-sm font-bold text-[#17161a]">{gettext("No job uses it")}</div>
            <div class="max-w-[380px] text-xs font-medium text-[#6f6d68]">
              {(@connected? && gettext("Pick one of its models for a job in Settings.")) ||
                gettext("Connect it first, then pick one of its models for a job.")}
            </div>
          </div>
        </Frame.part>
      </div>

      <Frame.part
        :if={@tab == "models"}
        flush
        flush_top={16}
        title={gettext("Its models")}
        sub={gettext("Switch one off and no step can pick it. Press a row to see what it can do.")}
        testid="provider-models"
      >
        <:tools>
          <Components.action_button
            :if={@connected?}
            icon="plus"
            phx-click="add_model"
            data-testid="provider-add-model"
          >
            {gettext("Add a model by its id")}
          </Components.action_button>
        </:tools>
        <div :if={@provider.models != []} class="overflow-x-auto">
          <div class={[
            "min-w-[900px] max-[980px]:px-5 max-[980px]:pt-1",
            Components.card_mode(:frame)
          ]}>
            <div class={[
              "grid grid-cols-[minmax(0,1.5fr)_minmax(0,1.2fr)_150px_90px_228px] items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] ps-5 pe-0 py-2.5 text-xs font-semibold text-[#5c5a54]",
              Components.card_mode(:head)
            ]}>
              <span>{gettext("Model")}</span>
              <span>{gettext("Used for")}</span>
              <span>{gettext("Price for 1M tokens")}</span>
              <span class="text-right">{gettext("Calls today")}</span>
              <span class={Components.pinned_actions(:header)}>{gettext("Actions")}</span>
            </div>
            <div
              :for={model <- @provider.models}
              class={[
                "mk-row grid grid-cols-[minmax(0,1.5fr)_minmax(0,1.2fr)_150px_90px_228px] items-center gap-3 border-b border-[#f0efea] ps-5 pe-0 py-[13px]",
                Components.card_mode(:row),
                (model.id in @models_off && "bg-[#faf9f6]") || "bg-white"
              ]}
              data-testid="provider-model"
              data-off={to_string(model.id in @models_off)}
            >
              <button
                type="button"
                phx-click="model"
                phx-value-id={model.id}
                class="block min-w-0 cursor-pointer border-0 bg-transparent p-0 text-left max-[980px]:after:absolute max-[980px]:after:inset-0 max-[980px]:after:content-[''] min-[641px]:max-[980px]:col-span-full"
                data-testid={"provider-model-open-" <> model.id}
              >
                <span class={[
                  "block text-[13px] font-bold",
                  (model.id in @models_off && "text-[#8a877f]") || "text-[#17161a]"
                ]}>
                  {model.name}
                </span>
                <span class={["block text-[10.5px] text-[#5c5a54]", Components.mono_font()]}>
                  {model.id} · {model.good}
                </span>
              </button>
              <span class={["text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}>
                <Components.card_label>{gettext("Used for")}</Components.card_label>
                {used_for(model, @jobs)}
              </span>
              <span class={[
                "text-[11px] text-[#17161a]",
                Components.mono_font(),
                Components.card_mode(:cell)
              ]}>
                <Components.card_label>{gettext("Price for 1M tokens")}</Components.card_label>
                {price_text(model)}
              </span>
              <span class={[
                "text-right text-[13px] font-semibold tracking-[-0.02em] text-[#17161a]",
                Components.space_font(),
                Components.card_mode(:cell)
              ]}>
                <Components.card_label>{gettext("Calls today")}</Components.card_label>
                {Frame.number(model.calls)}
              </span>
              <span
                class={[Components.pinned_actions(:row), "gap-3"]}
                data-role="provider-model-actions"
              >
                <Components.action_button
                  phx-click="use_model"
                  phx-value-id={model.id}
                  class="h-[30px]! px-2.5! text-[11.5px]!"
                  data-testid={"provider-model-use-" <> model.id}
                >
                  {gettext("Use it for a job")}
                </Components.action_button>
                <button
                  type="button"
                  role="switch"
                  aria-checked={to_string(model.id not in @models_off)}
                  aria-label={
                    (model.id in @models_off && gettext("Turn on {$model}", model: model.name)) ||
                      gettext("Turn off {$model}", model: model.name)
                  }
                  phx-click={(model.id in @models_off && "model_on") || "model_off"}
                  phx-value-id={model.id}
                  class={[
                    "relative h-[22px] w-[38px] flex-none cursor-pointer rounded-[12px] border-0 p-0 transition-colors",
                    (model.id in @models_off && "bg-[#d6d3cb]") || "bg-[#1f9d6b]"
                  ]}
                  data-testid={"provider-model-switch-" <> model.id}
                >
                  <span class={[
                    "absolute top-0.5 size-[18px] rounded-full bg-white shadow-[0_1px_3px_rgba(30,28,24,0.25)] transition-[left]",
                    (model.id in @models_off && "left-0.5") || "left-[18px]"
                  ]}></span>
                </button>
              </span>
            </div>
          </div>
        </div>
        <div
          :if={@provider.models == []}
          class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center"
        >
          <Frame.tile tone={:n} icon="spark" size={44} radius="rounded-[13px]" />
          <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
            {gettext("No model yet")}
          </div>
          <div class="max-w-[400px] text-xs font-medium text-[#6f6d68]">
            {(@connected? && gettext("Add one by its id, as the provider names it.")) ||
              gettext("Its models show here once it is connected.")}
          </div>
          <Components.action_button
            :if={!@provider.on?}
            variant={:primary}
            phx-click="add_key"
            class="mt-1.5 h-9! text-[12.5px]!"
          >
            {add_text(@provider)}
          </Components.action_button>
        </div>
        <div class="px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "Prices come from the provider plugin's list. The price is used for budgets and the ledger."
          )}
        </div>
      </Frame.part>

      <Frame.part
        :if={@tab == "keys"}
        flush
        flush_top={16}
        title={gettext("Keys")}
        sub={
          gettext(
            "A key is a connection of this site. With two keys, the second takes over when the first is refused."
          )
        }
        testid="provider-keys"
      >
        <:tools>
          <Components.action_button
            :if={@connected?}
            icon="plus"
            phx-click="add_key"
            data-testid="provider-add-key"
          >
            {gettext("Add a second key")}
          </Components.action_button>
        </:tools>
        <div :if={@keys != []} class="overflow-x-auto">
          <div class="min-w-[640px]">
            <div class="grid grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)_minmax(0,1fr)_110px_150px] items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]">
              <span>{gettext("Key")}</span>
              <span>{gettext("Used for")}</span>
              <span>{gettext("Secret")}</span>
              <span>{gettext("Last used")}</span>
              <span>{gettext("Health")}</span>
            </div>
            <.link
              :for={{key, at} <- Enum.with_index(@keys)}
              navigate={key_path(key, @keys, @provider)}
              class="mk-row grid grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)_minmax(0,1fr)_110px_150px] items-center gap-3 border-b border-[#f0efea] px-5 py-[13px] text-inherit no-underline"
              data-testid="provider-key-row"
            >
              <span class="flex items-center gap-2.5">
                <Frame.tile tone={:a} icon="key" size={30} />
                <span class="text-[13px] font-bold text-[#17161a]">{to_string(key.name)}</span>
              </span>
              <span class="text-xs font-medium text-[#6f6d68]">
                {(at == 0 && gettext("Every call")) || gettext("When the first is refused")}
              </span>
              <span class={["whitespace-nowrap text-[11px] text-[#5c5a54]", Components.mono_font()]}>
                {gettext("sealed")} ••••••••
              </span>
              <span class={["text-[11px] text-[#5c5a54]", Components.mono_font()]}>
                {ConnectionCells.last_used_text(key.last_used_at)}
              </span>
              <span>
                <Components.pill
                  entry={ConnectionCells.health_entry(key)}
                  class="px-[9px]! py-[3px]!"
                  testid={"connection-health-#{key.id}"}
                />
              </span>
            </.link>
          </div>
        </div>
        <div :if={@keys == []} class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center">
          <div class="text-sm font-bold text-[#17161a]">{gettext("No key yet")}</div>
          <div class="text-xs font-medium text-[#6f6d68]">
            {(is_nil(@current_user.site_id) &&
                gettext("A key belongs to one site. Pick a site in the top bar to see its keys.")) ||
              gettext("Add its key and it is sealed as a connection of this site.")}
          </div>
          <Components.action_button
            variant={:primary}
            phx-click="add_key"
            class="mt-1.5 h-9! text-[12.5px]!"
          >
            {add_text(@provider)}
          </Components.action_button>
        </div>
        <div class="px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "Runs that start by themselves use API keys only. A subscription login is used only by a person who starts their own agent."
          )}
        </div>
      </Frame.part>

      <Frame.part
        :if={@tab == "limits"}
        title={gettext("Limits of this provider")}
        sub={
          gettext(
            "They sit on top of the budgets. A call over a limit waits, falls back or stops, as you set here."
          )
        }
        testid="provider-limits"
      >
        <:tools>
          <span
            :if={@limits_dirty?}
            class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
          >
            {gettext("Changes not saved")}
          </span>
        </:tools>
        <div class="mt-4 [&_.grid>div:has(>[data-role=gervaz-hidden-field]:only-child)]:hidden">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@limits_form}
            resource={StandInForm}
            current_user={@current_user}
            submit={:external}
            notify_dirty
            defaults={
              %{
                setting: "provider:" <> @provider.id,
                keys: @limits.keys,
                values: @limits.values,
                columns: 3
              }
            }
          />
        </div>
        <div class="mt-[18px] flex justify-end gap-2">
          <Components.action_button
            phx-click="discard_limits"
            class="h-10"
            data-testid="provider-limits-discard"
          >
            {gettext("Discard")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@limits_form <> "-form"}
            data-testid="provider-limits-save"
          >
            {gettext("Save the limits")}
          </Components.action_button>
        </div>
      </Frame.part>

      <UIAdapter.window
        id={@key_window}
        icon="key"
        title={gettext("A key for {$provider}", provider: @provider.name)}
        sub={gettext("It is sealed when it is saved and never shown again.")}
        request_close={Windows.ask_close(@key_window)}
        class="sm:w-[min(780px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@key_form}
          resource={Connection}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={%{name: @key_name, kind: "api_key", base_url: @provider.base_url}}
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@key_window)}>
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@key_form <> "-form"}
            data-testid="provider-key-save"
          >
            {gettext("Seal the key")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <UIAdapter.window
        id={@setup_window}
        icon="plug"
        title={gettext("Set up {$provider}", provider: @provider.name)}
        sub={
          gettext("Its name, where it answers and what it speaks. A key is added as a connection.")
        }
        request_close={Windows.ask_close(@setup_window)}
        class="sm:w-[min(640px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@setup_form}
          resource={StandInForm}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={
            %{
              setting: "provider_setup:" <> @provider.id,
              keys: @setup.keys,
              values: @setup.values,
              columns: 2
            }
          }
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@setup_window)}>
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@setup_form <> "-form"}
            data-testid="provider-setup-save"
          >
            {gettext("Save")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <UIAdapter.window
        id={@model_window}
        icon="spark"
        title={gettext("Add a model to {$provider}", provider: @provider.name)}
        sub={gettext("It can take a job once its conformance test passes.")}
        request_close={Windows.ask_close(@model_window)}
        class="sm:w-[min(640px,calc(100vw-48px))]"
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@model_form}
          resource={StandInForm}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={
            %{
              setting: "provider_model:" <> @provider.id,
              keys: @model_keys.keys,
              values: @model_keys.values,
              columns: 2
            }
          }
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@model_window)}>
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@model_form <> "-form"}
            data-testid="provider-model-save"
          >
            {gettext("Add the model")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <Windows.drawer
        id={@model_drawer}
        title={(@model && @model.name) || gettext("A model")}
        sub={@model && @model.id <> " · " <> @provider.name}
        icon="spark"
        tone={(@model && @model.id in @models_off && :mute) || :info}
        chips={model_chips(@model, @models_off)}
        ui={UIAdapter}
      >
        <div :if={@model} class="flex flex-col gap-[18px]" data-testid="provider-model-drawer">
          <Components.drawer_section title={gettext("What it can do")}>
            <div class="flex flex-wrap gap-1.5">
              <span
                :for={can <- model_can(@model)}
                class="rounded-lg border border-[#ecebe6] bg-[#faf9f6] px-2.5 py-1 text-[11.5px] font-semibold text-[#3a382f]"
              >
                {can}
              </span>
            </div>
          </Components.drawer_section>
          <Components.drawer_section title={gettext("On this site")}>
            <Components.drawer_rows rows={[
              {gettext("Does the job"), jobs_of(@model, @jobs)},
              {gettext("Calls today"), Frame.number(@model.calls)},
              {gettext("Price for 1M tokens in"), dollars(@model.price_in)},
              {gettext("Price for 1M tokens out"), dollars(@model.price_out)},
              {gettext("Conformance test"),
               (@model.conformed? && gettext("Passed")) || gettext("Not run yet")}
            ]} />
          </Components.drawer_section>
          <Components.drawer_note>
            {gettext(
              "The calls are sample data until the usage rows come. The prices come from the provider plugin."
            )}
          </Components.drawer_note>
        </div>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@model_drawer)}>
            {gettext("Close")}
          </Components.action_button>
          <Components.action_button
            :if={@model}
            variant={:primary}
            phx-click="use_model"
            phx-value-id={@model.id}
          >
            {gettext("Use it for a job")}
          </Components.action_button>
        </:footer>
      </Windows.drawer>

      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  attr(:provider, :map, required: true)
  attr(:off?, :boolean, required: true)
  attr(:test, :map, default: nil)
  attr(:lines, :any, required: true)
  attr(:models, :integer, default: 0)

  defp band(%{provider: %{on?: true}, off?: true} = assigns) do
    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#e4e2dc] bg-[#f7f6f3] px-[18px] py-[13px]"
      data-testid="provider-band"
    >
      <Frame.tile tone={:n} icon="pause" size={36} radius="rounded-[10px]" />
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Turned off for this site")}
        </div>
        <div class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]">
          {gettext(
            "No step can use its models. A job that names one uses its fallback. Its key stays sealed."
          )}
        </div>
      </div>
      <Components.action_button variant={:primary} phx-click="on" class="h-9! text-[12.5px]!">
        {gettext("Turn it on")}
      </Components.action_button>
    </section>
    """
  end

  defp band(%{provider: %{on?: false}} = assigns) do
    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-dashed border-[#dcdaf7] bg-[#faf9ff] px-[18px] py-[13px]"
      data-testid="provider-band"
    >
      <Frame.tile tone={:l} icon="plug" size={36} radius="rounded-[10px]" />
      <div class="min-w-0 flex-[1_1_380px]">
        <div class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}>
          {gettext("Not connected yet")}
        </div>
        <div class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]">
          {(@provider.needs == :address &&
              gettext("Give the address of your server. Nothing leaves your network.")) ||
            gettext(
              "Add its key. It is sealed as a connection of this site, and its models show here."
            )}
        </div>
      </div>
      <Components.action_button variant={:primary} phx-click="add_key" class="h-9! text-[12.5px]!">
        {add_text(@provider)}
      </Components.action_button>
    </section>
    """
  end

  defp band(%{test: %{state: state}} = assigns) when state in [:running, :ended] do
    assigns = assign(assigns, :look, test_look(assigns.test, assigns.provider))

    ~H"""
    <section
      class={["mk-in rounded-2xl border px-[18px] py-[13px]", @look.box]}
      data-testid="provider-band"
      data-state={@look.state}
    >
      <div class="flex flex-wrap items-center gap-3">
        <Frame.tile tone={@look.tone} icon={@look.icon} size={36} radius="rounded-[10px]" />
        <div class="min-w-0 flex-[1_1_380px]">
          <div
            class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}
            data-testid="provider-band-title"
          >
            {@look.title}
          </div>
          <div
            class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]"
            data-testid="provider-band-text"
          >
            {@look.text}
          </div>
        </div>
      </div>
      <div :if={@test.state == :running} class="mt-3">
        <div class="h-1.5 overflow-hidden rounded-[4px] bg-[#e4e2f7]">
          <div
            class="mk-stripes h-full rounded-[4px] bg-[#6d69e6] transition-[width] duration-900 ease-linear"
            style={"width: " <> test_pct(@test.step)}
            data-testid="provider-test-bar"
          >
          </div>
        </div>
        <div class="mt-1.5 text-xs font-medium text-[#6f6d68]" data-testid="provider-test-now">
          {test_now(@test.step)}
        </div>
      </div>
      <div
        id="provider-test-lines"
        phx-update="stream"
        class={[
          "mt-2.5 flex flex-col gap-1 empty:hidden",
          @look.state == "passed" && "hidden"
        ]}
        data-testid="provider-test-lines"
      >
        <div
          :for={{dom_id, line} <- @lines}
          id={dom_id}
          class="flex items-baseline justify-between gap-3 text-[11.5px] font-medium text-[#5c5a54]"
          title={line.sentence}
          data-testid="provider-test-line"
          data-state={line.state}
        >
          <span class="min-w-0 truncate">
            <span class="font-bold text-[#17161a]">{line.label}</span> · {line.name}
          </span>
          <span class={["flex-none font-bold", line_tone(line.state)]}>{line_word(line.state)}</span>
        </div>
      </div>
    </section>
    """
  end

  defp band(assigns), do: ~H""

  defp test_look(%{state: :running}, provider),
    do: %{
      state: "testing",
      box: "border-[#c3c1f0] bg-[#faf9ff]",
      tone: :l,
      icon: "pulse",
      title: gettext("Testing {$provider}", provider: provider.name),
      text: gettext("One small call for each model: typed output, a tool call, a long input.")
    }

  defp test_look(%{outcome: :passed, tested: tested}, _provider),
    do: %{
      state: "passed",
      box: "border-[#cfe9dc] bg-[#f3f8f4]",
      tone: :g,
      icon: "check",
      title: gettext("All its models passed"),
      text:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 model answered and passed the conformance test just now.}}\n* {{{$count} models answered and passed the conformance test just now.}}",
          count: tested
        )
    }

  defp test_look(%{outcome: outcome, sentence: sentence}, _provider),
    do: %{
      state: to_string(outcome),
      box: "border-[#f0d5dc] bg-[#fdf6f8]",
      tone: :r,
      icon: (outcome == :stopped && "pause") || "warn",
      title:
        (outcome == :stopped && gettext("The test stopped")) ||
          gettext("Not every model passed"),
      text: sentence
    }

  defp test_pct(:key), do: "20%"
  defp test_pct(:models), do: "55%"
  defp test_pct(_conformance), do: "90%"

  defp test_now(:key), do: gettext("Checking the key…")
  defp test_now(:models), do: gettext("Listing its models…")
  defp test_now(_conformance), do: gettext("Running the conformance test…")

  defp line_tone(:passed), do: "text-[#177a53]"
  defp line_tone(:failed), do: "text-[#a23a52]"
  defp line_tone(_state), do: "text-[#8a8780]"

  defp line_word(:passed), do: gettext("passed")
  defp line_word(:failed), do: gettext("did not pass")
  defp line_word(:not_offered), do: gettext("not offered")
  defp line_word(_not_run), do: gettext("not run")

  defp tabs(assigns) do
    path = Routes.provider_path(assigns.provider.id)

    [
      {"overview", gettext("Overview"), nil},
      {"models", gettext("Models"), length(assigns.provider.models)},
      {"keys", gettext("Keys"), length(assigns.keys)},
      {"limits", gettext("Limits"), nil}
    ]
    |> Enum.map(fn {key, label, count} ->
      %{
        key: key,
        label: label,
        count: count,
        patch: RecordPage.tab_path(path, assigns.params, key)
      }
    end)
  end

  defp model_ids(provider), do: Enum.map(provider.models, & &1.key)

  defp used_for(model, jobs) do
    case Enum.filter(jobs, &(&1.model == model.key)) do
      [] -> gettext("no job yet")
      used -> Enum.map_join(used, ", ", & &1.name)
    end
  end

  defp state(%{on?: false}, _off?, _test), do: {:mute, gettext("Not connected")}
  defp state(_provider, true, _test), do: {:mute, gettext("Turned off")}
  defp state(_provider, false, %{state: :running}), do: {:info, gettext("Testing…")}
  defp state(_provider, false, _test), do: {:ok, gettext("Connected")}

  defp sub(%{on?: true} = provider, false) do
    count = length(provider.models)

    gettext(
      ".input {$count :number}\n.match $count\none {{1 model · {$address}. A model provider of this site: its models, its keys and its limits.}}\n* {{{$count} models · {$address}. A model provider of this site: its models, its keys and its limits.}}",
      address: provider.address,
      count: count
    )
  end

  defp sub(%{on?: true}, true),
    do:
      gettext(
        "Turned off by you. A model provider of this site: its models, its keys and its limits."
      )

  defp sub(_provider, _off?),
    do:
      gettext(
        "Not connected yet. A model provider of this site: its models, its keys and its limits."
      )

  defp add_text(%{needs: :address}), do: gettext("Set its address")
  defp add_text(_provider), do: gettext("Add a key")

  # TODO: read the spend, calls, refusals and cache hits from the AI plugin's calls once it exists
  defp sample_note,
    do:
      gettext(
        "Spend, calls, refusals and cache hits come with the AI steps. This number is a sample until then."
      )

  defp calls_note(%{on?: false}), do: gettext("it is not connected")
  defp calls_note(%{calls: calls}) when calls > 1000, do: gettext("most of the AI steps")
  defp calls_note(_provider), do: gettext("chosen on a few steps")
end
