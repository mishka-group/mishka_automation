# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Boxes.ContainerTest do
  use ExUnit.Case

  import ExUnit.CaptureLog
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
    args = Container.create({"sh", ["-c", "id"]}, place(%{work: "/tasks/1/work"}))

    for flag <- ["--rm", "--init", "--read-only"], do: assert(flag in args)

    for {name, value} <- [
          {"--network", "none"},
          {"--ipc", "private"},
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
    args = Container.create({"sh", []}, place(folders, work: ".git", home: "settings.json"))

    assert Enum.sort(options(args, "--mount")) == [
             ~s(type=bind,"source=/tasks/1, a/home",target=/home),
             ~s(type=bind,"source=/tasks/1, a/home/settings.json",target=/home/settings.json,readonly),
             ~s(type=bind,"source=/tasks/1, a/work",target=/work),
             ~s(type=bind,"source=/tasks/1, a/work/.git",target=/work/.git,readonly)
           ]

    assert options(args, "--env") == ["HOME=/home", "A_KEY"]
    refute Enum.join(args) =~ "secret-value"
    assert Container.inside(folders) == %{work: "/work", home: "/home"}
  end

  test "with a door it still has no network, and the program starts behind the way to it" do
    place = place(%{work: "/tasks/1/work"}, [], "/tasks/1/door")
    args = Container.create({"mix", ["test"]}, place)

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

  test "it is made first, and then started by its id", %{tmp_dir: tmp_dir} do
    work = Path.join(tmp_dir, "work")
    File.mkdir_p!(work)
    place = %{place(%{work: work}) | env: ["A_KEY", {"MINE", "a value"}]}

    {"docker", ["start", "--attach", "--interactive", id]} =
      Container.wrap({"sh", ["-c", "echo 'it''s here'; pwd"]}, place)

    asked = tmp_dir |> Path.join("asked") |> File.read!()
    assert asked =~ "create --rm"
    assert asked =~ "--env A_KEY --env MINE"
    refute asked =~ "a value"
    assert tmp_dir |> Path.join("left") |> File.ls!() == [id]
  end

  test "one that Docker does not make says why and never starts", %{tmp_dir: tmp_dir} do
    {program, args} = Container.wrap({"sh", []}, place(%{work: "/not/there"}))
    assert {said, 125} = System.cmd(program, args, stderr_to_stdout: true)
    assert said == "Error response from daemon: there is no /not/there\n"
    refute File.exists?(Path.join(tmp_dir, "left"))
  end

  test "it is there only with an image that is on the machine", %{tmp_dir: tmp_dir} do
    assert Container.ready?()
    File.touch!(Path.join(tmp_dir, "no-image"))
    refute Container.ready?()
    File.rm!(Path.join(tmp_dir, "no-image"))
    env(%{"MISHKA_RUNNER_IMAGE" => nil})
    refute Container.ready?()
  end

  test "it asks an image once what an agent in it reaches and which programs it has", %{
    tmp_dir: tmp_dir
  } do
    made = fn ->
      asked = tmp_dir |> Path.join("asked") |> File.read!()
      length(String.split(asked, "create --rm")) - 1
    end

    for _twice <- 1..2 do
      assert Container.reach() == :listed
      assert Container.versions(["git", "not-there"]) |> Map.keys() == ["git"]
    end

    assert made.() == 2
    assert tmp_dir |> Path.join("left") |> File.ls!() == []
  end

  test "an image with no way out is one no agent runs in, and the log says why", %{
    tmp_dir: tmp_dir
  } do
    File.touch!(Path.join(tmp_dir, "no-way"))
    log = capture_log(fn -> assert Container.reach() == :nothing end)
    assert log =~ "No agent can run in the image tools:1: The image has no socat"
    assert capture_log(fn -> assert Container.reach() == :nothing end) == ""
    File.touch!(Path.join(tmp_dir, "no-image"))
    assert {Container.reach(), Container.versions(["git"])} == {:nothing, %{}}
  end

  test "what is left of this runner is found by its labels and removed", %{tmp_dir: tmp_dir} do
    asked = fn -> tmp_dir |> Path.join("asked") |> File.read!() end
    assert Container.clear("me", nil) == :ok
    refute asked.() =~ "rm"

    File.mkdir!(Path.join(tmp_dir, "left"))
    for id <- ["c1", "c2"], do: File.touch!(Path.join([tmp_dir, "left", id]))
    assert Container.clear("me", "check-1") == :ok
    assert asked.() =~ "--filter=label=mishka-runner=me --filter=label=mishka-work=check-1\n"
    assert asked.() =~ "rm --force c1 c2\n"
    assert tmp_dir |> Path.join("left") |> File.ls!() == []
  end
end
