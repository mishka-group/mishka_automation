# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FormRefusal do
  @moduledoc """
  What a form says when its action's policies refuse the person who sent it: one sentence on the form,
  where AshPhoenix has none and writes a warning in the log.

  It answers for `Ash.Error.Forbidden.Policy` and `Ash.Error.Forbidden.MustPassStrictCheck`
  (`AshPhoenix.FormData.Error`), unless a library Automation is compiled with does so already.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "The sentence, as a form's error on no field."
  @spec error() :: {:_form, String.t(), keyword()}
  def error,
    do:
      {:_form,
       gettext(
         "Your role does not let you do this, so nothing was saved. Someone who manages this site's people and roles can give you one that does."
       ), []}
end

for error <- [Ash.Error.Forbidden.Policy, Ash.Error.Forbidden.MustPassStrictCheck],
    not Code.ensure_loaded?(Module.concat(AshPhoenix.FormData.Error, error)) do
  defimpl AshPhoenix.FormData.Error, for: error do
    def to_form_error(_refused), do: MishkaAutomationWeb.FormRefusal.error()
  end
end
