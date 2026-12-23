# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Box do
  @moduledoc """
  One box of the Control room's live map (`MishkaAutomationWeb.Control.Map`). What every box is
  drawn with is enforced, so a box without it does not compile: its `id`, its column (`col`, 0 to
  4), its `kind`, its `name`, the number at its right (`n`, `""` for a "more" box) and its `state`.
  `x`, `y`, `w`, `h`, `box` and `lit?` are the layout's (`Control.Map.layout/2`).
  """

  @enforce_keys [:id, :col, :kind, :name, :n, :state]
  defstruct @enforce_keys ++
              [
                grp: nil,
                head: false,
                slim: false,
                sub: nil,
                live: false,
                note: nil,
                rows: [],
                href: nil,
                opens: nil,
                ev: nil,
                bar: nil,
                minis: nil,
                held?: false,
                more: false,
                sample?: false,
                project: nil,
                trigger: nil,
                x: nil,
                y: nil,
                w: nil,
                h: nil,
                box: nil,
                lit?: true
              ]

  @type t :: %__MODULE__{}
end
