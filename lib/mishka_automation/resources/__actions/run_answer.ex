# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.RunAnswer do
  @moduledoc """
  The body of `MishkaAutomation.Run.Agent`'s `:read_answer`: `MishkaAutomation.Run.Answer.for_actor/4`
  as the call's actor on the call's site. A run the actor may not read, or that is not on the site,
  is the same error on `id`.
  """
  use Ash.Resource.Actions.Implementation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Action.InvalidArgument
  alias MishkaAutomation.Run.Answer

  @impl true
  def run(%{arguments: %{id: id, wait_seconds: seconds}}, _opts, context) do
    case Answer.for_actor(context.tenant, context.actor, id, seconds * 1000) do
      {:ok, _said} = told ->
        told

      :error ->
        {:error,
         InvalidArgument.exception(field: :id, message: gettext("This site has no such run."))}
    end
  end
end
