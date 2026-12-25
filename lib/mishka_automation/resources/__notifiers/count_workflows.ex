# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Notifiers.CountWorkflows do
  @moduledoc """
  Keeps the number beside "Workflows" in the admin menu (#75: all the workflows of the site): after
  a workflow is made (by hand or from a template), kept from a template try, archived, brought
  back or deleted, its site's workflows that are not archived and not a template try are counted
  once, after the commit, and put in the core's `MishkaCmsCore.Sidebar.Counts`
  (`automation.workflows`), as `MishkaAutomation.Resources.Notifiers.CountCards` does for
  decisions. The number is the Overview's "Workflows" tile; a master on All sites reads the sum of
  every site's.

  It is an Ash notifier, so it runs after the outermost transaction commits (a workflow made from a
  template inside its own action is counted once that commits), and never for a change that was
  rolled back. Saving, publishing, pausing or moving a workflow never changes how many there are,
  so those count nothing.

  The numbers live in this node's memory. Once Oban starts, the `:count_workflows` scheduled
  action of `MishkaAutomation.Workflow` (cron `@reboot`) fills them for every site with workflows
  in one query (`count_all/0`).

  ## Telemetry

  `[:mishka_cms, :automation_workflow, :counted]` after the count, with `:site_id`; measurement
  `:workflows`.
  """

  use Ash.Notifier

  require Ash.Query

  alias Ash.Notifier.Notification
  alias MishkaCmsCore.Sidebar.Counts

  @key "automation.workflows"
  @counted [:create, :master_create, :archive, :master_archive, :unarchive, :master_unarchive] ++
             [:destroy, :master_destroy, :create_from_template, :master_create_from_template] ++
             [:keep_template, :master_keep_template]

  @impl true
  def notify(%Notification{action: %{name: name}, data: %{site_id: site_id}})
      when name in @counted and is_binary(site_id) do
    count(site_id)
    :ok
  end

  def notify(_notification), do: :ok

  @doc "The key of the count in `MishkaCmsCore.Sidebar.Counts`."
  @spec key() :: String.t()
  def key, do: @key

  @doc """
  The numbers kept for the sites `site_ids` and their sum over every site, as the menu shows them:
  `%{all: 1412, sites: %{site_id => 1040}}`. A site with no entry has none of its own, so 0; nil
  while this node has counted nothing yet. Read from memory, no query.
  """
  @spec shown([String.t()]) ::
          %{all: non_neg_integer(), sites: %{String.t() => non_neg_integer()}} | nil
  def shown(site_ids) do
    case Counts.for_viewer(nil) do
      %{@key => {all, _tone}} -> %{all: all, sites: Map.new(site_ids, &{&1, of_site(&1)})}
      _not_counted -> nil
    end
  end

  defp of_site(site_id) do
    case Counts.for_viewer(site_id) do
      %{@key => {number, _tone}} -> number
      _none -> 0
    end
  end

  @doc """
  Counts the workflows that are not archived of every site in one read and puts each site's number
  beside the menu entry, as `count/1` does for one; a site with none gets no entry, which reads as
  none. Returns the numbers by site.
  """
  @spec count_all() :: %{String.t() => pos_integer()}
  def count_all do
    numbers =
      MishkaAutomation.Workflow
      |> Ash.Query.for_read(:engine_read, %{}, authorize?: false)
      |> Ash.Query.filter(state != :archived and listed)
      |> Ash.Query.select([:site_id])
      |> Ash.read!(authorize?: false)
      |> Enum.frequencies_by(& &1.site_id)

    Enum.each(numbers, fn {site_id, workflows} -> put(site_id, workflows) end)
    numbers
  end

  @doc "Counts the workflows of `site_id` that are not archived and puts the number beside the menu entry."
  @spec count(String.t()) :: non_neg_integer()
  def count(site_id) do
    workflows =
      MishkaAutomation.Workflow
      |> Ash.Query.for_read(:engine_read, %{}, tenant: site_id, authorize?: false)
      |> Ash.Query.filter(state != :archived and listed)
      |> Ash.count!(tenant: site_id, authorize?: false)

    put(site_id, workflows)
  end

  defp put(site_id, workflows) do
    Counts.put(@key, workflows, :plain, site_id)

    :telemetry.execute([:mishka_cms, :automation_workflow, :counted], %{workflows: workflows}, %{
      site_id: site_id
    })

    workflows
  end
end
