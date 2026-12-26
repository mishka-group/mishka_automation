# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Store do
  @moduledoc """
  How the Settings page keeps what a person sets for one site, or for every site by a master on
  All sites: one value in the core's settings (`MishkaCmsCore.Settings`) under a key the
  Automation settings area gates (`MishkaAutomation.Hooks.AutomationSettings`), read from the
  core's memory (no query). `MishkaAutomation.Settings.Roles`, `MishkaAutomation.Settings.Pipeline`,
  `MishkaAutomation.Settings.Installed` and `MishkaAutomation.Settings.StandIns` write through it.

  Each write goes through `MishkaCmsCore.Settings.put_as/4` with the person as the actor, so a
  person without the settings area is refused; a value saved here is announced as any other
  (`setting:<site_id>:updated`), so an open Settings page follows it, and again as
  `{:automation_settings, site_id, key}` on the site's own topic (`topics/1`).

  A write that must land in the same transaction as another (a tool's change and its line of the
  activity log, `MishkaAutomation.ToolChange`) uses `write/4` inside it and `written/4` after the
  commit: the core's memory reads the saved row from its own process, which a transaction not yet
  committed would hold back, so it is told only once the row is there to read.

  ## Telemetry

    * `[:mishka_cms, :automation_setting, :saved]` (`saved_event/0`) when one was saved, with the
      measurement `:count` (1) and the metadata `:key`, `:site_id`, `:actor_id` and `:outcome`
      (`:saved` or `:refused`).
  """

  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Settings.StandIns
  alias MishkaCmsCore.Settings

  @saved [:mishka_cms, :automation_setting, :saved]

  @doc "The telemetry event of a save, see the moduledoc."
  @spec saved_event() :: [atom()]
  def saved_event, do: @saved

  @doc "The map kept under `key` for `site_id`: the site's own, else All sites', else `%{}`."
  @spec map(String.t(), String.t() | nil) :: map()
  def map(key, site_id) do
    case Settings.get(key, nil, site_id) do
      %{} = value -> value
      _unset -> %{}
    end
  end

  @doc "The list kept under `key` for `site_id`: the site's own, else All sites', else `[]`."
  @spec list(String.t(), String.t() | nil) :: list()
  def list(key, site_id) do
    case Settings.get(key, nil, site_id) do
      [_ | _] = value -> value
      _unset -> []
    end
  end

  @doc "The map `site_id` itself keeps under `key` (All sites' for nil), else `%{}`."
  @spec own(String.t(), String.t() | nil) :: map()
  def own(key, site_id) do
    case Settings.get_own(key, nil, site_id) do
      %{} = value -> value
      _unset -> %{}
    end
  end

  @doc "Keeps `value` under `key` for `site_id` (nil: every site's) as `actor`, see the moduledoc."
  @spec put(map(), String.t() | nil, String.t(), term()) :: {:ok, term()} | {:error, term()}
  def put(actor, site_id, key, value) do
    outcome = Settings.put_as(actor, key, value, site_id: site_id, category: "automation")
    told(actor, site_id, key, outcome)
    outcome
  end

  @doc """
  Keeps `value` under `key` for every site as the system, for a value Automation itself finds
  (`MishkaAutomation.Spend.Prices`), announced as `put/4` does; with `site_id`, for that site, which
  may change it.
  """
  @spec keep(String.t(), term(), String.t() | nil) :: {:ok, term()} | {:error, term()}
  def keep(key, value, site_id \\ nil) do
    outcome =
      Settings.put(key, value,
        category: "automation",
        editable?: is_binary(site_id),
        site_id: site_id
      )

    told(nil, site_id, key, outcome)
    outcome
  end

  @doc """
  Writes `value` under `key` for `site_id` as `actor`, as `put/4` does, but leaves the core's
  memory and the announcements to `written/4`: for a write inside a transaction, which calls
  `written/4` after its commit.
  """
  @spec write(map(), String.t() | nil, String.t(), term()) :: {:ok, term()} | {:error, term()}
  def write(%{site_id: nil} = actor, site_id, key, value),
    do: create(:master_set, Map.put(params(key, value), :site_id, site_id), actor, nil, value)

  def write(%{site_id: actor_site} = actor, site_id, key, value),
    do: create(:set, params(key, value), actor, site_id || actor_site, value)

  def write(_actor, _site_id, _key, _value), do: {:error, :no_actor}

  defp params(key, value),
    do: %{key: key, value: %{"value" => value}, category: "automation", source: :core}

  defp create(action, params, actor, tenant, value) do
    MishkaCmsCore.Runtime.Setting
    |> Ash.Changeset.for_create(action, params, actor: actor, tenant: tenant)
    |> Ash.create()
    |> case do
      {:ok, _setting} -> {:ok, value}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  After the commit of a `write/4` that ended in `outcome`: refreshes the core's memory of `key`
  for `site_id` and announces it, as `put/4` does.
  """
  @spec written(map() | nil, String.t() | nil, String.t(), {:ok, term()} | {:error, term()}) ::
          :ok
  def written(actor, site_id, key, {:ok, _value} = outcome) do
    MishkaCmsCore.Runtime.States.SettingsState.refresh_key(site_id, key)
    told(actor, site_id, key, outcome)
  end

  def written(actor, site_id, key, outcome), do: told(actor, site_id, key, outcome)

  defp told(actor, site_id, key, outcome) do
    if match?({:ok, _value}, outcome) do
      Phoenix.PubSub.broadcast(
        MishkaCmsCore.PubSub,
        topic(site_id),
        {:automation_settings, site_id, key}
      )

      if key in StandIns.tool_keys(), do: Needs.changed()
    end

    :telemetry.execute(@saved, %{count: 1}, %{
      key: key,
      site_id: site_id,
      actor_id: actor && Map.get(actor, :id),
      outcome: if(match?({:ok, _value}, outcome), do: :saved, else: :refused)
    })

    :ok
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
end
