# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ConnCase do
  @moduledoc """
  Test case for the extension's pages, standing in for the CMS's `MishkaCmsWeb.ConnCase`: a
  sandboxed connection per test and a `conn` pointed at `MishkaAutomation.TestEndpoint`, so the
  suite runs without the CMS around it.

  The rest is the core's, which ships it in its `lib` for an extension's suite: the sandbox
  (`MishkaCmsCore.DataCase.setup_sandbox/1`), the request helpers (`MishkaCmsCore.ConnCase`) and the
  sites and users a request needs (`MishkaCmsCore.Test.Factory`).
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      @endpoint MishkaAutomation.TestEndpoint
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import MishkaCmsCore.ConnCase
      import MishkaCmsCore.Test.Factory
    end
  end

  setup tags do
    MishkaCmsCore.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end
end
