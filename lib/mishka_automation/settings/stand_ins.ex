# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.StandIns do
  @moduledoc """
  What a person sets on the Settings page (#31) for the parts whose plugin is still to come
  (`MishkaAutomation.Settings.Sample`): each kept for one site, or for every site by a master on
  All sites, in the core's settings (`MishkaCmsCore.Settings`), under keys the Automation settings
  area gates (`MishkaAutomation.Hooks.AutomationSettings`).

  | Key | Holds | Read by |
  |---|---|---|
  | `automation.models.jobs` | each job's model, effort (1 to 4) and fallback | the AI plugin, once it exists |
  | `automation.models.off` | the providers turned off | the AI plugin |
  | `automation.plugins.off` | each plugin switched off (`true`) or on (`false`) | the installer, once Automation is split into plugins |
  | `automation.pipeline` | the order of the hooks around a step, and the ones switched off | the engine's step events |
  | `automation.roles` | what each project role may do | the project policies |
  | `automation.permissions` | the CMS roles that hold each of Automation's permissions | the core's roles |
  | `automation.plugin.<id>` | one plugin's own settings | that plugin |
  | `automation.provider.<id>` | one model provider's limits | the AI plugin |
  | `automation.tools.policy` | what each tool may do alone (`alone`, `ask`, `never`) | the AI steps, bots and the MCP hub |
  | `automation.tools.off` | the tools turned off (`true`) | the AI steps, bots and the MCP hub |

  Each write goes through `MishkaCmsCore.Settings.put_as/4` with the person as the actor, so a
  person without the settings area is refused; a setting saved here is announced as any other
  (`setting:<site_id>:updated`), so an open Settings page follows it, and again as
  `{:automation_settings, site_id, key}` on the site's own topic (`topics/1`), which the Library
  and a tool's page follow.

  The two tool keys are read key by key: a site's own value for a tool wins, and All sites' value
  holds for every tool the site did not set (`tool_policies/1`, `tools_off/1`).

  ## Telemetry

    * `[:mishka_cms, :automation_stand_in, :saved]` when one of them was saved, with the
      measurement `:count` (1) and the metadata `:key`, `:site_id`, `:actor_id` and `:outcome`
      (`:saved` or `:refused`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.Sample
  alias MishkaCmsCore.Settings

  @jobs "automation.models.jobs"
  @models_off "automation.models.off"
  @model_off "automation.models.one_off"
  @plugins_off "automation.plugins.off"
  @tool_policy "automation.tools.policy"
  @tools_off "automation.tools.off"
  @policies ~w(alone ask never)
  @pipeline "automation.pipeline"
  @roles "automation.roles"
  @permissions "automation.permissions"
  @saved [:mishka_cms, :automation_stand_in, :saved]

  @abilities ~w(see run answer edit publish raise settings)
  @role_abilities %{
    "viewer" => ~w(see),
    "runner" => ~w(see run answer),
    "editor" => ~w(see run answer edit),
    "publisher" => ~w(see run answer edit publish),
    "owner" => @abilities
  }
  @cms_roles ~w(Owners Editors Developers Authors Support)
  @permission_roles %{"open" => ~w(Owners Editors Developers), "api" => ~w(Owners Developers)}
  @places [:before, :after, :error]

  @doc "The telemetry event of a save, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  ## Jobs

  @doc "Each job of `MishkaAutomation.Settings.Sample.jobs/0` with what `site_id` set for it."
  @spec jobs(String.t() | nil) :: [map()]
  def jobs(site_id) do
    set = map(@jobs, site_id)

    for job <- Sample.jobs() do
      own = Map.get(set, job.id, %{})

      %{
        job
        | model: own["model"] || job.model,
          effort: effort(own["effort"], job.effort),
          fallback: own["fallback"] || job.fallback
      }
    end
  end

  defp effort(value, _default) when value in 1..4, do: value

  defp effort(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} when number in 1..4 -> number
      _other -> default
    end
  end

  defp effort(_value, default), do: default

  @doc """
  Checks and saves the jobs `typed` (`%{job_id => %{"model", "effort", "fallback"}}`) for
  `site_id` as `actor`: a model must be one a provider offers, a fallback another model or
  `"stop"`, and the judge must use another model than the writer. Answers `{:ok, jobs}`,
  `{:error, sentence}` or the settings' own error.
  """
  @spec save_jobs(map(), String.t() | nil, map()) :: {:ok, [map()]} | {:error, term()}
  def save_jobs(actor, site_id, typed) do
    jobs =
      for job <- jobs(site_id) do
        given = Map.get(typed, job.id, %{})

        %{
          job
          | model: given["model"] || job.model,
            effort: effort(given["effort"], job.effort),
            fallback: given["fallback"] || job.fallback
        }
      end

    with :ok <- check_jobs(jobs),
         {:ok, _value} <- put(actor, site_id, @jobs, stored_jobs(jobs)) do
      {:ok, jobs}
    end
  end

  defp stored_jobs(jobs),
    do:
      Map.new(jobs, fn job ->
        {job.id, %{"model" => job.model, "effort" => job.effort, "fallback" => job.fallback}}
      end)

  defp check_jobs(jobs) do
    models = Sample.models()
    by_id = Map.new(jobs, &{&1.id, &1})

    cond do
      job = Enum.find(jobs, &(&1.model not in models)) ->
        {:error, gettext(~s(The job "%{job}" names a model no provider offers.), job: job.name)}

      job = Enum.find(jobs, &(&1.fallback not in ["stop" | models])) ->
        {:error,
         gettext(~s(The job "%{job}" falls back to a model no provider offers.), job: job.name)}

      job = Enum.find(jobs, &(&1.fallback == &1.model)) ->
        {:error,
         gettext(
           ~s(The job "%{job}" falls back to the same model it uses. Pick another model, or "stop".),
           job: job.name
         )}

      by_id["judge"].model == by_id["writing"].model ->
        {:error,
         gettext(
           "The judge must use another model than the writer. A model that grades its own work passes too much."
         )}

      true ->
        :ok
    end
  end

  ## Providers

  @doc "The providers `site_id` turned off."
  @spec providers_off(String.t() | nil) :: [String.t()]
  def providers_off(site_id), do: list(@models_off, site_id)

  @doc "Turns the provider `id` off (`false`) or on again (`true`) for `site_id`, as `actor`."
  @spec set_provider(map(), String.t() | nil, String.t(), boolean()) ::
          {:ok, [String.t()]} | {:error, term()}
  def set_provider(actor, site_id, id, on?) do
    off = providers_off(site_id) -- [id]
    put(actor, site_id, @models_off, if(on?, do: off, else: [id | off]))
  end

  @doc "The models (by id) `site_id` turned off one by one; no step can pick one of them."
  @spec models_off(String.t() | nil) :: [String.t()]
  def models_off(site_id), do: list(@model_off, site_id)

  @doc """
  Turns the model `model_id` of the provider `id` off (`false`) or on again (`true`) for
  `site_id`, as `actor`; a model the provider does not list is refused.
  """
  @spec set_model(map(), String.t() | nil, String.t(), String.t(), boolean()) ::
          {:ok, [String.t()]} | {:error, term()}
  def set_model(actor, site_id, id, model_id, on?) do
    case Sample.provider(id) do
      %{models: models} when is_list(models) ->
        case Enum.any?(models, &(&1.id == model_id)) do
          true ->
            off = models_off(site_id) -- [model_id]
            put(actor, site_id, @model_off, if(on?, do: off, else: [model_id | off]))

          false ->
            {:error, :refused}
        end

      _none ->
        {:error, :refused}
    end
  end

  @doc """
  The limits of the provider `id` on `site_id`, as keys of a gervaz `:key_map`: requests and
  tokens a minute, a monthly cap, what happens at the cap, how long a call may take and how many
  times a failed one is tried again. `values` holds what the site saved, or the default.
  """
  @spec provider_limits(String.t(), String.t() | nil) :: %{keys: [map()], values: map()}
  def provider_limits(id, site_id) do
    keys = provider_keys(id)
    set = map(provider_key(id), site_id)
    %{keys: keys, values: Map.new(keys, &{&1.name, Map.get(set, &1.name, &1.default)})}
  end

  defp provider_keys(id) do
    [
      %{
        name: "rpm",
        type: :number,
        label: gettext("Requests a minute"),
        note: gettext("More than this wait in a queue."),
        default: 600,
        min: 1,
        max: 10_000_000
      },
      %{
        name: "tpm",
        type: :number,
        label: gettext("Tokens a minute"),
        note: gettext("In and out together."),
        default: 400_000,
        min: 1,
        max: 10_000_000
      },
      %{
        name: "cap",
        type: :number,
        label: gettext("At most, a month (USD)"),
        note: gettext("0 means no cap of its own."),
        default: if(id == "anthropic", do: 450, else: 50),
        min: 0,
        max: 1_000_000
      },
      %{
        name: "at_cap",
        type: :select,
        label: gettext("When the cap is reached"),
        note: gettext("The budgets of workflows still apply first."),
        default: "fallback",
        options: [
          {gettext("Use the fallback of the job"), "fallback"},
          {gettext("Stop the step and tell its owner"), "stop"},
          {gettext("Ask the site owner with a card"), "ask"}
        ]
      },
      %{
        name: "timeout",
        type: :number,
        label: gettext("A call may take (seconds)"),
        note: gettext("Then it counts as failed."),
        default: 120,
        min: 1,
        max: 3600
      },
      %{
        name: "retries",
        type: :number,
        label: gettext("Tries after a failure"),
        note: gettext("Waiting longer each time. 0 to 5."),
        default: 2,
        min: 0,
        max: 5
      }
    ]
  end

  @doc """
  Saves the limits `values` of the provider `id` for `site_id` as `actor`: each a whole number in
  its range, or `{:error, sentence}`.
  """
  @spec save_provider_limits(map(), String.t() | nil, String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def save_provider_limits(actor, site_id, id, values) do
    case Sample.provider(id) do
      nil ->
        {:error, :refused}

      _provider ->
        with {:ok, kept} <- checked_values(provider_keys(id), values),
             do: put(actor, site_id, provider_key(id), kept)
    end
  end

  defp checked_values(keys, values) do
    Enum.reduce_while(keys, {:ok, %{}}, fn key, {:ok, acc} ->
      key = Map.new(key)

      case checked_value(key, Map.get(values, key.name)) do
        {:ok, value} -> {:cont, {:ok, Map.put(acc, key.name, value)}}
        {:error, _sentence} = refused -> {:halt, refused}
      end
    end)
  end

  defp checked_value(%{type: type}, value) when type in [:toggle, :checkbox],
    do: {:ok, value in [true, "true", "on"]}

  defp checked_value(%{type: :select, options: options, default: default}, value) do
    case Enum.find(options, fn {_label, key} -> to_string(key) == to_string(value) end) do
      nil -> {:ok, default}
      {_label, key} -> {:ok, key}
    end
  end

  defp checked_value(%{type: :number, label: label, min: low, max: high}, value) do
    case Integer.parse(to_string(value)) do
      {number, ""} when number >= low and number <= high ->
        {:ok, number}

      _other ->
        {:error,
         gettext("%{label}: a whole number between %{low} and %{high}.",
           label: label,
           low: low,
           high: high
         )}
    end
  end

  defp checked_value(_key, value), do: {:ok, value}

  defp provider_key(id), do: "automation.provider." <> id

  ## Plugins

  @doc "Whether the plugin `plugin` (a `MishkaAutomation.Settings.Sample.plugins/0` entry) is on for `site_id`."
  @spec plugin_on?(map(), String.t() | nil) :: boolean()
  def plugin_on?(%{core?: true}, _site_id), do: true

  def plugin_on?(plugin, site_id) do
    case Map.get(map(@plugins_off, site_id), plugin.id) do
      off when is_boolean(off) -> not off
      _unset -> not plugin.off?
    end
  end

  @doc "Switches the plugin `id` on or off for `site_id`, as `actor`; the engine is always on."
  @spec set_plugin(map(), String.t() | nil, String.t(), boolean()) ::
          {:ok, map()} | {:error, term()}
  def set_plugin(actor, site_id, id, on?) do
    case Sample.plugin(id) do
      %{core?: false} ->
        put(actor, site_id, @plugins_off, Map.put(map(@plugins_off, site_id), id, not on?))

      _engine_or_unknown ->
        {:error, :refused}
    end
  end

  @doc "The settings of the plugin `plugin` for `site_id`: each of its keys, the saved value or its default."
  @spec plugin_settings(map(), String.t() | nil) :: map()
  def plugin_settings(plugin, site_id) do
    set = map(plugin_key(plugin.id), site_id)
    Map.new(plugin.settings, fn key -> {key[:name], Map.get(set, key[:name], key[:default])} end)
  end

  defp plugin_key(id), do: "automation.plugin." <> id

  ## The step pipeline

  @doc """
  The hooks around a step for `site_id`, by place (`:before`, `:after`, `:error`): the engine's own
  acts (`MishkaAutomation.Engine.Hooks`), each `lock?` and on, then the installed plugins and the
  ones still to come (`MishkaAutomation.Settings.Sample.hooks/0`), in the order the site saved
  and with the ones it switched off. The engine's first act before a step ("Permission and site")
  is `pin?`: it always runs first.
  """
  @spec pipeline(String.t() | nil) :: %{atom() => [map()]}
  def pipeline(site_id) do
    saved = map(@pipeline, site_id)
    shipped = shipped_pipeline()

    Map.new(@places, fn place ->
      {place, ordered(shipped[place], Map.get(saved, to_string(place)))}
    end)
  end

  @doc "The hooks as they ship, before any site moved or switched one: see `pipeline/1`."
  @spec shipped_pipeline() :: %{atom() => [map()]}
  def shipped_pipeline do
    engine = engine_hooks()
    sample = Sample.hooks()
    installed = installed_hooks()

    Map.new(@places, fn place ->
      {place, Map.get(engine, place, []) ++ Map.get(installed, place, []) ++ sample[place]}
    end)
  end

  defp engine_hooks do
    acts = MishkaAutomation.Engine.Hooks.all() |> Enum.filter(& &1.own?)

    for act <- acts, reduce: %{} do
      acc ->
        place = place(act.event)
        Map.update(acc, place, [engine_hook(act)], &(&1 ++ [engine_hook(act)]))
    end
  end

  defp engine_hook(act) do
    %{
      key: act.key,
      name: engine_name(act.key, act.label),
      by: gettext("the engine"),
      on?: true,
      lock?: true,
      pin?: act.key == "automation.act_as"
    }
  end

  defp engine_name("automation.act_as", _label), do: gettext("Permission and site")
  defp engine_name("automation.sandbox", _label), do: gettext("Sandbox: note it, do not send")
  defp engine_name("automation.save_output", _label), do: gettext("Save the output")
  defp engine_name("automation.retry", _label), do: gettext("Retry with backoff")
  defp engine_name(_key, label), do: label

  defp installed_hooks do
    for hook <- MishkaAutomation.Engine.Hooks.all(), not hook.own?, reduce: %{} do
      acc ->
        entry = %{
          key: hook.key,
          name: hook.label,
          by: gettext("a plugin"),
          on?: true,
          lock?: false,
          pin?: false
        }

        Map.update(acc, place(hook.event), [entry], &(&1 ++ [entry]))
    end
  end

  defp place("automation:step:before_run"), do: :before
  defp place("automation:step:after_run"), do: :after
  defp place(_on_error), do: :error

  defp ordered(hooks, saved) when is_list(saved) do
    hooks = Enum.map(hooks, &Map.merge(%{lock?: false, pin?: false}, &1))
    by_key = Map.new(hooks, &{&1.key, &1})

    kept =
      for %{"key" => key} = entry <- saved, hook = by_key[key], hook != nil do
        %{hook | on?: hook.lock? or entry["on"] != false}
      end

    keys = MapSet.new(kept, & &1.key)
    pinned(kept ++ Enum.reject(hooks, &MapSet.member?(keys, &1.key)))
  end

  defp ordered(hooks, _saved),
    do: hooks |> Enum.map(&Map.merge(%{lock?: false, pin?: false}, &1)) |> pinned()

  defp pinned(hooks) do
    {pin, rest} = Enum.split_with(hooks, & &1.pin?)
    pin ++ rest
  end

  @doc """
  Saves the order and the switches `hooks` (`%{place => [%{key:, on?:}]}`) for `site_id` as
  `actor`. A hook the pipeline does not hold is dropped; an engine's act stays on and the pinned
  one first.
  """
  @spec save_pipeline(map(), String.t() | nil, map()) :: {:ok, map()} | {:error, term()}
  def save_pipeline(actor, site_id, hooks) do
    stored =
      Map.new(@places, fn place ->
        {to_string(place),
         for(hook <- Map.get(hooks, place, []), do: %{"key" => hook.key, "on" => hook.on?})}
      end)

    put(actor, site_id, @pipeline, stored)
  end

  ## Who may use it

  @doc "Every ability a role may hold, in the order of the role table."
  @spec abilities() :: [String.t()]
  def abilities, do: @abilities

  @doc "What the role `role` may do on `site_id`."
  @spec role_abilities(String.t(), String.t() | nil) :: [String.t()]
  def role_abilities("owner", _site_id), do: @abilities

  def role_abilities(role, site_id) do
    case Map.get(map(@roles, site_id), role) do
      [_ | _] = set -> Enum.filter(@abilities, &(&1 in set))
      _unset -> Map.get(@role_abilities, role, ["see"])
    end
  end

  @doc """
  Saves what the role `role` may do on `site_id` as `actor`: it must at least see, a role that
  publishes must also change a draft, and raising a level or changing these settings stay the
  site owner's. Answers `{:ok, abilities}` or `{:error, sentence}`.
  """
  @spec save_role(map(), String.t() | nil, String.t(), [String.t()]) ::
          {:ok, [String.t()]} | {:error, term()}
  def save_role(_actor, _site_id, "owner", _abilities),
    do: {:error, gettext("The site owner may do everything. This role cannot be changed.")}

  def save_role(actor, site_id, role, abilities) when is_map_key(@role_abilities, role) do
    kept = Enum.filter(@abilities -- ~w(raise settings), &(&1 in abilities))

    cond do
      "see" not in kept ->
        {:error, gettext(~s(Without "See workflows and runs" nothing else can work.))}

      "publish" in kept and "edit" not in kept ->
        {:error, gettext("A role that may publish must also be able to change a draft.")}

      true ->
        with {:ok, _value} <-
               put(actor, site_id, @roles, Map.put(map(@roles, site_id), role, kept)),
             do: {:ok, kept}
    end
  end

  def save_role(_actor, _site_id, _role, _abilities), do: {:error, :refused}

  @doc "The CMS roles a site may give one of Automation's permissions to."
  @spec cms_roles() :: [String.t()]
  def cms_roles, do: @cms_roles

  @doc "The CMS roles that hold the permission `id` (`open` or `api`) on `site_id`."
  @spec permission_roles(String.t(), String.t() | nil) :: [String.t()]
  def permission_roles(id, site_id) do
    case Map.get(map(@permissions, site_id), id) do
      [_ | _] = set -> Enum.filter(@cms_roles, &(&1 in set))
      _unset -> Map.get(@permission_roles, id, ["Owners"])
    end
  end

  @doc "Saves the CMS roles that hold the permission `id` on `site_id` as `actor`; Owners always keep it."
  @spec save_permission(map(), String.t() | nil, String.t(), [String.t()]) ::
          {:ok, [String.t()]} | {:error, term()}
  def save_permission(actor, site_id, id, roles) when is_map_key(@permission_roles, id) do
    kept = Enum.filter(@cms_roles, &(&1 in roles))

    case "Owners" in kept do
      false ->
        {:error, gettext("Owners cannot lose this permission.")}

      true ->
        with {:ok, _value} <-
               put(actor, site_id, @permissions, Map.put(map(@permissions, site_id), id, kept)),
             do: {:ok, kept}
    end
  end

  def save_permission(_actor, _site_id, _id, _roles), do: {:error, :refused}

  @doc """
  Saves the plugin `id`'s own settings `values` for `site_id` as `actor`: a switch on or off, a
  choice among its options, a whole number in its range, or `{:error, sentence}` with nothing
  saved.
  """
  @spec save_plugin_settings(map(), String.t() | nil, String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def save_plugin_settings(actor, site_id, id, values) do
    case Sample.plugin(id) do
      %{settings: [_ | _] = keys} ->
        with {:ok, kept} <- checked_values(keys, values),
             do: put(actor, site_id, plugin_key(id), kept)

      _none ->
        {:error, :refused}
    end
  end

  ## Tools

  @doc """
  What each tool may do alone on `site_id`, as set: `%{name => :alone | :ask | :never}`. The
  default of every site (set by a master on All sites) comes first, and a site's own value wins for
  its tool, so a site that set one tool still follows All sites for the others. A tool set
  nowhere keeps its default (`MishkaAutomation.Tools`).
  """
  # TODO: let the AI steps, the bots and the MCP hub obey these once they call tools
  @spec tool_policies(String.t() | nil) :: %{String.t() => atom()}
  def tool_policies(site_id) do
    for {name, policy} <- merged(@tool_policy, site_id), policy in @policies, into: %{} do
      {name, String.to_existing_atom(policy)}
    end
  end

  @doc """
  What `site_id` itself set for the tool `name`, or nil when it follows All sites (or, for All
  sites, the tool's default): the value an Undo puts back.
  """
  @spec own_tool_policy(String.t() | nil, String.t()) :: atom() | nil
  def own_tool_policy(site_id, name) do
    case Map.get(own(@tool_policy, site_id), name) do
      policy when policy in @policies -> String.to_existing_atom(policy)
      _unset -> nil
    end
  end

  @doc "The tools turned off on `site_id`, by name: All sites' switches, then the site's own."
  @spec tools_off(String.t() | nil) :: MapSet.t()
  def tools_off(site_id) do
    for {name, true} <- merged(@tools_off, site_id), into: MapSet.new(), do: name
  end

  @doc """
  Whether `site_id` itself turned the tool `name` off (`true`) or on (`false`), or nil when it
  follows All sites: the value an Undo puts back.
  """
  @spec own_tool_off(String.t() | nil, String.t()) :: boolean() | nil
  def own_tool_off(site_id, name) do
    case Map.get(own(@tools_off, site_id), name) do
      off when is_boolean(off) -> off
      _unset -> nil
    end
  end

  @doc """
  Sets what the tool `tool` (a `MishkaAutomation.Tools` entry) may do alone on `site_id`, as
  `actor`; nil takes the site's own value away, so it follows All sites again. A locked tool
  stays as it is.
  """
  @spec set_tool_policy(map(), String.t() | nil, map(), atom() | nil) ::
          {:ok, map()} | {:error, term()}
  def set_tool_policy(_actor, _site_id, %{locked?: true}, _policy), do: {:error, :locked}

  def set_tool_policy(actor, site_id, %{name: name, missing?: false}, policy)
      when policy in [:alone, :ask, :never, nil],
      do: put_own(actor, site_id, @tool_policy, name, policy && Atom.to_string(policy))

  def set_tool_policy(_actor, _site_id, _tool, _policy), do: {:error, :refused}

  @doc """
  Turns the tool `tool` off (`false`) or on (`true`) for `site_id`, as `actor`; nil takes the
  site's own switch away, so it follows All sites again.
  """
  @spec set_tool(map(), String.t() | nil, map(), boolean() | nil) ::
          {:ok, map()} | {:error, term()}
  def set_tool(actor, site_id, %{name: name, missing?: false}, on?) when is_boolean(on?),
    do: put_own(actor, site_id, @tools_off, name, not on?)

  def set_tool(actor, site_id, %{name: name, missing?: false}, nil),
    do: put_own(actor, site_id, @tools_off, name, nil)

  def set_tool(_actor, _site_id, _tool, _on?), do: {:error, :refused}

  defp put_own(actor, site_id, key, name, nil),
    do: put(actor, site_id, key, Map.delete(own(key, site_id), name))

  defp put_own(actor, site_id, key, name, value),
    do: put(actor, site_id, key, Map.put(own(key, site_id), name, value))

  # All sites' map with the site's own on top, key by key.
  defp merged(key, nil), do: own(key, nil)
  defp merged(key, site_id), do: Map.merge(own(key, nil), own(key, site_id))

  defp own(key, site_id) do
    case Settings.get_own(key, nil, site_id) do
      %{} = value -> value
      _unset -> %{}
    end
  end

  @doc """
  The topics a page of `site_id` follows to hear what is saved here: the site's own, and All
  sites', whose values every site reads under its own. `put/4` broadcasts
  `{:automation_settings, site_id, key}` on the topic of the site it saved for.
  """
  @spec topics(String.t() | nil) :: [String.t()]
  def topics(nil), do: [topic(nil)]
  def topics(site_id), do: [topic(site_id), topic(nil)]

  defp topic(nil), do: "automation:settings:all"
  defp topic(site_id), do: "automation:settings:" <> site_id

  ## Reading and writing

  defp map(key, site_id) do
    case Settings.get(key, nil, site_id) do
      %{} = value -> value
      _unset -> %{}
    end
  end

  defp list(key, site_id) do
    case Settings.get(key, nil, site_id) do
      [_ | _] = value -> value
      _unset -> []
    end
  end

  defp put(actor, site_id, key, value) do
    outcome = Settings.put_as(actor, key, value, site_id: site_id, category: "automation")

    if match?({:ok, _value}, outcome),
      do:
        Phoenix.PubSub.broadcast(
          MishkaCmsCore.PubSub,
          topic(site_id),
          {:automation_settings, site_id, key}
        )

    :telemetry.execute(@saved, %{count: 1}, %{
      key: key,
      site_id: site_id,
      actor_id: actor && Map.get(actor, :id),
      outcome: if(match?({:ok, _value}, outcome), do: :saved, else: :refused)
    })

    outcome
  end
end
