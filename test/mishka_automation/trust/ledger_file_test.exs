# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.LedgerFileTest do
  @moduledoc """
  The level history's CSV file (`MishkaAutomation.Trust.LedgerFile`): it holds the entries
  written up to the export's own time, each once, while new ones are written during the export,
  and its count hands a failed read back as an error, never as "nothing to export".
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.{LedgerExport, LevelChange}
  alias MishkaAutomation.Trust.LedgerFile

  setup do
    %{site: site, admin: admin, workflow: workflow} = live_workflow()
    %{site: site, admin: admin, workflow: workflow}
  end

  defp entry!(ctx, reason) do
    LevelChange
    |> Ash.Changeset.for_create(
      :record,
      %{
        workflow_id: ctx.workflow.id,
        workflow_name: ctx.workflow.name,
        level: 1,
        from: 2,
        kind: :dropped,
        reason: reason
      },
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.create!()
  end

  test "an entry written while the file is made neither shows twice nor pushes one out", ctx do
    for n <- 1..5, do: entry!(ctx, "Kept #{n}")
    export = %LedgerExport{site_id: ctx.site.id, inserted_at: DateTime.utc_now()}
    test = self()

    written = fn so_far ->
      if so_far == 2, do: entry!(ctx, "Written during the export")
      send(test, {:written, so_far})
    end

    {body, count} = LedgerFile.make(export, ctx.admin, written, batch: 2)
    lines = body |> String.split("\r\n", trim: true) |> tl()

    assert count == 5
    assert length(Enum.uniq(lines)) == 5
    for n <- 1..5, do: assert(Enum.any?(lines, &(&1 =~ "Kept #{n}")))
    refute Enum.any?(lines, &(&1 =~ "Written during the export"))
    assert_received {:written, 2}
    assert_received {:written, 4}
    assert_received {:written, 5}
  end

  test "its count says how many entries the reader's History holds, and a failed read is an error",
       ctx do
    for n <- 1..3, do: entry!(ctx, "Kept #{n}")

    assert {:ok, 3} = LedgerFile.count(ctx.admin, %{})
    assert {:error, _error} = LedgerFile.count(ctx.admin, %{of_kind: String.duplicate("x", 40)})
  end
end
