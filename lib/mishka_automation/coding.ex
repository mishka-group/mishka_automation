# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding do
  @moduledoc """
  Coding agents (#24, #40, ADR 0059): Claude Code, Codex and OpenCode take work from a site, on a
  machine that is not the CMS. The machine is only a place to work: the rules, the checks and the
  yes of a person stay on the site, and the CMS runs no command of a repository.

  What a person reads about it is in `docs/coding.md`.

  | Part | Plugin kind | Contract |
  |---|---|---|
  | an agent | `:coding_agents` | `MishkaAutomation.Coding.Agent` |
  | the box a runner puts it in | `:coding_boxes` | `MishkaAutomation.Coding.Box` |
  | a check of what an agent hands in | `:coding_checks` | `MishkaAutomation.Coding.Check` |
  | where the code and its issues are | `:coding_hosts` | `MishkaAutomation.Coding.Host` |

  Two shapes pass between a site and a machine: `MishkaAutomation.Coding.Envelope`, the signed work
  the site hands out, and `MishkaAutomation.Coding.Report`, what the machine tells back.

  The whole part is one plugin of Automation, `plugin/0`, that a site may switch off
  (`MishkaAutomation.Settings.Installed`). Its four settings are `settings/1`.
  """

  alias MishkaAutomation.Settings.{Installed, PluginSettings}

  @plugin "mishka_automation_coding"

  @doc ~s(The id of the plugin a site switches: `"mishka_automation_coding"`.)
  @spec plugin() :: String.t()
  def plugin, do: @plugin

  @doc "Whether `site_id` has its coding agents on. From memory, no query."
  @spec on?(String.t() | nil) :: boolean()
  def on?(site_id), do: not MapSet.member?(Installed.off(site_id), @plugin)

  @doc """
  What `site_id` chose for its coding agents (`MishkaAutomation.Coding.Settings`): the `box` of a
  new run, the fix `rounds` after a failed check, the hours a step `wait`s for a machine, and the US `dollars` a
  task that names no limit may cost when a runner starts its agent.
  """
  @spec settings(String.t() | nil) :: %{
          box: String.t(),
          rounds: non_neg_integer(),
          wait: non_neg_integer(),
          dollars: pos_integer()
        }
  def settings(site_id) do
    %{"box" => box, "rounds" => rounds, "wait" => wait, "dollars" => dollars} =
      PluginSettings.read(@plugin, site_id)

    %{box: box, rounds: rounds, wait: wait, dollars: dollars}
  end

  @doc """
  The machine or task `id` as `reader` may read it: any site's for a master, else one of their own
  site. `load` is loaded with it.
  """
  @spec one(module(), String.t(), map(), list()) :: {:ok, struct()} | {:error, term()}
  def one(resource, id, %{site_id: nil} = reader, load),
    do: Ash.get(resource, id, action: :master_get, actor: reader, load: load)

  def one(resource, id, %{site_id: site_id} = reader, load),
    do: Ash.get(resource, id, actor: reader, tenant: site_id, load: load)

  @doc "Runs the update `action` on `record`, a machine or a task, as `actor`, on the record's own site."
  @spec change(struct(), atom(), map(), map()) :: {:ok, struct()} | {:error, term()}
  def change(record, action, params, actor) do
    record
    |> Ash.Changeset.for_update(action, params, actor: actor, tenant: record.site_id)
    |> Ash.update()
  end
end
