# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubBoard do
  @moduledoc """
  A test notice board whose public notices anyone may read through an open MCP (#188 stage 7): one
  resource kept in ETS, so the suite needs no table. It stands for an extension with public
  pages, a blog or documentation: what a stranger may read, and what never.
  """
  use Ash.Domain, validate_config_inclusion?: false

  resources do
    resource MishkaAutomation.Test.HubBoard.Notice
    resource MishkaAutomation.Test.HubBoard.Plain
  end
end

defmodule MishkaAutomation.Test.HubBoard.Shut do
  @moduledoc """
  A check that holds while a test shuts the board (`shut!/0`, opened again on exit): the board's
  public reads then refuse everyone, nobody included, as a resource whose policy changed after
  its tool was opened.
  """
  use Ash.Policy.SimpleCheck

  @key {__MODULE__, :shut}

  @doc "Shuts the board's public reads until the test exits."
  @spec shut!() :: :ok
  def shut! do
    :persistent_term.put(@key, true)
    ExUnit.Callbacks.on_exit(fn -> :persistent_term.erase(@key) end)
    :ok
  end

  @impl true
  def describe(_opts), do: "the board is shut"

  @impl true
  def match?(_actor, _context, _opts), do: :persistent_term.get(@key, false)
end

defmodule MishkaAutomation.Test.HubBoard.Notice do
  @moduledoc """
  A notice of one site. `:public_list` and `:public_get` read the published ones for anyone (a
  bypass, as a public page's read is), and its `agent_rules` name only those two as open;
  `:everything` is open to all by a bypass too, so only that wall keeps it from a stranger on an
  open MCP; the plain `:read`, `:mine` (the actor's own), `:members` (named open, but its policy
  wants an actor) and `:hide` (a change) are never for a stranger; `:seed` makes one for a test. `secret` is a field a public
  page never shows.
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubBoard,
    otp_app: :mishka_automation_hub_board,
    data_layer: Ash.DataLayer.Ets,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [MishkaAutomation.Hub.AgentRules]

  agent_rules do
    open [:public_list, :public_get, :members]
  end

  actions do
    defaults [:read]

    read :public_list do
      argument :language, :string
      filter expr(published == true and (is_nil(^arg(:language)) or language == ^arg(:language)))
      pagination offset?: true, required?: false, default_limit: 20, max_page_size: 100
    end

    read :public_get do
      get_by [:slug]
      filter expr(published == true)
    end

    read :everything do
      description "Every notice: open to anyone by a bypass, but not named in `open`."
    end

    read :mine do
      filter expr(author_id == ^actor(:id))
    end

    read :members do
      description "The published notices for a signed-in reader: its policy refuses nobody."
      filter expr(published == true)
    end

    create :seed do
      accept [:site_id, :author_id, :title, :slug, :body, :language, :secret, :published]
    end

    update :hide do
      change set_attribute(:published, false)
    end
  end

  policies do
    bypass action([:public_list, :public_get, :everything]) do
      forbid_if MishkaAutomation.Test.HubBoard.Shut
      authorize_if always()
    end

    policy action(:seed) do
      authorize_if always()
    end

    policy action([:mine, :hide]) do
      authorize_if expr(author_id == ^actor(:id))
    end

    policy action(:members) do
      authorize_if actor_present()
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :author_id, :uuid, public?: true
    attribute :title, :string, allow_nil?: false, public?: true
    attribute :slug, :string, allow_nil?: false, public?: true
    attribute :body, :string, public?: true
    attribute :language, :string, default: "en", public?: true
    attribute :secret, :string, public?: true
    attribute :published, :boolean, default: true, public?: true
  end
end

defmodule MishkaAutomation.Test.HubBoard.Plain do
  @moduledoc """
  A note of one site on a resource with no policies at all: `authorize?: true` decides nothing
  here, so the hub never opens its read to anyone (`MishkaAutomation.Hub.Tool.open_problem/1`,
  `:no_policies`).
  """
  use Ash.Resource,
    domain: MishkaAutomation.Test.HubBoard,
    otp_app: :mishka_automation_hub_board,
    data_layer: Ash.DataLayer.Ets

  actions do
    defaults [:read]
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
  end

  attributes do
    uuid_v7_primary_key :id
    attribute :site_id, :uuid, allow_nil?: false, public?: true
    attribute :title, :string, allow_nil?: false, public?: true
  end
end

defmodule MishkaAutomation.Test.Hooks.HubBoardTools do
  @moduledoc """
  The test board's `"hub:tools"` plugin, plain maps as an extension that does not depend on
  Automation writes them: the published notices and one notice open to anyone, each with the
  fields and inputs a stranger may see and send, a staff-only read, a read for every signed-in
  user of the site, and seven entries open to
  anyone that the hub drops (a change, a read of the actor's own, a read the resource did not
  open, one with no fields, one naming a field the resource does not have, a read of a resource
  with no policies and one whose policy refuses nobody).
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 50}

  alias MishkaAutomation.Test.HubBoard.Notice

  @impl true
  def call(%{tools: tools} = data), do: {:reply, %{data | tools: tools ++ tools()}}

  @doc "What it declares."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "board.notices",
        resource: Notice,
        action: :public_list,
        group: "content",
        open_to: :anyone,
        open_fields: [:title, :slug, :body, :language],
        open_args: [:language],
        summary: "The board's published notices"
      },
      %{
        name: "board.notice",
        resource: Notice,
        action: :public_get,
        group: "content",
        open_to: :anyone,
        open_fields: [:title, :slug, :body],
        open_args: [:slug],
        summary: "One published notice by its slug"
      },
      %{
        name: "board.all_notices",
        resource: Notice,
        action: :read,
        group: "content",
        open_to: :staff,
        summary: "Every notice, published or not"
      },
      %{
        name: "board.my_notices",
        resource: Notice,
        action: :mine,
        group: "content",
        open_to: :site_user,
        summary: "The notices you wrote"
      },
      %{
        name: "board.hide",
        resource: Notice,
        action: :hide,
        group: "content",
        open_to: :anyone,
        open_fields: [:title],
        summary: "Hides a notice"
      },
      %{
        name: "board.mine",
        resource: Notice,
        action: :mine,
        group: "content",
        open_to: :anyone,
        open_fields: [:title],
        summary: "Your own notices"
      },
      %{
        name: "board.everything",
        resource: Notice,
        action: :everything,
        group: "content",
        open_to: :anyone,
        open_fields: [:title],
        summary: "Every notice, which the resource did not open"
      },
      %{
        name: "board.no_fields",
        resource: Notice,
        action: :public_list,
        group: "content",
        open_to: :anyone,
        summary: "Notices with no field named"
      },
      %{
        name: "board.unknown_field",
        resource: Notice,
        action: :public_list,
        group: "content",
        open_to: :anyone,
        open_fields: [:title, :nope],
        summary: "Notices naming a field it lacks"
      },
      %{
        name: "board.plain",
        resource: MishkaAutomation.Test.HubBoard.Plain,
        action: :read,
        group: "content",
        open_to: :anyone,
        open_fields: [:title],
        summary: "Notes of a resource with no policies"
      },
      %{
        name: "board.members",
        resource: Notice,
        action: :members,
        group: "content",
        open_to: :anyone,
        open_fields: [:title],
        summary: "Notices for signed-in readers"
      }
    ]
end

defmodule MishkaAutomation.Test.Hooks.HubOpenOnly do
  @moduledoc "A `\"hub:tools\"` plugin whose every tool open to anyone may be: the board's two."
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 70}

  @impl true
  def call(%{tools: tools} = data),
    do:
      {:reply,
       %{
         data
         | tools:
             tools ++
               Enum.filter(
                 MishkaAutomation.Test.Hooks.HubBoardTools.tools(),
                 &(&1.name in ["board.notices", "board.notice"])
               )
       }}
end

defmodule MishkaAutomation.Test.Hooks.HubBoardToolsStaffed do
  @moduledoc """
  A `"hub:tools"` plugin that runs after the board's (same priority, its name sorts after) and
  takes "board.notices" back from anyone: its declaration says
  `open_to: :staff`, as an extension whose author changed their mind.
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 100}

  @impl true
  def call(%{tools: tools} = data),
    do: {:reply, %{data | tools: Enum.map(tools, &staffed/1)}}

  defp staffed(%{name: "board.notices"} = tool), do: %{tool | open_to: :staff}
  defp staffed(tool), do: tool
end

defmodule MishkaAutomation.Test.Hooks.HubBoardToolsNeeds do
  @moduledoc """
  A `"hub:tools"` plugin that runs after the board's and makes "board.notices" need a permission while it still says
  `open_to: :anyone`: the hub drops it (`MishkaAutomation.Hub.Tool.open_problem/1`, `:needs`).
  """
  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 100}

  @impl true
  def call(%{tools: tools} = data),
    do: {:reply, %{data | tools: Enum.map(tools, &needs/1)}}

  defp needs(%{name: "board.notices"} = tool),
    do: Map.put(tool, :needs, ["admin:dashboard:automation:hub:manage"])

  defp needs(tool), do: tool
end

defmodule MishkaAutomation.Test.Hooks.HubOpenGateShut do
  @moduledoc """
  A `"hub:open_gate"` plugin of a hosting plan without MCPs open to anyone: it refuses every one
  with its own sentence and tells the test what it was asked.
  """
  use MishkaInstaller.Event.Hook, event: "hub:open_gate", initial: %{priority: 50}

  @doc "The sentence it refuses with."
  @spec sentence() :: String.t()
  def sentence, do: "Your plan has no MCPs without sign-in."

  @impl true
  def call(data) do
    with pid when is_pid(pid) <- :persistent_term.get({__MODULE__, :test}, nil),
         do: send(pid, {:open_gate, Map.take(data, [:site_id, :actor, :key, :tools])})

    {:reply, %{data | allowed: false, reason: sentence()}}
  end
end
