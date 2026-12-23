# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.CapturedNoteRecordedTest do
  @moduledoc """
  The summary and tags of a captured note (#312) as a real model answers them: OpenCode Go's
  `deepseek-v4.1-flash`, on ordinary texts (a web page with its menu and cookie notice, a file, a
  chat message, and one in Arabic).

  Every run replays `test/fixtures/ai/opencode_go/anthropic/captured_*.json` through the stand-in
  provider, with no key and no network. A recording run (`MISHKA_AI_RECORD=1`,
  `MISHKA_AI_TEST_ENV` naming the env file outside the repository) asks each once and writes its
  fixture again, scrubbed, stopped at $0.05.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge.Capture
  alias MishkaAutomation.KnowledgeNote
  alias MishkaAutomation.Test.{AI, AIStandIn, GoGateway}

  @fixtures "test/fixtures/ai/opencode_go/anthropic"

  setup_all do
    if AI.recording?(), do: AIStandIn.real_budget(0.05)
    :ok
  end

  setup :automation_site

  defp captured!(ctx, fixture, source, input) do
    plug_in("automation:models", GoGateway.Models)
    key = (AI.recording?() && AI.real_env()["OPENCODE_API_KEY"]) || "sk-test-recorded"
    turn = AI.recorded("OPENCODE_BASE_URL", "OPENCODE_API_KEY", Path.join(@fixtures, fixture))

    [turn]
    |> AI.stand_in!()
    |> AI.provider!(
      opts(ctx) ++
        [
          kind: "test.opencode_go",
          wire: :anthropic,
          keys: [key],
          models: ["deepseek-v4.1-flash"],
          session_header: "x-opencode-session",
          fallback: false,
          effort: :low
        ]
    )

    capture = capture!(source, input, ctx.admin)

    assert ["Summary by the model", "Tagged by the model: " <> _tags] =
             capture |> Capture.shown(nil) |> Enum.slice(1, 2) |> Enum.map(&unmarked(&1.said))

    note = Ash.get!(KnowledgeNote, capture.note_id, tenant: ctx.site.id, authorize?: false)
    assert String.length(note.summary) in 20..600
    note
  end

  test "a web page: what changed, not its cookie notice", ctx do
    serve_page("""
    <html><head><title>Return rules</title></head><body>
    <main><p>We use cookies to improve this site. Accept all or choose your settings.</p>
    <h1>New return rules</h1>
    <p>From the first of March our shops may send parcels back within 30 days instead of 14.
    Returned parcels go to the new warehouse in Leeds. The label is free for orders above 50 pounds,
    and money is paid back within a week after the parcel arrives.</p></main></body></html>
    """)

    note = captured!(ctx, "captured_page.json", "link", %{url: "https://supplier.example.com/r"})
    assert note.summary =~ "30"
    refute note.summary =~ ~r/cookie/i
    assert ["supplier.example.com", _tag | _more] = note.tags
  end

  test "a longer text with headings", ctx do
    text = """
    # Release checklist

    Run the whole test suite before a release. Write the changelog in plain words.

    ## The day itself

    Tag the last commit of the main branch, wait until the build is green, then tell the forum.
    A release never goes out on a Friday, since nobody watches it over the weekend.
    """

    note = captured!(ctx, "captured_text.json", "text", %{text: text})
    assert note.summary =~ ~r/release/i
    assert Enum.all?(note.tags, &(&1 == String.downcase(&1)))
  end

  test "a chat message", ctx do
    text = "Reminder for the shop: blue mugs are back in stock, and we ship them on Mondays only."
    note = captured!(ctx, "captured_chat.json", "chat_message", %{text: text, from: "Newsroom"})
    assert note.summary =~ ~r/mug/i
  end

  test "an Arabic text is summed up in Arabic", ctx do
    text =
      "يفتح المتجر من الأحد إلى الخميس من التاسعة صباحا حتى السادسة مساء. " <>
        "التوصيل داخل دبي مجاني للطلبات فوق مئة درهم ويصل الطلب خلال يومين."

    note = captured!(ctx, "captured_arabic.json", "text", %{text: text})
    assert note.summary =~ ~r/\p{Arabic}/u
    refute note.summary =~ ~r/[a-z]{4}/
  end
end
