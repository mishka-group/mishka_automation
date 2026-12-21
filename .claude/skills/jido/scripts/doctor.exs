defmodule JidoSkill.Doctor do
  alias Jido.AgentServer
  alias JidoSkill.Triage.{Desk, Flow, Normalize, TicketSubmitted}

  @compile {:no_warn_undefined, [Jido, AgentServer, Jido.Agent, Jido.Exec]}
  @compile {:no_warn_undefined, [Desk, TicketSubmitted]}

  @instance JidoSkill.Doctor.Instance
  @timeout 5_000
  @subject "  Search outage  "
  @expected %{subject: "Search outage", priority: :urgent}

  def run do
    IO.puts("Elixir #{System.version()} | OTP #{System.otp_release()} | MIX_ENV=#{Mix.env()}")

    check("Jido version", &check_version/0)

    check("Jido application startup", fn ->
      case Application.ensure_all_started(:jido) do
        {:ok, _apps} -> :ok
        {:error, {app, _reason}} -> {:error, "Could not start OTP application #{app}."}
      end
    end)

    check("Compile the local probe", fn ->
      Code.require_file("../examples/triage/triage.exs", __DIR__)
      :ok
    end)

    check("Action and Flow execution", fn ->
      {:ok, %{subject: "Search outage"}} = Jido.Exec.run(Normalize, %{subject: @subject})
      {:ok, %{ticket: @expected}} = Jido.Exec.run(Flow, %{subject: @subject})
      :ok
    end)

    signal =
      check("Signal route and candidate state", fn ->
        signal = TicketSubmitted.new!(%{subject: @subject})
        agent = Desk.instantiate!(id: "doctor-value")

        {:ok, %{state: @expected}, [%{signal: %{type: "ticket.triaged", data: @expected}}]} =
          Jido.Agent.cmd(agent, signal)

        {:value, signal}
      end)

    check("Supervised Turn, commit, and reply", fn -> check_live_turn(signal) end)
    IO.puts("Jido doctor passed.")
  end

  defp check_version do
    case Application.load(:jido) do
      :ok -> read_version()
      {:error, {:already_loaded, :jido}} -> read_version()
      {:error, _reason} -> {:error, "Jido is absent from the build for this Mix environment."}
    end
  end

  defp read_version do
    version = to_string(Application.spec(:jido, :vsn))

    case Version.parse(version) do
      {:ok, %{major: major}} when major >= 3 -> {:ok, version}
      {:ok, _version} -> {:error, "Found #{version}. The probe requires Jido v3 or later."}
      :error -> {:error, "The Jido application does not report a valid version."}
    end
  end

  defp check_live_turn(signal) do
    {:ok, supervisor} = Jido.start_link(name: @instance)

    try do
      {:ok, server} = Jido.start_agent(@instance, Desk, id: "doctor-live")
      :ok = AgentServer.await_ready(server, @timeout)

      {:ok, %{status: :committed, reply: %{type: "ticket.triaged", data: @expected}}} =
        AgentServer.call(server, signal, @timeout)

      %{agent: %{state: @expected}} = AgentServer.snapshot(server, @timeout)
    after
      :ok = Supervisor.stop(supervisor, :normal, @timeout)
    end

    :ok
  end

  defp check(label, function) do
    case function.() do
      {:error, message} ->
        fail(label, message)

      {:ok, detail} ->
        IO.puts("PASS #{label} (#{detail})")

      :ok ->
        IO.puts("PASS #{label}")

      {:value, value} ->
        IO.puts("PASS #{label}")
        value
    end
  rescue
    error -> fail(label, "#{inspect(error.__struct__)}. Check the API and installed build.")
  catch
    :exit, _reason -> fail(label, "The process exited. Check startup logs and timeouts.")
  end

  defp fail(label, message) do
    IO.puts(:stderr, "FAIL #{label}. #{message}")
    System.halt(1)
  end
end

JidoSkill.Doctor.run()
