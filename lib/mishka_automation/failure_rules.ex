# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.FailureRules.Fail do
  @moduledoc "The core failure rule `fail` (the default, shown as \"Stop\"): one failure fails the group at once."
  @behaviour MishkaAutomation.FailureRule
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "fail"
  @impl true
  def label, do: gettext("Stop")
  @impl true
  def summary,
    do: gettext("The group stops at once and has failed; the other branches are skipped.")

  @impl true
  def settings, do: nil
  @impl true
  def on_failed(_counts, _options), do: :close
  @impl true
  def chain, do: :stop
end

defmodule MishkaAutomation.FailureRules.Continue do
  @moduledoc "The core failure rule `continue` (\"Carry on\"): a failure is noted and handed on; the group does not fail for it."
  @behaviour MishkaAutomation.FailureRule
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "continue"
  @impl true
  def label, do: gettext("Carry on")
  @impl true
  def summary, do: gettext("The failure is noted and the rest goes on.")
  @impl true
  def settings, do: nil
  @impl true
  def on_failed(_counts, _options), do: :open
  @impl true
  def chain, do: :skip
end
