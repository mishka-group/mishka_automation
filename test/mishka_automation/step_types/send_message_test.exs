# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SendMessageTest do
  @moduledoc """
  The Send a message step (#191, `cms.send_message`): it sends one request through a channel of
  its site, to the connection's address plus the channel's path, signed by the connection, with
  the step's values filled into the body as JSON; the secret is nowhere in the step's record, its
  output or the log; a sandbox run writes the request down and sends nothing; a channel the site
  does not have fails the step once; and the builder offers the site's channels by name, under
  Messages.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.StepType.SendMessage,
    output: %{"channel" => "custom.team-pager", "status" => 200, "body" => %{}, "made" => []}

  import ExUnit.CaptureLog
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Run, StepRun, StepType}
  alias MishkaAutomation.StepType.SendMessage

  @base "https://93.184.215.14"
  @secret "pager-secret-9f3c"

  setup :set_req_test_to_shared

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Ops"}, opts)

    MishkaAutomation.create_connection!(
      %{name: "Pager API", kind: "bearer", secret: @secret, base_url: @base},
      opts
    )

    channel =
      MishkaAutomation.create_channel!(
        %{
          name: "Team pager",
          connection: "Pager API",
          path: "/v2/messages",
          body: ~s({"to": "{{to}}", "text": "{{text}}", "subject": "{{subject}}"})
        },
        opts
      )

    %{site: site, admin: admin, opts: opts, project: project, channel: channel}
  end

  defp workflow!(ctx, settings, tries \\ 1) do
    draft = %{
      "meta" => %{"name" => "Page the on-call"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "page",
          "group" => "main",
          "type" => "cms.send_message",
          "name" => "Page them",
          "retry" => %{"max_attempts" => tries, "backoff_seconds" => 1},
          "settings" => settings
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(ctx.opts) |> at_level!(4)
  end

  defp run!(ctx, workflow, input, sandbox \\ false) do
    run = start_run!(%{workflow_id: workflow.id, input: input, sandbox: sandbox}, ctx.opts)
    drain()

    step =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and step_id == "page")
      |> Ash.read_one!(ctx.opts)

    {Ash.get!(Run, run.id, ctx.opts), step}
  end

  defp heard(test) do
    stub_net(fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)

      send(
        test,
        {:sent, conn.method, conn.request_path, Plug.Conn.get_req_header(conn, "authorization"),
         body}
      )

      Req.Test.json(conn, %{"id" => "m-1"})
    end)
  end

  test "sends to the connection's address and the channel's path, the body filled as JSON", ctx do
    heard(self())
    ref = watch_telemetry([SendMessage.sent_event()])

    workflow =
      workflow!(ctx, %{
        "channel" => "custom.team-pager",
        "to" => "ops",
        "subject" => "Order {{input.id}}",
        "text" => "{{input.note}}"
      })

    {{run, step}, log} =
      with_log(fn ->
        run!(ctx, workflow, %{"id" => 7, "note" => ~s(say "hi" {{input.id}})})
      end)

    assert run.state == :succeeded
    assert_received {:sent, "POST", "/v2/messages", ["Bearer " <> @secret], body}

    assert JSON.decode!(body) == %{
             "to" => "ops",
             "text" => ~s(say "hi" {{input.id}}),
             "subject" => "Order 7"
           }

    assert step.outcome == "sent"
    assert %{"channel" => "custom.team-pager", "status" => 200} = step.output
    assert_received {[:mishka_cms, :automation_channel, :sent], ^ref, _, %{outcome: :sent}}

    for text <- [inspect(step), inspect(run), log], do: refute(text =~ @secret)
  end

  test "a sandbox run writes the request down and sends nothing", ctx do
    stub_net(fn _conn -> flunk("a sandbox step sent a message") end)
    workflow = workflow!(ctx, %{"channel" => "custom.team-pager", "text" => "Deploy done"})

    {run, step} = run!(ctx, workflow, %{}, true)

    assert run.state == :succeeded
    assert step.recorded

    assert %{
             "channel" => "Team pager",
             "connection" => "Pager API",
             "method" => "POST",
             "url" => "/v2/messages",
             "body" => body
           } = step.output["would"]

    assert JSON.decode!(body)["text"] == "Deploy done"
    refute inspect(step.output) =~ @secret
  end

  @tag :capture_log
  test "a base inside the network is refused as for the HTTP step, and nothing goes out", ctx do
    stub_net(fn _conn -> flunk("a private address was called") end)

    MishkaAutomation.create_connection!(
      %{name: "Inside", kind: "bearer", secret: @secret, base_url: "https://10.0.0.7"},
      ctx.opts
    )

    MishkaAutomation.update_channel!(ctx.channel, %{connection: "Inside"}, ctx.opts)
    workflow = workflow!(ctx, %{"channel" => "custom.team-pager", "text" => "Deploy done"})

    {run, step} = run!(ctx, workflow, %{})

    assert run.state == :failed
    assert step.error =~ "inside"
  end

  describe "a send that failed" do
    setup ctx do
      test = self()

      stub_net(fn conn ->
        send(test, {:called, Plug.Conn.get_req_header(conn, "x-request-key")})
        Plug.Conn.send_resp(conn, 503, "busy")
      end)

      settings = %{"channel" => "custom.team-pager", "text" => "Deploy done"}

      %{
        workflow: workflow!(ctx, settings, 3),
        step: %{"type" => "cms.send_message", "settings" => settings}
      }
    end

    @tag :capture_log
    test "is not tried again while the channel's service honours no key", ctx do
      assert StepType.repeat(ctx.step, ctx.site.id) == :unsafe

      {run, _step} = run!(ctx, ctx.workflow, %{})

      assert_received {:called, []}
      assert run.state == :failed
      assert [] = Enum.filter(MishkaAutomation.list_waits!(ctx.opts), &(&1.run_id == run.id))
    end

    @tag :capture_log
    test "is tried again with the same key once the channel says its service honours one", ctx do
      MishkaAutomation.update_channel!(ctx.channel, %{key_header: "X-Request-Key"}, ctx.opts)
      assert StepType.repeat(ctx.step, ctx.site.id) == :keyed
      assert StepType.repeat(ctx.step) == :unsafe

      run = start_run!(%{workflow_id: ctx.workflow.id}, ctx.opts)
      drain()
      assert_received {:called, [key]}

      [wait] = Enum.filter(MishkaAutomation.list_waits!(ctx.opts), &(&1.run_id == run.id))
      assert wait.purpose == :retry

      wait
      |> Ash.Changeset.for_update(:expire, %{},
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}},
        authorize?: false
      )
      |> Ash.update!()

      drain()
      assert_received {:called, [^key]}
    end
  end

  @tag :capture_log
  test "a channel the site does not have fails the step once, with a sentence", ctx do
    stub_net(fn _conn -> flunk("a missing channel sent a message") end)
    workflow = workflow!(ctx, %{"channel" => "custom.night-pager", "text" => "Deploy done"})

    {run, step} = run!(ctx, workflow, %{})

    assert run.state == :failed
    assert step.error =~ "no such channel"
  end

  test "the builder offers the site's channels by name, and the step is a Message", ctx do
    [channel | rest] = SendMessage.setup_keys(%{site_id: ctx.site.id, actor: ctx.admin})

    assert channel[:name] == :channel
    assert channel[:mode] == :search
    assert channel[:options] == [{"Team pager", "custom.team-pager"}]
    assert Enum.map(rest, & &1[:name]) == [:to, :subject, :text]

    assert SendMessage.setup_keys(%{site_id: nil, actor: ctx.admin})
           |> hd()
           |> Keyword.get(:options) == []

    assert MishkaAutomation.StepFamily.Messages.member?(%{key: "cms.send_message"})
  end
end
