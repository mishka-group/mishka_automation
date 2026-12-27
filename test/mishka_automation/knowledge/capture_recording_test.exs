# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.CaptureRecordingTest do
  @moduledoc """
  A recording kept in Capture (#316) is written out by the site's model for voice notes before it is
  kept: the note holds the words, the step says the minutes, and what looks private in them waits
  for a person. With no model it is refused, and each way the call ends without words fails the
  capture with its sentence and makes no note. The provider is the stand-in over real TCP.
  """
  # The core's settings, where a site's pick is kept, are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.Spend, only: [budget!: 2, usage!: 2]

  require Ash.Query

  alias MishkaAutomation.AI.Hooks.KnowledgeParsers
  alias MishkaAutomation.Knowledge.{Capture, Source, VoiceModel}
  alias MishkaAutomation.{KnowledgeNote, KnowledgeNoteVersion, Usage}
  alias MishkaAutomation.Test.AIStandIn

  @no_model "Set a model for voice notes in Settings, Knowledge, to keep a recording."

  setup :automation_site

  setup ctx do
    stand_in = AIStandIn.start!()

    provider =
      on_provider!(ctx.site,
        actor: ctx.admin,
        kind: "openai",
        base_url: stand_in.url <> "/v1",
        keys: ["sk-test-voices"]
      )

    recording = media_file!(ctx.site, "planning.m4a", recording(2))
    %{stand_in: stand_in, provider: provider, recording: recording}
  end

  defp captured!(ctx, turn) do
    AIStandIn.add!(ctx.stand_in, [turn])
    capture!("file", %{media_id: ctx.recording.id}, ctx.admin)
  end

  defp note(capture),
    do: Ash.get!(KnowledgeNote, capture.note_id, tenant: capture.site_id, authorize?: false)

  defp text(note) do
    KnowledgeNoteVersion
    |> Ash.Query.filter(note_id == ^note.id)
    |> Ash.read_one!(tenant: note.site_id, authorize?: false)
    |> Map.fetch!(:text)
  end

  defp said(capture, key),
    do:
      capture
      |> Capture.shown(nil)
      |> Enum.find(&(&1.key == key))
      |> Map.fetch!(:said)
      |> unmarked()

  test "is a note of its words, and the step says its minutes", ctx do
    voice_model!(ctx.site, ctx.provider, price_minute: "0.0045")
    turn = {:transcript, "The new store opens in March.\n\nAna writes the page.", seconds: 720}
    capture = captured!(ctx, turn)

    assert %{state: :asking, kind: :file} = capture
    assert capture.title == ctx.recording.name
    assert said(capture, "fetch") == "Written out, 12 minutes"

    note = note(capture)
    assert text(note) == "The new store opens in March.\n\nAna writes the page."
    assert note.source == ctx.recording.name
    assert [usage] = Ash.read!(Usage, tenant: ctx.site.id, authorize?: false)
    assert %{seconds: 720, job: "knowledge.transcribe", person_id: person} = usage
    assert person == ctx.admin.id
  end

  test "under a minute reads as one", ctx do
    voice_model!(ctx.site, ctx.provider)

    assert ctx |> captured!({:transcript, "Hello Ana."}) |> said("fetch") ==
             "Written out, 1 minute"
  end

  test "with no model for voice notes is refused, sends nothing and makes no note", ctx do
    capture = capture!("file", %{media_id: ctx.recording.id}, ctx.admin)
    assert {capture.state, capture.note_id, capture.failure} == {:failed, nil, @no_model}
    refute_received {:ai_stand_in, _port, _request}
  end

  test "with the AI part's parser stopped, a recording is refused and Settings offers no model",
       ctx do
    voice_model!(ctx.site, ctx.provider)
    {:ok, _stopped} = MishkaInstaller.Event.Event.stop(:name, KnowledgeParsers, false)
    on_exit(fn -> MishkaInstaller.Event.Event.enable(KnowledgeParsers, false) end)

    assert {VoiceModel.parser(), VoiceModel.site(ctx.site.id)} == {nil, nil}
    capture = capture!("file", %{media_id: ctx.recording.id}, ctx.admin)

    assert capture.failure ==
             "A recording cannot be kept yet. Paste what is said in it as a text."

    refute_received {:ai_stand_in, _port, _request}
  end

  test "what a file's name and size say already is said before it is stored", ctx do
    takes = &Source.File.takes(&1, &2, ctx.site.id)
    assert takes.("note.wav", 1_000) == {:error, @no_model}
    voice_model!(ctx.site, ctx.provider)

    assert takes.("note.wav", 1_000) == :ok
    assert takes.("Plan.MD", 1_000) == :ok
    assert takes.("plan.md", 20_000_001) == {:error, "A file can be at most 20 MB."}
    assert {:error, "A file can be a PDF" <> _kinds} = takes.("plan.docx", 1_000)

    {:ok, _stopped} = MishkaInstaller.Event.Event.stop(:name, KnowledgeParsers, false)
    on_exit(fn -> MishkaInstaller.Event.Event.enable(KnowledgeParsers, false) end)
    assert {:error, "A recording cannot be kept yet." <> _instead} = takes.("note.wav", 1_000)
    refute_received {:ai_stand_in, _port, _request}
  end

  test "a phone number said in it waits for a person, as in any text", ctx do
    voice_model!(ctx.site, ctx.provider)
    capture = captured!(ctx, {:transcript, "Call Ana on +49 30 901820 about the page."})
    assert note(capture).held_reason =~ "It looks private"

    {:ok, saved} = Capture.place(capture, :personal, ctx.admin)
    assert %{state: :fresh, held_reason: nil} = note(saved)
  end

  test "a refusal, a slow down, a held budget and silence end it with their sentence and no note",
       ctx do
    voice_model!(ctx.site, ctx.provider, price_minute: "1")

    for {turn, sentence} <- [
          {{:status, 400, [], "Audio file might be corrupted."},
           "The provider answered 400: Audio file might be corrupted."},
          {{:status, 429}, "The provider asked to slow down."},
          {{:transcript, ""},
           "No words were heard in this recording. It stays in the media library."}
        ] do
      capture = captured!(ctx, turn)
      assert {capture.state, capture.note_id} == {:failed, nil}
      assert unmarked(capture.failure) == sentence
    end

    budget!(ctx.site, cap: 100)
    usage!(ctx.site, cost: "100")
    capture = capture!("file", %{media_id: ctx.recording.id}, ctx.admin)
    assert {capture.state, capture.note_id} == {:failed, nil}
    assert capture.failure =~ "Held: "
  end

  test "Add a note, which waits for the answer, sends a person to Capture", ctx do
    voice_model!(ctx.site, ctx.provider)
    context = %{actor: ctx.admin, site_id: ctx.site.id}

    assert Capture.read("file", %{media_id: ctx.recording.id}, context) ==
             {:error, "Keep a recording with Capture, where it is written out."}

    AIStandIn.add!(ctx.stand_in, [{:transcript, "Kept.", seconds: 30}])
    person = %{actor_id: ctx.admin.id, started_by_kind: :person}

    assert {:ok, %{text: "Kept.", seconds: 30}} =
             Capture.read(
               "file",
               %{media_id: ctx.recording.id},
               Map.put(context, :write_out, person)
             )
  end
end
