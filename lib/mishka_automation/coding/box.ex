# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Box do
  @moduledoc """
  A box a runner puts an agent and its checks in (#24): what a page says about it, and whether it
  may hold work nobody vouches for. A module behind mishka_installer's event
  `"automation:coding:boxes"` (the `:coding_boxes` kind of `MishkaAutomation.Plugins`).

  The site never starts a box. A runner says which ones its machine has, and starts the one the
  work names, so a box here with no runner that has it is drawn pale with `needs/0`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :strict?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether untrusted work, such as a pull request from outside, may run in it."

    callback :needs, [], String.t(),
      doc: "What a site lacks while no runner of it has the box, as a sentence."
  end
end
