# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Switch do
  @moduledoc """
  The one switch of a site's Automation (#31, "Automation is on"). While it is off nothing starts
  on that site: no trigger, no "Run now", nothing another extension starts through
  `MishkaAutomation.start_run/2`, because every create of `MishkaAutomation.Run` is refused
  (`MishkaAutomation.Resources.Validations.SiteOn`). A run that has begun goes on to its end, also one
  that waits for a person or a time; one that waits its turn is held until Automation is on again
  (`MishkaAutomation.Resources.Actions.ReleaseHeld`, within five minutes). Nothing is deleted, and the other sites are not touched.

  It is kept in the core's settings (`MishkaCmsCore.Settings`), per site:

    * `automation.on`, `false` while it is off; unset or `true` is on;
    * `automation.on.why`, who switched it off, when and why (`t:MishkaAutomation.Settings.Why.t/0`).

  A write goes through `MishkaCmsCore.Settings.put_as/4` with the person as the actor, so the
  setting's own policies decide: writing an `automation.` key takes the settings area of
  Automation (`MishkaAutomation.Hooks.AutomationSettings`), and a site admin writes only their own
  site. Reading is two lookups in the settings cache, no query.

  ## Telemetry

    * `[:mishka_cms, :automation_switch, :changed]` when a site's switch was turned, with the
      metadata `:site_id`, `:on` (the new state) and `:actor_id`.
  """

  alias MishkaAutomation.People
  alias MishkaAutomation.Settings.Why
  alias MishkaCmsCore.Settings

  @on "automation.on"
  @why "automation.on.why"
  @changed [:mishka_cms, :automation_switch, :changed]

  @doc "The settings keys of the switch and of its reason."
  @spec keys() :: %{on: String.t(), why: String.t()}
  def keys, do: %{on: @on, why: @why}

  @doc "The telemetry event of a turned switch, see the moduledoc."
  @spec changed_event() :: [atom()]
  def changed_event, do: @changed

  @doc "Whether Automation is on for `site_id`; on unless it was switched off."
  @spec on?(String.t() | nil) :: boolean()
  def on?(site_id), do: Settings.get_own(@on, true, site_id) != false

  @doc """
  Who switched `site_id`'s Automation off, when and why, or nil while it is on; `by` is their name
  as `reader` may read it (`MishkaAutomation.People.by_id/2`). One query, only while it is off.
  """
  @spec why(String.t() | nil, map() | nil) :: Why.t() | nil
  def why(site_id, reader) do
    case on?(site_id) do
      true -> nil
      false -> @why |> Settings.get_own(nil, site_id) |> Why.named(reader)
    end
  end

  @doc """
  Switches Automation off for `site_id` as `actor`, with `reason` (needed: a few words the others
  read). Answers `{:ok, why}`, or `{:error, :reason}` for no words and the settings' own error
  when the actor may not write the site's settings.
  """
  @spec off(map(), String.t(), String.t() | nil) :: {:ok, Why.t()} | {:error, term()}
  def off(actor, site_id, reason) do
    case Why.of(actor, reason) do
      %{"reason" => nil} ->
        {:error, :reason}

      why ->
        with {:ok, _why} <- Settings.put_as(actor, @why, why, site_id: site_id),
             {:ok, false} <- Settings.put_as(actor, @on, false, site_id: site_id) do
          announce(site_id, false, actor)
          {:ok, %{why | "by" => People.display(actor)}}
        end
    end
  end

  @doc "Switches Automation on again for `site_id` as `actor`."
  @spec on(map(), String.t()) :: :ok | {:error, term()}
  def on(actor, site_id) do
    with {:ok, true} <- Settings.put_as(actor, @on, true, site_id: site_id) do
      announce(site_id, true, actor)
      :ok
    end
  end

  defp announce(site_id, on?, actor),
    do:
      :telemetry.execute(@changed, %{}, %{
        site_id: site_id,
        on: on?,
        actor_id: Map.get(actor, :id)
      })
end
