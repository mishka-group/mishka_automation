# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.MapTest do
  @moduledoc """
  The live map drawn, box by box and sheet by sheet, for each kind of box the site has any number
  of: with none, one, as many as the map draws and one more, which waits behind a "more" box.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Control.Map, as: MapLayout
  alias MishkaAutomationWeb.Control.{Page, Parts}

  @states %{healthy: 0, running: 0, waiting: 0, failing: 0, paused: 0, draft: 0}
  @kinds [:schedule, :event, :webhook, :chat, :signal, :manual]

  test "the model providers: three, the rest behind a more box; on All sites none is one site's" do
    assert "prov" in drawn(%{models: nil})

    for {count, more} <- [{0, nil}, {1, nil}, {3, nil}, {4, "+1 more"}] do
      models =
        for index <- 1..count//1,
            do: %{id: "p#{index}", name: "Provider #{index}", sub: "on", calls: index}

      ids = drawn(%{models: models}, "more:providers", more)
      assert Enum.count(ids, &String.starts_with?(&1, "prov:")) == min(count, 3)
      assert "prov" in ids == (count == 0)
    end

    unread = [%{id: "p", name: "Provider", sub: "on", calls: nil}]
    assert "prov:p" in drawn(%{models: unread}), "a reader who may not read usage"
  end

  test "the workflows of a project: as many as are read, the rest behind a more box" do
    most = Page.per_project()

    for {count, more} <- [{0, nil}, {1, nil}, {most, nil}, {most + 1, "+1 more"}] do
      ids = drawn(%{work: work([project(1, count)], 1)}, "more:1", more)
      assert Enum.count(ids, &String.starts_with?(&1, "wf:")) == min(count, most)
    end
  end

  test "the projects: as many as are read, the rest behind a more box" do
    most = Page.projects()

    for {count, more} <- [{0, nil}, {1, nil}, {most, nil}, {most + 1, "+1 more project"}] do
      shown = for index <- 1..min(count, most)//1, do: project(index, 1)
      ids = drawn(%{work: work(shown, count)}, "more:projects", more)
      assert Enum.count(ids, &String.starts_with?(&1, "prj:")) == min(count, most)
    end
  end

  test "the servers behind the hub, in every health" do
    outside =
      for {health, index} <- Enum.with_index([:healthy, :slow, :unreachable, nil]),
          do: %{key: "s#{index}", id: "s#{index}", name: "Server", tools: 1, health: health}

    inside = %{key: :blog, id: nil, name: "Blog", tools: 2, health: :off}

    for servers <- [[], [inside], outside, outside ++ [inside]] do
      ids = drawn(%{hub_servers: servers})
      assert Enum.count(ids, &String.starts_with?(&1, "srv:")) == length(servers)
    end
  end

  test "the coding agents' machines: two, the rest behind a more box, none when switched off" do
    for {count, more} <- [{0, nil}, {1, nil}, {2, nil}, {3, "+1 more"}] do
      machines = for index <- 1..count//1, do: machine(index)
      ids = drawn(%{machines: machines}, "more:machines", more)
      assert Enum.count(ids, &String.starts_with?(&1, "mach:")) == min(count, 2)
      assert "mach" in ids == (count == 0)
    end

    assert "mach" in drawn(%{machines: nil})
    refute "mach" in drawn(%{machines: :off})
  end

  test "the evals: read, not run yet, not the reader's, and switched off" do
    sums = %{passing: 0, counted: 0, suites: 0, under: 0, worse: 0}

    for {evals, number, state} <- [
          {nil, "—", :idle},
          {sums, "—", :idle},
          {%{sums | passing: 199, counted: 200, suites: 2}, "99%", :ok},
          {%{sums | passing: 200, counted: 200, suites: 2}, "100%", :ok},
          {%{sums | passing: 9, counted: 10, suites: 2, worse: 1}, "90%", :warn},
          {%{sums | passing: 9, counted: 10, suites: 2, under: 1}, "90%", :warn}
        ] do
      assert "evals" in drawn(%{evals: evals})
      %{nodes: boxes} = data() |> Map.put(:evals, evals) |> MapLayout.graph()
      assert %{n: ^number, state: ^state} = Enum.find(boxes, &(&1.id == "evals"))
    end

    refute "evals" in drawn(%{evals: :off})
  end

  test "the connections, Knowledge and the budget, read or not" do
    for connections <- [nil, counts(0, 0), counts(1, 0), counts(2, 1), counts(2, 0, 2)] do
      assert "conns" in drawn(%{connections: connections}) == is_map(connections)
    end

    for knowledge <- [nil, 0, 1], do: assert("knowledge" in drawn(%{knowledge: knowledge}))

    month = %{spent: Decimal.new(1), unpriced_calls: 0, cap: nil, pct: 0}

    for spend <- [
          nil,
          month,
          %{month | cap: Decimal.new(10), pct: 10},
          %{month | cap: Decimal.new(1), pct: 100}
        ],
        do: assert("budget" in drawn(%{spend: spend}))
  end

  # The ids of the boxes the map draws of `data`, each with its sheet; the box `id` is there with
  # the words `more`, or not at all when `more` is nil.
  defp drawn(data, id \\ nil, more \\ nil) do
    graph = data() |> Map.merge(data) |> MapLayout.graph()
    assert %{nodes: boxes} = map = MapLayout.layout(graph, nil)

    page =
      render_component(&Parts.live_map/1,
        map: map,
        cols: graph.cols,
        counts: %{all: length(boxes), wait: 0, fail: 0, run: 0},
        links: length(graph.links)
      )

    drawn = LazyHTML.from_fragment(page)
    ids = drawn |> LazyHTML.query("[data-testid=control-node]") |> LazyHTML.attribute("data-id")
    assert Enum.sort(ids) == boxes |> Enum.map(& &1.id) |> Enum.sort()

    for box <- boxes, do: assert(render_component(&Parts.box_sheet/1, node: box) =~ "control")

    found = LazyHTML.query(drawn, ~s([data-testid=control-node][data-id="#{id}"]))
    if more, do: assert(words(found) =~ more), else: assert(Enum.empty?(found))
    ids
  end

  defp words(node), do: node |> LazyHTML.text() |> String.replace(~r/[\x{2066}-\x{2069}]/u, "")

  defp data do
    %{
      work: work([], 0),
      runs: %{running: 1, total: 2, failed: 0},
      pulse: %{held: 0, needing: 0},
      step_types: 3,
      models: [],
      skills: 0,
      hub_servers: [],
      connections: nil,
      knowledge: nil,
      spend: nil,
      cards: %{waiting: 1, asked: 1, answered: 0, expired: 0},
      asks: 0,
      people: 1
    }
  end

  defp machine(index) do
    %{
      id: "m#{index}",
      name: "Machine #{index}",
      state: Enum.at([:connected, :idle, :paused], rem(index, 3)),
      aggregates: %{
        working: rem(index, 2),
        waiting: rem(index, 3),
        failed_today: 0,
        cost_today: nil,
        workflows: []
      }
    }
  end

  defp work(shown, projects) do
    trigger = %{total: 0, running: 0, failing: 0, waiting: 0}

    %{
      shown: shown,
      projects: projects,
      triggers: Map.new(@kinds, &{&1, trigger}),
      levels: %{},
      owners: 0
    }
  end

  defp project(id, count) do
    workflows =
      for index <- 1..min(count, Page.per_project())//1 do
        %{
          id: "#{id}-#{index}",
          name: "Workflow",
          state: Enum.at([:failing, :waiting, :running, :paused, :draft], index - 1),
          level: 1,
          trigger: :manual,
          project: "Project",
          project_id: id
        }
      end

    %{id: id, name: "Project", total: count, states: @states, workflows: workflows}
  end

  defp counts(total, look, untested \\ 0),
    do: %{
      total: total,
      ok: total - look - untested,
      untested: untested,
      look: look,
      paused: 0
    }
end
