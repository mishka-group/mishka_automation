# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.EvalCaseMayBeWrong do
  @moduledoc """
  Keeps an example (`MishkaAutomation.EvalCase`) in the count when its suite is one whose every example must pass
  (`MishkaAutomation.Evals.every_case?/1`, as "Safety"): taking them out one by one would switch it off. One read, of
  the suite.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals

  @impl true
  def validate(%{data: kase}, _opts, _context) do
    %{suite: suite} =
      Ash.load!(kase, [suite: [:id, :subject]], tenant: kase.site_id, authorize?: false)

    case Evals.every_case?(suite.subject) do
      true ->
        {:error,
         field: :wrong_why,
         message:
           dgettext("errors", "Every case of this suite has to pass, so none can be taken out.")}

      false ->
        :ok
    end
  end
end
