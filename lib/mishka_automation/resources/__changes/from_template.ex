# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.FromTemplate do
  @moduledoc """
  The draft a template makes (`:create_from_template`, #34 "What Create the workflow does"): the
  template (`MishkaAutomation.Template.fetch/2`) builds its answers with its questions and puts
  them where they belong (`MishkaAutomation.Template.draft/1`), with what the person picked in
  place of what the site lacks (`MishkaAutomation.Template.instead/3`); the workflow takes the template's
  name and description, the level its draft may start at (`MishkaAutomation.Template.level/3`: 2 when
  its own approval asks before anything changes, else 1), and its key in `template_key`, with its
  key and name in the draft's `metadata` (`template`, `template_name`) so the workflow still says
  which template it came from once that template is removed
  (`MishkaAutomationWeb.Template.Origin`), and the budgets the template gives it under
  `budgets` (`MishkaAutomation.Resources.Changes.TemplateBudgets` sets them). A
  `name` given wins over the template's; given blank, or longer than a workflow's name may be
  (the `:name` attribute's `max_length`), it is refused on `:name`.

  With no project given it goes to the project named like the template's group, else to the one a
  new workflow starts in (`projects/3`); a person with none is told what to do
  (`MishkaAutomation.Project.Own.missing/2`). A key no
  template has, one whose extension is not installed, or an answer its questions refuse, is
  refused on `:template` or `:answers` with the page's sentence. `MishkaAutomation.Resources.Changes.StartDraft` then keeps the draft as a
  new workflow keeps one.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias Ash.Changeset
  alias MishkaAutomation.Project
  alias MishkaAutomation.Project.Own
  alias MishkaAutomation.Resources.Checks.ProjectRole
  alias MishkaAutomation.Template
  alias MishkaAutomation.Template.Page.AnswersForm
  alias MishkaAutomation.Workflow.Readable
  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @all ["admin:dashboard:automation:*", "admin:api:automation:*"]

  @impl true
  def change(changeset, _opts, context) do
    template_context = %{actor: context.actor, site_id: changeset.tenant}
    name = name(Changeset.get_argument(changeset, :name))

    with {:ok, entry} <- template(changeset, template_context),
         {:ok, answers} <-
           answers(entry, Changeset.get_argument(changeset, :answers) || %{}, template_context),
         {:ok, project_id} <- project(changeset, entry, context.actor),
         {:ok, draft} <- entry |> Template.draft(answers) |> readable() do
      named = named(name, entry)

      draft = Template.instead(draft, entry, Changeset.get_argument(changeset, :instead))
      level = Template.level(entry, draft, changeset.tenant)

      draft =
        draft
        |> titled(entry, named, level)
        |> Template.put_sample(entry, answers)
        |> budgeted(Template.budgets(entry, answers))

      changeset
      |> Changeset.set_argument(:draft, draft)
      |> Changeset.force_change_attributes(%{
        name: named,
        level: level,
        project_id: project_id,
        template_key: entry.key,
        template_try: Changeset.get_argument(changeset, :try) == true
      })
      |> refuse_name(name)
    else
      {:error, errors} -> changeset |> Changeset.add_error(errors) |> refuse_name(name)
    end
  end

  defp readable(draft) do
    case Readable.refusals(draft) do
      [] -> {:ok, draft}
      sentences -> {:error, Enum.map(sentences, &[field: :template, message: &1])}
    end
  end

  defp template(changeset, context) do
    case Template.fetch(Changeset.get_argument(changeset, :template), context) do
      {:ok, %{refused: nil} = entry} -> {:ok, entry}
      {:ok, %{refused: sentence}} -> {:error, field: :template, message: sentence}
      :error -> {:error, field: :template, message: gettext("There is no such template.")}
    end
  end

  defp name(nil), do: {:ok, nil}

  defp name(given) do
    limit = name_limit()

    cond do
      given == "" ->
        {:error, field: :name, message: gettext("Give the workflow a name.")}

      String.length(given) > limit ->
        {:error,
         field: :name,
         message:
           plain("default", gettext_noop("A name is {$limit} characters at most."), limit: limit)}

      true ->
        {:ok, given}
    end
  end

  defp named({:ok, given}, _entry) when is_binary(given), do: given
  defp named(_name, entry), do: String.slice(entry.name, 0, name_limit())

  defp refuse_name(changeset, {:error, error}), do: Changeset.add_error(changeset, error)
  defp refuse_name(changeset, {:ok, _name}), do: changeset

  defp name_limit,
    do: Ash.Resource.Info.attribute(MishkaAutomation.Workflow, :name).constraints[:max_length]

  # An answer not given takes its question's default; a needed one given empty is refused, as the
  # form refuses it.
  defp answers(entry, given, context) do
    with [] <- emptied(entry, given, context),
         {:ok, answers} <- Template.answers(entry, given) do
      {:ok, answers}
    else
      {:error, refused} -> refused(refused)
      emptied -> refused(emptied)
    end
  end

  defp emptied(entry, given, context) do
    case for {name, ""} <- given, do: to_string(name) do
      [] ->
        []

      empty ->
        context
        |> Map.put(:template, entry.key)
        |> AnswersForm.unanswered(given)
        |> Enum.filter(&(to_string(&1.field) in empty))
    end
  end

  defp refused(refused) do
    {:error,
     Enum.map(refused, fn %{field: field, message: message} ->
       [field: :answers, message: asked(field, message), vars: [question: field]]
     end)}
  end

  defp asked(nil, message), do: message
  defp asked(field, message), do: "#{field}: #{message}"

  defp titled(draft, entry, name, level) do
    meta =
      (draft["meta"] || %{})
      |> Map.put("name", name)
      |> Map.put_new("description", entry.description)

    limits = Map.put(draft["limits"] || %{}, "level", level)

    metadata =
      Map.merge(draft["metadata"] || %{}, %{
        "template" => entry.key,
        "template_name" => entry.name
      })

    Map.merge(draft, %{"meta" => meta, "limits" => limits, "metadata" => metadata})
  end

  defp budgeted(draft, []), do: draft
  defp budgeted(draft, budgets), do: put_in(draft, ["metadata", "budgets"], budgets)

  defp project(changeset, entry, actor) do
    case Changeset.get_attribute(changeset, :project_id) do
      nil -> first_project(changeset.tenant, entry, actor)
      given -> {:ok, given}
    end
  end

  defp first_project(site_id, entry, actor) do
    case projects(site_id, entry, actor) do
      {[_ | _], first} ->
        {:ok, first}

      {[], nil} ->
        {:error, field: :project_id, message: Own.missing(actor, site_id)}
    end
  end

  @doc """
  The projects of `site_id` `actor` may add a workflow to, by name (one read), as `{name, id}`
  pairs (`MishkaAutomationWeb.Pickers.project_name/1`), and the one the template `entry` goes to
  when none is picked: the project it was saved for, else the one named like its group, else the
  site's default one
  (`MishkaAutomation.Project.default_name/0`), else the first, as the New workflow form picks it.
  `{[], nil}` when there is none, or no site.
  """
  @spec projects(String.t() | nil, map() | nil, map()) ::
          {[{String.t(), String.t()}], String.t() | nil}
  def projects(site_id, entry, actor) when is_binary(site_id) do
    Project
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.Query.select([:id, :name, :slug])
    |> editable(actor)
    |> Ash.read(tenant: site_id, actor: actor)
    |> case do
      {:ok, [_ | _] = projects} ->
        picked =
          Enum.find(projects, &(&1.id == of_entry(entry, :project_id))) ||
            called(projects, of_entry(entry, :group)) ||
            called(projects, Project.default_name()) || hd(projects)

        {Enum.map(projects, &{Pickers.project_name(&1), &1.id}), picked.id}

      _none ->
        {[], nil}
    end
  end

  def projects(_site_id, _entry, _actor), do: {[], nil}

  # A workflow made with no template asks with nil.
  defp of_entry(nil, _name), do: nil
  defp of_entry(entry, name), do: Map.get(entry, name)

  defp editable(query, actor) do
    case AdminSite.master?(actor) or AccessPermissions.match?(actor, %{}, permissions: @all) do
      true ->
        query

      false ->
        roles = ProjectRole.at_least(:editor, actor.site_id)
        Ash.Query.filter(query, exists(members, user_id == ^actor.id and role in ^roles))
    end
  end

  defp called(projects, name) when is_binary(name) do
    Enum.find(projects, &(String.downcase(to_string(&1.name)) == String.downcase(name)))
  end

  defp called(_projects, _no_name), do: nil
end
