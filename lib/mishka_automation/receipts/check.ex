# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.Check do
  @moduledoc """
  The check `cms.receipt` (#84, a `MishkaAutomation.Evals.Grader`): the CMS itself verified what a
  tool changed. "The tool answered ok" is not a pass, only its receipt is.

  It reads the receipt an outcome holds under `receipt`: what an agent or a step is told
  (`%{"id" => "rcpt_…"}`), or the id alone, read on the suite's site
  (`MishkaAutomation.Receipts.standing/2`: its status and its stages, no evidence); or the receipt
  itself, a map with its `status`, `required` and `stages` (`MishkaAutomation.Receipts.public/1`).

  | The receipt | The verdict |
  |---|---|
  | verified, or each stage kind of `stages` verified | pass |
  | failed, partly verified or not verified | fail, with the stage that stopped it |
  | the outcome names none, or it is gone | no result: a missing proof is never a pass |
  | none, and the site keeps no receipts | skipped |

  With `stages` the whole receipt may be only partly verified, never failed.

  On a live step (#336) it waits for the stages that arrive a moment after the change, as long as the
  step gives the check; a job that takes longer leaves it unknown.
  """

  defmodule Options do
    @moduledoc "The stage kinds that must be verified; none: the whole receipt is."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :stages, list(String.t()),
        default: [],
        derives:
          "validate(list, max_len=10, each=[string, not_empty, max_len=40, regex=^[a-z_]+$])",
        doc: "Kinds of stage that must be verified, such as db_read_back; empty: all it requires."
    end
  end

  use MishkaAutomation.Evals.Grader,
    key: "cms.receipt",
    label: "The CMS verified it",
    summary: "The receipt of the change says it is really there.",
    kind: :verifier,
    runs_on: [:example, :step],
    profiles: [:light, :standard, :strict],
    pack: "cms",
    settings: MishkaAutomation.Receipts.Check.Options

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.Evals.Verdict
  alias MishkaAutomation.Receipts
  alias MishkaAutomationWeb.Control.ReceiptTrace

  @impl true
  def grade(%{data: data}, options, context) do
    case receipt(data["receipt"], context) do
      nil -> missing()
      receipt -> judged(receipt, options.stages)
    end
  end

  defp receipt(%{"status" => status, "stages" => [_one | _more] = stages} = whole, _context),
    do: %{id: whole["id"], status: status, stages: stages, required: whole["required"] || []}

  defp receipt(%{"id" => id}, context), do: receipt(id, context)
  # Right after a live step its last stages may still be on their way.
  defp receipt("rcpt_" <> _rest = id, %{step: step} = context) when is_binary(step),
    do: Receipts.settled(id, context.site_id)

  defp receipt("rcpt_" <> _rest = id, context), do: Receipts.standing(id, context.site_id)
  defp receipt(_none, _context), do: nil

  defp missing do
    case MishkaCmsCore.Agent.Receipts.on?() do
      true -> Verdict.no_result(gettext("There is no receipt to read, so it cannot tell."))
      false -> Verdict.skipped(gettext("This site keeps no agent receipts."))
    end
  end

  defp judged(%{status: "verified"} = receipt, []),
    do: Verdict.pass(gettext("The CMS verified it."), evidence: evidence(receipt))

  defp judged(receipt, []),
    do: failed(receipt, Receipts.stopped_at(receipt.stages, receipt.required))

  defp judged(receipt, kinds) do
    open = Enum.find(kinds, &(not verified?(receipt.stages, &1)))

    case {receipt.status, open} do
      {"failed", _kind} ->
        failed(receipt, Receipts.stopped_at(receipt.stages, receipt.required))

      {_status, nil} ->
        Verdict.pass(gettext("The CMS verified the stages it asks for."),
          evidence: evidence(receipt)
        )

      {_status, kind} ->
        failed(receipt, Enum.find(receipt.stages, %{"kind" => kind}, &(&1["kind"] == kind)))
    end
  end

  # Of two stages of one kind, both.
  defp verified?(stages, kind) do
    case Enum.filter(stages, &(&1["kind"] == kind)) do
      [] -> false
      of_kind -> Enum.all?(of_kind, &(&1["status"] == "verified"))
    end
  end

  defp failed(receipt, nil),
    do: Verdict.fail(gettext("The CMS did not verify it."), evidence: evidence(receipt))

  defp failed(receipt, stage) do
    Verdict.fail(
      plain("default", gettext_noop("The CMS did not verify it: it stopped at {$stage}."),
        stage: ReceiptTrace.stage_word(stage)
      ),
      evidence: Map.put(evidence(receipt), :stage, stage["kind"])
    )
  end

  defp evidence(receipt), do: %{receipt: receipt.id, status: receipt.status}

  @impl true
  def short(%{evidence: %{"status" => status}}), do: ReceiptTrace.status_word(status)
  def short(_verdict), do: nil

  @impl true
  def expects(%{stages: [_one | _more] = kinds}) do
    plain("default", gettext_noop("The CMS verified: {$stages}."),
      stages: Enum.map_join(kinds, ", ", &ReceiptTrace.stage_word(%{"kind" => &1}))
    )
  end

  def expects(_whole), do: gettext("The CMS verified the change.")
end
