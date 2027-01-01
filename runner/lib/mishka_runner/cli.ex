# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.CLI do
  @moduledoc """
  The commands:

      mishka-runner pair --site https://example.com --code ABCD-1234
      mishka-runner run
      mishka-runner status
      mishka-runner unpair
      mishka-runner version

  `main/2` answers the exit code: 0, 1 when it did not work, 2 for a command it does not know.
  """

  alias MishkaRunner.{Agent, Box, Git, Home, Loop, Pairing, Push, Session, Site, Try}

  @usage """
  mishka-runner pair --site <address> --code <code>   ties this machine to a site
  mishka-runner run                                   takes work until it is stopped
  mishka-runner status                                what it is tied to and what it does
  mishka-runner unpair                                forgets the site and its key
  mishka-runner version                               says which version this is
  """

  @doc "The entry of a release: its arguments, then the exit code."
  @spec release() :: no_return()
  def release do
    code =
      case lacks() do
        nil ->
          {:ok, _apps} = Application.ensure_all_started(:mishka_runner)
          main(System.argv())

        why ->
          say(why, 1)
      end

    System.halt(code)
  end

  @doc """
  What of the computer itself is missing for a release, as a sentence, or nil: it brings its own Erlang, and not
  OpenSSL or the certificates it knows a site by. `found` are the two answers.
  """
  @spec lacks({openssl? :: boolean(), certificates? :: boolean()}) :: String.t() | nil
  def lacks(found \\ found())

  def lacks({false, _certificates?}),
    do:
      "OpenSSL 3 is missing on this computer. Install its package: libssl3 on Debian and Ubuntu, openssl-libs on Fedora."

  def lacks({true, false}),
    do:
      "This computer has no certificates to know a site by. Install the package ca-certificates."

  def lacks({true, true}), do: nil

  defp found do
    openssl? = Code.ensure_loaded?(:crypto)
    {openssl?, openssl? and :public_key.cacerts_load() == :ok}
  end

  @doc "Runs one command. `opts`: `:http`, the options of Req, and what `MishkaRunner.Loop.start/1` takes."
  @spec main([String.t()], keyword()) :: 0 | 1 | 2
  def main(args, opts \\ []) do
    case OptionParser.parse(args, strict: [site: :string, code: :string]) do
      {typed, ["pair"], []} -> pair(typed[:site], typed[:code], opts)
      {[], ["run"], []} -> run(Pairing.read(Home.path()), opts)
      {[], ["status"], []} -> status(Pairing.read(Home.path()))
      {[], ["unpair"], []} -> unpair()
      {[], ["version"], []} -> say(MishkaRunner.version(), 0)
      _unknown -> say(@usage, 2)
    end
  end

  defp pair(site, code, opts) when is_binary(site) and is_binary(code) do
    with {:known, :none} <- {:known, Pairing.read(Home.path())},
         {:site, {:ok, site}} <- {:site, Pairing.site(site)},
         :ok <- https_only(),
         {:ok, answer} <- Site.pair(site, asks(code), opts[:http] || []),
         {:ok, pairing} <- Pairing.of_answer(site, answer) do
      Pairing.keep(pairing, Home.path())
      say("This machine is \"#{pairing.name}\" on #{site} now. Start it with: mishka-runner run")
      box_says(Map.values(Box.all()))
    else
      {:known, _paired} -> say("This machine is paired already. Unpair it first.", 1)
      {:site, :error} -> say("The address must begin with https://.", 1)
      {:error, :not_valid} -> say("This code is not valid. Make a new one on the site.", 1)
      {:error, why} -> say(why, 1)
      :error -> say("The site did not answer as a site of Mishka Automation does.", 1)
    end
  end

  defp pair(_site, _code, _opts), do: say(@usage, 2)

  defp asks(code),
    do: %{
      "code" => String.trim(code),
      "version" => MishkaRunner.version(),
      "agents" => Map.keys(agents()),
      "boxes" => Map.keys(Box.all())
    }

  defp agents, do: Box.all() |> Map.values() |> Agent.found()

  defp box_says([]),
    do: say("It has no box to run work in yet, so it refuses work until it has one.")

  defp box_says(boxes) do
    if Enum.all?(boxes, &(&1.reach() == :nothing)),
      do:
        say("An agent cannot reach its model from its box yet, so it runs checks and no agent."),
      else: 0
  end

  defp run({:ok, pairing}, opts) do
    case https_only() do
      :ok -> work(pairing, opts)
      {:error, why} -> say(why, 1)
    end
  end

  defp run(none, _opts), do: not_paired(none)

  defp work(pairing, opts) do
    say("Taking work from #{pairing.site} as \"#{pairing.name}\".")
    pushes()
    Process.flag(:trap_exit, true)
    {:ok, pid} = Loop.start([home: Home.path(), pairing: pairing] ++ opts)

    receive do
      {:EXIT, ^pid, :shutdown} ->
        say("The site does not know this machine any more. Pair it again.", 1)

      {:EXIT, ^pid, _reason} ->
        say("The runner stopped with an error.", 1)
    end
  end

  # The repositories its owner names are reached over https, or this machine takes no work: a task would
  # fail in the middle, when the agent has done its part.
  defp https_only do
    {places, wrong} = Push.Places.read()

    cond do
      other = Enum.find(wrong, &(not String.starts_with?(String.downcase(&1), "https://"))) ->
        {:error,
         "MISHKA_RUNNER_PUSHES_TO names #{other}. Write its address with https://, like https://github.com/acme/shop. This runner takes no ssh address yet."}

      place = Enum.find(places, &Git.leaves_https?/1) ->
        {:error, "#{place}: #{Git.https_only()}"}

      true ->
        :ok
    end
  end

  defp status({:ok, pairing}) do
    say("\"#{pairing.name}\" on #{pairing.site}, version #{MishkaRunner.version()}")
    say("The site last answered: #{answered(Home.read(Path.join(Home.path(), "status")))}")
    say("Agents: #{listed(agents())}. Boxes: #{listed(Box.all())}.")
    pushes()

    for folder <- Path.wildcard(Session.folder(Home.path(), "*")),
        {:ok, %{finished: nil} = try} <- [Try.read(folder)],
        do: say("  #{try.envelope.task}, try #{try.envelope.attempt}: turn #{try.turn}")

    0
  end

  defp status(none), do: not_paired(none)

  defp pushes do
    {places, wrong} = Push.Places.read()
    say("It may push to: #{if places == [], do: "nothing", else: Enum.join(places, ", ")}.")
    for one <- wrong, do: say("This is not the address of one repository: #{one}")
  end

  defp answered({:ok, %{"answered" => at}}), do: at |> DateTime.from_unix!() |> to_string()
  defp answered(_never), do: "never"

  defp listed(none) when none == %{}, do: "none"
  defp listed(some), do: some |> Map.keys() |> Enum.join(", ")

  defp unpair do
    Pairing.forget(Home.path())
    say("The key is gone from this machine. Unpair it on the site too, so the key ends there.")
  end

  defp not_paired({:error, :open_to_others}),
    do:
      say(
        "Others can read the key in #{Home.path()}. Make a new key on the site and pair again.",
        1
      )

  defp not_paired(:none), do: say("This machine is not paired yet.\n\n#{@usage}", 1)

  defp say(text, code \\ 0) do
    text |> String.trim_trailing() |> IO.puts()
    code
  end
end
