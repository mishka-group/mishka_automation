# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.UnaskedPost do
  @moduledoc """
  A post as the Blog has it: its `:create` asks the core's `PluginBeforeHook`, a master's own
  `:master_create` does not (`MishkaAutomation.Hooks.ResourceEvents.master_unasked?/2`). It stores
  nothing.
  """
  use Ash.Resource, domain: nil

  actions do
    create :create do
      change MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook
    end

    create :master_create
  end

  attributes do
    uuid_primary_key :id
  end
end
