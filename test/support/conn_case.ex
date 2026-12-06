# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnCase do
  @moduledoc """
  Test case for the extension's pages, standing in for the CMS's `MishkaCmsWeb.ConnCase`:
  `MishkaAutomation.Test.Case` (the sandbox, the rows and the helpers) and a `conn` pointed at
  `MishkaAutomation.TestEndpoint`, so the suite runs without the CMS around it.

  The request helpers are the core's, which ships them in its `lib` for an extension's suite
  (`MishkaCmsCore.ConnCase`).
  """

  use ExUnit.CaseTemplate

  using opts do
    quote do
      use MishkaAutomation.Test.Case, unquote(opts)

      @endpoint MishkaAutomation.TestEndpoint
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import MishkaCmsCore.ConnCase
    end
  end

  setup do
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
