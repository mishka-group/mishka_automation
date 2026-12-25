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

  A step that ran once for each item says how all of them ended, "Receipts: 198 verified, 2 failed"
  (`items/1`, of `MishkaAutomation.Receipts.of_items/3`), and each count opens those receipts of the
  run in the Control room, while a window of its log still reaches the run.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Receipt
  alias MishkaAutomation.Receipts
  alias MishkaAutomation.Run.Log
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

  @doc "How the receipts of a step's items ended, see the moduledoc; nothing for none."
  attr(:counts, :map, required: true, doc: "by status, a status with none left out")
  attr(:run, :map, required: true)
  attr(:class, :any, default: nil)

  @spec items(map()) :: Phoenix.LiveView.Rendered.t()
  def items(%{counts: counts} = assigns) when counts == %{}, do: ~H""

  def items(assigns) do
    rows = for status <- Receipt.statuses(), count = assigns.counts[status], do: {status, count}
    assigns = assign(assigns, rows: rows, window: Log.reaching(assigns.run.inserted_at))

    ~H"""
    <div
      class={["flex flex-wrap items-center gap-x-2 gap-y-1 text-[11.5px] font-bold", @class]}
      data-testid="run-items-receipts"
    >
      <span class="inline-flex items-center gap-1.5 text-[#6f6d68]">
        <Components.glyph name="shield" size={12} />
        {gettext("Receipts:")}
      </span>
      <%= for {status, count} <- @rows do %>
        <.link
          :if={@window}
          navigate={of_run(@run, status, @window)}
          class={["hover:underline", tone(status)]}
          title={gettext("Open them in the Control room")}
          data-status={status}
        >
          {counted(status, count)}
        </.link>
        <span :if={!@window} class={tone(status)} data-status={status}>
          {counted(status, count)}
        </span>
      <% end %>
    </div>
    """
  end

  defp of_run(run, status, window),
    do:
      Routes.control_path(
        trace: run.id,
        only: "1",
        source: "receipt",
        rstatus: status,
        window: window
      )

  defp counted(:verified, count), do: gettext("{$count} verified", count: count)
  defp counted(:partial, count), do: gettext("{$count} partly verified", count: count)
  defp counted(:unverified, count), do: gettext("{$count} not verified", count: count)
  defp counted(:failed, count), do: gettext("{$count} failed", count: count)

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
