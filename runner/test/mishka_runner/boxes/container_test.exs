# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Boxes.ContainerTest do
  use ExUnit.Case

  import MishkaRunner.Test.Repository, only: [env: 1]

  alias MishkaRunner.Boxes.Container

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    env(%{"DOCKER_CONFIG" => tmp_dir, "MISHKA_RUNNER_IMAGE" => "tools:1"})
  end

  defp place(folders, closed \\ [], door \\ nil) do
    %{owner: "me", work: "check-1", folders: folders, closed: closed, env: ["A_KEY"], door: door}
  end

  # The value of every option `name` of the command.
  defp options(args, name),
    do: for([^name, value] <- Enum.chunk_every(args, 2, 1), do: value)

  test "it runs with no network, no rights and nothing to change" do
    {"docker", args} = Container.wrap({"sh", ["-c", "id"]}, place(%{work: "/tasks/1/work"}))

    for flag <- ["--rm", "--init", "--read-only"], do: assert(flag in args)

    for {name, value} <- [
          {"--network", "none"},
          {"--cap-drop", "ALL"},
          {"--security-opt", "no-new-privileges"},
          {"--pull", "never"},
          {"--memory", "4g"},
          {"--memory-swap", "4g"},
          {"--pids-limit", "512"},
          {"--entrypoint", "sh"}
        ],
        do: assert({name, options(args, name)} == {name, [value]})

    refute options(args, "--user") |> hd() |> String.starts_with?("0:")
    refute Enum.any?(args, &(&1 =~ "docker.sock" or &1 == "--privileged"))
    assert Enum.take(args, -3) == ["tools:1", "-c", "id"]
  end

  test "it gets its folders, the closed ones read-only, and names of the environment, no values" do
    env(%{"A_KEY" => "secret-value"})
    folders = %{work: "/tasks/1, a/work", home: "/tasks/1, a/home"}
    {"docker", args} = Container.wrap({"sh", []}, place(folders, [".git"]))

    assert Enum.sort(options(args, "--mount")) == [
             ~s(type=bind,"source=/tasks/1, a/home",target=/home),
             ~s(type=bind,"source=/tasks/1, a/work",target=/work),
             ~s(type=bind,"source=/tasks/1, a/work/.git",target=/work/.git,readonly)
           ]

    assert options(args, "--env") == ["HOME=/home", "A_KEY"]
    refute Enum.join(args) =~ "secret-value"
    assert Container.inside(folders) == %{work: "/work", home: "/home"}
  end

  test "with a door it still has no network, and the program starts behind the way to it" do
    place = place(%{work: "/tasks/1/work"}, [], "/tasks/1/door")
    {"docker", args} = Container.wrap({"mix", ["test"]}, place)

    assert options(args, "--network") == ["none"]
    assert ~s(type=bind,"source=/tasks/1/door",target=/door,readonly) in options(args, "--mount")
    assert "HTTPS_PROXY=http://127.0.0.1:41414" in options(args, "--env")
    assert options(args, "--entrypoint") == ["sh"]
    assert ["tools:1", "-c", way_out, "sh", "mix", "test"] = Enum.take(args, -6)

    # Without its way out the program does not start at all.
    {said, code} =
      System.cmd("sh", ["-c", way_out, "sh", "echo", "started"],
        env: %{"PATH" => "/nowhere"},
        stderr_to_stdout: true
      )

    assert {code, said} == {125, "The image has no socat, so it has no way out.\n"}
  end

  test "it is there only with an image that is on the machine", %{tmp_dir: tmp_dir} do
    assert Container.ready?()
    File.touch!(Path.join(tmp_dir, "no-image"))
    refute Container.ready?()
    File.rm!(Path.join(tmp_dir, "no-image"))
    env(%{"MISHKA_RUNNER_IMAGE" => nil})
    refute Container.ready?()
  end

  test "what is left of this runner is found by its labels and removed", %{tmp_dir: tmp_dir} do
    asked = fn -> tmp_dir |> Path.join("asked") |> File.read!() end
    assert Container.clear("me", nil) == :ok
    refute asked.() =~ "rm"

    File.write!(Path.join(tmp_dir, "left"), "c1\nc2\n")
    assert Container.clear("me", "check-1") == :ok
    assert asked.() =~ "--filter=label=mishka-runner=me --filter=label=mishka-work=check-1\n"
    assert asked.() =~ "rm --force c1 c2\n"
  end
end
