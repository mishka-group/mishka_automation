# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Test.OpenBox do
  @moduledoc "A box that holds nothing back and reaches everything, for the stand-in agents only."

  @behaviour MishkaRunner.Box

  @impl true
  def key, do: "open"

  @impl true
  def ready?, do: true

  @impl true
  def reach, do: :listed

  @impl true
  def inside(folders), do: folders

  @impl true
  def wrap(command, _place), do: command

  @impl true
  def clear(_owner, _work), do: :ok
end
