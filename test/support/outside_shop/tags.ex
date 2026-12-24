# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.Tags do
  @moduledoc "The answer `OutsideShop.Tagging.tag/3` asks a model for: the kind of a product, its season, a gift or not."

  use GuardedStruct

  guardedstruct do
    field :kind, String.t(), enforce: true, derives: "validate(string, min_len=1)"
    field :season, String.t(), derives: "validate(string)"
    field :gift, boolean(), derives: "validate(boolean)"
  end
end

defmodule OutsideShop.Tags.Hook do
  @moduledoc "The hook that offers the shape."

  use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 50}

  @impl true
  def call(data),
    do: {:reply, Map.update(data, :shapes, [OutsideShop.Tags], &(&1 ++ [OutsideShop.Tags]))}
end
