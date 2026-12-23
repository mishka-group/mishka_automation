# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Boxes.Container do
  @moduledoc """
  A container of Docker for each program, gone when the program ends.

  | Rule | How |
  |---|---|
  | no network at all | `--network none` |
  | nothing of the image can be changed | `--read-only`, with a `/tmp` of its own in memory |
  | it sees only its folders | bind mounts of these, the closed paths read-only, never the runtime's socket |
  | it is an ordinary user | the machine's own user, `--cap-drop ALL`, `no-new-privileges` |
  | it cannot use up the machine | memory, processors, processes and the size of one file |
  | nothing is fetched to start it | `--pull never` |

  The machine's owner says which image it is, in the environment of this program:
  `MISHKA_RUNNER_IMAGE`. It holds the tools of the repositories, `git` and a shell. There is no usual
  one, so without it, without Docker, or when this program runs as root, the box is not ready.

  The limits are the config `:mishka_runner, :container`: `memory` (`"4g"`), `cpus` (`"2"`),
  `processes` (`512`), `file_bytes` (2 GB) and `tmp` (`"1g"`). The folder of the work has no limit
  as a whole.

  It has no way out yet, so it holds checks that need nothing from outside. An agent needs its model,
  and waits for the way to the hosts a site allows.
  """

  @behaviour MishkaRunner.Box

  @limits [memory: "4g", cpus: "2", processes: 512, file_bytes: 2_000_000_000, tmp: "1g"]
  @wait 10_000

  @impl true
  def key, do: "container"

  @impl true
  def reach, do: :nothing

  @impl true
  def ready? do
    is_binary(image()) and user() not in [nil, "0"] and
      match?({:ok, _id}, docker(["image", "inspect", "--format", "{{.Id}}", image()]))
  end

  @impl true
  def inside(folders), do: Map.new(folders, fn {name, _path} -> {name, "/#{name}"} end)

  @impl true
  def wrap({program, args}, place) do
    {"docker",
     ~w(run --rm --init --interactive --pull never --network none --read-only) ++
       ~w(--cap-drop ALL --security-opt no-new-privileges) ++
       labels(place) ++
       limits(Keyword.merge(@limits, Application.get_env(:mishka_runner, :container, []))) ++
       ["--user", "#{user()}:#{id("-g")}", "--workdir", "/work"] ++
       mounts(place) ++
       environment(place) ++
       ["--entrypoint", program, image() | args]}
  end

  defp labels(place),
    do: ["--label", "mishka-runner=#{place.owner}", "--label", "mishka-work=#{place.work}"]

  defp limits(limits) do
    ["--memory", limits[:memory], "--memory-swap", limits[:memory], "--cpus", limits[:cpus]] ++
      ["--pids-limit", "#{limits[:processes]}", "--ulimit", "fsize=#{limits[:file_bytes]}"] ++
      ["--tmpfs", "/tmp:rw,nosuid,nodev,size=#{limits[:tmp]}"]
  end

  # A path of `--mount` that is not there is an error; `--volume` would make it, as root.
  defp mounts(%{folders: folders, closed: closed}) do
    open = for {name, path} <- folders, do: mount(path, "/#{name}")

    shut =
      for path <- closed, do: mount(Path.join(folders.work, path), "/work/#{path}", ",readonly")

    List.flatten(open ++ shut)
  end

  # Docker reads it as a line of CSV, so a path with a comma is quoted.
  defp mount(from, to, how \\ ""),
    do: [
      "--mount",
      ~s(type=bind,"source=#{String.replace(from, ~s("), ~s(""))}",target=#{to}#{how})
    ]

  defp environment(place) do
    home = if place.folders[:home], do: "/home", else: "/tmp"
    ["--env", "HOME=#{home}"] ++ Enum.flat_map(place.env, &["--env", &1])
  end

  # Ending the program that started a container does not end the container.
  @impl true
  def clear(owner, work) do
    filters =
      for {label, value} <- [{"mishka-runner", owner}, {"mishka-work", work}],
          value,
          do: "--filter=label=#{label}=#{value}"

    with {:ok, said} <- docker(["ps", "--all", "--quiet" | filters]),
         [_ | _] = ids <- String.split(said),
         do: docker(["rm", "--force" | ids])

    :ok
  end

  defp image, do: System.get_env("MISHKA_RUNNER_IMAGE")
  defp user, do: id("-u")

  defp id(which) do
    case System.cmd("id", [which]) do
      {id, 0} -> String.trim(id)
      _none -> nil
    end
  end

  # A runtime that hangs is one that is not there.
  defp docker(args) do
    with path when is_binary(path) <- System.find_executable("docker"),
         asked = Task.async(fn -> System.cmd(path, args, stderr_to_stdout: true) end),
         {:ok, {said, 0}} <- Task.yield(asked, @wait) || Task.shutdown(asked, :brutal_kill) do
      {:ok, said}
    else
      _no_answer -> :error
    end
  end
end
