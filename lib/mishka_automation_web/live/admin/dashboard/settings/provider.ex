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
    * **Models**: its models, 20 at a time in a stream, each with what it is good at, the jobs it
      does, its price, its calls today, "Use it for a job" and its switch; a press on a row opens
      its drawer (what it can do, its conformance test, its prices corrected in place). With more
      than 20 a search by name or id looks in all of them, not only in those shown, and reads
      nothing (`MishkaAutomation.Settings.Providers.found/3`);
    * **Keys**: the site's connections that are its key, each opening its page;
    * **Limits**: requests and tokens a minute, a monthly cap and what happens at it, how long a
      call may take and how often a failed one is tried again, in a gervaz form
      (`MishkaAutomation.Settings.ProviderLimitsForm`).

  The provider, its keys, its models and the jobs are the site's rows, read and written through
  `MishkaAutomation.Settings.Providers` as the person: a key is a connection of the site
  (`MishkaAutomation.Connection`) linked to it. The key window is one gervaz form with four faces
  (`MishkaAutomation.Settings.ProviderKeyForm`): Add a key, Add an address, Replace the key and Add
  a second key. "Seal it and test" seals the key, starts the conformance test and keeps the window
  open until the test's first call answers: a key refused there keeps it open with the provider's
  sentence. A server that has no chat (the first check's `chat?` is false) is added
  all the same, so the window closes and says so, and one that gives no list of its models says
  that each is added by its id. Turn it off asks why.

  "Add a model by its id" is a window with the models its plugin lists and the provider has not
  added (a gervaz table with a search, 20 at a time, `MishkaAutomation.ProviderCatalogModel`) and
  a gervaz form for an id the plugin does not list (`MishkaAutomation.Settings.ProviderModelForm`):
  either adds the model and tests that model alone, the window saying "Running the test…" until
  the test ends; the new row shows with a tint. "Use it for a job" is a window of job cards and
  an effort switch (`MishkaAutomation.Settings.UseForJobForm`); on a model that is off it answers
  "Turn the model on first."

  The four numbers are the usage rows' (`MishkaAutomation.Spend.Page.provider/4`: two queries, read
  once the page is connected, skeleton blocks until then), live on the site's spend
  (`MishkaAutomation.Topics.spend/1`); a person who may not read usage sees none. The head is one
  read of the provider (`MishkaAutomation.Settings.Providers.find/2`); a tab reads its own part when
  it is opened (the Overview's calls of each job, one query, skeleton lines until then; the Models
  tab's calls of each model, `MishkaAutomation.Spend.Page.model_calls/5`, one query), and the
  Keys tab streams the provider's keys. The page follows the site's provider rows and connections
  (`MishkaAutomation.Topics.models/1`, `connections/1`) and reads the head again when they change,
  unless the limits hold changes; a new usage row reads the numbers and the open tab's calls
  again in place.

  A kind at an address of its own (a server the site runs, another provider) may be added again: its page
  under the kind's key adds the next one, under a name of its own, and "Remove this provider"
  (`MishkaAutomation.Settings.Providers.remove/2`) takes one away that nothing uses.

  **Test it** asks the provider's conformance test (`MishkaAutomation.Settings.Providers.test/2`,
  #263), which runs in the background (its `:conform` job), never in this process. While it runs
  the head says "Testing…" and the band shows its three steps (checking the key, listing its
  models, running the conformance test) and each check as it ends, a stream heard on
  `MishkaAutomation.Topics.provider_tests/1`; at the end the band says whether every model passed,
  and the Overview's "Provider test" reads the row's mark.
  """

  # A key or a secret is typed on this page, so no event of it is logged, whatever the host's
  # `:filter_parameters`.
  use MishkaCmsCore.ExtensionLiveView, log: false

  on_mount(MishkaAutomationWeb.SecretPage)

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.settings.provider")}}
  )

  on_mount({MishkaAutomationWeb.RecordSite, :provider})
  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{Meanwhile, ModelProvider, Topics}
  alias MishkaAutomation.ProviderCatalogModel

  alias MishkaAutomation.Settings.{
    ProviderKeyForm,
    ProviderKeys,
    ProviderLimitsForm,
    ProviderModelForm,
    Providers,
    UseForJobForm
  }

  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Spend.Words

  alias MishkaAutomationWeb.{
    Components,
    Helpers,
    PageFilters,
    PageRead,
    Routes,
    UIAdapter,
    Undo
  }

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Helpers, as: Params
  alias MishkaAutomationWeb.Settings.{CatalogCells, ConnectionCells, Frame}
  alias MishkaCmsCore.Localized
  alias MishkaCmsCoreWeb.Live.Admin.{Ask, Leave, LivePage, RecordPage, Windows}
  alias MishkaGervaz.Toast
  alias Phoenix.LiveView.{AsyncResult, JS}

  @tabs ~w(overview models keys limits)
  @key_window "provider-key-window"
  @kept [
    :name,
    :address,
    :model,
    :held_key,
    :why,
    :use,
    :unattended,
    :wire,
    :embeds_url,
    :headers,
    :session_header
  ]
  @added [:model_id, :name, :price_in, :price_out, :price_cache_read, :price_cache_write]
  @model_drawer "provider-model-drawer"
  @limits "provider-limits"
  @model_window "provider-model-window"
  @job_window "provider-job-window"
  @catalog "provider-catalog"
  @page 20
  @new_for_seconds 3600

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
        model: nil,
        test: nil,
        following: nil,
        check_labels: Providers.check_labels(),
        reads?: SpendPage.reads?(socket.assigns.current_user),
        numbers: nil,
        numbers_read: AsyncResult.loading(),
        job_calls: %{},
        jobs_read: AsyncResult.ok(true),
        model_calls: %{},
        models_read: AsyncResult.ok(true),
        shown: @page,
        q: nil,
        found: 0,
        job_model: nil,
        adding: nil,
        add_kept: %{},
        add_refused: nil,
        face: "key",
        key_defaults: %{},
        awaiting: nil,
        key_refused: nil
      )
      |> stream_configure(:test_lines, dom_id: &"test-line-#{&1.model}-#{&1.key}")
      |> stream(:test_lines, [])
      |> stream_configure(:keys, dom_id: &"provider-key-#{&1.id}")
      |> stream(:keys, [])
      |> stream_configure(:models, dom_id: &"provider-model-#{&1.key}")
      |> stream(:models, [])
      |> Windows.attach(inline: [@limits], start_over: :round)
      |> Leave.attach(params: ["tab"])
      |> Toast.attach()
      |> MishkaAutomationWeb.Live.follow(
        &(Topics.models(&1) ++ Topics.spend(&1) ++ Topics.connections(&1))
      )

    {:ok, new_socket}
  end

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    tab = if params["tab"] in @tabs, do: params["tab"], else: "overview"

    new_socket =
      socket
      |> assign(tab: tab, params: Map.take(params, ["tab", "site"]))
      |> opened_id(id)
      |> follow_tests()
      |> tab_read()

    {:noreply, new_socket}
  end

  # The head and the numbers are read when the page opens a provider; a tab change reads only
  # its tab.
  defp opened_id(%{assigns: %{provider: %{id: id}}} = socket, id), do: socket
  defp opened_id(socket, id), do: socket |> load(id) |> numbers()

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

  defp fresh(%{assigns: %{provider: provider}} = socket) do
    socket
    |> load(provider.id)
    |> connected_now(provider)
    |> left_model()
    |> keys_streamed()
    |> models_streamed()
  end

  # A provider connected since it was read, here or in another tab, has numbers of its own: until
  # they are read its tiles would say that it is not connected.
  defp connected_now(%{assigns: %{provider: %{on?: true}}} = socket, %{on?: false}),
    do: numbers(socket)

  defp connected_now(socket, _before), do: socket

  # A model removed here or in another tab leaves no drawer open on it.
  defp left_model(%{assigns: %{provider: %{} = provider, model: %{id: id}}} = socket) do
    case {find_model(provider, id), Windows.open?(socket.assigns, @model_drawer)} do
      {nil, true} -> Windows.close(socket, @model_drawer)
      _there -> socket
    end
  end

  defp left_model(socket), do: socket

  defp shown(socket, provider) do
    site_id = socket.assigns.current_user.site_id

    assign(socket,
      provider: provider,
      own: own(site_id, provider),
      second?: is_nil(provider.row) and Providers.any_of?(site_id, provider.kind),
      off?: provider.off?,
      keys: Enum.map(provider.keys, & &1.connection),
      jobs: Providers.jobs(socket.assigns.current_user.site_id, [provider]),
      models_off: for(%{off?: true, id: id} <- provider.models, do: id),
      limits: Providers.limits(provider)
    )
    |> tested(provider.row)
  end

  defp own(_site_id, %{row: nil}), do: nil

  defp own(site_id, %{row: row, models: models}),
    do: SpendPage.own(site_id, row, Enum.map(models, & &1.id))

  ## The numbers and the tabs, read once the page is connected

  defp numbers(%{assigns: %{provider: %{on?: true}, reads?: true}} = socket) do
    %{current_user: user, own: own} = socket.assigns
    PageRead.start(socket, :numbers_read, fn -> SpendPage.provider(user.site_id, own, user) end)
  end

  defp numbers(socket), do: assign(socket, numbers: nil, numbers_read: AsyncResult.ok(true))

  # A change of the spend reads the numbers again in place, and the Models tab's calls when it is
  # shown: no skeleton.
  defp numbers_again(%{assigns: %{provider: %{on?: true}, reads?: true}} = socket) do
    %{current_user: user, own: own} = socket.assigns

    socket
    |> MishkaGervaz.Messages.start_async(:numbers_read, fn ->
      SpendPage.provider(user.site_id, own, user)
    end)
    |> calls_again()
  end

  defp numbers_again(socket), do: socket

  defp calls_again(%{assigns: %{tab: "models"}} = socket),
    do: model_calls(socket, &MishkaGervaz.Messages.start_async/3)

  defp calls_again(socket), do: socket

  defp tab_read(%{assigns: %{provider: nil}} = socket), do: socket

  defp tab_read(%{assigns: %{tab: "overview"}} = socket) do
    %{provider: provider, current_user: user, reads?: reads?} = socket.assigns
    keys = for job <- mine(socket.assigns), do: job.id

    case reads? and provider.on? and keys != [] do
      true ->
        own = socket.assigns.own

        PageRead.start(socket, :jobs_read, fn ->
          SpendPage.job_calls(user.site_id, own, keys, user)
        end)

      false ->
        assign(socket, job_calls: %{}, jobs_read: AsyncResult.ok(true))
    end
  end

  defp tab_read(%{assigns: %{tab: "keys"}} = socket), do: keys_streamed(socket)

  defp tab_read(%{assigns: %{tab: "models"}} = socket),
    do:
      socket
      |> assign(shown: @page, q: nil)
      |> models_streamed()
      |> model_calls(&PageRead.start/3)

  defp tab_read(socket), do: socket

  # Today's calls of each model of the provider, one query; `start` keeps the skeleton
  # (`PageRead.start/3`) or reads in place (`MishkaGervaz.Messages.start_async/3`).
  defp model_calls(%{assigns: %{provider: %{on?: true} = provider, reads?: true}} = socket, start) do
    %{current_user: user, own: own} = socket.assigns
    ids = Enum.map(provider.models, & &1.id)

    start.(socket, :models_read, fn ->
      SpendPage.model_calls(user.site_id, own, ids, user)
    end)
  end

  defp model_calls(socket, _start),
    do: assign(socket, model_calls: %{}, models_read: AsyncResult.ok(true))

  # The models the search finds, those shown so far: one page more each time "Show more models" is
  # pressed.
  defp models_streamed(%{assigns: %{tab: "models", provider: %{models: models}}} = socket) do
    %{shown: shown, model_calls: calls, q: q} = socket.assigns
    found = Providers.found(models, q)
    rows = found |> Enum.take(shown) |> Enum.map(&model_row(&1, calls))

    socket
    |> assign(:found, length(found))
    |> stream(:models, rows, reset: true)
  end

  defp models_streamed(socket), do: socket

  defp model_row(model, calls),
    do:
      Map.merge(model, %{
        calls: Map.get(calls, model.id, 0),
        fresh?: DateTime.diff(DateTime.utc_now(), model.inserted_at) < 10
      })

  defp keys_streamed(%{assigns: %{provider: %{keys: keys}}} = socket),
    do: stream(socket, :keys, Enum.map(keys, &key_row/1), reset: true)

  defp keys_streamed(socket), do: socket

  defp key_row(key),
    do: %{
      id: key.id,
      name: to_string(key.connection_name || key.connection.name),
      use: key.use,
      connection: key.connection,
      fresh?: DateTime.diff(DateTime.utc_now(), key.inserted_at) < 10
    }

  @impl true
  def handle_async(:numbers_read, {:ok, numbers}, socket),
    do: {:noreply, socket |> assign(:numbers, numbers) |> PageRead.ok(:numbers_read)}

  def handle_async(:numbers_read, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :numbers_read, __MODULE__, reason)}

  def handle_async(:jobs_read, {:ok, calls}, socket),
    do: {:noreply, socket |> assign(:job_calls, calls) |> PageRead.ok(:jobs_read)}

  def handle_async(:jobs_read, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :jobs_read, __MODULE__, reason)}

  def handle_async(:models_read, {:ok, calls}, socket) do
    new_socket =
      socket
      |> assign(:model_calls, calls)
      |> PageRead.ok(:models_read)
      |> models_streamed()

    {:noreply, new_socket}
  end

  def handle_async(:models_read, {:exit, reason}, socket),
    do: {:noreply, PageRead.failed(socket, :models_read, __MODULE__, reason)}

  defp mine(%{provider: provider, jobs: jobs}),
    do: Enum.filter(jobs, &(&1.model in model_ids(provider)))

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
    do: Routes.connection_path(key, site: true, from: "provider:" <> provider.id)

  defp key_path(key, _keys, _provider), do: Routes.connection_path(key, site: true)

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
      case Enum.any?(provider.models, &(not &1.off?)) and Providers.test(user, provider) do
        false ->
          Toast.push(
            socket,
            :info,
            gettext("There is nothing to test yet. Add a model on the Models tab, then test it.")
          )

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

  def handle_event("add_key", _params, %{assigns: %{current_user: %{site_id: nil}}} = socket),
    do: {:noreply, Toast.push(socket, :warn, gettext("Pick a site in the top bar first."))}

  def handle_event("add_key", _params, socket) do
    face = if needs_address?(socket.assigns.provider), do: "address", else: "key"
    {:noreply, key_window(socket, face)}
  end

  def handle_event("key", _params, socket), do: {:noreply, key_window(socket, "replace")}
  def handle_event("add_second", _params, socket), do: {:noreply, key_window(socket, "second")}

  def handle_event("off", _params, socket) do
    %{provider: provider, jobs: jobs} = socket.assigns
    ids = model_ids(provider)
    {mine, others} = Enum.split_with(jobs, &(&1.model in ids))
    {stops, falls} = Enum.split_with(mine, &(&1.fallback == "stop" or &1.fallback in ids))
    backups = Enum.filter(others, &(&1.fallback in ids))

    confirm = [
      title: gettext("Turn {$provider} off?", provider: provider.name),
      body: off_text(falls, stops, backups),
      tone: :danger,
      confirm_label: gettext("Turn it off"),
      cancel_label: gettext("Cancel"),
      reason: [
        label: gettext("Why"),
        placeholder: gettext("The contract ended"),
        required: true
      ]
    ]

    {:noreply, Ask.ask(socket, confirm, nil, "turn_off")}
  end

  def handle_event("turn_off", %{"reason" => reason}, socket)
      when is_binary(reason) and reason != "",
      do: {:noreply, switch(socket, false, reason)}

  def handle_event("turn_off", _params, socket),
    do: {:noreply, Toast.push(socket, :warn, gettext("Please say why, in a few words."))}

  def handle_event("on", _params, socket), do: {:noreply, switch(socket, true)}

  def handle_event("remove", _params, %{assigns: %{provider: provider}} = socket) do
    confirm = [
      title: gettext(~s(Remove "{$name}"?), name: provider.name),
      body: remove_text(provider),
      tone: :danger,
      confirm_label: gettext("Remove it"),
      cancel_label: gettext("Cancel")
    ]

    {:noreply, Ask.ask(socket, confirm, nil, &removed/1)}
  end

  def handle_event("use_model", %{"id" => id}, socket) do
    case {id in socket.assigns.models_off, find_model(socket.assigns.provider, id)} do
      {_off, nil} ->
        {:noreply, socket}

      {true, _model} ->
        {:noreply, Toast.push(socket, :warn, gettext("Turn the model on first."))}

      {false, %{unsafe: why}} when is_binary(why) ->
        {:noreply, Toast.push(socket, :warn, why)}

      {false, model} ->
        new_socket =
          socket
          |> update(:round, &(&1 + 1))
          |> assign(:job_model, model)
          |> Windows.close(@model_drawer)
          |> Windows.open(@job_window)

        {:noreply, new_socket}
    end
  end

  def handle_event("models_more", _params, socket) do
    new_socket =
      socket
      |> update(:shown, &(&1 + @page))
      |> models_streamed()

    {:noreply, new_socket}
  end

  # The Models tab's search box, the page's one filter.
  def handle_event("filter", %{"q" => text}, socket),
    do: {:noreply, searched(socket, Params.search_text(text))}

  def handle_event("models_clear", _params, socket), do: {:noreply, searched(socket, nil)}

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
          title: gettext("Turn off {$model}?", model: model.name),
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

  def handle_event("model_remove", %{"id" => id}, socket) do
    case find_model(socket.assigns.provider, id) do
      %{added_by_hand?: true} = model ->
        confirm = [
          title: gettext(~s(Remove "{$name}"?), name: model.name),
          body:
            gettext(
              "No step can pick it any more. A job that uses it must take another model first, so nothing stops by surprise."
            ),
          tone: :danger,
          confirm_label: gettext("Remove it"),
          cancel_label: gettext("Cancel")
        ]

        {:noreply, Ask.ask(socket, confirm, nil, &remove_model(&1, model))}

      _none ->
        {:noreply, socket}
    end
  end

  def handle_event("add_model", _params, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(adding: nil, add_kept: %{}, add_refused: nil)
      |> Windows.open(@model_window)

    {:noreply, new_socket}
  end

  def handle_event("discard_limits", _params, socket) do
    text =
      case Windows.inline_dirty?(socket.assigns) do
        true -> gettext("Your changes were discarded.")
        false -> gettext("There is nothing to discard.")
      end

    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:dirty_inline, MapSet.new())
      |> Toast.push(:info, text)

    {:noreply, new_socket}
  end

  def handle_event("read_retry", %{"key" => "numbers_read"}, socket),
    do: {:noreply, numbers(socket)}

  def handle_event("read_retry", %{"key" => "jobs_read"}, socket),
    do: {:noreply, tab_read(socket)}

  def handle_event("read_retry", %{"key" => "models_read"}, socket),
    do: {:noreply, model_calls(socket, &PageRead.start/3)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # A model at an address with no price listed for it runs on the site's own hardware; a hosted
  # one has a price that is not known here.
  defp price_text(model, own?) do
    case {own?, CatalogCells.free?(model)} do
      {true, true} -> gettext("your own hardware")
      _hosted -> CatalogCells.prices(model.price_in, model.price_out)
    end
  end

  defp price_row(nil, true), do: gettext("none")
  defp price_row(price, _own?), do: CatalogCells.dollars(price)

  defp own_hardware?(%{needs: needs} = provider),
    do: needs in [:address, :both] and not Providers.listed?(provider)

  defp jobs_of(model, jobs) do
    case Enum.filter(jobs, &(&1.model == model.key)) do
      [] -> gettext("none")
      mine -> Enum.map_join(mine, ", ", & &1.name)
    end
  end

  defp model_chips(nil, _off), do: []

  defp model_chips(model, off) do
    state =
      case model.id in off do
        true -> {:mute, gettext("Off")}
        false -> {:ok, gettext("On")}
      end

    [state | for(good when good != "" <- [model.good], do: {:mute, good})]
  end

  # What the provider plugin says the model can do (its `abilities/1`, from llm_db); nothing
  # claimed for one it does not list.
  defp model_can(model) do
    [
      tools: gettext("Tool calls"),
      typed_output: gettext("Typed output"),
      long_input: gettext("Long inputs"),
      thinking: gettext("Thinks as long as the effort says"),
      prompt_cache: gettext("Prompt cache"),
      tool_search: gettext("Tool search"),
      pictures: gettext("Reads pictures")
    ]
    |> Enum.filter(fn {ability, _label} -> Map.get(model.abilities, ability) end)
    |> Enum.map(&elem(&1, 1))
    |> case do
      [] -> [gettext("Learned by its conformance test")]
      abilities -> abilities
    end
  end

  # Its last test speaks: the checks are that test's, `conformance_at` the last one it passed.
  defp model_test_text(%{checks: [_ | _] = checks, row: row}) do
    case {Enum.any?(checks, &(check_state(&1) == :failed)), row} do
      {true, _row} -> gettext("Did not pass")
      {false, %{conformance_at: %DateTime{} = at}} -> passed_text(at)
      {false, _row} -> gettext("Not passed yet")
    end
  end

  defp model_test_text(%{row: %{conformance_at: %DateTime{} = at}}), do: passed_text(at)

  defp model_test_text(_model), do: gettext("Not run yet")

  defp check_state(%{"state" => state}) when state in ~w(passed failed not_offered not_run),
    do: String.to_existing_atom(state)

  defp check_state(_check), do: :not_run

  # The Limits tab's form opens with the provider's limits as text, its kind's defaults filled in.
  defp limit_defaults(provider, limits),
    do:
      Map.merge(
        %{provider: provider.id, opened: Meanwhile.opened(limits)},
        Map.new(limits, fn {name, value} -> {String.to_existing_atom(name), to_string(value)} end)
      )

  # "Use it for a job" opens on the job the model does now, else Default, with that job's effort.
  defp job_defaults(model, jobs) do
    job = Enum.find(jobs, &(&1.model == model.key)) || Enum.find(jobs, &(&1.id == "default"))

    %{
      model: model.key,
      job: (job && job.id) || "default",
      effort: to_string((job && job.effort) || 2),
      jobs: for(job <- jobs, do: [label: job.name, value: job.id, description: job.sub])
    }
  end

  defp price_defaults(provider, model),
    do: %{
      provider: provider.id,
      face: "price",
      model: model.id,
      price_in: to_string(model.row.price_in || ""),
      price_out: to_string(model.row.price_out || ""),
      price_cache_read: to_string(model.row.price_cache_read || ""),
      price_cache_write: to_string(model.row.price_cache_write || "")
    }

  defp conformance_text(_provider, %{state: :ended, outcome: :passed}),
    do: gettext("Passed just now")

  defp conformance_text(provider, _test), do: conformance_text(provider)

  # Its last test speaks, as the note in Settings does (`MishkaAutomation.Settings.Providers`).
  defp conformance_text(%{row: %{last_test: %{"outcome" => outcome, "ended_at" => at}}})
       when outcome in ["failed", "stopped"],
       do: gettext("Did not pass on {$date}", date: Helpers.short_day(at))

  defp conformance_text(%{row: %{conformance_at: %DateTime{} = at}}), do: passed_text(at)
  defp conformance_text(%{on?: true}), do: gettext("Not run yet")
  defp conformance_text(_provider), do: gettext("Runs when it is connected")

  defp passed_text(at), do: gettext("Passed on {$date}", date: Helpers.short_day(at))

  defp off_text(falls, stops, backups),
    do:
      [
        uses_text(falls ++ stops),
        backups != [] &&
          gettext(
            "These jobs fall back to its models: {$jobs}. Each one stops when its own model fails.",
            jobs: Enum.map_join(backups, ", ", & &1.name)
          ),
        gettext("The key stays sealed and nothing is deleted.")
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(" ")

  defp uses_text([]), do: gettext("No job uses its models.")

  defp uses_text(jobs),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 job uses its models: {$jobs}. Each one uses its fallback from the next call, and a job with no other model stops.}}\n* {{{$count} jobs use its models: {$jobs}. Each one uses its fallback from the next call, and a job with no other model stops.}}",
        count: length(jobs),
        jobs: Enum.map_join(jobs, ", ", & &1.name)
      )

  defp find_model(provider, id), do: Enum.find(provider.models, &(&1.id == id))

  defp searched(socket, q),
    do: socket |> assign(q: q, shown: @page) |> models_streamed()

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
        |> Undo.forget(&(&1 == {:model_on, model.id}))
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

  defp remove_model(socket, model) do
    %{provider: provider, current_user: user} = socket.assigns

    case Providers.remove_model(user, provider, model.id) do
      :ok ->
        socket
        |> fresh()
        |> Toast.push(:ok, gettext(~s("{$name}" was removed.), name: model.name))

      {:error, sentence} when is_binary(sentence) ->
        Toast.push(socket, :error, sentence)

      {:error, _refused} ->
        refused_models(socket)
    end
  end

  # A model just added: its row shows with a tint, and the window says "Running the test…"
  # until its conformance test ends (`model_tested/3`).
  defp model_added(socket, %{id: key, model_id: model_id}) do
    send_update(MishkaGervaz.Table.Web.Live, id: @catalog, gervaz_refresh: true)

    socket
    |> assign(:q, nil)
    |> fresh()
    |> assign(adding: %{key: key, model_id: model_id}, add_refused: nil)
    |> focus("provider-model-testing")
  end

  # Focuses the line `id` of an open window, which brings it into view and has it read out.
  defp focus(socket, id), do: Helpers.after_submit(socket, id, JS.focus(to: "##{id}"))

  # What the window's form keeps of a model picked from the list, for another try by its id.
  defp add_kept(model),
    do: %{
      model_id: model.model_id,
      name: model.name,
      price_in: to_string(model.price_in || ""),
      price_out: to_string(model.price_out || ""),
      price_cache_read: to_string(model.price_cache_read || ""),
      price_cache_write: to_string(model.price_cache_write || "")
    }

  defp model_tested(socket, %{model_id: model_id}, %{outcome: :passed}) do
    name = model_name(socket.assigns.provider, model_id)

    socket
    |> assign(:adding, nil)
    |> Windows.close(@model_window)
    |> Toast.push(
      :ok,
      gettext(~s("{$model}" passed the conformance test. A job can use it now.), model: name)
    )
  end

  defp model_tested(socket, %{model_id: model_id}, %{sentence: sentence}) do
    name = model_name(socket.assigns.provider, model_id)

    socket
    |> assign(
      adding: nil,
      add_refused:
        gettext(
          ~s("{$model}" is added but did not pass the conformance test, so no job can use it yet. {$why}),
          model: name,
          why: sentence
        )
    )
    |> focus("provider-model-refused")
  end

  defp model_name(provider, model_id) do
    case find_model(provider, model_id) do
      nil -> model_id
      model -> model.name
    end
  end

  defp refused_models(socket),
    do: Toast.push(socket, :error, gettext("You may not change the models of this site."))

  # The drawer's model read again after its prices changed.
  defp drawn_model(%{assigns: %{model: %{id: id}}} = socket, id),
    do:
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:model, find_model(socket.assigns.provider, id))

  defp drawn_model(socket, _id), do: socket

  defp switch(socket, on?, reason \\ nil) do
    %{provider: provider, current_user: user} = socket.assigns

    case Providers.switch(user, provider, on?, reason) do
      {:ok, _off} when on? ->
        socket
        |> fresh()
        |> Undo.forget(&(&1 == :provider_on))
        |> Toast.push(:ok, gettext("{$provider} is on again.", provider: provider.name))

      {:ok, _off} ->
        socket
        |> fresh()
        |> Toast.push(:warn, off_toast(provider, mine(socket.assigns)), undo: :provider_on)

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not change the providers of this site."))
    end
  end

  # Its models and its settings go; what it was used for and its key are kept elsewhere, and are named.
  defp remove_text(%{keys: keys}) do
    [
      gettext(
        "Its models and its limits go with it, and no step can pick them any more. A job, a step or Knowledge that uses one keeps it here until it has another. What it was used for and what it cost stay in Budgets."
      ),
      keys != [] && gettext("Its key stays under Connections."),
      gettext("This cannot be taken back.")
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
  end

  defp removed(socket) do
    %{provider: provider, current_user: user} = socket.assigns

    case Providers.remove(user, provider) do
      :ok ->
        socket
        |> put_flash(:info, gettext("\"{$title}\" was removed.", title: provider.name))
        |> push_navigate(to: Routes.settings_path("models"))

      {:error, sentence} when is_binary(sentence) ->
        Toast.push(socket, :error, sentence)

      {:error, _refused} ->
        Toast.push(socket, :error, gettext("You may not change the providers of this site."))
    end
  end

  defp off_toast(provider, []), do: gettext("{$provider} is off.", provider: provider.name)

  defp off_toast(provider, _jobs),
    do: gettext("{$provider} is off. Its jobs use their fallback.", provider: provider.name)

  ## The key window

  defp key_window(socket, face) do
    socket
    |> update(:round, &(&1 + 1))
    |> assign(
      face: face,
      key_defaults: key_defaults(socket.assigns, face),
      awaiting: nil,
      key_refused: nil
    )
    |> Windows.open(@key_window)
  end

  # What the key window opens with for `face`: the provider, which fields it shows, and the
  # provider's own setup to change (its address, wire, headers and session header).
  defp key_defaults(%{provider: provider, second?: second?, current_user: user}, face) do
    %{site_id: site_id} = user
    row = provider.row

    Map.merge(row_defaults(row, provider), %{
      provider: provider.id,
      kind: provider.kind,
      face: face,
      key_label: key_label(ProviderKeys.key_field(provider, face)),
      addressed?: provider.needs in [:address, :both],
      named?: is_nil(row) and (provider.needs == :both or second?),
      wires: Providers.wire_options(provider),
      name: if(not second?, do: key_window_name(provider, face, site_id)),
      held: if(face == "address", do: ProviderKeys.held(user, site_id), else: []),
      use: "spare"
    })
  end

  defp key_label(:key), do: :api
  defp key_label(_address_key), do: :optional

  defp row_defaults(nil, provider),
    do: %{
      wire: provider.wires |> List.first() |> to_string(),
      address: "",
      embeds_url: nil,
      headers: [],
      session_header: nil,
      unattended: true
    }

  defp row_defaults(row, provider),
    do: %{
      wire: to_string(row.wire || List.first(provider.wires)),
      address: row.base_url || "",
      embeds_url: row.embeds_url,
      headers: for({name, value} <- row.headers || %{}, do: %{"name" => name, "value" => value}),
      session_header: row.session_header,
      unattended: row.unattended
    }

  defp key_window_name(provider, "second", site_id), do: Providers.key_name(site_id, provider)
  defp key_window_name(%{row: nil, needs: :both} = provider, _face, _site_id), do: provider.name
  defp key_window_name(_provider, _face, _site_id), do: nil

  # The test's first answer says whether the key works: the window closes, or keeps the
  # provider's sentence and opens again on the provider's row, for another key.
  defp key_heard(%{assigns: %{awaiting: nil}} = socket, _state, _sentence), do: socket

  defp key_heard(socket, state, _sentence) when state in [:passed, :no_chat],
    do: key_works(socket)

  defp key_heard(%{assigns: %{awaiting: awaiting}} = socket, state, sentence)
       when state in [:failed, :stopped],
       do: key_refused(socket, sentence, awaiting.kept)

  defp key_heard(socket, _state, _sentence), do: socket

  defp key_works(%{assigns: %{awaiting: awaiting, provider: provider}} = socket) do
    text =
      case awaiting do
        %{face: "replace"} ->
          gettext("The key was replaced. Testing it now.")

        %{unlisted: true} ->
          gettext(
            "{$provider} is added. It gives no list of its models, so type the id of each one you add under Models.",
            provider: provider.name
          )

        _added ->
          gettext("{$provider} is connected. Testing its models now.", provider: provider.name)
      end

    socket
    |> assign(:awaiting, nil)
    |> Windows.close(@key_window)
    |> Toast.push(:ok, text)
  end

  # A new form with what was typed but the key, and the provider's sentence above it.
  defp key_refused(
         %{assigns: %{face: face} = assigns} = socket,
         sentence,
         kept
       ) do
    socket
    |> update(:round, &(&1 + 1))
    |> assign(
      awaiting: nil,
      key_refused: sentence,
      key_defaults: assigns |> key_defaults(face) |> Map.merge(kept)
    )
    |> focus("provider-key-refused")
  end

  defp kept(%ProviderKeyForm{} = saved),
    do: saved |> Map.take(@kept) |> Map.reject(fn {_field, value} -> is_nil(value) end)

  defp saved_text("replace", _provider), do: gettext("The key was replaced.")

  defp saved_text(_face, provider),
    do: gettext("{$provider} is connected.", provider: provider.name)

  # The provider's page after a save: its row's address when the save made the row.
  defp moved(%{assigns: %{provider: %{id: slug}}} = socket, slug), do: fresh(socket)

  defp moved(socket, slug),
    do:
      push_patch(socket,
        to:
          RecordPage.tab_path(
            Routes.provider_path(slug),
            socket.assigns.params,
            socket.assigns.params["tab"]
          )
      )

  @impl true
  def handle_info({:toast_undo, :provider_on}, socket), do: {:noreply, switch(socket, true)}

  def handle_info({:toast_undo, {:model_on, id}}, socket) do
    case find_model(socket.assigns.provider, id) do
      nil -> {:noreply, socket}
      model -> {:noreply, flip_model(socket, model, true)}
    end
  end

  def handle_info({:row_action, "provider_catalog_add", %{"id" => model_id}}, socket)
      when is_binary(model_id) do
    %{provider: provider, current_user: user} = socket.assigns

    case Providers.add_model(user, user.site_id, provider.id, %{"model_id" => model_id}) do
      {:ok, model} ->
        new_socket =
          socket
          |> update(:round, &(&1 + 1))
          |> assign(:add_kept, add_kept(model))
          |> model_added(model)

        {:noreply, new_socket}

      {:error, sentence} when is_binary(sentence) ->
        {:noreply, Toast.push(socket, :warn, sentence)}

      {:error, _refused} ->
        {:noreply, refused_models(socket)}
    end
  end

  def handle_info({:form_saved, :create, %ProviderModelForm{face: "price"} = saved}, socket) do
    name = model_name(socket.assigns.provider, saved.model)

    new_socket =
      socket
      |> fresh()
      |> drawn_model(saved.model)
      |> focus("provider-model-price-save")
      |> Toast.push(:ok, gettext("The prices of {$model} are saved.", model: name))

    {:noreply, new_socket}
  end

  # A saved form starts over empty: the next one opens with what was typed, for another try when
  # the model does not pass.
  def handle_info({:form_saved, :create, %ProviderModelForm{} = saved}, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:add_kept, Map.take(saved, @added))
      |> model_added(%{id: saved.model_key, model_id: saved.model_id})

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %UseForJobForm{} = saved}, socket) do
    %{job_model: model, jobs: jobs} = socket.assigns
    job = Enum.find_value(jobs, saved.job, &(&1.id == saved.job && &1.name))

    new_socket =
      socket
      |> Windows.close(@job_window)
      |> fresh()
      |> Toast.push(
        :ok,
        gettext(~s(The job "{$job}" uses {$model} now.), job: job, model: model.name)
      )

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, UseForJobForm}, socket),
    do: {:noreply, Windows.close(socket, @job_window)}

  def handle_info({:form_saved, :create, %ProviderLimitsForm{}}, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(:dirty_inline, MapSet.new())
      |> fresh()
      |> Toast.push(
        :ok,
        gettext("The limits of {$provider} are saved.", provider: socket.assigns.provider.name)
      )

    {:noreply, new_socket}
  end

  # The provider refused the key at its listing call: nothing was saved.
  def handle_info({:form_saved, :create, %ProviderKeyForm{refused: sentence} = saved}, socket)
      when is_binary(sentence),
      do: {:noreply, key_refused(socket, sentence, kept(saved))}

  def handle_info({:form_saved, :create, %ProviderKeyForm{face: "second"} = saved}, socket) do
    new_socket =
      socket
      |> Windows.close(@key_window)
      |> Toast.push(:ok, gettext("\"{$name}\" was sealed.", name: saved.connection_name))
      |> fresh()

    {:noreply, new_socket}
  end

  # A new form in the window while the test runs: the typed key is in no assign of the page.
  def handle_info({:form_saved, :create, %ProviderKeyForm{tested: true} = saved}, socket) do
    new_socket =
      socket
      |> update(:round, &(&1 + 1))
      |> assign(
        awaiting: %{face: saved.face, kept: kept(saved), unlisted: saved.unlisted},
        key_refused: nil
      )
      |> moved(saved.slug)

    {:noreply, new_socket}
  end

  def handle_info({:form_saved, :create, %ProviderKeyForm{} = saved}, socket) do
    new_socket =
      socket
      |> Windows.close(@key_window)
      |> Toast.push(:ok, saved_text(saved.face, socket.assigns.provider))
      |> moved(saved.slug)

    {:noreply, new_socket}
  end

  def handle_info({:form_cancelled, ProviderKeyForm}, socket),
    do: {:noreply, socket |> assign(awaiting: nil) |> Windows.close(@key_window)}

  def handle_info(%Phoenix.Socket.Broadcast{topic: topic} = message, socket)
      when binary_part(topic, byte_size(topic) - 6, 6) == ":spend" do
    case socket.assigns do
      %{provider: %{on?: true}} ->
        {:noreply, LivePage.heard_row(socket, message, %{}, &numbers_again/1)}

      _none ->
        {:noreply, socket}
    end
  end

  def handle_info(
        %Phoenix.Socket.Broadcast{topic: "automation:connection" <> _} = message,
        socket
      ) do
    case still?(socket.assigns) do
      true -> {:noreply, LivePage.heard_row(socket, message, %{}, &opened/1)}
      false -> {:noreply, socket}
    end
  end

  def handle_info(%Phoenix.Socket.Broadcast{topic: "automation:model" <> _}, socket) do
    case still?(socket.assigns) do
      true -> {:noreply, LivePage.soon(socket, &opened/1)}
      false -> {:noreply, socket}
    end
  end

  def handle_info(
        {:automation_conformance, id, {:ended, outcome}},
        %{assigns: %{provider: %{row: %{id: id}}, adding: %{} = adding}} = socket
      ),
      do:
        {:noreply,
         socket
         |> assign(:test, nil)
         |> model_tested(adding, outcome)
         |> fresh()
         |> numbers_again()}

  def handle_info(
        {:automation_conformance, id, event},
        %{assigns: %{provider: %{row: %{id: id}}}} = socket
      ),
      do: {:noreply, heard(socket, event)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp heard(socket, {:step, step}), do: assign(socket, :test, %{state: :running, step: step})

  defp heard(socket, {:checked, result}) do
    socket
    |> stream_insert(:test_lines, %{
      model: result.model,
      key: result.key,
      name: result.name,
      label: Map.get(socket.assigns.check_labels, result.key, result.key),
      state: result.state,
      sentence: result.sentence
    })
    |> key_heard((result.chat? && result.state) || :no_chat, result.sentence)
  end

  defp heard(socket, {:ended, outcome}) do
    test = %{
      state: :ended,
      outcome: outcome.outcome,
      sentence: outcome.sentence,
      tested: outcome.tested,
      passed: outcome.passed
    }

    socket
    |> key_heard(outcome.outcome, outcome.sentence)
    |> assign(:test, test)
    |> told(test, socket.assigns.provider)
    |> numbers_again()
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

  # A provider whose limits are being changed is not read again under the form.
  defp still?(%{provider: %{}} = assigns), do: not Windows.inline_dirty?(assigns)
  defp still?(_assigns), do: false

  # The provider read again; a kind with no row that has its first one now moves to the row's address.
  defp opened(
         %{
           assigns: %{provider: %{row: nil, kind: kind}, second?: false, current_user: user}
         } = socket
       ) do
    case Providers.list(user.site_id) |> Enum.filter(&(&1.kind == kind)) |> List.last() do
      %{id: id} -> moved(socket, id)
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
        page_size: @page,
        testing?: match?(%{state: :running}, assigns.test),
        connected?: provider.on? and not off?,
        mine: mine(assigns),
        new?: new?(provider, off?, assigns.test),
        key_window: @key_window,
        model_drawer: @model_drawer,
        key_form: "provider-key-form-#{assigns.round}",
        model_window: @model_window,
        model_form: "provider-model-#{assigns.round}",
        job_window: @job_window,
        job_form: "provider-job-#{assigns.round}",
        price_form: "provider-price-#{assigns.round}",
        catalog: @catalog,
        listed?: Providers.listed?(provider),
        own_hardware?: own_hardware?(provider),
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
        title_class={[Components.serif_font(), "[overflow-wrap:anywhere]"]}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Settings"), navigate: Routes.settings_path("models")},
          %{label: gettext("Provider")}
        ]}
      >
        <:pill>
          <Components.site_label :if={@whose} name={@whose} testid="provider-site" />
          <Frame.pill
            tone={elem(@state, 0)}
            label={elem(@state, 1)}
            big
            pulse={@connected?}
            testid="provider-state"
          />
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
            :if={@provider.row && @provider.needs == :address}
            icon="plus"
            navigate={Routes.provider_path(@provider.kind, nil, @provider.row.site_id)}
            class="h-10"
            data-testid="provider-another"
          >
            {gettext("Add another server")}
          </Components.action_button>
          <Components.action_button
            :if={Providers.removable?(@provider)}
            icon="trash"
            phx-click="remove"
            class="h-10 border-[#f0d5dc]! text-[#a23a52]!"
            data-testid="provider-remove"
          >
            {gettext("Remove this provider")}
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
        new?={@new?}
        second?={@second?}
        lines={@streams.test_lines}
        models={length(@provider.models)}
      />

      <div class="grid grid-cols-2 gap-3 lg:grid-cols-4" data-testid="provider-stats">
        <.async_result :let={_read} assign={@numbers_read}>
          <:loading>
            <div
              :for={_tile <- 1..4}
              class="rounded-2xl border border-[#ecebe6] bg-white px-4 py-3.5"
              aria-busy="true"
              data-testid="provider-stat-loading"
            >
              <span class="mk-skel block h-3 w-24 rounded-md"></span>
              <span class="mk-skel mt-2 block h-6 w-16 rounded-md"></span>
              <span class="mk-skel mt-2 block h-3 w-28 rounded-md"></span>
            </div>
          </:loading>
          <:failed :let={_reason}>
            <div class="col-span-full">
              <Components.list_state
                status={:error}
                title={gettext("Its numbers could not be read")}
                text={gettext("Nothing was changed. Try again in a moment.")}
                testid="provider-stats-error"
              >
                <:action>
                  <Components.action_button phx-click="read_retry" phx-value-key="numbers_read">
                    {gettext("Try again")}
                  </Components.action_button>
                </:action>
              </Components.list_state>
            </div>
          </:failed>
          <Frame.stat
            :for={tile <- tiles(@provider, @numbers, @reads?)}
            label={tile.label}
            testid={tile.testid}
            value={tile.value}
            note={tile.note}
          />
        </.async_result>
      </div>

      <RecordPage.tabs tabs={@tabs} tab={@tab} guard={Windows.inline_dirty?(assigns)} />

      <section
        :if={@tab == "overview" and !!@jobs_read.loading}
        aria-busy="true"
        class="flex flex-col gap-3 rounded-2xl border border-[#ecebe6] bg-white p-5"
        data-testid="provider-tab-loading"
      >
        <span
          :for={width <- ~w(38% 72% 64% 81% 52%)}
          class="mk-skel block h-4 rounded-md"
          style={"width: " <> width}
        ></span>
      </section>
      <div
        :if={@tab == "overview" and !@jobs_read.loading}
        class="grid grid-cols-1 items-start gap-4 xl:grid-cols-[minmax(0,1fr)_minmax(0,1.25fr)]"
        data-testid="provider-overview"
      >
        <Frame.part title={gettext("Facts")} testid="provider-facts">
          <Frame.facts
            mono={[gettext("Address")]}
            rows={[
              {gettext("Address"), @provider.address || gettext("not set")},
              {gettext("Its key"), @provider.connection || gettext("none yet")},
              {gettext("Runs that start by themselves"), unattended_text(@provider, @connected?)},
              {gettext("Provider test"), conformance_text(@provider, @test)},
              {gettext("Comes from the plugin"), Providers.plugin_name(@provider.kind)}
            ]}
          />
          <div :if={@keys != []} class="mt-3">
            <Components.action_button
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
            class="grid grid-cols-[minmax(0,1.2fr)_minmax(0,1.2fr)_90px_80px] items-center gap-3 border-b border-[#f0efea] px-5 py-[11px] max-[640px]:grid-cols-2"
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
            <span
              class={[
                "text-right text-[13px] font-semibold tracking-[-0.02em] text-[#17161a]",
                Components.space_font()
              ]}
              data-testid={"provider-job-calls-" <> job.id}
            >
              {(@reads? && Localized.number(Map.get(@job_calls, job.id, 0))) || "—"}
            </span>
          </div>
          <div
            :if={@mine == []}
            class="flex flex-col items-center gap-1.5 px-5 py-7 text-center"
            data-testid="provider-jobs-empty"
          >
            <div class="text-sm font-bold text-[#17161a]">
              {jobs_empty_title(@connected?, @off?)}
            </div>
            <div class="max-w-[380px] text-xs font-medium text-[#6f6d68]">
              {jobs_empty_text(@connected?, @off?)}
            </div>
            <Components.action_button
              :if={@provider.on? and @off?}
              icon="play"
              phx-click="on"
              class="mt-1.5"
              data-testid="provider-jobs-on"
            >
              {gettext("Turn it on")}
            </Components.action_button>
          </div>
        </Frame.part>
      </div>

      <section
        :if={@tab == "models" and !!@models_read.loading}
        aria-busy="true"
        class="flex flex-col gap-3 rounded-2xl border border-[#ecebe6] bg-white p-5"
        data-testid="provider-tab-loading"
      >
        <span
          :for={width <- ~w(38% 72% 64% 81% 52%)}
          class="mk-skel block h-4 rounded-md"
          style={"width: " <> width}
        ></span>
      </section>
      <Components.read_state
        :if={@tab == "models" and !@models_read.loading}
        read={@models_read}
        key="models_read"
        title={gettext("Its models' calls could not be read.")}
        testid="provider-models-read"
      >
        <Frame.part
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
          <PageFilters.form
            :if={@q || length(@provider.models) > @page_size}
            id="provider-models-search-form"
            class="px-5 pb-3"
          >
            <div class="max-w-[320px]" data-testid="provider-models-search">
              <PageFilters.search
                id="provider-models-q"
                name="q"
                value={@q}
                placeholder={gettext("Search by name or id…")}
                debounce="300"
                class="mk-field h-9 w-full rounded-[11px] border border-[#ecebe6] bg-white ps-[34px] pe-[13px] text-[12.5px] font-medium text-[#3a382f] outline-none"
              />
            </div>
          </PageFilters.form>
          <div :if={@found > 0} class="overflow-x-auto">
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
              <div id="provider-model-rows" phx-update="stream">
                <div
                  :for={{dom_id, model} <- @streams.models}
                  id={dom_id}
                  class={[
                    "mk-row grid grid-cols-[minmax(0,1.5fr)_minmax(0,1.2fr)_150px_90px_228px] items-center gap-3 border-b border-[#f0efea] ps-5 pe-0 py-[13px]",
                    Components.card_mode(:row),
                    (model.off? && "bg-[#faf9f6]") || "bg-white",
                    model.fresh? && "mk-new"
                  ]}
                  data-testid="provider-model"
                  data-off={to_string(model.off?)}
                  data-model={model.id}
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
                      (model.off? && "text-[#8a877f]") || "text-[#17161a]"
                    ]}>
                      {model.name}
                    </span>
                    <span class={["block text-[10.5px] text-[#5c5a54]", Components.mono_font()]}>
                      {model.id}<span :if={model.good != ""}> · {model.good}</span>
                    </span>
                    <span
                      :if={model.unsafe}
                      class="mt-1 block text-[11px] font-semibold text-[#a5294a] [overflow-wrap:anywhere]"
                      data-testid={"provider-model-unsafe-" <> model.id}
                    >
                      {model.unsafe}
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
                    {price_text(model, @own_hardware?)}
                  </span>
                  <span
                    class={[
                      "text-right text-[13px] font-semibold tracking-[-0.02em] text-[#17161a]",
                      Components.space_font(),
                      Components.card_mode(:cell)
                    ]}
                    data-testid="provider-model-calls"
                  >
                    <Components.card_label>{gettext("Calls today")}</Components.card_label>
                    {(@reads? && Localized.number(model.calls)) || "—"}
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
                      aria-checked={to_string(not model.off?)}
                      aria-label={
                        (model.off? && gettext("Turn on {$model}", model: model.name)) ||
                          gettext("Turn off {$model}", model: model.name)
                      }
                      phx-click={(model.off? && "model_on") || "model_off"}
                      phx-value-id={model.id}
                      class={[
                        "relative h-[22px] w-[38px] flex-none cursor-pointer rounded-[12px] border-0 p-0 transition-colors",
                        (model.off? && "bg-[#d6d3cb]") || "bg-[#1f9d6b]"
                      ]}
                      data-testid={"provider-model-switch-" <> model.id}
                    >
                      <span class={[
                        "absolute top-0.5 size-[18px] rounded-full bg-white shadow-[0_1px_3px_rgba(30,28,24,0.25)] transition-[left]",
                        (model.off? && "left-0.5") || "left-[18px]"
                      ]}></span>
                    </button>
                  </span>
                </div>
              </div>
            </div>
          </div>
          <div
            :if={@found == 0 and @provider.models != []}
            class="flex flex-col items-center gap-1.5 border-t border-[#f0efea] px-5 py-[38px] text-center"
            role="status"
            data-testid="provider-models-none"
          >
            <Frame.tile tone={:n} icon="search" size={44} radius="rounded-[13px]" />
            <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("No model matches")}
            </div>
            <div class="max-w-[400px] text-xs font-medium text-[#6f6d68]">
              {gettext(
                "No model of {$provider} has \"{$q}\" in its name or its id. If the provider offers it, add it with \"Add a model by its id\".",
                provider: @provider.name,
                q: @q
              )}
            </div>
            <Components.action_button
              phx-click="models_clear"
              class="mt-1.5 h-8!"
              data-testid="provider-models-clear"
            >
              {gettext("Clear the search")}
            </Components.action_button>
          </div>
          <div :if={@found > @shown} class="flex justify-end px-5 pt-3">
            <Components.action_button
              phx-click="models_more"
              class="h-8!"
              data-testid="provider-models-more"
            >
              {gettext("Show more models")}
            </Components.action_button>
          </div>
          <div
            :if={@provider.models == []}
            class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center"
            data-testid="provider-models-empty"
          >
            <Frame.tile tone={:n} icon="spark" size={44} radius="rounded-[13px]" />
            <div class={["text-base font-semibold text-[#17161a]", Components.space_font()]}>
              {gettext("No model yet")}
            </div>
            <div class="max-w-[400px] text-xs font-medium text-[#6f6d68]">
              {(@provider.on? && gettext("The first check lists its models here.")) ||
                gettext("Its models are listed here after it is connected and tested.")}
            </div>
            <Components.action_button
              :if={!@provider.on? and !@off?}
              variant={:primary}
              phx-click="add_key"
              class="mt-1.5 h-9! text-[12.5px]!"
            >
              {add_text(@provider)}
            </Components.action_button>
          </div>
          <div class="px-5 py-3 text-[11.5px] font-medium text-[#6f6d68]">
            {gettext(
              "Prices come from the provider plugin and can be corrected here. The price is used for budgets and the ledger."
            )}
          </div>
        </Frame.part>
      </Components.read_state>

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
            phx-click="add_second"
            data-testid="provider-add-key"
          >
            {gettext("Add a second key")}
          </Components.action_button>
        </:tools>
        <div :if={@keys != []} class="overflow-x-auto">
          <div class={[
            "min-w-[640px] max-[980px]:px-5 max-[980px]:pt-1",
            Components.card_mode(:frame)
          ]}>
            <div class={[
              "grid grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)_minmax(0,1fr)_110px_150px] items-center gap-3 border-y border-[#f0efea] bg-[#faf9f6] px-5 py-2.5 text-xs font-semibold text-[#5c5a54]",
              Components.card_mode(:head)
            ]}>
              <span>{gettext("Key")}</span>
              <span>{gettext("Used for")}</span>
              <span>{gettext("Secret")}</span>
              <span>{gettext("Last used")}</span>
              <span>{gettext("Health")}</span>
            </div>
            <div id="provider-key-rows" phx-update="stream">
              <.link
                :for={{dom_id, key} <- @streams.keys}
                id={dom_id}
                navigate={key_path(key.connection, @keys, @provider)}
                class={[
                  "mk-row grid grid-cols-[minmax(0,1.4fr)_minmax(0,1fr)_minmax(0,1fr)_110px_150px] items-center gap-3 border-b border-[#f0efea] px-5 py-[13px] text-inherit no-underline",
                  Components.card_mode(:row),
                  key.fresh? && "mk-new"
                ]}
                data-testid="provider-key-row"
              >
                <span class="flex items-center gap-2.5">
                  <Frame.tile tone={:a} icon="key" size={30} />
                  <span class="text-[13px] font-bold text-[#17161a]">{key.name}</span>
                </span>
                <span class={["text-xs font-medium text-[#6f6d68]", Components.card_mode(:cell)]}>
                  <Components.card_label>{gettext("Used for")}</Components.card_label>
                  {use_text(key.use)}
                </span>
                <span class={[
                  "whitespace-nowrap text-[11px] text-[#5c5a54]",
                  Components.mono_font(),
                  Components.card_mode(:cell)
                ]}>
                  <Components.card_label>{gettext("Secret")}</Components.card_label>
                  {gettext("sealed")} ••••••••
                </span>
                <span class={[
                  "text-[11px] text-[#5c5a54]",
                  Components.mono_font(),
                  Components.card_mode(:cell)
                ]}>
                  <Components.card_label>{gettext("Last used")}</Components.card_label>
                  {(key.connection.last_used_at &&
                      ConnectionCells.last_used_text(key.connection.last_used_at)) ||
                    gettext("never")}
                </span>
                <span class={Components.card_mode(:cell)}>
                  <Components.card_label>{gettext("Health")}</Components.card_label>
                  <Components.pill
                    entry={ConnectionCells.health_entry(key.connection)}
                    class="px-[9px]! py-[3px]!"
                    testid={"connection-health-#{key.connection.id}"}
                  />
                </span>
              </.link>
            </div>
          </div>
        </div>
        <div
          :if={@keys == []}
          class="flex flex-col items-center gap-1.5 px-5 py-[38px] text-center"
          data-testid="provider-keys-empty"
        >
          <div class="text-sm font-bold text-[#17161a]">{gettext("No key yet")}</div>
          <div class="text-xs font-medium text-[#6f6d68]">{no_keys_text(@provider)}</div>
          <Components.action_button
            :if={!@provider.on? and !@off?}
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
            :if={Windows.inline_dirty?(assigns)}
            class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
          >
            {gettext("Changes not saved")}
          </span>
        </:tools>
        <div class="mt-4 [&_.grid>div:has(>[data-role=gervaz-hidden-field]:only-child)]:hidden">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@limits_form}
            resource={ProviderLimitsForm}
            current_user={@current_user}
            submit={:external}
            notify_dirty
            defaults={limit_defaults(@provider, @limits)}
          />
          <p
            class="mt-3 text-[11.5px] font-medium text-[#6f6d68]"
            data-testid="provider-limits-share"
          >
            {ProviderLimitsForm.shared_out(@limits)}
          </p>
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
        title={key_title(@face, @provider)}
        sub={
          (@face == "second" &&
             gettext("It takes over when the first key is refused or over its limit.")) ||
            gettext("It is sealed when it is saved and never shown again.")
        }
        request_close={Windows.ask_close(@key_window)}
        class="sm:w-[min(640px,calc(100vw-48px))]"
      >
        <div
          :if={@key_refused && not MapSet.member?(@dirty_forms, @key_form)}
          id="provider-key-refused"
          role="alert"
          tabindex="-1"
          class="outline-none mx-6 mt-1 rounded-xl border border-[#f0d5dc] bg-[#fdf6f8] px-3.5 py-2.5 text-[12.5px] font-semibold text-[#a23a52]"
          data-testid="provider-key-refused"
        >
          {@key_refused}
        </div>
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@key_form}
          resource={ProviderKeyForm}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={@key_defaults}
        />
        <p
          :if={@face != "second"}
          class="mx-6 mt-0 mb-4 text-[11.5px] font-medium text-[#6f6d68]"
          data-testid="provider-key-note"
        >
          {gettext("One small call checks the key. Then its models are listed and tested.")}
        </p>
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@key_window)}>
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@key_form <> "-form"}
            disabled={not is_nil(@awaiting)}
            class="[&.phx-submit-loading]:opacity-60"
            data-testid="provider-key-save"
          >
            {key_submit(@face, @awaiting)}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <UIAdapter.window
        id={@model_window}
        icon="spark"
        title={gettext("Add a model of {$provider} by its id", provider: @provider.name)}
        sub={
          gettext(
            "For a model the plugin does not list yet. It must pass the conformance test before a job may use it."
          )
        }
        request_close={Windows.ask_close(@model_window)}
        class="sm:w-[min(680px,calc(100vw-48px))]"
      >
        <div
          :if={@add_refused}
          id="provider-model-refused"
          role="alert"
          tabindex="-1"
          class="outline-none mx-6 mt-1 rounded-xl border border-[#f0d5dc] bg-[#fdf6f8] px-3.5 py-2.5 text-[12.5px] font-semibold text-[#a23a52]"
          data-testid="provider-model-refused"
        >
          {@add_refused}
        </div>
        <div
          :if={@adding}
          id="provider-model-testing"
          role="status"
          tabindex="-1"
          class="outline-none mx-6 mt-1 flex items-center gap-2 rounded-xl border border-[#dcdbf5] bg-[#faf9ff] px-3.5 py-2.5 text-[12.5px] font-semibold text-[#4f4bcc]"
          data-testid="provider-model-testing"
        >
          <span class="mk-pulse-i inline-block size-2 rounded-full bg-[#4f4bcc]"></span>
          {gettext("Running the test…")}
        </div>
        <div :if={@listed?} class="mx-6 mt-2" data-panel-focus data-testid="provider-catalog">
          <div class="mb-1.5 text-xs font-bold text-[#3a382f]">
            {gettext("The models its plugin lists")}
          </div>
          <.live_component
            module={MishkaGervaz.Table.Web.Live}
            id={@catalog}
            resource={ProviderCatalogModel}
            current_user={@current_user}
            fixed_filters={%{provider: @provider.id}}
          />
          <div class="mt-3 mb-1 text-xs font-bold text-[#3a382f]">
            {gettext("Or add one by its id")}
          </div>
        </div>
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@model_form}
          resource={ProviderModelForm}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={
            Map.merge(
              %{
                provider: @provider.id,
                face: "add",
                price_in: "",
                price_out: "",
                price_cache_read: "",
                price_cache_write: ""
              },
              @add_kept
            )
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
            disabled={not is_nil(@adding)}
            data-testid="provider-model-save"
          >
            {(@adding && gettext("Running the test…")) || gettext("Add and test it")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>

      <UIAdapter.window
        id={@job_window}
        icon="spark"
        title={
          gettext(~s(Use "{$model}" for a job),
            model: (@job_model && @job_model.name) || gettext("this model")
          )
        }
        sub={gettext("Every step with that job follows from its next run.")}
        request_close={Windows.ask_close(@job_window)}
        class="sm:w-[min(620px,calc(100vw-48px))]"
      >
        <.live_component
          :if={@job_model}
          module={MishkaGervaz.Form.Web.Live}
          id={@job_form}
          resource={UseForJobForm}
          current_user={@current_user}
          submit={:external}
          notify_dirty
          defaults={job_defaults(@job_model, @jobs)}
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button phx-click={Windows.ask_close(@job_window)}>
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@job_form <> "-form"}
            data-testid="provider-job-save"
          >
            {gettext("Use it")}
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
            <div data-panel-focus>
              <div tabindex="-1" class="flex flex-wrap gap-1.5 outline-none">
                <span
                  :for={can <- model_can(@model)}
                  class="rounded-lg border border-[#ecebe6] bg-[#faf9f6] px-2.5 py-1 text-[11.5px] font-semibold text-[#3a382f]"
                >
                  {can}
                </span>
              </div>
            </div>
          </Components.drawer_section>
          <Components.drawer_section title={gettext("On this site")}>
            <Components.drawer_rows rows={[
              {gettext("Does the job"), jobs_of(@model, @jobs)},
              {gettext("Calls today"),
               (@reads? && Localized.number(Map.get(@model_calls, @model.id, 0))) || "—"},
              {gettext("Price for 1M tokens in"), price_row(@model.price_in, @own_hardware?)},
              {gettext("Price for 1M tokens out"), price_row(@model.price_out, @own_hardware?)},
              {gettext("Price for 1M cached tokens in"),
               price_row(@model.price_cache_read, @own_hardware?)},
              {gettext("Price for 1M tokens written to the cache"),
               price_row(@model.price_cache_write, @own_hardware?)},
              {gettext("Provider test"), model_test_text(@model)}
            ]} />
          </Components.drawer_section>
          <Components.drawer_section
            :if={@model.checks != []}
            title={gettext("Its last conformance test")}
          >
            <div class="flex flex-col gap-1" data-testid="provider-model-checks">
              <div
                :for={check <- @model.checks}
                class="flex items-baseline gap-2 text-[12px] font-medium text-[#3a382f]"
              >
                <span class={["font-bold", line_tone(check_state(check))]}>
                  {line_word(check_state(check))}
                </span>
                <span>{Map.get(@check_labels, check["key"], check["key"])}</span>
                <span
                  :if={check_state(check) == :failed and is_binary(check["sentence"])}
                  class="text-[#6f6d68]"
                >
                  {check["sentence"]}
                </span>
              </div>
            </div>
          </Components.drawer_section>
          <Components.drawer_section :if={@connected?} title={gettext("Correct its prices")}>
            <.live_component
              module={MishkaGervaz.Form.Web.Live}
              id={@price_form}
              resource={ProviderModelForm}
              current_user={@current_user}
              submit={:external}
              notify_dirty
              defaults={price_defaults(@provider, @model)}
            />
            <div class="mt-2 flex justify-end">
              <Components.action_button
                id="provider-model-price-save"
                type="submit"
                form={@price_form <> "-form"}
                class="h-8!"
                data-testid="provider-model-price-save"
              >
                {gettext("Save the prices")}
              </Components.action_button>
            </div>
          </Components.drawer_section>
          <Components.drawer_note>
            {gettext(
              "The prices come from the provider plugin and can be corrected here. Budgets and the ledger use them."
            )}
          </Components.drawer_note>
        </div>
        <:footer>
          <Components.action_button
            :if={@model && @model.added_by_hand?}
            variant={:danger}
            phx-click="model_remove"
            phx-value-id={@model.id}
            data-testid="provider-model-remove"
          >
            {gettext("Remove")}
          </Components.action_button>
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

      <Leave.guard changed?={Leave.changed?(assigns)} question={@question} />
      <Ask.window question={@question} />
      <Toast.toasts toasts={@gervaz_toasts} ui={UIAdapter} />
    </div>
    """
  end

  attr(:provider, :map, required: true)
  attr(:off?, :boolean, required: true)
  attr(:test, :map, default: nil)
  attr(:new?, :boolean, default: false)
  attr(:second?, :boolean, default: false, doc: "the site has a provider of this kind already")
  attr(:lines, :any, required: true)
  attr(:models, :integer, default: 0)

  defp band(%{provider: %{on?: true}, off?: true} = assigns) do
    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#e4e2dc] bg-[#f7f6f3] px-[18px] py-[13px]"
      data-testid="provider-band"
      data-state="off"
    >
      <Frame.tile tone={:n} icon="pause" size={36} radius="rounded-[10px]" />
      <div class="min-w-0 flex-[1_1_380px]">
        <div
          class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}
          data-testid="provider-band-title"
        >
          {gettext("{$provider} is turned off", provider: @provider.name)}
        </div>
        <div
          class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]"
          data-testid="provider-band-text"
        >
          {gettext(
            "No step can call its models. Jobs that used them run on their fallback. The key is still sealed here."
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
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-dashed border-[#c3c1f0] bg-[#faf9ff] px-[18px] py-[13px]"
      data-testid="provider-band"
      data-state="not-connected"
    >
      <Frame.tile tone={:l} icon="key" size={36} radius="rounded-[10px]" />
      <div class="min-w-0 flex-[1_1_380px]">
        <div
          class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}
          data-testid="provider-band-title"
        >
          {first_title(@provider, @second?)}
        </div>
        <div
          class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]"
          data-testid="provider-band-text"
        >
          {first_text(@provider, @second?)}
        </div>
      </div>
      <Components.action_button
        variant={:primary}
        phx-click="add_key"
        class="h-9! text-[12.5px]!"
        data-testid="provider-band-add"
      >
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
          class="text-[11.5px] font-medium text-[#5c5a54]"
          title={line.sentence}
          data-testid="provider-test-line"
          data-state={line.state}
        >
          <div class="flex items-baseline justify-between gap-3">
            <span class="min-w-0 truncate">
              <span class="font-bold text-[#17161a]">{line.label}</span> · {line.name}
            </span>
            <span class={["flex-none font-bold", line_tone(line.state)]}>
              {line_word(line.state)}
            </span>
          </div>
          <div
            :if={line.state in [:failed, :not_run] and line.sentence not in [nil, ""]}
            class="mt-0.5 text-[11px] leading-[1.5] text-[#6f6d68]"
            data-testid="provider-test-line-why"
          >
            {gettext("{$check}: {$why}", check: line.label, why: line.sentence)}
          </div>
        </div>
      </div>
    </section>
    """
  end

  defp band(%{new?: true} = assigns) do
    ~H"""
    <section
      class="mk-in flex flex-wrap items-center gap-3 rounded-2xl border border-[#cfe9dc] bg-[#f3f8f4] px-[18px] py-[13px]"
      data-testid="provider-band"
      data-state="new"
    >
      <Frame.tile tone={:g} icon="check" size={36} radius="rounded-[10px]" />
      <div class="min-w-0 flex-[1_1_380px]">
        <div
          class={["text-[15px] font-semibold text-[#17161a]", Components.space_font()]}
          data-testid="provider-band-title"
        >
          {gettext("Connected just now")}
        </div>
        <div
          class="mt-[3px] text-[12.5px] leading-[1.55] font-medium text-[#5c5a54]"
          data-testid="provider-band-text"
        >
          {gettext(
            "Its models are listed below. Choose one for a job in Settings, or with \"Use it for a job\"."
          )}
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

  defp state(%{on?: false}, _off?, _test), do: {:info, gettext("Not connected")}
  defp state(_provider, true, _test), do: {:mute, gettext("Turned off")}
  defp state(_provider, false, %{state: :running}), do: {:info, gettext("Testing…")}
  defp state(%{failed?: true}, false, _test), do: {:warn, gettext("Did not pass its test")}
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

  # The band of a provider that is not connected: what is missing, or that this is one more of its kind.
  defp first_title(%{needs: :address}, true), do: gettext("Another server of your own")
  defp first_title(_provider, true), do: gettext("One more provider at an address of its own")

  defp first_title(provider, _first) do
    case needs_address?(provider) do
      true -> gettext("No address yet")
      false -> gettext("No key yet")
    end
  end

  defp first_text(%{needs: :address}, true),
    do:
      gettext(
        "The servers you added before stay as they are. Give the address of the next one. It must speak the OpenAI API, and it gets a page of its own."
      )

  defp first_text(_provider, true),
    do:
      gettext(
        "The providers you added before stay as they are. Give the address and the key of the next one, and it gets a page of its own."
      )

  defp first_text(provider, _first) do
    case needs_address?(provider) do
      true ->
        gettext(
          "Give the address of a model you host. It must speak the OpenAI API. Then it can be chosen for a job like any other model."
        )

      false ->
        gettext(
          "Add an API key of {$provider}. Its models are listed and tested, and then a job can use them.",
          provider: provider.name
        )
    end
  end

  defp add_text(provider) do
    case needs_address?(provider) do
      true -> gettext("Add an address")
      false -> gettext("Add a key")
    end
  end

  # "Connected just now": connected, never tested, its last key (or the row, for an address with
  # no key) made within the hour.
  defp new?(%{on?: true, row: %ModelProvider{last_test: nil} = row} = provider, false, nil) do
    made =
      provider.keys
      |> Enum.map(& &1.inserted_at)
      |> Enum.max(DateTime, fn -> row.inserted_at end)

    not ModelProvider.testing?(row) and
      DateTime.diff(DateTime.utc_now(), made) < @new_for_seconds
  end

  defp new?(_provider, _off?, _test), do: false

  defp all_models(%{all_spent: spent, all_unpriced: unpriced}) do
    case Words.unknown?(spent, unpriced) do
      true ->
        gettext("the price of no model is known")

      false ->
        gettext("of {$all} for all models; paid tools and coding agents are not in it",
          all: Words.cost(spent, unpriced)
        )
    end
  end

  # The four tiles: the usage rows' numbers, zeros and "n/a" for a provider not connected, a dash
  # for a person who may not read usage.
  defp tiles(%{on?: true} = provider, %{} = numbers, _reads?),
    do: [
      %{
        label: gettext("Spend this month"),
        testid: "provider-stat-spend",
        value: Words.cost(numbers.spent, numbers.unpriced_calls),
        note: all_models(numbers)
      },
      %{
        label: gettext("Calls today"),
        testid: "provider-stat-calls",
        value: Localized.number(numbers.calls),
        note: calls_note(provider, numbers)
      },
      %{
        label: gettext("Refused this week"),
        testid: "provider-stat-refused",
        value: Localized.number(numbers.refused),
        note: refused_note(numbers.refused)
      },
      %{
        label: gettext("Prompt cache hits"),
        testid: "provider-stat-cache",
        value: cache_share(numbers),
        note: gettext("of the input tokens")
      }
    ]

  defp tiles(provider, _numbers, reads?),
    do: [
      %{
        label: gettext("Spend this month"),
        testid: "provider-stat-spend",
        value: dash(reads?, "$0.00"),
        note: gettext("nothing yet")
      },
      %{
        label: gettext("Calls today"),
        testid: "provider-stat-calls",
        value: dash(reads?, "0"),
        note: calls_note(provider, nil)
      },
      %{
        label: gettext("Refused this week"),
        testid: "provider-stat-refused",
        value: dash(reads?, "0"),
        note: gettext("none")
      },
      %{
        label: gettext("Prompt cache hits"),
        testid: "provider-stat-cache",
        value: dash(reads?, gettext("n/a")),
        note: gettext("n/a")
      }
    ]

  defp jobs_empty_title(true, _off?), do: gettext("No job uses its models")
  defp jobs_empty_title(false, true), do: gettext("It is turned off")
  defp jobs_empty_title(false, false), do: gettext("Not connected")

  defp jobs_empty_text(true, _off?),
    do:
      gettext(
        "Its models are chosen on single steps, or not at all. Give one a job with \"Use it for a job\" on the Models tab."
      )

  defp jobs_empty_text(false, true),
    do: gettext("No step can call its models. Turn it on, then its models can do a job again.")

  defp jobs_empty_text(false, false),
    do: gettext("Connect it first. Then its models can do a job.")

  defp refused_note(0), do: gettext("none")
  defp refused_note(_refused), do: gettext("a refused call goes to its job's fallback")

  defp dash(true, value), do: value
  defp dash(false, _value), do: "—"

  defp calls_note(%{on?: false}, _numbers), do: gettext("it is not connected")
  defp calls_note(_provider, %{calls: 0}), do: gettext("no call yet today")

  defp calls_note(_provider, %{calls: calls, all_calls: all}) when calls * 2 > all,
    do: gettext("most of the AI steps")

  defp calls_note(_provider, %{calls: _calls}), do: gettext("chosen on a few steps")
  defp calls_note(_provider, _numbers), do: gettext("it is not connected")

  defp cache_share(%{input: 0}), do: "0%"
  defp cache_share(%{cache_read: read, input: input}), do: "#{round(read * 100 / input)}%"

  defp unattended_text(_provider, false), do: gettext("n/a")

  defp unattended_text(%{row: %{unattended: false}}, true),
    do: gettext("Only runs a person started")

  defp unattended_text(%{keys: []}, true), do: gettext("May use it")
  defp unattended_text(_provider, true), do: gettext("May use it, with the API key")

  defp use_text(:everything), do: gettext("Everything")
  defp use_text(:spare), do: gettext("A spare")
  defp use_text(:unattended), do: gettext("Runs that start by themselves")
  defp use_text(:attended), do: gettext("Runs a person started")

  defp no_keys_text(%{needs: :address}),
    do: gettext("A model on your own server may need no key. Add its address first.")

  defp no_keys_text(provider),
    do: gettext("Add an API key to connect {$provider}.", provider: provider.name)

  defp key_title("second", provider),
    do: gettext("Add a second key for {$provider}", provider: provider.name)

  defp key_title("replace", provider),
    do: gettext("Replace the key of {$provider}", provider: provider.name)

  defp key_title("address", _provider), do: gettext("Add the address of your model")

  defp key_title(_key, provider),
    do: gettext("Add a key for {$provider}", provider: provider.name)

  defp key_submit("second", _awaiting), do: gettext("Seal the key")
  defp key_submit(_face, nil), do: gettext("Seal it and test")
  defp key_submit(_face, _awaiting), do: gettext("Testing…")
end
