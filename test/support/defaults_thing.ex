# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.DefaultsThings do
  @moduledoc "The domain of `MishkaAutomation.Test.DefaultsThing`."
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.DefaultsThing
  end
end

defmodule MishkaAutomation.Test.DefaultsThing do
  @moduledoc """
  A record that gets its values from every place Ash takes one from when a call leaves an input out:
  a fixed default, a function, `update_default` and the action's own `set_attribute`. Nothing of it
  is stored.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.DefaultsThings,
    data_layer: Ash.DataLayer.Ets

  actions do
    create :make do
      accept [:active, :state, :shown]
      change set_attribute(:shown, true)
    end

    create :make_shown do
      accept [:active, :state, :shown]
    end

    update :change do
      accept [:active, :state, :touched]
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :active, :boolean, default: true, public?: true
    attribute :state, :string, default: fn -> "draft" end, public?: true
    attribute :shown, :boolean, default: false, public?: true
    attribute :touched, :boolean, default: false, update_default: true, public?: true
  end
end
