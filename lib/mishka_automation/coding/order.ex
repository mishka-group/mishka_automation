# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Order do
  @moduledoc """
  What a site tells a runner to do with work it has: in the `orders` of every answer. An order with
  an `id` is sent until the runner names that id in `done` (`MishkaAutomation.Coding.Machines.Hello`),
  and the runner carries it out once. `test/fixtures/coding/orders.json` holds one of each kind both
  sides are tested against (ADR 0072).

  | Order | What the runner does |
  |---|---|
  | `stop` | ends the agent of `task` and `attempt`, or with a `round` its checks, and says `why` |
  | `restart` | ends the agent's program and goes on with the same conversation; without a `task`, for every session of the machine |
  | `push` | pushes what was checked, as the signed `work` says |

  `stop` and `restart` carry no signature: the worst a forged one does is to end work, which goes on
  at the next try. A `push` writes outside, so it holds `work` sealed as an envelope is
  (`MishkaAutomation.Coding.Envelope.seal/2`), and the runner believes nothing of it before that.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Shapes

  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :id, String.t(), enforce: true, derives: "validate(string, min_len=8, max_len=100)"

    field :order, String.t(),
      enforce: true,
      derives: "validate(enum=String[stop::restart::push])"

    field :task, String.t(), derives: "validate(optional=[uuid])"
    field :attempt, pos_integer(), derives: "validate(optional=[integer, min_len=1])"
    field :round, pos_integer(), derives: "validate(optional=[integer, min_len=1])"
    field :why, String.t(), derives: "validate(optional=[string, not_empty, max_len=500])"

    sub_field :work, struct(), authorized_fields: true do
      field :body, String.t(), enforce: true, derives: "validate(string, not_empty)"
      field :signature, String.t(), enforce: true, derives: "validate(string, not_empty)"
    end
  end

  @doc false
  @spec check(map()) :: {:ok, map()} | {:error, map()}
  def check(%{order: order} = given) do
    named? = is_binary(given[:task]) and is_integer(given[:attempt])

    cond do
      order != "restart" and not named? ->
        refused(:task, gettext("This order needs its task and its attempt."))

      order == "push" and is_nil(given[:work]) ->
        refused(:work, gettext("A push is ordered with signed work."))

      true ->
        {:ok, given}
    end
  end

  def check(given), do: {:ok, given}

  defp refused(field, message), do: {:error, %{field: field, action: :check, message: message}}

  @doc "The order as an answer holds it, without what it does not name."
  @spec sent(t()) :: map()
  def sent(order), do: order |> Shapes.to_data() |> Map.reject(&is_nil(elem(&1, 1)))
end
