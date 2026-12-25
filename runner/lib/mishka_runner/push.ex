# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Push do
  @moduledoc """
  Pushes one round of what an agent handed in (`MishkaRunner.Push.Work`), after its checks passed and a
  person said yes on the site.

  1. The machine's owner must have named the repository (`MishkaRunner.Push.Places`), whatever the site signed.
  2. The commits are made again from the patch, as the checks made theirs (`MishkaRunner.Handed`).
  3. They are fetched into an empty repository of this program's own, so no setting of the copy counts. There
     the files must be the ones the checks passed on: the `tree` the site signed.
  4. The branch is made on the code host, with the git login of the machine's user. It begins with `auto/`
     and is never the default branch. Nothing is pushed over what is there: a branch that holds the same files
     is pushed already, one that holds others is left as it is.

  The login stays with git: it is in no argument, no log, no report and no box.
  """

  require Logger

  alias MishkaRunner.{Box, Git, Handed, Session, Site, Workspace}
  alias MishkaRunner.Push.{Places, Work}

  @no_default "The code host does not say which branch is the default one, so nothing was pushed."

  # A repository that moved is another one, which nobody named.
  @here ["-c", "http.followRedirects=false"]

  @doc """
  Pushes `work`, and tells the site when it could not. `:done` when it is pushed or the site knows why not,
  `:again` when the site did not hear it.
  """
  @spec run(Work.t(), Session.shared()) :: :done | :again
  def run(work, shared) do
    Process.flag(:trap_exit, true)
    running = Task.async(fn -> pushed(work, shared) end)
    pushed = Task.yield(running, work.minutes * 60_000) || Task.shutdown(running, :brutal_kill)
    clear(work, shared)
    ended(pushed, work, shared)
  end

  defp ended({:ok, :ok}, work, _shared) do
    Logger.info("The task #{work.task} was pushed to #{work.branch} of #{work.repository}.")
    :done
  end

  defp ended({:ok, {_kind, why}}, work, shared), do: failed(why, work, shared)

  defp ended({:exit, _reason}, work, shared),
    do: failed("The push stopped with an error on this machine.", work, shared)

  defp ended(nil, work, shared),
    do: failed("It was not pushed in #{work.minutes} minutes.", work, shared)

  defp failed(why, work, shared) do
    Logger.warning("The task #{work.task} was not pushed. #{why}")

    report = %{
      "kind" => "push",
      "task" => work.task,
      "attempt" => work.attempt,
      "round" => work.round,
      "ended" => "failed",
      "why" => String.slice(why, 0, 500)
    }

    case Site.report(shared.pairing, report, shared.http) do
      {:ok, answer} ->
        with [_ | _] = orders <- answer["orders"], do: send(shared.loop, {:orders, orders})
        :done

      {:error, :unpaired} ->
        send(shared.loop, :unpaired)
        :again

      {:error, why} ->
        Logger.warning("The site was not told. #{why}")
        :again
    end
  end

  defp name(work), do: "push-#{work.task}"
  defp folder(work, shared), do: Path.join(Session.folder(shared.home, work.task), "push")

  defp clear(work, shared) do
    with %{} = boxes <- Box.known(),
         box when box != nil <- boxes[work.box],
         do: box.clear(shared.owner, name(work))

    work |> folder(shared) |> Workspace.remove()
    # The task's own folder too, when it held nothing else.
    File.rmdir(Session.folder(shared.home, work.task))
  end

  defp pushed(work, shared) do
    with {:ok, place} <- place(work),
         {:ok, box} <- box(work),
         job = job(%{work | repository: place}, box, shared),
         {:ok, _made} <- Handed.make(job),
         {:ok, commit} <- taken(job),
         do: job |> there(commit) |> put(job, commit)
  end

  defp place(work) do
    with :error <- Places.find(work.repository),
         do: {:error, "This machine may not push to #{work.repository}."}
  end

  defp box(work) do
    case Box.all()[work.box] do
      nil -> {:error, "This machine does not have the box it asks for."}
      box -> {:ok, box}
    end
  end

  defp job(work, box, shared) do
    %{
      work: work,
      shared: shared,
      name: name(work),
      box: box,
      wrap: &box.wrap/2,
      folder: folder(work, shared),
      until: System.os_time(:second) + work.minutes * 60
    }
  end

  defp own(job), do: Path.join(job.folder, "own")

  # Takes the commits out of the copy, and answers the last when its files are the ones that were checked.
  defp taken(%{work: %{tree: tree, base: base}} = job) do
    own = own(job)
    env = [{"GIT_ALLOW_PROTOCOL", "file"} | Git.bare()]
    fetch = ["fetch", "--quiet", "--no-tags", Handed.folders(job).work, "+HEAD:refs/heads/handed"]

    with {:ok, _said} <- Git.run(["init", "--quiet", "--bare", "--template=", own], env),
         {:ok, _said} <- Git.run(["-C", own | fetch], env),
         {:ok, ^tree} <- tree(own, "handed"),
         {:ok, _said} <- Git.run(["-C", own, "merge-base", "--is-ancestor", base, "handed"], env) do
      Git.run(["-C", own, "rev-parse", "refs/heads/handed"], env)
    else
      {:ok, _other_tree} -> {:error, "What was handed in is not what the checks passed on."}
      {:error, why} -> {:error, "The commits could not be read: #{why}"}
    end
  end

  defp tree(own, branch),
    do: Git.run(["-C", own, "rev-parse", "refs/heads/#{branch}^{tree}"], Git.bare())

  # What the code host has under the name of the branch.
  defp there(%{work: work} = job, commit) do
    ref = "refs/heads/#{work.branch}"
    asks = @here ++ ["-C", own(job), "ls-remote", "--symref", work.repository, "HEAD", ref]

    case Git.run(asks) do
      {:ok, said} -> said |> String.split("\n", trim: true) |> there(ref, job, commit)
      {:error, why} -> {:error, "The code host was not reached: #{why}"}
    end
  end

  defp there(lines, ref, job, commit) do
    cond do
      "ref: #{ref}\tHEAD" in lines -> {:error, "#{job.work.branch} is the default branch."}
      not Enum.any?(lines, &(&1 =~ ~r/^ref: .+\tHEAD$/)) -> {:error, @no_default}
      "#{commit}\t#{ref}" in lines -> :same
      Enum.any?(lines, &String.ends_with?(&1, "\t" <> ref)) -> held(job, ref)
      true -> :none
    end
  end

  defp held(%{work: %{tree: tree} = work} = job, ref) do
    fetch = ["fetch", "--quiet", "--no-tags", work.repository, "+#{ref}:refs/heads/there"]

    with {:ok, _said} <- Git.run(@here ++ ["-C", own(job) | fetch]),
         {:ok, held} <- tree(own(job), "there") do
      if held == tree,
        do: :same,
        else: {:error, "The branch #{work.branch} is there already and holds something else."}
    end
  end

  defp put(:same, _job, _commit), do: :ok

  defp put(:none, %{work: work} = job, commit) do
    push = ["push", "--quiet", "--no-follow-tags", "--no-signed", "--recurse-submodules=no"]
    to = [work.repository, "#{commit}:refs/heads/#{work.branch}"]

    case Git.run(@here ++ ["-C", own(job)] ++ push ++ to) do
      {:ok, _said} -> :ok
      {:error, why} -> {:error, "The code host did not take it: #{why}"}
    end
  end

  defp put({:error, _why} = failure, _job, _commit), do: failure
end
