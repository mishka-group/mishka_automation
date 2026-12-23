# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Switches do
  @moduledoc """
  The switches of the Settings page as Ash actions, so an agent through the hub turns what a
  person turns there (#225), through the same functions the page calls:

    * `:state` reads what the page shows: whether Automation is on and why not, the plugins, the
      providers and their models, and the hooks around a step in the site's order;
    * `:automation` switches the site's Automation on or off (`MishkaAutomation.Settings.Switch`),
      off with the words the others read;
    * `:plugin` switches an installed plugin (`MishkaAutomation.Settings.Installed.set/5`), off
      with the words the others read when workflows use it;
    * `:provider` and `:model` switch one of the site's model providers or one of its models
      (`MishkaAutomation.Settings.Providers.switch/4`, `switch_model/4`), by the slug and the
      model ids `:state` lists;
    * `:pipeline` saves the order and the switches of the hooks around a step
      (`MishkaAutomation.Settings.Pipeline.save/3`).

  A resource with no table and a tenant (`strategy :context`, `global? true`): each action acts
  for the site `MishkaAutomation.Helpers.FormSite` picks, so a site admin's agent acts on their
  own site and a master's on the site it names, or on All sites' defaults with none (the Automation
  switch is one site's). Every write goes through `MishkaCmsCore.Settings.put_as/4` as the
  person, so the settings' own policies decide, as on the page; every action, the read too, takes
  Automation's settings area, as the page does.
  """
  use Ash.Resource, domain: MishkaAutomation, authorizers: [Ash.Policy.Authorizer]

  alias MishkaAutomation.Settings.Switches.Run
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @areas ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  actions do
    action :state, :map do
      description "Reads the switches of the Settings page for the site: whether Automation is on and why not, each plugin, each provider and its models, and the hooks around a step in their order, with the key each switch takes."
      run {Run, op: :state}
    end

    action :automation, :map do
      description "Switches Automation on or off for the site. While it is off no run starts on the site; a run that is going finishes. Turning it off needs a reason the others read."
      argument :on, :boolean, allow_nil?: false

      argument :reason, :string,
        description: "Why it is switched off, in a few words; needed to switch it off."

      run {Run, op: :automation}
    end

    action :plugin, :map do
      description "Switches an installed plugin on or off for the site, by its id from state. While it is off its hooks are skipped on the site's runs and its step types show as missing; Automation's own are always on. Turning off one that workflows use needs a reason the others read."
      argument :plugin, :string, allow_nil?: false
      argument :on, :boolean, allow_nil?: false

      argument :reason, :string,
        description:
          "Why it is switched off, in a few words; needed to switch off one that workflows use."

      run {Run, op: :plugin}
    end

    action :provider, :map do
      description "Switches one of the site's AI providers on or off, by its id from state. While it is off the jobs that use its models use their fallback."
      argument :provider, :string, allow_nil?: false
      argument :on, :boolean, allow_nil?: false
      run {Run, op: :provider}
    end

    action :model, :map do
      description "Switches one model of an AI provider on or off for the site, by the provider's and the model's ids from state. While it is off no step can pick it."
      argument :provider, :string, allow_nil?: false
      argument :model, :string, allow_nil?: false
      argument :on, :boolean, allow_nil?: false
      run {Run, op: :model}
    end

    action :pipeline, :map do
      description "Saves the order and the switches of the hooks around a step for the site, from the next step of every run. hooks holds before, after or error, each a list of {key, on} in the new order; a place left out keeps its order, and a hook left out of a list keeps its switch after the named ones. The engine's hooks stay on and Permission and site stays first."

      argument :hooks, :map,
        allow_nil?: false,
        description:
          ~s(By place: {"before": [{"key": "...", "on": true}], "after": [...], "error": [...]}.)

      run {Run, op: :pipeline}
    end
  end

  policies do
    policy always() do
      authorize_if {AccessPermissions, permissions: @areas}
    end
  end

  multitenancy do
    strategy :context
    global? true
  end
end

defmodule MishkaAutomation.Settings.Switches.Run do
  @moduledoc """
  Runs the actions of `MishkaAutomation.Settings.Switches` for the site
  `MishkaAutomation.Helpers.FormSite` picks, through the Settings page's own functions. A switch
  answers what it is now; an id the page does not list is refused with the ids it takes.
  """
  use Ash.Resource.Actions.Implementation

  alias Ash.Error.Action.InvalidArgument
  alias MishkaAutomation.Helpers.FormSite
  alias MishkaAutomation.Settings.{Installed, Pipeline, Providers, Switch}

  @places ~w(before after error)

  @impl true
  def run(input, opts, %{actor: actor}) when is_map(actor) do
    case FormSite.of(input.tenant, actor) do
      {:ok, site_id} -> op(opts[:op], actor, site_id, input.arguments)
      :error -> {:error, Ash.Error.Forbidden.exception([])}
    end
  end

  def run(_input, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp op(:state, actor, site_id, _args), do: {:ok, state(site_id, actor)}

  defp op(:automation, _actor, nil, _args),
    do: refused(:on, "is one site's: name the site to switch")

  defp op(:automation, actor, site_id, %{on: true}) do
    with :ok <- Switch.on(actor, site_id), do: {:ok, %{on: true}}
  end

  defp op(:automation, actor, site_id, %{on: false} = args) do
    case Switch.off(actor, site_id, args[:reason]) do
      {:ok, why} -> {:ok, %{on: false, why: why}}
      {:error, :reason} -> refused(:reason, "is needed to switch Automation off: a few words")
      {:error, error} -> {:error, error}
    end
  end

  defp op(:plugin, actor, site_id, %{plugin: id, on: on?} = args) do
    case Installed.set(actor, site_id, id, on?, args[:reason]) do
      {:ok, _off} -> {:ok, %{plugin: id, on: on?}}
      {:error, :reason} -> refused(:reason, "is needed: workflows use this plugin")
      {:error, :refused} -> refused(:plugin, "takes an installed plugin: %{ids}", ids(site_id))
      {:error, error} -> {:error, error}
    end
  end

  defp op(:provider, _actor, nil, _args),
    do: refused(:provider, "is one site's: name the site to switch")

  defp op(:provider, actor, site_id, %{provider: id, on: on?}) do
    case Providers.find(site_id, id) do
      %{row: %{}} = provider ->
        case Providers.switch(actor, provider, on?) do
          {:ok, _row} -> {:ok, %{provider: id, on: on?}}
          {:error, sentence} when is_binary(sentence) -> refused(:provider, sentence)
          {:error, error} -> {:error, error}
        end

      _none ->
        refused(:provider, "takes one of %{ids}", provider_ids(site_id))
    end
  end

  defp op(:model, _actor, nil, _args),
    do: refused(:model, "is one site's: name the site to switch")

  defp op(:model, actor, site_id, %{provider: id, model: model, on: on?}) do
    with %{row: %{}} = provider <- Providers.find(site_id, id),
         {:ok, _row} <- Providers.switch_model(actor, provider, model, on?) do
      {:ok, %{provider: id, model: model, on: on?}}
    else
      {:error, :refused} ->
        refused(:model, "takes a model of the provider: %{ids}", models(site_id, id))

      {:error, sentence} when is_binary(sentence) ->
        refused(:model, sentence)

      {:error, error} ->
        {:error, error}

      _none ->
        refused(:provider, "takes one of %{ids}", provider_ids(site_id))
    end
  end

  defp op(:pipeline, actor, site_id, %{hooks: sent}) do
    with {:ok, hooks} <- arranged(Pipeline.hooks(site_id), sent),
         {:ok, _saved} <- Pipeline.save(actor, site_id, hooks),
         do: {:ok, %{hooks: site_id |> Pipeline.hooks() |> shown_hooks()}}
  end

  defp state(site_id, actor) do
    %{
      automation: site_id && %{on: Switch.on?(site_id), why: Switch.why(site_id, actor)},
      plugins:
        for(
          plugin <- Installed.list(site_id),
          do: %{
            id: plugin.id,
            title: plugin.title,
            on: Installed.on?(plugin, site_id),
            why: Installed.why(plugin, site_id, actor),
            own: plugin.core?
          }
        ),
      providers: providers(site_id),
      pipeline: site_id |> Pipeline.hooks() |> shown_hooks()
    }
  end

  defp providers(site_id) do
    for provider <- Providers.list(site_id) do
      %{
        id: provider.id,
        name: provider.name,
        connected: provider.on?,
        on: not provider.off?,
        models: for(m <- provider.models, do: %{id: m.id, name: m.name, on: not m.off?})
      }
    end
  end

  defp shown_hooks(hooks) do
    Map.new(hooks, fn {place, list} ->
      {place,
       for(
         hook <- list,
         do: %{key: hook.key, name: hook.name, by: hook.by, on: hook.on?, engine: hook.lock?}
       )}
    end)
  end

  defp arranged(hooks, sent) do
    with :ok <- known_places(sent),
         {:ok, placed} <- each(hooks, &placed(&1, Map.get(sent, to_string(elem(&1, 0))))),
         do: {:ok, Map.new(placed)}
  end

  defp known_places(sent) do
    case Enum.reject(Map.keys(sent), &(to_string(&1) in @places)) do
      [] -> :ok
      _other -> refused(:hooks, "takes the places %{ids}", Enum.join(@places, ", "))
    end
  end

  defp placed(hooks, nil), do: {:ok, hooks}

  defp placed({place, list}, sent) when is_list(sent) do
    by_key = Map.new(list, &{&1.key, &1})

    with {:ok, named} <- each(sent, &switched(hook_of(by_key, &1), &1)) do
      keys = MapSet.new(named, & &1.key)
      {:ok, {place, named ++ Enum.reject(list, &MapSet.member?(keys, &1.key))}}
    end
  end

  defp placed(_list, _sent), do: refused(:hooks, "takes a list of {key, on} for each place")

  defp each(items, fun) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, done} ->
      case fun.(item) do
        {:ok, one} -> {:cont, {:ok, [one | done]}}
        error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, done} -> {:ok, Enum.reverse(done)}
      error -> error
    end)
  end

  defp hook_of(by_key, %{"key" => key}), do: by_key[key]
  defp hook_of(_by_key, _row), do: nil

  defp switched(nil, row),
    do: refused(:hooks, "names no hook %{ids} in that place", inspect(row))

  defp switched(%{lock?: true}, %{"on" => false}),
    do: refused(:hooks, "cannot switch off a hook of the engine")

  defp switched(hook, %{"on" => on?}) when is_boolean(on?),
    do: {:ok, Map.merge(hook, %{on?: on?, own_on?: on?})}

  defp switched(hook, _row), do: {:ok, hook}

  defp ids(site_id),
    do:
      site_id
      |> Installed.list()
      |> Enum.reject(& &1.core?)
      |> Enum.map_join(", ", & &1.id)

  defp provider_ids(site_id) do
    case Providers.list(site_id) do
      [] -> "none: the site has no provider"
      providers -> Enum.map_join(providers, ", ", & &1.id)
    end
  end

  defp models(site_id, id) do
    case Providers.find(site_id, id) do
      %{models: [_ | _] = models} -> Enum.map_join(models, ", ", & &1.id)
      _none -> "none"
    end
  end

  defp refused(field, message, ids \\ nil),
    do: {:error, InvalidArgument.exception(field: field, message: message, vars: [ids: ids])}
end
