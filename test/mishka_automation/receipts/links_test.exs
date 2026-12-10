# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.LinksTest do
  @moduledoc """
  "Open the record" (#82): an extension on `"automation:receipt:links"` answers the page of its
  record; no answer, no subject id, or a link that leaves the site is no link.

  Not async: the hook is the node's.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Events
  alias MishkaAutomation.Receipts.Links

  @receipt %{
    site_id: Ecto.UUID.generate(),
    operation: "test:record:update",
    resource: "Elixir.Test.Record",
    action: "update",
    subject_id: "a1"
  }

  test "no extension answers: no link" do
    assert Links.link(@receipt) == nil
  end

  @tag :capture_log
  test "an extension answers a path on the site; one that leaves the site is dropped" do
    :ok = plug_in(Events.receipt_links(), MishkaAutomation.Test.Hooks.RecordLink)

    assert Links.link(@receipt) == %{
             label: "Open the record",
             path: "/admin/dashboard/test/records/a1"
           }

    assert Links.link(%{@receipt | subject_id: "off-site"}) == nil
    assert Links.link(%{@receipt | subject_id: nil}) == nil
  end
end
