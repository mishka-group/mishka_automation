# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Need do
  @moduledoc """
  A thing a template needs that is set up in one of Automation's pages, neither a connection nor an
  extension, such as a model key (`MishkaAutomation.Template`, a need of the kind `:setup`). The
  module in `check` says whether a site has it, and where a person sets it up.

  A template seldom lists one: a step type whose every step needs it says so
  (`c:MishkaAutomation.StepType.need/0`), and each template with such a step has it, one a person saved
  too (`MishkaAutomation.Template.Page.Entry`).
  """

  @doc "Whether the site `site_id` has it."
  @callback connected?(site_id :: String.t()) :: boolean()

  @doc "The admin page a person sets it up on."
  @callback path() :: String.t()
end
