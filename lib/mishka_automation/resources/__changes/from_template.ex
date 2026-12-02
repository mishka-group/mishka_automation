# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.FromTemplate do
  @moduledoc """
  The draft a template makes (`:create_from_template`, #34 "What Create the workflow does"): the
  template (`MishkaAutomation.Templates.fetch/2`) builds its answers with its questions and puts
  them where they belong (`MishkaAutomation.Template.draft/1`); the workflow takes the template's
  name and description, level 1 ("Level 1, asks every time"), and its key in `template_key`.

  With no project given it goes to the project named like the template's group, else to the
  first project (by name) the person may edit; a person with none is told to make one. A key no
  template has, or an answer its questions refuse, is refused on `:template` or `:answers` with
  the page's sentence. `MishkaAutomation.Resources.Changes.StartDraft` then keeps the draft as a
  new workflow keeps one.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Templates
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def change(changeset, _opts, context) do
    template_context = %{actor: context.actor, site_id: changeset.tenant}

    with {:ok, entry} <- template(changeset, template_context),
         {:ok, answers} <- answers(entry, Changeset.get_argument(changeset, :answers)),
         {:ok, project_id} <- project(changeset, entry, context.actor) do
      draft =
        entry
        |> Templates.draft(answers)
        |> leveled(entry)

      changeset
      |> Changeset.set_argument(:draft, draft)
      |> Changeset.force_change_attributes(%{
        name: String.slice(entry.name, 0, 120),
        level: 1,
        project_id: project_id,
        template_key: entry.key,
        template_try: Changeset.get_argument(changeset, :try) == true
      })
    else
      {:error, errors} -> Changeset.add_error(changeset, errors)
    end
  end

  defp template(changeset, context) do
    case Templates.fetch(Changeset.get_argument(changeset, :template), context) do
      {:ok, entry} -> {:ok, entry}
      :error -> {:error, field: :template, message: gettext("There is no such template.")}
    end
  end

  defp answers(entry, given) do
    case Templates.answers(entry, given || %{}) do
      {:ok, answers} ->
        {:ok, answers}

      {:error, refused} ->
        {:error,
         Enum.map(refused, fn %{field: field, message: message} ->
           [field: :answers, message: message, vars: [question: field]]
         end)}
    end
  end

  defp leveled(draft, entry) do
    meta =
      (draft["meta"] || %{})
      |> Map.put("name", entry.name)
      |> Map.put_new("description", entry.description)

    limits = Map.put(draft["limits"] || %{}, "level", 1)
    metadata = Map.put(draft["metadata"] || %{}, "template", entry.key)

    Map.merge(draft, %{"meta" => meta, "limits" => limits, "metadata" => metadata})
  end

  defp project(changeset, entry, actor) do
    case Changeset.get_attribute(changeset, :project_id) do
      nil -> first_project(changeset.tenant, entry.group, actor)
      given -> {:ok, given}
    end
  end

  defp first_project(site_id, group, actor) do
    MishkaAutomation.Project
    |> Ash.Query.sort(name: :asc)
    |> editable(actor)
    |> Ash.read(tenant: site_id, actor: actor)
    |> case do
      {:ok, [_ | _] = projects} ->
        named = Enum.find(projects, &same_name?(&1.name, group)) || hd(projects)
        {:ok, named.id}

      _none ->
        {:error,
         field: :project_id, message: gettext("Make a project first: a workflow belongs to one.")}
    end
  end

  defp editable(query, actor) do
    case AdminSite.master?(actor) or AccessPermissions.match?(actor, %{}, permissions: @all) do
      true ->
        query

      false ->
        roles = ProjectRole.at_least(:editor)
        Ash.Query.filter(query, exists(members, user_id == ^actor.id and role in ^roles))
    end
  end

  defp same_name?(name, group) when is_binary(group),
    do: String.downcase(to_string(name)) == String.downcase(group)

  defp same_name?(_name, _group), do: false
end
