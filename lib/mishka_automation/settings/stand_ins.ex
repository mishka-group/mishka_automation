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
  | `automation.plugin.<id>` | one plugin's own settings | that plugin; the Autonomy levels plugin's (`mishka_automation_trust`) by `MishkaAutomation.Workflow.Trust.rule/1` already |
  | `automation.provider.<id>` | one model provider's limits | the AI plugin |
  | `automation.tools.policy` | what each tool may do alone (`alone`, `ask`, `never`) | the AI steps, bots and the MCP hub |
  | `automation.tools.off` | the tools turned off (`true`) | the AI steps, bots and the MCP hub |

  Each is kept through `MishkaAutomation.Settings.Store`, as the person, so a person without the
  settings area is refused, and announced on the site's own topic (`topics/1`), which the Library
  and a tool's page follow.

  The two tool keys are read key by key: a site's own value for a tool wins, and All sites' value
  holds for every tool the site did not set (`tool_policies/1`, `tools_off/1`).

  A save emits `MishkaAutomation.Settings.Store.saved_event/0`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.{Sample, Store}

  @jobs "automation.models.jobs"
  @models_off "automation.models.off"
  @model_off "automation.models.one_off"
  @tool_policy "automation.tools.policy"
  @tools_off "automation.tools.off"
  @policies ~w(alone ask never)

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
        offers? = Enum.any?(models, &(&1.id == model_id))
        set_model_off(offers?, actor, site_id, model_id, on?)

      _none ->
        {:error, :refused}
    end
  end

  defp set_model_off(false, _actor, _site_id, _model_id, _on?), do: {:error, :refused}

  defp set_model_off(true, actor, site_id, model_id, on?) do
    off = models_off(site_id) -- [model_id]
    put(actor, site_id, @model_off, if(on?, do: off, else: [model_id | off]))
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

  @doc "The settings of the plugin `plugin` for `site_id`: each of its keys, the saved value or its default."
  @spec plugin_settings(map(), String.t() | nil) :: map()
  def plugin_settings(plugin, site_id) do
    set = map(plugin_key(plugin.id), site_id)
    Map.new(plugin.settings, fn key -> {key[:name], Map.get(set, key[:name], key[:default])} end)
  end

  @doc """
  What `site_id` (nil: All sites) saved for the plugin `id`, the site's own else All sites', with
  no defaults: `%{}` when nothing was saved. The Autonomy levels plugin's are read this way by
  `MishkaAutomation.Workflow.Trust.rule/1`.
  """
  @spec plugin_saved(String.t(), String.t() | nil) :: map()
  def plugin_saved(id, site_id), do: map(plugin_key(id), site_id)

  @doc "The settings key the plugin `id`'s own settings are kept under."
  @spec plugin_key(String.t()) :: String.t()
  def plugin_key(id), do: "automation.plugin." <> id

  @doc """
  Saves the plugin `id`'s own settings `values` for `site_id` as `actor`: a switch on or off, a
  choice among its options, a whole number in its range, or `{:error, sentence}` with nothing
  saved.
  """
  @spec save_plugin_settings(map(), String.t() | nil, String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def save_plugin_settings(actor, site_id, id, values) do
    case MishkaAutomation.Settings.PluginSettings.fields(id) do
      [_ | _] = keys ->
        with {:ok, kept} <- checked_values(keys, values),
             do: put(actor, site_id, plugin_key(id), kept)

      [] ->
        {:error, :refused}
    end
  end

  ## Tools

  @doc """
  What each tool may do alone on `site_id`, as set: `%{name => :alone | :ask | :never}`. The
  default of every site (set by a master on All sites) comes first, and a site's own value wins for
  its tool, so a site that set one tool still follows All sites for the others. A tool set
  nowhere keeps its default (`MishkaAutomation.Tools`). A "Use a CMS tool" step reads it each
  time it runs (`MishkaAutomation.StepType.ToolCall.policy/2`), as any later caller of a tool
  should.
  """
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
  def set_tool_policy(actor, site_id, tool, policy),
    do: put_tool(actor, site_id, tool_setting(site_id, tool, {:policy, policy}))

  @doc """
  Turns the tool `tool` off (`false`) or on (`true`) for `site_id`, as `actor`; nil takes the
  site's own switch away, so it follows All sites again.
  """
  @spec set_tool(map(), String.t() | nil, map(), boolean() | nil) ::
          {:ok, map()} | {:error, term()}
  def set_tool(actor, site_id, tool, on?),
    do: put_tool(actor, site_id, tool_setting(site_id, tool, {:switch, on?}))

  defp put_tool(actor, site_id, {:ok, key, own}), do: put(actor, site_id, key, own)
  defp put_tool(_actor, _site_id, {:error, _why} = error), do: error

  @doc """
  The setting a change of the tool `tool` on `site_id` writes, without writing it:
  `{:ok, key, own}`, the key and the site's own map after the change, for
  `MishkaAutomation.Settings.Store.write/4`. `change` is `{:policy, policy}` (as
  `set_tool_policy/4`) or `{:switch, on?}` (as `set_tool/4`). A locked tool's policy answers
  `{:error, :locked}`; a tool not installed, or a value it cannot take, `{:error, :refused}`.
  """
  @spec tool_setting(
          String.t() | nil,
          map(),
          {:policy, atom() | nil} | {:switch, boolean() | nil}
        ) ::
          {:ok, String.t(), map()} | {:error, :locked | :refused}
  def tool_setting(_site_id, %{locked?: true}, {:policy, _policy}), do: {:error, :locked}

  def tool_setting(site_id, %{name: name, missing?: false}, {:policy, policy})
      when policy in [:alone, :ask, :never, nil],
      do:
        {:ok, @tool_policy,
         own_after(@tool_policy, site_id, name, policy && Atom.to_string(policy))}

  def tool_setting(site_id, %{name: name, missing?: false}, {:switch, on?})
      when is_boolean(on?),
      do: {:ok, @tools_off, own_after(@tools_off, site_id, name, not on?)}

  def tool_setting(site_id, %{name: name, missing?: false}, {:switch, nil}),
    do: {:ok, @tools_off, own_after(@tools_off, site_id, name, nil)}

  def tool_setting(_site_id, _tool, _change), do: {:error, :refused}

  defp own_after(key, site_id, name, nil), do: Map.delete(own(key, site_id), name)
  defp own_after(key, site_id, name, value), do: Map.put(own(key, site_id), name, value)

  # All sites' map with the site's own on top, key by key.
  defp merged(key, nil), do: own(key, nil)
  defp merged(key, site_id), do: Map.merge(own(key, nil), own(key, site_id))

  @doc "The topics a page of `site_id` follows to hear what is saved here (`MishkaAutomation.Settings.Store.topics/1`)."
  @spec topics(String.t() | nil) :: [String.t()]
  defdelegate topics(site_id), to: Store

  defp map(key, site_id), do: Store.map(key, site_id)
  defp list(key, site_id), do: Store.list(key, site_id)
  defp own(key, site_id), do: Store.own(key, site_id)
  defp put(actor, site_id, key, value), do: Store.put(actor, site_id, key, value)
end
