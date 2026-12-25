# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.RecordMenu do
  @moduledoc """
  A test extension's sidebar entries for the pages `MishkaAutomation.Test.Hooks.RecordLink` links
  to: its home, for everybody in Automation, and the page of one record, `/records/:id`, for the
  permission `permission/0` alone.
  """

  alias MishkaCmsCore.Sidebar

  @base "/admin/dashboard/test"
  @permission "admin:dashboard:test:record"
  @items Sidebar.items!([
           %{
             extension: :test,
             key: "test",
             label: "Test",
             path: @base,
             nav: false,
             permissions: [{:under, "admin:dashboard:automation"}]
           },
           %{
             extension: :test,
             key: "test.record",
             label: "Record",
             path: @base <> "/records/:id",
             nav: false,
             permissions: [@permission]
           }
         ])

  @doc "What a person needs to open the page of one record."
  def permission, do: @permission

  def call(%{items: items} = data), do: {:reply, %{data | items: items ++ @items}}
end
