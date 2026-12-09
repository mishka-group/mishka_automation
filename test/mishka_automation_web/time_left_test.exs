# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.TimeLeftTest do
  @moduledoc """
  The time left that counts down in the browser (`MishkaAutomationWeb.Decisions.Parts.time_left/1`,
  #76): the server's first words are `left/2`'s, and the colocated hook, run in Node, says the same
  words as `left/2` for the same seconds left.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomationWeb.Decisions.Parts

  @samples [0, 1, 45, 59, 60, 61, 119, 3000, 3599, 3600, 3661, 7800, 86_399, 86_400, 259_199]

  defp draw(assigns) do
    html = render_component(&Parts.time_left/1, assigns)
    LazyHTML.from_fragment(html)
  end

  defp attribute(html, name) do
    [value] = html |> LazyHTML.query("#t") |> LazyHTML.attribute(name)
    value
  end

  test "draws left/2's words first, its end time, and the words the hook fills in" do
    until = DateTime.add(DateTime.utc_now(), 600)
    html = draw(id: "t", until: until)

    assert html |> LazyHTML.text() |> String.trim() == "10 min"
    assert attribute(html, "phx-hook") == "MishkaAutomationWeb.Decisions.Parts.TimeLeft"
    assert attribute(html, "phx-update") == "ignore"
    assert {:ok, ends, 0} = DateTime.from_iso8601(attribute(html, "data-ends-at"))
    assert DateTime.diff(until, ends, :millisecond) == 0
    assert attribute(html, "data-seconds") == "{n} s"
    assert attribute(html, "data-minutes") == "{n} min"
    assert attribute(html, "data-hours") == "{h} h {m} min"
    assert html |> LazyHTML.query("script") |> Enum.empty?()
  end

  test "sits in its sentence, and carries data-warning only under warn" do
    soon = DateTime.add(DateTime.utc_now(), 600)
    later = DateTime.add(DateTime.utc_now(), 7200)
    html = draw(id: "t", until: soon, text: "Soonest: %{left} left", warn: 3600)

    assert html |> LazyHTML.text() |> String.trim() == "Soonest: 10 min left"
    assert html |> LazyHTML.query("#t") |> LazyHTML.text() == "10 min"
    assert html |> LazyHTML.query("#t[data-warning]") |> Enum.count() == 1

    assert draw(id: "t", until: later, warn: 3600)
           |> LazyHTML.query("#t[data-warning]")
           |> Enum.empty?()
  end

  @tag :tmp_dir
  test "the hook says what left/2 says for the same seconds", %{tmp_dir: dir} do
    node = System.find_executable("node") || flunk("Node is needed to run the colocated hook")

    [hook] =
      [Mix.Project.build_path(), "phoenix-colocated", "mishka_automation", inspect(Parts), "*.js"]
      |> Path.join()
      |> Path.wildcard()

    File.cp!(hook, Path.join(dir, "hook.mjs"))

    File.write!(Path.join(dir, "check.mjs"), """
    import { leftText } from "./hook.mjs";
    const [words, samples] = JSON.parse(process.argv[2]);
    console.log(JSON.stringify(samples.map((seconds) => leftText(seconds, words))));
    """)

    html = draw(id: "t", until: DateTime.utc_now())
    words = Map.new(~w(seconds minutes hours), &{&1, attribute(html, "data-" <> &1)})
    args = [Path.join(dir, "check.mjs"), JSON.encode!([words, @samples ++ [259_200]])]
    {out, 0} = System.cmd(node, args)

    now = DateTime.utc_now()
    server = Enum.map(@samples, &Parts.left(DateTime.add(now, &1), now))

    assert JSON.decode!(out) == server ++ [nil]
    assert Parts.left(DateTime.add(now, 259_200), now) == "3 days"
  end
end
