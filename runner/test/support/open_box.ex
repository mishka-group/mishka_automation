# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.OpenBox do
  @moduledoc "A box that holds nothing back, for the stand-in agent only."

  @behaviour MishkaRunner.Box

  @impl true
  def key, do: "container"

  @impl true
  def ready?, do: true

  @impl true
  def wrap({program, args}, _folders), do: {program, args}
end
