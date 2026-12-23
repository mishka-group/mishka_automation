# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule OutsideShop.Warehouse do
  @moduledoc """
  The shop's warehouse, and why a workflow's starts wait for it (#348): its step
  `OutsideShop.Warehouse.Send` sends a parcel, which nobody can while the warehouse is closed, and
  `OutsideShop.Warehouse.Closed` is the reason to wait it adds on `"automation:wait_reasons"`.
  """

  @doc "Whether somebody is there."
  @spec open?() :: boolean()
  def open?, do: :persistent_term.get({__MODULE__, :open}, true)

  @doc "Closes the warehouse."
  @spec close() :: :ok
  def close, do: :persistent_term.put({__MODULE__, :open}, false)

  @doc "Opens it, and lets go what waited for it."
  @spec open() :: :ok
  def open do
    :persistent_term.put({__MODULE__, :open}, true)
    MishkaAutomation.WaitReason.changed()
  end

  @doc "The warehouse as it was."
  @spec reset() :: boolean()
  def reset, do: :persistent_term.erase({__MODULE__, :open})
end

defmodule OutsideShop.Warehouse.Send do
  @moduledoc "The step: a parcel leaves the warehouse, in a memory run too."

  use MishkaAutomation.StepType,
    key: "outside_shop.send",
    label: "Send a parcel",
    summary: "The warehouse sends the order.",
    kind: :tool,
    effect: :outside,
    repeat: :keyed,
    memory: true,
    outcomes: ["ok"]

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{"sent" => true}}}
end

defmodule OutsideShop.Warehouse.Closed do
  @moduledoc "The reason to wait: nobody is in the warehouse."

  use MishkaAutomation.WaitReason,
    key: "outside_shop.closed",
    label: "The warehouse is closed",
    summary: "A step that sends a parcel waits until somebody is there."

  @impl true
  def needs(%{"type" => "outside_shop.send"}), do: ["warehouse"]
  def needs(_step), do: []

  @impl true
  def missing(names, _site_id) do
    case OutsideShop.Warehouse.open?() do
      true -> %{}
      false -> Map.new(names, &{&1, :closed})
    end
  end

  @impl true
  def short(_name, _state), do: "the warehouse is closed"

  @impl true
  def said(held, _asker) do
    for {name, state} <- held do
      %{
        what: short(name, state),
        next: "What waits goes on when it opens.",
        who: "The shop's staff open it.",
        link: "/admin/shop/warehouse",
        open: "Open the warehouse"
      }
    end
  end
end

defmodule OutsideShop.Warehouse.Hooks do
  @moduledoc "The hooks that add the warehouse's step and its reason to wait."

  defmodule Steps do
    @moduledoc "Adds the step."
    use MishkaInstaller.Event.Hook, event: "automation:step_types", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [OutsideShop.Warehouse.Send]}}
  end

  defmodule Reasons do
    @moduledoc "Adds the reason."
    use MishkaInstaller.Event.Hook, event: "automation:wait_reasons", initial: %{priority: 50}

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [OutsideShop.Warehouse.Closed]}}
  end
end
