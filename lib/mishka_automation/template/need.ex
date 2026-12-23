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
  too (`MishkaAutomation.Template.Page.Entry`). Such a need holds those steps (`:steps`, each a map
  with its `"id"`, `"type"` and `"settings"`), and a `check` whose answer depends on what they are
  set to, such as which model each asks, answers for them with `c:connected?/2`.
  """

  @doc "Whether the site `site_id` has it."
  @callback connected?(site_id :: String.t()) :: boolean()

  @doc "Whether the site `site_id` has what `steps`, the template's own that need it, are set to use."
  @callback connected?(site_id :: String.t(), steps :: [map()]) :: boolean()

  @optional_callbacks connected?: 2

  @doc "The admin page a person sets it up on."
  @callback path() :: String.t()
end
