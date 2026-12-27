# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Price do
  @moduledoc """
  What a person says the model of a machine costs (#24), kept in `price` of the machine
  (`MishkaAutomation.CodingMachine`): US dollars for 1M tokens, all 0 for a model that costs nothing there.

  It is of the model it was typed for. A machine that names another one later goes by the price list again.
  Without one of its own a token of the cache counts as `MishkaAutomation.Coding.Dispatch.Prices` counts it:
  read as one that is read anew, written at 2.5 times that.
  """

  use GuardedStruct

  @kinds [:in, :out, :cache_read, :cache_write]

  guardedstruct authorized_fields: true do
    field :model, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=200)"
    field :in, number(), enforce: true, derives: "validate(number, min_len=0, max_len=1000)"
    field :out, number(), enforce: true, derives: "validate(number, min_len=0, max_len=1000)"

    field :cache_read, number(), derives: "validate(optional=[number, min_len=0, max_len=1000])"

    field :cache_write, number(), derives: "validate(optional=[number, min_len=0, max_len=1000])"
  end

  @doc "The model `machine` names for its agent, or nil."
  @spec model(map()) :: String.t() | nil
  def model(%{agent: agent, programs: programs}) do
    case Enum.find(programs, &(&1["agent"] == agent)) do
      %{"model" => <<_, _::binary>> = model} -> model
      _none -> nil
    end
  end

  @doc "What a person said the model `machine` names now costs, or nil: nobody did, or of another model."
  @spec of(map()) :: t() | nil
  def of(%{price: %{"model" => model} = said} = machine) do
    with ^model <- model(machine), {:ok, price} <- builder(said), do: price, else: (_other -> nil)
  end

  def of(_nobody_said), do: nil

  @doc "Whether `price` says that the model costs nothing."
  @spec free?(t()) :: boolean()
  def free?(price), do: Enum.all?(@kinds, &(Map.fetch!(price, &1) in [nil, 0, 0.0]))

  @doc "A price of `model` that is nothing at all."
  @spec free(String.t()) :: map()
  def free(model), do: %{"model" => model, "in" => 0, "out" => 0}
end

defmodule MishkaAutomation.Coding.Machines.Price.Typed do
  @moduledoc """
  A `price` a person gives a machine: its shape, that it is of the model the machine names now, and who
  said it when (`priced_by`, `priced_at`). One that is taken back leaves neither.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Coding.Machines.Price
  alias MishkaAutomation.Shapes

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    case Changeset.fetch_change(changeset, :price) do
      :error -> changeset
      {:ok, nil} -> said(changeset, nil, nil, nil)
      {:ok, price} -> changeset |> of_now(price) |> kept(changeset, actor)
    end
  end

  defp of_now(%{data: machine}, price) do
    with {:ok, price} <- Price.builder(price) do
      if price.model == Price.model(machine), do: {:ok, price}, else: :another
    end
  end

  defp kept({:ok, price}, changeset, actor),
    do: said(changeset, Shapes.to_data(price), actor && actor.id, DateTime.utc_now())

  defp kept(:another, changeset, _actor),
    do:
      Changeset.add_error(changeset,
        field: :price,
        message: gettext("The machine names another model now. Look at the price again.")
      )

  defp kept({:error, _shape}, changeset, _actor),
    do:
      Changeset.add_error(changeset,
        field: :price,
        message: gettext("A price from 0 to 1,000 dollars is needed.")
      )

  defp said(changeset, price, by_id, at),
    do:
      Changeset.force_change_attributes(changeset,
        price: price,
        priced_by_id: by_id,
        priced_at: at
      )
end
