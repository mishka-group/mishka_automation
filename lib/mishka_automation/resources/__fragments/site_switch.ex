# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.SiteSwitch do
  @moduledoc """
  A `MishkaAutomation.Run` starts only on a site whose Automation is on (#31): every create of a
  run, by any action, is refused while the site's switch is off
  (`MishkaAutomation.Resources.Validations.SiteOn`). Runs that are going are left alone.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource

  validations do
    validate MishkaAutomation.Resources.Validations.SiteOn, on: [:create]
  end
end
