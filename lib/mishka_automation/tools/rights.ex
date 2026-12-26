# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.Rights do
  @moduledoc """
  Whether the person a workflow runs as may use the tools of its "Use a CMS tool" steps, known
  before a run (#318). One reading, for the three places that say it with one sentence, "The person
  this runs as may not create a blog post.":

    * the Audit warns on the step (`MishkaAutomationWeb.Builder.Audit`, `no_right`);
    * a run is refused at its start when it will surely reach the step
      (`MishkaAutomation.Engine.BeforeStart.rights/3`, `MishkaAutomation.Workflow.Ways`);
    * the Templates page says it before the person makes the workflow
      (`MishkaAutomationWeb.Template.Setup`).

  It is the engine's own reading of the call: a tool that is an Ash action of an extension is read
  from that action's policies (`MishkaAutomation.Hub.Reach`), one that runs through the hub's door from
  what the hub offers the person (`MishkaAutomation.Hub.Catalog.kept_from/3`). Only what is certainly
  refused is said: what a policy decides from a record or a query is left to the call. A tool of an
  outside server that each person signs in to is refused to one who has not: that is said as it is,
  with where to sign in (`gaps/3`).

  The person's permissions are read once, when they are not loaded yet; each step after that costs
  no query, but for the one read of the site's outside servers when a step names a tool of one.

  An agent step is not among them: its model works without a tool the person may not use, and the
  Audit says so (`MishkaAutomation.AI.Builder.OwnerReach`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Engine.Actor
  alias MishkaAutomation.Hub.{Caller, Catalog, Reach}
  alias MishkaAutomation.{Tools, Workflow}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCore.Agent.Operation

  @doc """
  Which of the tools `names` the person `user` certainly may not use on `site_id`, each with the
  sentence that says so. None for nobody: a run of nobody is not refused for a right.
  """
  @spec lacking([String.t()], map() | nil, String.t() | nil) :: %{String.t() => String.t()}
  def lacking(names, user, site_id),
    do: Map.new(gaps(names, user, site_id), fn {name, {_gap, sentence}} -> {name, sentence} end)

  @doc """
  `lacking/3` with what is missing beside each sentence: a right (`:right`), or the person's own
  sign-in to the tool's outside server (`:sign_in`).
  """
  @spec gaps([String.t()], map() | nil, String.t() | nil) ::
          %{String.t() => {:right | :sign_in, String.t()}}
  def gaps([], _user, _site_id), do: %{}
  def gaps(_names, nil, _site_id), do: %{}

  def gaps(names, user, site_id) do
    user = AccessPermissions.with_permissions(user)
    actions = Map.new(Operation.all(), &{&1.name, &1})
    {own, door} = names |> Enum.uniq() |> Enum.split_with(&is_map_key(actions, &1))

    refused =
      for(name <- own, refused?(actions[name], user), do: {name, :right}) ++
        by_door(door, user, site_id)

    Map.new(refused, fn
      {name, :right} -> {name, {:right, sentence(name, actions[name])}}
      {name, {:sign_in, server}} -> {name, {:sign_in, unsigned(server)}}
    end)
  end

  defp refused?(%{resource: resource, action: action}, user)
       when is_atom(resource) and resource != nil,
       do: resource |> Reach.plan(action) |> Reach.refused?(user)

  defp refused?(_no_action, _user), do: false

  defp by_door([], _user, _site_id), do: []
  defp by_door(_names, _user, nil), do: []

  defp by_door(names, user, site_id) do
    case Caller.builder(%{user: user, site_id: site_id, group: "all", read_only: false}) do
      {:ok, caller} ->
        outside = if Enum.any?(names, &String.starts_with?(&1, "outside:")), do: nil, else: []

        for {name, :no_right} <-
              caller
              |> Catalog.verdicts("all", names, outside)
              |> Catalog.kept_from(names, site_id),
            do: {name, gap(caller, name)}

      {:error, _not_a_caller} ->
        []
    end
  end

  # Asked only about a tool that is refused already.
  defp gap(caller, "outside:" <> _rest = name) do
    case Catalog.standing(caller, "all", name) do
      {:sign_in, _tool, server} -> {:sign_in, server}
      _a_right -> :right
    end
  end

  defp gap(_caller, _name), do: :right

  defp unsigned(server),
    do:
      plain(
        "default",
        gettext_noop(
          "Each person signs in to \"{$server}\" by themselves, and the person this runs as has not."
        ),
        server: server
      )

  defp sentence(name, operation) do
    case Tools.act(name, operation && operation.resource) do
      {:does, act} ->
        plain("default", gettext_noop("The person this runs as may not {$act}."), act: act)

      {:named, tool} ->
        plain("default", gettext_noop("The person this runs as may not use \"{$tool}\"."),
          tool: tool
        )
    end
  end

  @doc """
  The person a run nobody starts by hand acts as: the owner of the workflow `workflow_id` of
  `site_id` (`MishkaAutomation.Resources.Actions.Fire`). `viewer` stands for the owner of a workflow
  not saved yet (nil), and is not read again when they own it; nil when the owner is gone, or there is
  none. At most two reads.
  """
  @spec runs_as(String.t() | nil, String.t(), map() | nil) :: map() | nil
  def runs_as(nil, _site_id, viewer), do: viewer

  def runs_as(workflow_id, site_id, viewer) do
    Workflow
    |> Ash.Query.filter(id == ^workflow_id)
    |> Ash.Query.select([:owner_id])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> person(viewer)
  end

  defp person({:ok, %{owner_id: id}}, %{id: id} = viewer), do: viewer

  defp person({:ok, %{owner_id: "" <> id}}, _viewer) do
    case Actor.lookup(%{"id" => id}) do
      {:ok, %{} = owner} -> owner
      _gone -> nil
    end
  end

  defp person(_none, _viewer), do: nil
end
