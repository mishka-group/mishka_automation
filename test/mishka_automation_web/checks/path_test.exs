# SPDX-FileCopyrightText: 2027 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.PathTest do
  @moduledoc "How far a lesson and a prompt came (#420): the six marks of each, and what a row says of them."
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Checks.Path

  doctest Path

  defp states(path), do: Keyword.values(path)

  test "a lesson is tried before a person is asked, and is watched once it is active" do
    compared = %{line: "3 are better.", compared?: true}

    for {tab, tried, states} <- [
          {:proposed, %{line: nil, compared?: false},
           [:done, :done, :now, :ahead, :ahead, :ahead]},
          {:proposed, compared, [:done, :done, :done, :done, :now, :ahead]},
          {:proposed, %{line: "It could not.", compared?: false},
           [:done, :done, :stopped, :over, :now, :ahead]},
          {:active, compared, [:done, :done, :done, :done, :done, :now]}
        ],
        do: assert(states(Path.lesson(tab, tried)) == states, "#{tab} with #{inspect(tried)}")
  end

  test "a prompt says what it passed over, where it stands and where it was stopped" do
    whole = &Map.merge(%{evals: nil, shadow: nil, share: nil}, &1)

    for {version, tried, compared, yes, watched} <- [
          {%{state: :draft}, :ahead, :ahead, :ahead, :ahead},
          {%{state: :examples}, :now, :ahead, :ahead, :ahead},
          {%{state: :stopped, evals: %{}}, :stopped, :ahead, :ahead, :ahead},
          {%{state: :shadow, evals: %{}}, :done, :now, :ahead, :ahead},
          {%{state: :draft, evals: %{}, shadow: %{compared: 9}}, :done, :done, :ahead, :ahead},
          {%{state: :taken_back}, :over, :stopped, :ahead, :ahead},
          {%{state: :live}, :over, :over, :done, :now},
          {%{state: :replaced, evals: %{}, share: %{version_id: "v"}}, :done, :done, :done, :done}
        ] do
      path = version |> whole.() |> Path.version()
      assert [:done, :done, tried, compared, yes, watched] == states(path), "#{version.state}"
    end
  end

  test "a row says the one it stands at, a drawer all six" do
    stopped = Path.lesson(:retired, %{line: "3 are better.", compared?: true})
    small = render_component(&Path.marks/1, path: stopped, small: true)
    assert small =~ "Watched: stopped"

    whole = render_component(&Path.marks/1, path: Path.lesson(:proposed, nil))

    assert whole |> LazyHTML.from_fragment() |> LazyHTML.query("li[data-mark]") |> Enum.count() ==
             6

    assert whole =~ ~s(data-mark="yes" data-state="now")
  end
end
