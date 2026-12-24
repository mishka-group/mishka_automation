# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Late do
  @moduledoc """
  What a resource checks only as it writes (`before_action?: true`), asked while a theme is compared
  (`MishkaAutomation.Theme.Compare`, #215): whether another page answers at a page's address, or whether
  the site has room for another head code. Building the changeset does not run them, so without this a
  person approves a theme that then fails.

  Each validation of the action, and of its resource for that kind of action, is asked as Ash asks it,
  with its `where`, and writes nothing.
  """

  alias Ash.Resource.{Info, Validation}

  @doc "The errors of the valid `changeset` that its write would answer with; none when it may be written."
  @spec errors(Ash.Changeset.t()) :: [term()]
  def errors(%{resource: resource, action: action} = changeset) do
    (action.changes ++ global(resource, action))
    |> Enum.filter(&match?(%Validation{before_action?: true}, &1))
    |> Enum.reduce(changeset, &asked/2)
    |> Map.fetch!(:errors)
  end

  defp global(_resource, %{skip_global_validations?: true}), do: []
  defp global(resource, %{type: type}), do: Info.validations(resource, type)

  defp asked(%{only_when_valid?: true}, %{valid?: false} = changeset), do: changeset

  defp asked(validation, changeset) do
    with true <- Enum.all?(validation.where || [], &(said(&1, changeset) == :ok)),
         {:error, error} <- said({validation.module, validation.opts}, changeset) do
      Ash.Changeset.add_error(changeset, error)
    else
      _nothing_against_it -> changeset
    end
  end

  defp said({module, opts}, changeset) do
    with {:ok, opts} <- module.init(filled(opts, changeset)),
         do: module.validate(changeset, opts, context(changeset))
  end

  defp filled(opts, changeset),
    do:
      Ash.Expr.fill_template(opts,
        actor: private(changeset, :actor),
        tenant: changeset.to_tenant,
        args: changeset.arguments,
        context: changeset.context,
        changeset: changeset
      )

  defp context(changeset),
    do: %Validation.Context{
      actor: private(changeset, :actor),
      tenant: changeset.tenant,
      source_context: changeset.context,
      authorize?: private(changeset, :authorize?) || false
    }

  defp private(changeset, key), do: get_in(changeset.context, [:private, key])
end
