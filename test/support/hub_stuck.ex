# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubStuck do
  @moduledoc """
  A test extension one of whose tools Ash AI cannot describe: building the filter schema of its
  read never returns, as a read of a resource with a public `first` aggregate of another
  aggregate never does. It stands for any tool whose input schema does not build, so a test can
  show that the hub still answers without it. Kept in ETS, so the suite needs no table.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.HubStuck.Note
  end
end

defmodule MishkaAutomation.Test.HubStuck.Endless do
  @moduledoc """
  An enum type whose `values/0` never returns: Ash AI asks for an enum's values when it builds the
  filter schema of a read (`AshAi.OpenApi`), so the schema of every read of a resource with a
  public attribute of it never builds. Nothing else asks for them.
  """
  use Ash.Type

  @behaviour Ash.Type.Enum

  @impl Ash.Type
  def storage_type(_constraints), do: :string

  @impl Ash.Type
  def cast_input(value, _constraints), do: {:ok, value}

  @impl Ash.Type
  def cast_stored(value, _constraints), do: {:ok, value}

  @impl Ash.Type
  def dump_to_native(value, _constraints), do: {:ok, value}

  @impl Ash.Type.Enum
  def values do
    receive do
    after
      :infinity -> []
    end
  end

  @impl Ash.Type.Enum
  def label(_value), do: nil

  @impl Ash.Type.Enum
  def description(_value), do: nil

  @impl Ash.Type.Enum
  def details(_value), do: %{label: nil, description: nil}

  @impl Ash.Type.Enum
  def match?(_value), do: false

  @impl Ash.Type.Enum
  def match(_value), do: :error
end

defmodule MishkaAutomation.Test.HubStuck.Note do
  @moduledoc "A note whose `mood` is an `MishkaAutomation.Test.HubStuck.Endless`: its read's schema never builds."
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubStuck,
    otp_app: :mishka_automation_hub_stuck,
    data_layer: Ash.DataLayer.Ets

  actions do
    defaults [:read]
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :mood, MishkaAutomation.Test.HubStuck.Endless, public?: true
  end
end

defmodule MishkaAutomation.Test.Hooks.HubStuckTools do
  @moduledoc """
  The test extension's `"hub:tools"` plugin: a read of `MishkaAutomation.Test.HubStuck.Note` in
  the `content` group, open to every signed-in user of a site so every caller reaches it, whose
  input schema never builds, so the hub drops it.
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 70}

  @impl true
  def call(%{tools: tools} = data),
    do:
      {:reply,
       %{
         data
         | tools:
             tools ++
               [
                 %{
                   name: "hub_test.stuck_notes",
                   resource: MishkaAutomation.Test.HubStuck.Note,
                   action: :read,
                   group: "content",
                   open_to: :site_user,
                   summary: "Notes whose schema never builds"
                 }
               ]
       }}
end
