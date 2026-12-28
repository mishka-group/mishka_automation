# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channel.Listening do
  @moduledoc """
  What a channel a site admin made hears (#191): the workflows whose webhook trigger says it
  hears for the channel (its setting `channel`, `MishkaAutomation.Workflow.Trigger.Webhook`), each
  with the address its service calls once the workflow is published. The trigger makes and keeps its
  own secret and checks each call, so the channel holds none: it only points at them.

    * `of/2`: two reads of the channel's site, the live triggers and the drafts that name it, as the
      person asking: a workflow they may not open is not listed;
    * `draft/1` and `start/3`: "New workflow from this channel", a draft that a signed webhook
      starts, with no steps; what the service sends is the run's input.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Channel, Scope, Trigger, Workflow}
  alias MishkaAutomation.Resources.Changes.FromTemplate

  @most 20

  @typedoc "One workflow that hears for a channel; `trigger` is nil until it is published."
  @type heard :: %{workflow: Workflow.t(), trigger: Trigger.t() | nil}

  @doc "The workflows that hear for `channel` and that `actor` may open, at most 20, by name."
  @spec of(Channel.t(), map()) :: [heard()]
  def of(%Channel{site_id: site_id} = channel, actor) do
    key = Channel.key(channel)
    opts = [tenant: site_id, actor: actor]
    triggers = triggers(key, opts)
    ids = triggers |> Enum.map(& &1.workflow_id) |> Enum.uniq()
    workflows = workflows(key, ids, opts)
    known = Map.new(workflows, &{&1.id, &1})

    live =
      for %{workflow_id: id} = trigger <- triggers, workflow = known[id], do: {workflow, trigger}

    published = MapSet.new(live, fn {workflow, _trigger} -> workflow.id end)
    drafts = for workflow <- workflows, workflow.id not in published, do: {workflow, nil}

    (live ++ drafts)
    |> Enum.map(fn {workflow, trigger} -> %{workflow: workflow, trigger: trigger} end)
    |> Enum.sort_by(&String.downcase(to_string(&1.workflow.name)))
  end

  defp triggers(key, opts) do
    Trigger
    |> Ash.Query.filter(
      type == "webhook" and is_nil(removed_at) and
        fragment("? ->> 'channel' = ?", settings, ^key)
    )
    |> Ash.Query.sort(inserted_at: :desc, id: :desc)
    |> Ash.Query.limit(@most)
    |> read(opts)
  end

  # The draft of a workflow not published yet names the channel in one of its triggers.
  defp workflows(key, ids, opts) do
    named = %{"triggers" => [%{"type" => "webhook", "settings" => %{"channel" => key}}]}

    Workflow
    |> Ash.Query.filter(
      state != :archived and (id in ^ids or fragment("? @> ?", draft, type(^named, :map)))
    )
    |> Ash.Query.select([:id, :name, :state, :site_id])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.limit(@most)
    |> read(opts)
  end

  # A person with the settings area alone may read no workflow: none is listed.
  defp read(query, opts) do
    case Ash.read(query, opts ++ [page: false]) do
      {:ok, rows} -> rows
      {:error, _not_allowed} -> []
    end
  end

  @doc "The draft of a workflow that starts when the service of `channel` calls."
  @spec draft(Channel.t()) :: map()
  def draft(channel),
    do: %{
      "triggers" => [
        %{
          "type" => "webhook",
          "settings" => %{"verify" => "hmac_sha256", "channel" => Channel.key(channel)}
        }
      ]
    }

  @doc """
  The project a workflow of `channel` is made in: the one a new workflow of `actor` starts in on its
  site (`MishkaAutomation.Resources.Changes.FromTemplate.projects/3`), or nil. One read.
  """
  @spec project(Channel.t(), map()) :: String.t() | nil
  def project(channel, actor) do
    {_projects, first} = FromTemplate.projects(channel.site_id, nil, actor)
    first
  end

  @doc "Makes that workflow in the project `project_id` as `actor`, a draft named after the channel."
  @spec start(Channel.t(), String.t(), map()) :: {:ok, Workflow.t()} | {:error, term()}
  def start(channel, project_id, actor) do
    name = gettext("Messages from {$channel}", channel: to_string(channel.name))
    params = %{name: name, project_id: project_id, draft: draft(channel)}
    Scope.create(Workflow, :create, params, actor, channel.site_id)
  end
end
