# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.VoiceNoteTest do
  @moduledoc """
  A blog's planning call (#316), through the real doors: its keeper turns on a model for voice
  notes in Settings, uploads the recording in Capture, reads "Written out, 12 minutes", keeps it
  and finds the note by a word that was said. A second site, with no model of its own, is told to
  set one, sends nothing, and finds nothing of the first.

  The provider is the stand-in (`MishkaAutomation.Test.AIStandIn`), so no recording leaves the
  test. It serves `localhost`, so this module runs on its own.
  """
  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, except: [note!: 1, note!: 2]

  alias MishkaAutomation.Knowledge.VoiceModel
  alias MishkaAutomation.{KnowledgeCapture, KnowledgeNote, Usage}
  alias MishkaAutomation.Test.{AIStandIn, KnowledgePageCase}

  @recording "test/support/fixtures/knowledge/recordings/tone.m4a"
  @settings "/admin/dashboard/automation/settings?section=knowledge"
  @said "We launch the spring catalogue on Tuesday.\n\nAna writes the page, and Tom asks the printer."

  setup ctx do
    keeper =
      create_user_with_permissions!(
        KnowledgePageCase.admin_permissions() ++
          ["admin:dashboard:automation:*", "admin:dashboard:runtime:media"],
        site_id: ctx.site.id
      )

    stand_in = AIStandIn.start!([{:transcript, @said, seconds: 712}])

    on_provider!(ctx.site,
      actor: keeper,
      kind: "openai",
      base_url: stand_in.url <> "/v1",
      keys: ["sk-test-voice"]
    )

    on_exit(fn -> MishkaCmsCore.Settings.put(VoiceModel.key(), %{}, site_id: ctx.site.id) end)
    %{keeper: keeper, keeper_conn: log_in(build_conn_for_host(), keeper)}
  end

  defp turned_on!(conn) do
    {:ok, view, _html} = live(conn, @settings)
    render_async(view)
    view |> element("[data-testid=settings-knowledge-voice-turn-on]") |> render_click()

    view
    |> element("#knowledge-voice-1-form")
    |> render_submit(%{
      "form" => %{
        "provider" => "openai",
        "model" => "gpt-transcribe",
        "price_minute" => "0.0045"
      }
    })

    render_async(view)
  end

  defp uploaded!(conn) do
    {:ok, view, _html} = open_knowledge(conn)
    form = form(view, "[id^=knowledge-capture-form] form")
    render_change(form, %{"form" => %{"source" => "file"}})

    view
    |> file_input("#knowledge-capture-form-0-form", :upload_knowledge_capture_form_0, [
      %{name: "planning.mp4", content: File.read!(@recording), type: "video/mp4"}
    ])
    |> render_upload("planning.mp4")

    render_submit(form, %{"form" => %{"source" => "file"}})
    run_captures!()
    render_async(view)
    view
  end

  test "a recording of the blog is uploaded, written out, and found by a word that was said",
       ctx do
    turned_on!(ctx.keeper_conn)
    view = uploaded!(ctx.keeper_conn)
    assert view |> render() |> unmarked() =~ "Written out, 12 minutes"

    view
    |> element("[data-testid=knowledge-capture-place][data-place=personal]")
    |> render_click()

    index!(ctx.site)
    assert [note] = Ash.read!(KnowledgeNote, tenant: ctx.site.id, authorize?: false)
    ctx.keeper |> search("who asks the printer") |> assert_found(note)

    assert [usage] = Ash.read!(Usage, tenant: ctx.site.id, authorize?: false)
    assert %{job: "knowledge.transcribe", seconds: 712, started_by_kind: :person} = usage
    assert Decimal.equal?(usage.cost, Decimal.new("0.0534"))

    other = create_site!()
    stranger = reader(other, permissions: ["admin:dashboard:automation:*"])
    theirs = media_file!(other, "call.mp4", File.read!(@recording))
    capture = capture!("file", %{media_id: theirs.id}, stranger)

    assert %{state: :failed, note_id: nil} = capture

    assert capture.failure ==
             "Set a model for voice notes in Settings, Knowledge, to keep a recording."

    assert [_one] = Ash.read!(KnowledgeCapture, tenant: other.id, authorize?: false)
    stranger |> search("who asks the printer") |> refute_found(note)
    assert Ash.read!(Usage, tenant: other.id, authorize?: false) == []

    assert_received {:ai_stand_in, _port, %{body: %{"file" => %{data: data}}}}
    assert data == File.read!(@recording)
    refute_received {:ai_stand_in, _port, _another}
  end
end
