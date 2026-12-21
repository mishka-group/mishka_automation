# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Result do
  @moduledoc """
  What one check of the conformance test answered for one model
  (`MishkaAutomation.AI.Conformance`): the check's `key`, the model's row id (`model`) and its
  `name`, its `state` (`:passed`, `:failed`, `:not_offered` or `:not_run`) and the `sentence` a
  person reads, with no key in it. `row/1` is what the model's row keeps
  (`MishkaAutomation.Model`'s `checks`).
  """

  use GuardedStruct

  guardedstruct do
    field :key, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=120)"
    field :model, String.t(), enforce: true, derives: "validate(uuid)"
    field :name, String.t(), enforce: true, derives: "validate(string, max_len=200)"

    field :state, atom(),
      enforce: true,
      derives: "validate(enum=Atom[passed::failed::not_offered::not_run])"

    field :sentence, String.t(), enforce: true, derives: "validate(string, max_len=600)"
  end

  @doc "The result as its model's row keeps it: string keys, no model."
  @spec row(t()) :: map()
  def row(%__MODULE__{} = result),
    do: %{"key" => result.key, "state" => to_string(result.state), "sentence" => result.sentence}
end
