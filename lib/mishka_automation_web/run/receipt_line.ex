# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Run.ReceiptLine do
  @moduledoc """
  The line "Receipt: verified" of a step or of an agent's tool call on One run (#341): what the CMS
  itself found of the change (`MishkaAutomation.Receipt`), whatever the step answered, so a green
  step whose row could not be read back says "Receipt: failed at Read back from the database" in
  rose.

  It opens the receipt's stages in the Control room, which whoever may open One run may open too
  (one area gates both). With no receipt (none kept, not saved yet, or one the reader may not
  read) nothing is drawn. No query: the page reads the receipts (`MishkaAutomation.Receipts.of/3`).
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Receipts
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Control.ReceiptTrace

  @doc "The line of `receipt`, see the moduledoc."
  attr(:receipt, :map, default: nil)
  attr(:class, :any, default: nil)
  attr(:testid, :string, default: "run-receipt")

  @spec line(map()) :: Phoenix.LiveView.Rendered.t()
  def line(%{receipt: nil} = assigns), do: ~H""

  def line(assigns) do
    ~H"""
    <.link
      navigate={Routes.control_path(receipt: @receipt.receipt_id)}
      class={[
        "inline-flex max-w-full items-center gap-1.5 text-[11.5px] font-bold hover:underline [&>svg]:flex-none",
        tone(@receipt.status),
        @class
      ]}
      title={gettext("Open what the CMS checked in the Control room")}
      data-testid={@testid}
      data-status={@receipt.status}
    >
      <Components.glyph name="shield" size={12} />
      {text(@receipt)}
      <Components.glyph name="chevr" size={11} />
    </.link>
    """
  end

  defp tone(:verified), do: "text-[#2f7d4f]"
  defp tone(:failed), do: "text-[#b4232c]"
  defp tone(_partly_or_not), do: "text-[#8a5a00]"

  @doc """
  What the line says of `receipt`: verified, partly verified, not verified, or failed at the stage
  that failed.
  """
  @spec text(map()) :: String.t()
  def text(%{status: :verified}), do: gettext("Receipt: verified")
  def text(%{status: :partial}), do: gettext("Receipt: partly verified")
  def text(%{status: :unverified}), do: gettext("Receipt: not verified")

  def text(%{status: :failed} = receipt) do
    stage = Receipts.stopped_at(receipt.stages || [], receipt.required || [])
    gettext("Receipt: failed at {$stage}", stage: ReceiptTrace.stage_word(stage))
  end
end
