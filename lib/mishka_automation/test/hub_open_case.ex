# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HubOpenCase do
  @moduledoc """
  What an extension's tools open to anyone (`MishkaAutomation.Hub.Tool`'s `open_to: :anyone`,
  #188 stage 7, ADR 0024) must keep, as one `use` line in a developer's own suite:

      defmodule MyBlog.HubOpenTest do
        use MishkaAutomation.Test.Case, async: false
        use MishkaAutomation.Test.HubOpenCase, module: MyBlog.Hub.Tools
      end

  With `module:` it checks, with no database query, that every entry open to anyone may be: a
  read of an Ash read action, needing no permission, of the CMS (no outside server), whose filter
  never names the actor, naming its `open_fields` (at least one) and `open_args` among the
  resource's public fields and the action's public arguments (`MishkaAutomation.Hub.Tool.open_problem/1`).

  The same `use` imports what proves a stranger's view in a few lines:

    * every site may have open MCPs unless a master closed it (ADR 0032): `close_site!/2` closes
      one and `open_site!/2` opens it again (as a master, with a why), and `anyone/2` makes the
      nobody caller of an open MCP made there (`hub_mcp!/1` with `access: :open`);
    * `assert_open/2` and `refute_open/2`: a tool the stranger can, or cannot, call;
    * `assert_open_answers/3` runs it and answers the records, `assert_only_fields/2` checks a
      record shows only the tool's `open_fields`;
    * `forge_open!/2` writes an open MCP straight into the database and the site's open index,
      past every validation, and `refute_exposed/2` proves the hub still gives a stranger none of
      the tools named: the wall holds even when the save's checks were skipped.

  For example:

      setup do
        :ok = plug_in("hub:tools", MyBlog.Hub.Tools)
        site = create_site!()
        admin = create_user_with_permissions!(["admin:dashboard:automation:hub:manage"],
                                              site_id: site.id)
        mcp = hub_mcp!(key: "blog", access: :open, tools: ["blog.posts"], why: "The blog is public",
                       actor: admin, tenant: site.id)
        %{site: site, nobody: anyone(site.id, mcp.key)}
      end

      test "a draft is never shown", %{nobody: nobody} = ctx do
        draft = MyBlog.Factory.post!(site_id: ctx.site.id, status: :draft)
        records = assert_open_answers(nobody, "blog.posts")
        refute draft.id in Enum.map(records, & &1["id"])
        Enum.each(records, &assert_only_fields(&1, nobody, "blog.posts"))
      end
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions

  alias MishkaAutomation.Hub.{Call, Caller, Catalog, Open, Tool}
  alias MishkaAutomation.Resources.Changes.HubOpenIndex

  using opts do
    module = Keyword.get(opts, :module)

    contract =
      if module do
        quote do
          @hub_open_tools unquote(module)

          test "#{inspect(@hub_open_tools)} opens only what anyone may read" do
            MishkaAutomation.Test.HubOpenCase.check!(@hub_open_tools)
          end
        end
      end

    quote do
      import MishkaAutomation.Test.HubOpenCase,
        only: [
          open_site!: 2,
          close_site!: 2,
          anyone: 2,
          assert_open: 2,
          refute_open: 2,
          assert_open_answers: 2,
          assert_open_answers: 3,
          assert_only_fields: 3,
          forge_open!: 2,
          refute_exposed: 2
        ]

      unquote(contract)
    end
  end

  @doc false
  def check!(module) do
    assert {:reply, %{tools: tools}} = module.call(%{tools: []})

    for %{open_to: :anyone} = entry <- tools do
      action = Ash.Resource.Info.action(entry[:resource], entry[:action])
      assert action, "#{entry.name} names no action of #{inspect(entry[:resource])}"

      fields =
        entry
        |> Map.take(
          [:name, :resource, :action, :group, :open_to, :summary, :needs] ++ Tool.open_facts()
        )
        |> Map.merge(%{risk: if(action.type == :read, do: :read, else: :change)})
        |> Map.merge(Map.take(entry, [:get_by, :fixed, :default]))

      assert {:ok, tool} = Tool.builder(fields)

      assert Tool.open_problem(tool) == :ok,
             "#{entry.name} may not be open to anyone: #{inspect(Tool.open_problem(tool))}"
    end

    :ok
  end

  @doc """
  Takes `site_id` off the sites a master closed to MCPs without sign-in, as `master` (a master
  holding the hub's manage area), with a why, through the action a master's Settings page uses.
  A site no master closed is left as it is.
  """
  @spec open_site!(String.t(), map()) :: :ok
  def open_site!(site_id, master) do
    case site_id in Open.closed_sites() do
      true -> closed!(List.delete(Open.closed_sites(), site_id), "Opened by a test", master)
      false -> :ok
    end
  end

  @doc """
  Puts `site_id` on the sites a master closed to MCPs without sign-in, as `master`, through the
  action a master's Settings page uses: its open MCPs answer 404 from the next request.
  """
  @spec close_site!(String.t(), map()) :: :ok
  def close_site!(site_id, master) do
    ExUnit.Callbacks.on_exit(fn ->
      MishkaCmsCore.Settings.put(Open.closed_key(), List.delete(Open.closed_sites(), site_id))
    end)

    [site_id | Open.closed_sites()] |> Enum.uniq() |> closed!(nil, master)
  end

  defp closed!(ids, reason, master) do
    {:ok, _line} = MishkaAutomation.close_hub_sites(ids, reason, actor: master, authorize?: true)
    :ok
  end

  @doc "Nobody: the caller of the open MCP `key` on `site_id`, as the door makes it."
  @spec anyone(String.t(), String.t()) :: Caller.t()
  def anyone(site_id, key) do
    group = Catalog.group(site_id, key)
    assert group, "#{key} is no MCP of the site"
    assert group.access == :open, "#{key} is not open to anyone"
    Open.caller(site_id, group)
  end

  @doc "Asserts nobody finds and may call the tool `name`."
  @spec assert_open(Caller.t(), String.t()) :: Tool.t()
  def assert_open(%Caller{open: true} = nobody, name) do
    tool = Enum.find(Catalog.for(nobody, nobody.group), &(&1.name == name))
    assert tool, "#{name} is not open to anyone on #{nobody.group}"
    tool
  end

  @doc "Asserts nobody finds no tool `name` and the door refuses it as not found."
  @spec refute_open(Caller.t(), String.t()) :: :ok
  def refute_open(%Caller{open: true} = nobody, name) do
    refute Enum.any?(Catalog.for(nobody, nobody.group), &(&1.name == name)),
           "#{name} is open to anyone on #{nobody.group}"

    assert {:refused, :not_found} = Call.run(nobody, name, %{})
    :ok
  end

  @doc """
  Runs the open tool `name` for nobody with `args` and answers the records (one record in a list
  for a tool of `get_by`). Fails when the door did not run it.
  """
  @spec assert_open_answers(Caller.t(), String.t(), map()) :: [map()]
  def assert_open_answers(%Caller{open: true} = nobody, name, args \\ %{}) do
    case Call.run(nobody, name, args) do
      {:ok, %{"records" => records}} -> records
      {:ok, %{"record" => record}} -> [record]
      other -> flunk("#{name} did not run for anyone: #{inspect(other)}")
    end
  end

  @doc "Asserts `record` shows only its id and the open fields of the tool `name`."
  @spec assert_only_fields(map(), Caller.t(), String.t()) :: :ok
  def assert_only_fields(record, %Caller{} = nobody, name) do
    tool = assert_open(nobody, name)
    keys = Ash.Resource.Info.primary_key(tool.resource)
    allowed = Enum.map(keys ++ tool.open_fields, &Atom.to_string/1)
    extra = Map.keys(record) -- allowed
    assert extra == [], "#{name} shows #{inspect(extra)} to anyone"
    :ok
  end

  @doc """
  An MCP open to anyone written past every check: `attrs` (`key`, `tools`, `reads_only`, `actor`,
  a master who writes the index) go straight into a `MishkaAutomation.HubMcp` row with
  `Ash.Seed`, then the site's open index is rebuilt from its rows and saved, as a save would,
  so the door serves it. Answers the row.

      forge_open!(site.id, key: "leak", tools: ["blog.drafts", "blog.posts"], reads_only: false,
                           actor: master)
  """
  @spec forge_open!(String.t(), keyword()) :: struct()
  def forge_open!(site_id, attrs) do
    {actor, attrs} = Keyword.pop!(attrs, :actor)

    mcp =
      Ash.Seed.seed!(
        MishkaAutomation.HubMcp,
        Map.merge(
          %{
            site_id: site_id,
            key: "forged",
            name: "Forged",
            access: :open,
            reads_only: true,
            tools: []
          },
          Map.new(attrs)
        ),
        tenant: site_id
      )

    {:ok, index} = HubOpenIndex.index(site_id)
    {:ok, _kept} = MishkaAutomation.Settings.Store.put(actor, site_id, HubOpenIndex.key(), index)
    mcp
  end

  @doc """
  Asserts nobody, the stranger of an open MCP, finds and may call none of `names`
  (`refute_open/2` for each): not in what it lists, `{:refused, :not_found}` from the door.
  """
  @spec refute_exposed(Caller.t(), [String.t()]) :: :ok
  def refute_exposed(%Caller{open: true} = nobody, names) when is_list(names),
    do: Enum.each(names, &refute_open(nobody, &1))
end
