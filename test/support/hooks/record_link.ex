# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.RecordLink do
  @moduledoc """
  A test extension answering "Open the record" on `"automation:receipt:links"` for its own
  records: a path on the site for a subject id, and a link off the site for the subject id
  `"off-site"`, which Automation drops.
  """

  def call(%{subject_id: "off-site"} = data),
    do: {:reply, %{data | link: %{label: "Elsewhere", path: "//evil.example/x"}}}

  def call(%{subject_id: id} = data),
    do:
      {:reply,
       %{data | link: %{label: "Open the record", path: "/admin/dashboard/test/records/#{id}"}}}
end
