# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Page.Act do
  @moduledoc """
  What a form of the bots' pages with no table does when it is saved: it reads the record it is about as the person
  on the page and runs one action of it as them, so the record's own rules decide.

      manual {Act, of: BotItem, action: :give, params: [:bot_id, :words]}

    * `of`: the resource, or a function of the changeset that answers it; the form's `record_id` names the record;
    * `action`: its action, or the twin a master runs (`MishkaAutomation.Scope.update/4`);
    * `params`: the form's fields handed on by their names, or a function of the changeset and the
      record that answers them.

  With `make:` instead of `of:` it makes a record of that resource on the site the form names, or the
  person's own, and the form's record then has its id.

  A refusal is drawn under its field, else above the form (`MishkaAutomation.Decisions.CardForm.refused/2`).
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Decisions.CardForm
  alias MishkaAutomation.Scope

  @impl true
  def create(%{resource: form} = changeset, opts, %{actor: %{} = person}) do
    case done(opts[:make], opts, changeset, person) do
      {:ok, id} -> {:ok, struct(form, Map.put(changeset.attributes, :id, id))}
      {:error, error} -> {:error, CardForm.refused(error, form)}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp done(nil, opts, changeset, person) do
    with {:ok, record} <-
           record(
             resource(opts[:of], changeset),
             Changeset.get_attribute(changeset, :record_id),
             person
           ),
         {:ok, _done} <-
           opts[:action]
           |> action(changeset)
           |> run(record, params(opts[:params], changeset, record), person),
         do: {:ok, Ash.UUID.generate()}
  end

  defp done(resource, opts, changeset, person) do
    params = params(opts[:params], changeset, nil)
    site_id = person.site_id || Changeset.get_attribute(changeset, :site_id)

    with {:ok, made} <- Scope.create(resource, opts[:action], params, person, site_id),
         do: {:ok, made.id}
  end

  defp run(:archive, record, params, person), do: Scope.archive(record, params, person)
  defp run(action, record, params, person), do: Scope.update(record, action, params, person)

  # A form with a choice names its action by what was chosen.
  defp action(name, _changeset) when is_atom(name), do: name
  defp action(name, changeset), do: name.(changeset)

  defp resource(of, changeset) when is_function(of, 1), do: of.(changeset)
  defp resource(of, _changeset), do: of

  defp record(resource, id, person) do
    resource
    |> Ash.get(
      id,
      [action: read(person), not_found_error?: false] ++ Scope.opts(person, person.site_id)
    )
    |> case do
      {:ok, nil} ->
        {:error,
         InvalidAttribute.exception(field: :base, message: gettext("It is not here any more."))}

      found ->
        found
    end
  end

  defp read(%{site_id: nil}), do: :master_get
  defp read(_person), do: :read

  defp params(names, changeset, _record) when is_list(names),
    do: Map.new(names, &{&1, Changeset.get_attribute(changeset, &1)})

  defp params(fun, changeset, record), do: fun.(changeset, record)
end
