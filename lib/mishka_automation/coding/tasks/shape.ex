# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Shape do
  @moduledoc "The `output_shape` of a coding task is one `MishkaAutomation.Schema` can check an answer by."

  use Ash.Resource.Validation

  alias Ash.Changeset
  alias MishkaAutomation.Schema

  @impl true
  def validate(changeset, _opts, _context) do
    with %{} = shape <- Changeset.get_attribute(changeset, :output_shape),
         {:error, [%{message: message} | _more]} <- Schema.builder(shape) do
      {:error, field: :output_shape, message: message}
    else
      _none_or_built -> :ok
    end
  end
end
