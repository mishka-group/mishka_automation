# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.EverySiteTest do
  @moduledoc """
  What the hub counts on All sites (`Catalog.offered_on/2`, `Facts.servers/2`): the sites alike are
  asked once (`Rules.alike/1`), and a site that differs in any one thing a verdict reads (a rule of
  its own, a plugin's rule that names it, a tool choice, a tool or an application turned off) has
  its own answer, wherever it stands among the sites.
  """
  # The rules are a plugin on a global event, and the verdicts are counted on the whole node.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Hub.{Catalog, Rules}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaCmsCore.Settings

  @moduletag :capture_log

  defmodule NamesSites do
    @moduledoc "A `\"hub:rules\"` plugin whose rules each name one site."
    use MishkaInstaller.Event.Hook, event: "hub:rules", initial: %{priority: 60}

    def name(rules), do: :persistent_term.put(__MODULE__, rules)

    @impl true
    def call(%{rules: rules} = data),
      do: {:reply, %{data | rules: rules ++ :persistent_term.get(__MODULE__, [])}}
  end

  setup do
    people = people!(["admin:dashboard:*"])
    :ok = plug_in("hub:rules", NamesSites)
    on_exit(fn -> :persistent_term.erase(NamesSites) end)
    sites = Enum.map(SiteState.get_active_sites(), & &1.id)

    [one, two | _more] =
      for tool <- Catalog.offered_on(Catalog.tools(), nil),
          tool.app == :mishka_automation and tool.risk == :read and
            not Tools.of(tool.name).locked?,
          do: tool.name

    Map.merge(people, %{sites: sites, one: one, two: two})
  end

  defp offered(site_id \\ nil),
    do: Catalog.tools() |> Catalog.offered_on(site_id) |> MapSet.new(& &1.name)

  defp persons, do: Catalog.tools() |> Facts.servers(nil) |> Enum.sum_by(& &1.person)

  # `one` is left open on the first site alone and `two` on the last alone, so a site that is
  # taken for one of the others shows whichever of them is asked.
  defp close(ctx, closing) do
    [first | _] = ctx.sites
    last = List.last(ctx.sites)
    assert first != last

    for {tool, open} <- [{ctx.one, first}, {ctx.two, last}],
        site_id <- ctx.sites -- [open],
        do: closing.(tool, site_id)

    assert ctx.one in offered() and ctx.two in offered()
    assert_as_each_site(ctx)

    closing.(ctx.one, first)
    closing.(ctx.two, last)

    refute ctx.one in offered()
    refute ctx.two in offered()
    assert_as_each_site(ctx)
  end

  defp assert_as_each_site(ctx),
    do: assert(offered() == Enum.reduce(ctx.sites, MapSet.new(), &MapSet.union(&2, offered(&1))))

  describe "a site that differs in one thing has its own answer" do
    test "a rule of the site", ctx do
      close(ctx, fn tool, site_id ->
        {:ok, _rule} = Rules.add(ctx.master, site_id, %{tool: tool, cap: :never})
      end)
    end

    test "a plugin's rule that names the site", ctx do
      close(ctx, fn tool, site_id ->
        rule = %{tool: tool, cap: :never, scope: %{site_id: site_id}}
        NamesSites.name([rule | :persistent_term.get(NamesSites, [])])
      end)
    end

    test "the site's choice for the tool", ctx do
      close(ctx, fn tool, site_id ->
        {:ok, _choice} = StandIns.set_tool_policy(ctx.master, site_id, Tools.of(tool), :never)
      end)
    end

    test "the tool turned off", ctx do
      close(ctx, fn tool, site_id ->
        {:ok, _off} = StandIns.set_tool(ctx.master, site_id, Tools.of(tool), false)
      end)
    end

    test "the application turned off", ctx do
      switch = &({:ok, _set} = Settings.put("mishka_automation.active", &2, site_id: &1))

      for open <- [hd(ctx.sites), List.last(ctx.sites)] do
        for site_id <- ctx.sites, do: switch.(site_id, site_id == open)
        assert ctx.one in offered()
        assert_as_each_site(ctx)
      end

      for site_id <- ctx.sites, do: switch.(site_id, false)
      refute ctx.one in offered()
    end

    test "a tool a rule keeps for a person on one site counts as a person's", ctx do
      before = persons()
      [first | _] = ctx.sites
      last = List.last(ctx.sites)

      for {tool, persons} <- [{ctx.one, first}, {ctx.two, last}], site_id <- ctx.sites do
        cap = if site_id == persons, do: :person, else: :never
        {:ok, _rule} = Rules.add(ctx.master, site_id, %{tool: tool, cap: cap})
      end

      assert persons() == before + 2
    end
  end

  describe "the work" do
    test "ten more sites under the same rules ask no verdict more", ctx do
      installed!()
      few = verdicts(fn -> Facts.servers(Catalog.tools(), nil) end)
      assert few > length(Catalog.tools())

      for _site <- 1..10, do: installed!()
      assert verdicts(fn -> Facts.servers(Catalog.tools(), nil) end) == few

      # A site of its own kind is asked.
      {:ok, _rule} = Rules.add(ctx.master, ctx.site.id, %{tool: ctx.one, cap: :never})
      assert verdicts(fn -> Facts.servers(Catalog.tools(), nil) end) > few
    end
  end

  defp installed! do
    site = create_site!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    site
  end

  # How many verdicts `fun` asked for.
  defp verdicts(fun) do
    verdict = {Rules, :verdict, 4}
    session = :trace.session_create(:verdicts, self(), [])

    try do
      :trace.function(session, verdict, true, [:call_count])
      fun.()
      {:call_count, count} = :trace.info(session, verdict, :call_count)
      count
    after
      :trace.session_destroy(session)
    end
  end
end
