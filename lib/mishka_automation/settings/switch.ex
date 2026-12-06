# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Switch do
  @moduledoc """
  The one switch of a site's Automation (#31, "Automation is on"). While it is off nothing starts
  on that site: no trigger, no "Run now", nothing another extension starts through
  `MishkaAutomation.start_run/2`, because every create of `MishkaAutomation.Run` is refused
  (`MishkaAutomation.Resources.Validations.SiteOn`). A run that was going goes on and finishes.
  Nothing is deleted, and the other sites are not touched.

  It is kept in the core's settings (`MishkaCmsCore.Settings`), per site:

    * `automation.on`, `false` while it is off; unset or `true` is on;
    * `automation.on.why`, who switched it off, when and why:
      `%{"reason" => text, "by" => email, "by_id" => id, "at" => iso8601}`.

  A write goes through `MishkaCmsCore.Settings.put_as/4` with the person as the actor, so the
  setting's own policies decide: writing an `automation.` key takes the settings area of
  Automation (`MishkaAutomation.Plugins.AutomationSettings`), and a site admin writes only their own
  site. Reading is two lookups in the settings cache, no query.

  ## Telemetry

    * `[:mishka_cms, :automation_switch, :changed]` when a site's switch was turned, with the
      metadata `:site_id`, `:on` (the new state) and `:actor_id`.
  """

  alias MishkaCmsCore.Settings

  @on "automation.on"
  @why "automation.on.why"
  @changed [:mishka_cms, :automation_switch, :changed]

  @typedoc "Who switched a site's Automation off, when and why."
  @type why :: %{optional(String.t()) => String.t()}

  @doc "The settings keys of the switch and of its reason."
  @spec keys() :: %{on: String.t(), why: String.t()}
  def keys, do: %{on: @on, why: @why}

  @doc "The telemetry event of a turned switch, see the moduledoc."
  @spec changed_event() :: [atom()]
  def changed_event, do: @changed

  @doc "Whether Automation is on for `site_id`; on unless it was switched off."
  @spec on?(String.t() | nil) :: boolean()
  def on?(site_id), do: Settings.get_own(@on, true, site_id) != false

  @doc "Who switched `site_id`'s Automation off, when and why, or nil while it is on."
  @spec why(String.t() | nil) :: why() | nil
  def why(site_id) do
    case on?(site_id) do
      true -> nil
      false -> kept_why(Settings.get_own(@why, nil, site_id))
    end
  end

  defp kept_why(%{} = why), do: why
  defp kept_why(_none), do: %{}

  @doc """
  Switches Automation off for `site_id` as `actor`, with `reason` (needed: a few words the others
  read). Answers `{:ok, why}`, or `{:error, :reason}` for no words and the settings' own error
  when the actor may not write the site's settings.
  """
  @spec off(map(), String.t(), String.t() | nil) :: {:ok, why()} | {:error, term()}
  def off(actor, site_id, reason) do
    case String.trim(reason || "") do
      "" ->
        {:error, :reason}

      words ->
        why = %{
          "reason" => words,
          "by" => to_string(Map.get(actor, :email) || ""),
          "by_id" => Map.get(actor, :id),
          "at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
        }

        with {:ok, _why} <- Settings.put_as(actor, @why, why, site_id: site_id),
             {:ok, false} <- Settings.put_as(actor, @on, false, site_id: site_id) do
          announce(site_id, false, actor)
          {:ok, why}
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
