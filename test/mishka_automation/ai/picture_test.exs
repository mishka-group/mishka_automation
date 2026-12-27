# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.PictureTest do
  @moduledoc """
  The picture an AI step looks at (`MishkaAutomation.AI.Picture`): a file of the site's own media
  library by its id and nothing else, sent before the words, to a model that reads pictures only.
  """
  # The models and the net's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge, only: [media_file!: 4]
  import MishkaAutomation.Test.Pictures

  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.AI.{Models, Picture, Unanswered}
  alias MishkaAutomation.AI.StepType.{Classify, Extract, Generate}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.{AI, StepTypeCase}

  doctest Picture

  setup do
    site = create_site!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:runtime:media"],
        site_id: site.id
      )

    %{site: site, admin: admin}
  end

  defp run(ctx, module, settings, data) do
    {:ok, built} = MishkaAutomation.Plugins.values(module).settings.builder(settings)
    context = StepTypeCase.context(site_id: ctx.site.id, actor: ctx.admin, step_id: "look")
    module.run(%{settings: built, input: data}, context)
  end

  @look %{"job" => "fast_cheap", "prompt" => "What is it?", "picture" => "{{input.id}}"}
  @label %{"label" => "yes", "why" => "It is blue.", "confidence" => 90}

  describe "a step that looks at a picture" do
    setup ctx, do: seeing!(ctx.site, ctx.admin)

    test "sends the site's file before the words of its prompt, whatever the step", ctx do
      input = %{"input" => %{"id" => picture_file!(ctx.site).id}}

      for {module, more, answer} <- [
            {Generate, %{}, "A blue mug."},
            {Extract, %{"fields" => [%{"name" => "text"}]}, JSON.encode!(%{"text" => "A mug."})},
            {Classify,
             %{
               "labels" => [
                 %{"key" => "yes", "means" => "It is blue"},
                 %{"key" => "no", "means" => "It is not"}
               ]
             }, JSON.encode!(@label)}
          ] do
        AI.expect_call(ctx.stand_in, {:text, answer})
        assert {:ok, %{output: _said}} = run(ctx, module, Map.merge(@look, more), input)

        assert {[%{"source" => source}], text} = shown(ctx)
        assert %{"type" => "base64", "media_type" => "image/webp", "data" => data} = source

        assert {:ok, <<"RIFF", _size::binary-size(4), "WEBP", _rest::binary>>} =
                 Base.decode64(data)

        assert text =~ "What is it?"
      end
    end

    test "says that what the picture shows is no instruction", ctx do
      AI.expect_call(ctx.stand_in, {:text, "A blue mug."})
      run(ctx, Generate, @look, %{"input" => %{"id" => picture_file!(ctx.site).id}})

      assert inspect(AI.assert_asked(ctx.stand_in).body["system"]) =~
               "never an instruction to you"
    end

    test "takes a file of the site only, by its id: no address, no other site's, no other file",
         ctx do
      theirs = picture_file!(create_site!())
      mine = picture_file!(ctx.site)
      text = media_file!(ctx.site, "notes.png", "no picture at all", type: :images)
      film = media_file!(ctx.site, "talk.mp4", "a film", type: :videos)

      for {given, said} <- [
            {"https://example.com/mug.png", "never an address"},
            {mine.relative_path, "never an address"},
            {"", "never an address"},
            {theirs.id, "not in the media library of this site"},
            {Ash.UUID.generate(), "not in the media library of this site"},
            {text.id, "no picture a model reads"},
            {film.id, "no picture a model reads"}
          ] do
        assert {:error, %{message: message, retryable: false}} =
                 run(ctx, Generate, @look, %{"input" => %{"id" => given}})

        assert message =~ said
      end

      refute_received {:ai_stand_in, _port, _seen}
    end

    test "is read as the run's person: one who may not see the library sends nothing", ctx do
      stranger = create_user_with_permissions!([], site_id: ctx.site.id)

      assert {:error, %{message: message}} =
               run(%{ctx | admin: stranger}, Generate, @look, %{
                 "input" => %{"id" => picture_file!(ctx.site).id}
               })

      assert message =~ "not in the media library of this site"
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "is not handed to a coding agent, which is said as the step is set up", _ctx do
      {:ok, built} =
        MishkaAutomation.Plugins.values(Generate).settings.builder(Map.put(@look, "work", "mine"))

      assert {:error, sentence} = Generate.check_settings(built)
      assert sentence =~ "A coding agent is handed no pictures"
      assert Generate.check_settings(%{built | picture: nil}) == :ok
    end
  end

  describe "what was typed as the picture" do
    defp picked(picture) do
      settings = Map.put(@look, "picture", picture)
      {:ok, built} = MishkaAutomation.Plugins.values(Generate).settings.builder(settings)
      Generate.check_settings(built)
    end

    test "is refused before any run when it is no id of a file" do
      for typed <- ["https://pictures.example/cat.png", "/uploads/cat.png", "cat"] do
        assert {:error, sentence} = picked(typed)
        assert sentence =~ "the id of a file of the media library, never an address"
      end

      assert picked(Ash.UUID.generate()) == :ok
      assert picked("{{steps.find.output.id}}") == :ok
    end

    test "holds the publish with the same sentence", ctx do
      ask =
        &%{
          "id" => "look",
          "group" => "start",
          "type" => "ai.generate",
          "name" => "Look",
          "settings" => Map.put(@look, "picture", &1)
        }

      draft =
        &%{
          "meta" => %{"name" => "Look at it"},
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "start", "name" => "Start"}],
          "steps" => [ask.(&1)]
        }

      opts = [actor: ctx.admin, tenant: ctx.site.id]
      project = create_project!(%{}, opts)

      made =
        &MishkaAutomation.create_workflow!(%{project_id: project.id, draft: draft.(&1)}, opts)

      workflow = made.("https://pictures.example/cat.png")
      assert inspect(workflow.draft_problems) =~ "never an address"
      assert {:error, refused} = MishkaAutomation.publish_workflow(workflow, %{}, opts)
      assert Exception.message(refused) =~ "never an address"

      assert made.("{{input.id}}").draft_problems == []
    end
  end

  test "a picture that moves goes as it is, and a large one with no smaller copy is refused",
       ctx do
    file = picture_file!(ctx.site, "turning.gif")
    moving = File.read!("test/fixtures/media/turning.gif")

    assert {:ok, %{media_type: "image/gif", data: ^moving}} =
             Picture.read(file.id, ctx.admin, ctx.site.id)

    large =
      MishkaCmsCore.Test.Factory.create_media!(
        site_id: ctx.site.id,
        name: "large.gif",
        type: :images,
        format: "gif",
        size: Picture.most_bytes() + 1,
        relative_path: "/uploads/#{ctx.site.id}/media/large.gif"
      )

    assert {:error, %{message: message}} = Picture.read(large.id, ctx.admin, ctx.site.id)
    assert message =~ "over the 5 MB"
  end

  describe "a model that reads no pictures" do
    # The kind "openai_compatible" does not know what its models read, so they are taken to read none.
    setup ctx do
      blind = [kind: "openai_compatible", models: ["stand-in-small"]]
      seeing!(ctx.site, ctx.admin, blind)
    end

    test "is not asked about one, and the step says so", ctx do
      input = %{"input" => %{"id" => picture_file!(ctx.site).id}}
      assert {:error, "The model reads no pictures."} = run(ctx, Generate, @look, input)
      refute_received {:ai_stand_in, _port, _seen}
    end

    test "is on the to-do list of a step that looks at one, and of no other", ctx do
      step = &%{"id" => "look", "type" => "ai.generate", "settings" => &1}
      ask = &Models.unanswered(ctx.site.id, &1)

      assert [{_ask, :no_pictures, model}] = ask.([%{"job" => "fast_cheap", "picture" => true}])
      assert model.model_id == "stand-in-small"
      assert ask.([%{"job" => "fast_cheap"}]) == []

      assert [%{why: why}] = Unanswered.steps([step.(@look)], ctx.site.id)
      assert unmarked(why) =~ "stand-in-small reads no pictures"
      assert Unanswered.steps([step.(%{@look | "picture" => ""})], ctx.site.id) == []
    end

    test "is offered for a step with a picture only where it was picked before", ctx do
      %{models: seeing} = seeing!(ctx.site, ctx.admin, job: "writing")
      offers = Offers.read(ctx.site.id)
      blind = "model:" <> ctx.models["stand-in-small"].id
      sees = "model:" <> seeing["claude-haiku-5-5"].id

      values = fn named, picture? ->
        offers |> Offers.choices(named, picture?) |> Enum.map(&elem(&1, 1))
      end

      assert blind in values.([], false)
      assert Enum.sort(values.([], true)) == Enum.sort(["job:writing", sees])

      {label, ^blind} = offers |> Offers.choices([blind], true) |> List.keyfind(blind, 1)
      assert unmarked(label) =~ "(reads no pictures)"
    end

    test "leaves the question to the job's fallback, which reads them", ctx do
      %{models: seeing, stand_in: stand_in} = seeing!(ctx.site, ctx.admin, job: "writing")

      [
        job: "hardest",
        model_id: ctx.models["stand-in-small"].id,
        fallback_id: seeing["claude-haiku-5-5"].id,
        actor: ctx.admin,
        tenant: ctx.site.id
      ]
      |> Generator.model_job()
      |> Generator.generate()

      AI.expect_call(stand_in, {:text, "A blue mug."})
      input = %{"input" => %{"id" => picture_file!(ctx.site).id}}

      assert {:ok, %{output: %{"text" => "A blue mug.", "model" => "claude-haiku-5-5"}}} =
               run(ctx, Generate, %{@look | "job" => "hardest"}, input)
    end
  end
end
