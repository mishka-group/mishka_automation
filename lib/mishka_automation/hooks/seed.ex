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
  | `bots` | ticked at the start | dev |
  | `knowledge` | ticked at the start | dev, prod |

  `roles` runs `MishkaAutomation.Dev.Seeds.roles/1` on each site: an `automation_viewer` account
  that reads Automation and changes nothing. `samples` runs `MishkaAutomation.Dev.Samples.seed/3`
  on each site as the first master of the seed's `users`: a workflow for every state the pages
  draw, with its runs. Under its own key (`"mishka_automation"`) it appends one report to
  `reports`; any other key goes back untouched.

  `bots` runs `MishkaAutomation.Dev.BotSamples.seed/3` the same way: a team, two bots beside its lead, their
  mailboxes and, on a running server, a practice chat with people in it. No model is asked.

  `knowledge` gives each site the memories every site has
  (`MishkaAutomation.Knowledge.ensure_memories/1`): its Site memory and one for each project. A
  site set up, or a project made, before Knowledge has none; it writes no sample, so it runs in a
  production build too, and a second run makes nothing. Its report is `%{memories: made}`.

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
        },
        %{
          id: "bots",
          label: gettext_noop("Automation sample bots"),
          summary:
            gettext_noop(
              "A team of bots with its mailbox and one card that waits, and a practice chat with people in it"
            ),
          envs: [:dev],
          default: true
        },
        %{
          id: "knowledge",
          label: gettext_noop("Knowledge memories"),
          summary:
            gettext_noop(
              "The Site memory and one memory for each project, on a site set up before Knowledge"
            ),
          envs: [:dev, :prod],
          default: true
        }
      ]
    }

  alias MishkaAutomation.Dev.{BotSamples, Samples}
  alias MishkaAutomation.Dev.Seeds, as: DevSeeds
  alias MishkaCmsCore.Install.Seeds

  @key "mishka_automation"

  @impl true
  def call(%{key: @key, part: part, reports: reports} = payload) do
    new_payload = %{payload | reports: reports ++ [run(part, payload)]}
    {:reply, new_payload}
  end

  def call(payload), do: {:reply, payload}

  defp run("knowledge", %{site_id: site_id}) when is_binary(site_id) do
    case MishkaAutomation.Knowledge.ensure_memories(site_id) do
      {:ok, made} -> %{memories: made}
      {:error, _error} -> %{error: :memories_not_made}
    end
  end

  defp run(part, payload) do
    if Seeds.production_build?(), do: %{error: :dev_in_production}, else: dev(part, payload)
  end

  defp dev("roles", %{site_id: site_id}) when is_binary(site_id), do: DevSeeds.roles(site_id)

  defp dev("samples", %{site_id: site_id} = payload) when is_binary(site_id),
    do: as_master(payload, &Samples.seed(site_id, &1))

  defp dev("bots", %{site_id: site_id} = payload) when is_binary(site_id),
    do: as_master(payload, &BotSamples.seed(site_id, &1))

  defp dev(part, _payload), do: %{error: {:unknown_part, part}}

  defp as_master(payload, seed) do
    case Enum.find(Map.get(payload, :users, []), &is_nil(&1.site_id)) do
      nil -> %{error: :no_master}
      master -> seed.(master)
    end
  end
end
