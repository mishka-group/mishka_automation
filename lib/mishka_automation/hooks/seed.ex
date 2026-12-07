# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.Seed do
  @moduledoc """
  Automation's part of the installer's checklist: a plugin on `installer:seed`
  (`MishkaCmsCore.Install.Seeds`).

  | part | | installers |
  | --- | --- | --- |
  | `roles` | ticked at the start | dev |
  | `samples` | ticked at the start | dev |

  `roles` runs `MishkaAutomation.Dev.Seeds.roles/1` on each site: an `automation_viewer` account
  that reads Automation and changes nothing. `samples` runs `MishkaAutomation.Dev.Samples.seed/3`
  on each site as the first master of the seed's `users`: a workflow for every state the pages
  draw, with its runs. Under its own key (`"mishka_automation"`) it appends one report to
  `reports`; any other key goes back untouched.

  SAMPLE DATA NEVER REACHES A PRODUCTION BUILD: a call there is answered with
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
        },
        %{
          id: "samples",
          label: gettext_noop("Automation sample workflows"),
          summary:
            gettext_noop(
              "A workflow in every state the pages draw: failing, waiting, running, paused, a draft, a loop, a for-each and more, with their runs"
            ),
          envs: [:dev],
          default: true
        }
      ]
    }

  alias MishkaAutomation.Dev.Samples
  alias MishkaAutomation.Dev.Seeds, as: DevSeeds
  alias MishkaCmsCore.Install.Seeds

  @key "mishka_automation"

  @impl true
  def call(%{key: @key, part: part, reports: reports} = payload) do
    new_payload = %{payload | reports: reports ++ [run(part, payload)]}
    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  defp run(part, payload) do
    if Seeds.production_build?(), do: %{error: :dev_in_production}, else: dev(part, payload)
  end

  defp dev("roles", %{site_id: site_id}) when is_binary(site_id), do: DevSeeds.roles(site_id)

  defp dev("samples", %{site_id: site_id} = payload) when is_binary(site_id) do
    case Enum.find(Map.get(payload, :users, []), &is_nil(&1.site_id)) do
      nil -> %{error: :no_master}
      master -> Samples.seed(site_id, master)
    end
  end

  defp dev(part, _payload), do: %{error: {:unknown_part, part}}
end
