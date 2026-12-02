# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins.Seed do
  @moduledoc """
  Automation's part of the installer's checklist: a plugin on `installer:seed`
  (`MishkaCmsCore.Install.Seeds`).

  | part | | installers |
  | --- | --- | --- |
  | `roles` | ticked at the start | dev |

  `roles` runs `MishkaAutomation.Dev.Seeds.roles/1` on each site: an `automation_viewer` account
  that reads Automation and changes nothing. Under its own key (`"mishka_automation"`) it appends
  one report to `reports`; any other key goes back untouched.

  SAMPLE DATA NEVER REACHES A PRODUCTION BUILD: a `roles` call there is answered with
  `%{error: :dev_in_production}` and writes nothing (`MishkaCmsCore.Install.Seeds.production_build?/0`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  use MishkaInstaller.Event.Hook,
    event: "installer:seed",
    initial: %{
      priority: 60,
      extra: [
        %{
          id: "roles",
          label: gettext_noop("Automation role accounts"),
          summary: gettext_noop("A reader of each site's workflows, to see a permission working"),
          envs: [:dev],
          default: true
        }
      ]
    }

  alias MishkaAutomation.Dev.Seeds, as: DevSeeds
  alias MishkaCmsCore.Install.Seeds

  @key "mishka_automation"

  @impl true
  def call(%{key: @key, part: part, reports: reports} = payload) do
    new_payload = %{payload | reports: reports ++ [run(part, payload)]}
    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  defp run("roles", %{site_id: site_id}) when is_binary(site_id) do
    if Seeds.production_build?(), do: %{error: :dev_in_production}, else: DevSeeds.roles(site_id)
  end

  defp run(part, _payload), do: %{error: {:unknown_part, part}}
end
