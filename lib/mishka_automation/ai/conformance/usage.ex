# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Conformance.Usage do
  @moduledoc """
  The check `usage`: the plain answer of `text` told its tokens in and out, and its usage row
  kept a cost (the provider's own, else the model's prices). It makes no call of its own. A model
  with no price known still passes: its calls cost nothing here, and the sentence says so.
  """

  use MishkaAutomation.AI.Conformance.Check,
    key: "usage",
    label: "Usage with tokens and cost",
    summary: "Its answer tells the tokens it read and wrote, and what they cost.",
    order: 15

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  @impl true
  def applies?(_model), do: true

  @impl true
  def run(%{answers: %{"text" => %{usage: usage}}}), do: judge(usage)

  def run(_ctx),
    do: {:not_run, plain("default", gettext_noop("Not run: the plain answer failed first."), [])}

  defp judge(%{tokens_in: tokens_in, tokens_out: tokens_out, cost: cost, cost_from: from})
       when tokens_in > 0 and tokens_out > 0 and is_number(cost) and
              from in [:provider, :price_list],
       do:
         {:passed,
          plain(
            "default",
            gettext_noop("It told its tokens: {$in} in and {$out} out, costing ${$cost}."),
            in: tokens_in,
            out: tokens_out,
            cost: :erlang.float_to_binary(cost / 1, decimals: 6)
          )}

  defp judge(%{tokens_in: tokens_in, tokens_out: tokens_out})
       when tokens_in > 0 and tokens_out > 0,
       do:
         {:passed,
          plain(
            "default",
            gettext_noop(
              "It told its tokens: {$in} in and {$out} out. No price is known for it, so its calls cost nothing here."
            ),
            in: tokens_in,
            out: tokens_out
          )}

  defp judge(_usage),
    do: {:failed, plain("default", gettext_noop("It did not tell the tokens of its answer."), [])}

  @impl true
  def stand_in(_model), do: []
end
