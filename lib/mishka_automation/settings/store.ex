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

  ## Telemetry

    * `[:mishka_cms, :automation_setting, :saved]` (`saved_event/0`) when one was saved, with the
      measurement `:count` (1) and the metadata `:key`, `:site_id`, `:actor_id` and `:outcome`
      (`:saved` or `:refused`).
  """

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
