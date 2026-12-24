# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SiteOn do
  @moduledoc """
  Refuses a run on a site whose Automation is switched off (`MishkaAutomation.Settings.Switch`), whoever or
  whatever starts it: a person's "Run now", a trigger, another extension. A run that is going is
  not touched; only a new one is refused, with the sentence the page shows. The error names no field, so a
  form shows it above its fields rather than under a hidden one.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def validate(changeset, _opts, _context) do
    case MishkaAutomation.Settings.Switch.on?(changeset.tenant) do
      true ->
        :ok

      false ->
        {:error, message: refusal()}
    end
  end

  @doc "The sentence of the refusal, which a page also says before the press."
  @spec refusal() :: String.t()
  def refusal,
    do:
      gettext(
        "Automation is switched off on this site, so nothing starts. Turn it on again in Automation's settings."
      )
end
