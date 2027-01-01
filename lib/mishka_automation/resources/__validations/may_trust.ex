# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayTrust do
  @moduledoc "The connection or the webhook is one a site may trust (`MishkaAutomation.Guard.Trusted.may/1`)."

  use Ash.Resource.Validation

  alias MishkaAutomation.Guard.Trusted

  @impl true
  def validate(%{data: source}, _opts, _context) do
    with {:error, sentence} <- Trusted.may(source),
         do: {:error, field: :trusted_at, message: sentence}
  end
end
