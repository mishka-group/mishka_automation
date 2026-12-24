# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.UnusedPack do
  @moduledoc """
  A `MishkaAutomation.CheckPack` that a workflow still uses, live or in its draft, is not removed: its
  steps would wait for a person at every run. Switching it off is what a person wants then. One query.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Packs

  @impl true
  def validate(changeset, _opts, _context) do
    %{key: key, site_id: site_id} = changeset.data

    case Packs.used([key], site_id) do
      %{^key => count} when count > 0 ->
        {:error,
         field: :key,
         message:
           gettext(
             ".input {$count :number}\n.match $count\none {{1 workflow uses this pack. Switch it off, or take it off that workflow's steps first.}}\n* {{{$count} workflows use this pack. Switch it off, or take it off their steps first.}}",
             count: count
           )}

      _unused ->
        :ok
    end
  end
end
