# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Boxes.Container do
  @moduledoc """
  A container of Docker for each program, gone when the program ends. `wrap/2` makes it and answers the
  command that starts it, so whoever asked knows that it is there before it can be told to end it.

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

  ## The way out

  There is no network in it. A check that may reach hosts gets the folder of the door
  (`MishkaRunner.Door`) at `/door`, and `socat` in the image hands port 41414 of the container to the
  socket in it. The usual names of a proxy lead there. An image without `socat`, or a Docker that keeps
  its containers in another machine, as on macOS, has no way out: then the check does not start.

  An agent needs its model too, which the door does not reach yet, so no agent runs in it.
  """

  @behaviour MishkaRunner.Box

  require Logger

  @limits [memory: "4g", cpus: "2", processes: 512, file_bytes: 2_000_000_000, tmp: "1g"]
  @wait 10_000
  @wait_for_a_box 60_000
  @tries 50
  @proxy "http://127.0.0.1:41414"
  @way_out """
  command -v socat >/dev/null || { echo 'The image has no socat, so it has no way out.' >&2; exit 125; }
  socat -t 60 TCP-LISTEN:41414,bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:/door/s </dev/null >/dev/null 2>&1 &
  tries=0
  until printf 'GET / HTTP/1.1\\r\\n\\r\\n' | socat -t 5 - TCP:127.0.0.1:41414 2>/dev/null | grep -q ' 403 '; do
    tries=$((tries + 1))
    [ "$tries" -lt 50 ] || { echo 'The way out of the box did not open.' >&2; exit 125; }
    sleep 0.1
  done
  exec "$@"
  """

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
  def wrap(command, place) do
    values = for {name, value} <- place.env, do: {name, value}

    case docker(create(command, place), wait: @wait_for_a_box, env: values) do
      {:ok, said} -> {"docker", ["start", "--attach", "--interactive", last(said)]}
      {:error, said} -> {"sh", ["-c", "printf '%s\\n' \"$1\" >&2; exit 125", "sh", last(said)]}
    end
  end

  # What it may warn about comes before the id of the container.
  defp last(said), do: said |> String.split("\n", trim: true) |> List.last("")

  @doc "What Docker is asked, to make the container of `command` in `place`."
  @spec create(MishkaRunner.Box.command(), MishkaRunner.Box.place()) :: [String.t()]
  def create(command, place) do
    {program, args} = with_door(command, place.door)

    ~w(create --rm --init --interactive --pull never --network none --read-only) ++
      ~w(--cap-drop ALL --security-opt no-new-privileges) ++
      labels(place) ++
      limits(Keyword.merge(@limits, Application.get_env(:mishka_runner, :container, []))) ++
      ["--user", "#{user()}:#{id("-g")}", "--workdir", "/work"] ++
      mounts(place) ++
      environment(place) ++
      ["--entrypoint", program, image() | args]
  end

  defp with_door(command, nil), do: command
  defp with_door({program, args}, _door), do: {"sh", ["-c", @way_out, "sh", program | args]}

  defp labels(place),
    do: ["--label", "mishka-runner=#{place.owner}", "--label", "mishka-work=#{place.work}"]

  defp limits(limits) do
    ["--memory", limits[:memory], "--memory-swap", limits[:memory], "--cpus", limits[:cpus]] ++
      ["--pids-limit", "#{limits[:processes]}", "--ulimit", "fsize=#{limits[:file_bytes]}"] ++
      ["--tmpfs", "/tmp:rw,nosuid,nodev,size=#{limits[:tmp]}"]
  end

  # A path of `--mount` that is not there is an error; `--volume` would make it, as root.
  defp mounts(%{folders: folders, closed: closed, door: door}) do
    open = for {name, path} <- folders, do: mount(path, "/#{name}")

    shut =
      for path <- closed, do: mount(Path.join(folders.work, path), "/work/#{path}", ",readonly")

    way = if door, do: mount(door, "/door", ",readonly"), else: []

    List.flatten([open, shut, way])
  end

  # Docker reads it as a line of CSV, so a path with a comma is quoted.
  defp mount(from, to, how \\ ""),
    do: [
      "--mount",
      ~s(type=bind,"source=#{String.replace(from, ~s("), ~s(""))}",target=#{to}#{how})
    ]

  defp environment(place) do
    home = if place.folders[:home], do: "/home", else: "/tmp"
    names = for one <- place.env, do: with({name, _value} <- one, do: name)
    ["--env", "HOME=#{home}"] ++ Enum.flat_map(names ++ proxy(place.door), &["--env", &1])
  end

  defp proxy(nil), do: []

  defp proxy(_door) do
    ["NODE_USE_ENV_PROXY=1", "NO_PROXY=localhost,127.0.0.1", "no_proxy=localhost,127.0.0.1"] ++
      for name <- ~w(HTTPS_PROXY https_proxy HTTP_PROXY http_proxy), do: "#{name}=#{@proxy}"
  end

  # Ending the program that started a container does not end the container.
  @impl true
  def clear(owner, work) do
    filters =
      for {label, value} <- [{"mishka-runner", owner}, {"mishka-work", work}],
          value,
          do: "--filter=label=#{label}=#{value}"

    gone(filters, @tries)
  end

  # Docker refuses to remove one that it is removing already, and says nothing when that is over.
  defp gone(_filters, 0), do: Logger.warning("Docker did not remove every box of this runner.")

  defp gone(filters, tries) do
    with {:ok, said} <- docker(["ps", "--all", "--quiet" | filters]),
         [_ | _] = ids <- String.split(said),
         {:error, _said} <- docker(["rm", "--force" | ids]) do
      Process.sleep(100)
      gone(filters, tries - 1)
    else
      _none_left -> :ok
    end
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
  defp docker(args, opts \\ []) do
    how = [stderr_to_stdout: true, env: Keyword.get(opts, :env, [])]

    with path when is_binary(path) <- System.find_executable("docker"),
         asked = Task.async(fn -> System.cmd(path, args, how) end),
         wait = Keyword.get(opts, :wait, @wait),
         {:ok, answer} <- Task.yield(asked, wait) || Task.shutdown(asked, :brutal_kill) do
      case answer do
        {said, 0} -> {:ok, said}
        {said, _code} -> {:error, said}
      end
    else
      _no_answer -> {:error, "Docker did not answer."}
    end
  end
end
