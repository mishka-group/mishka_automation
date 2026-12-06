# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily.People do
  @moduledoc "The core step family `people`: a person decides, or a check stops a bad result."
  use MishkaAutomation.StepFamily,
    key: "people",
    label: "People and checks",
    summary: "A person decides, or a check stops a bad result.",
    tone: :human

  @made ~w(caught recover)

  @impl true
  def member?(%{key: key}) when key in @made, do: false
  def member?(%{kind: kind}), do: kind in [:human, :check]
end
