# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Agent do
  @moduledoc """
  A coding agent a site can give work to (#24): what a page says about it and the two ways work
  reaches it. A module behind mishka_installer's event `"automation:coding:agents"` (the
  `:coding_agents` kind of `MishkaAutomation.Plugins`):

      defmodule MyExtension.Agent do
        use MishkaAutomation.Coding.Agent,
          key: "my_extension.agent",
          label: "My agent",
          summary: "Good at short scripts.",
          icon: "code",
          tone: :b,
          ways: [:pull]

        @impl true
        def connect(%{address: address}), do: [%{title: "In a terminal", text: "my-agent add " <> address}]
      end

  | Way | Who starts the agent |
  |---|---|
  | `:pull` | a person, on their own machine, signed in to the MCP hub of the site; the agent asks for a task |
  | `:push` | the runner of a paired machine, with nobody there; it needs an adapter for the agent |

  `connect/1` answers the lines that add the hub to it, as `MishkaAutomation.Hub.Connect` takes them
  of an agent on `"hub:connect"`; Automation's own hand on the ones written there.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Hub.Connect

  guardedstruct do
    field :icon, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: "Its mark, a glyph of `MishkaAutomationWeb.Components.glyph/1`."

    field :tone, atom(),
      default: :n,
      derives: "validate(enum=Atom[l::a::g::b::r::n])",
      doc: "The colour of its mark."

    field :ways, list(atom()),
      enforce: true,
      derives: "validate(list, not_empty, each=[enum=Atom[pull::push]])",
      doc: "How work reaches it: `:pull`, and `:push` once the runner has an adapter for it."

    field :maker, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=80])",
      doc: "Who sells the models it asks, as the price list names them, when it has one maker."

    field :least_version, String.t(),
      derives: "validate(optional=[string, regex=^[0-9]+\\.[0-9]+\\.[0-9]+$])",
      doc: "The oldest version of its program a runner starts, for `:push`."

    callback :connect, [setup :: Connect.setup()], [map()],
      doc: "The lines that add the hub to it, for one address and one way of signing in."
  end
end
