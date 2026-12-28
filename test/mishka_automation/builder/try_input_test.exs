# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.TryInputTest do
  @moduledoc """
  What the boxes of "Try the draft in the sandbox" open with: the newest record of the site for an
  event that hands one, what the last run was started with, or an example, each under its name in
  words; a template's sample is the whole call of its webhook, of the repository the person named; and
  never a record the person may not read.
  """

  # `BlogDesk.install!/0` adds the blog to the node.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Builder.TryInput
  alias MishkaAutomation.Helpers.RunStart
  alias MishkaAutomation.Template
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomation.Triggers.Events
  alias MishkaAutomationWeb.Workflow.Actions

  setup :automation_site

  defp draft(trigger, message),
    do: %{
      "triggers" => [trigger],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "say",
          "group" => "main",
          "type" => "flow.log",
          "name" => "Say",
          "settings" => %{"message" => message}
        }
      ]
    }

  defp event(key), do: %{"type" => "event", "settings" => %{"event" => key}}
  defp who(ctx, more \\ %{}), do: Map.merge(%{site_id: ctx.site.id, actor: ctx.admin}, more)

  describe "an event of a blog post" do
    setup ctx do
      :ok = BlogDesk.install!()
      permissions = ["admin:dashboard:automation:*", "admin:dashboard:blog:post"]
      writer = create_user_with_permissions!(permissions, site_id: ctx.site.id)
      at = &DateTime.add(DateTime.utc_now(), &1, :day)

      old = BlogDesk.post!(ctx.site.id, %{title: "An old post", published_at: at.(-9)})
      new = BlogDesk.post!(ctx.site.id, %{title: "The newest post", published_at: at.(-1)})
      BlogDesk.post!(ctx.site.id, %{title: "A draft", status: :draft, published_at: nil})
      BlogDesk.post!(create_site!().id, %{title: "Of another site"})

      %{ctx | admin: writer} |> Map.merge(%{old: old, new: new})
    end

    test "opens on the newest one that was published, with what the steps read of it", ctx do
      draft = draft(event("blog:post:published"), "{{input.post.id}}: {{input.post.title}}")
      filled = TryInput.fill(draft, nil, who(ctx))

      assert filled.input_given == %{
               "post" => %{"id" => ctx.new.id, "title" => "The newest post"}
             }

      assert filled.records == [{"The newest post", ctx.new.id}, {"An old post", ctx.old.id}]
      assert %{record: id, filled: :record} = filled
      assert id == ctx.new.id
      assert [%{name: "post", kind: :lines, label: label}] = filled.input_rows
      assert unmarked(label) == "Blog post: id, title"

      state = %{defaults: filled, current_user: ctx.admin}
      form = %{"record" => ctx.old.id, "input" => filled.input, "reason" => "Why"}
      picked = TryInput.picked(%{"_target" => ["form", "record"], "form" => form}, state)

      assert %{"reason" => "Why", "input" => %{"post" => post}} = picked["form"]
      assert JSON.decode!(post) == %{"id" => ctx.old.id, "title" => "An old post"}

      typed = %{"_target" => ["form", "input", "post"], "form" => form}
      assert TryInput.picked(typed, state) == typed
    end

    test "that hands the post itself fills its fields one by one", ctx do
      draft = draft(event("blog:blog_post:after_publish"), "{{input.id}} {{input.nothing}}")
      filled = TryInput.fill(draft, nil, who(ctx))

      # Seeded in this order, so the draft is the newest one made.
      [%{title: "A draft", id: id}] =
        Enum.filter(BlogDesk.posts(ctx.site.id), &(&1.title == "A draft"))

      assert %{"id" => ^id, "nothing" => "An example"} = plain(filled.input)
      assert Enum.map(filled.input_rows, &unmarked(&1.label)) == ["Blog post: id", "Nothing"]
    end

    test "offers no post to somebody who may not read them", ctx do
      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      draft = draft(event("blog:post:published"), "{{input.post.title}}")

      assert %{records: [], record: nil, filled: :made, input_given: given} =
               TryInput.fill(draft, nil, who(ctx, %{actor: stranger}))

      assert plain(given["post"]) == %{"title" => "An example"}
    end

    test "the record of an event is known by its resource or by whose event it says it is" do
      assert Events.record("blog:post:published") == {BlogDesk.BlogPost, ["post"]}
      assert Events.record("blog:blog_post:after_publish") == {BlogDesk.BlogPost, []}
      assert Events.record("blog:nothing:happened") == nil
      assert Events.record(nil) == nil
    end
  end

  test "a webhook opens with what its last run was started with, less a secret", ctx do
    webhook = %{"type" => "webhook", "settings" => %{"verify" => "none"}}
    draft = draft(webhook, "{{input.ticket}} {{input.api_token}} {{input.count}}")

    workflow =
      published_workflow!(%{name: "Tickets", project_id: ctx.project.id, draft: draft}, opts(ctx))

    given = %{"ticket" => "T-7", "api_token" => "hush-hush", "more" => 1}
    start_run!(%{workflow_id: workflow.id, input: given}, opts(ctx))

    filled = TryInput.fill(draft, nil, who(ctx, %{workflow_id: workflow.id}))
    assert %{"ticket" => "T-7", "count" => 1, "api_token" => token} = filled.input_given
    assert unmarked(token) == "An example"
    assert filled.filled == :run
  end

  test "with a shape, a needed value gets an example its type takes and an optional one stays empty",
       ctx do
    types = ~w(string text integer float boolean date datetime select multi_select group list)
    choice = [%{"value" => "a", "label" => "A"}]
    inner = [%{"name" => "city", "label" => "City", "type" => "string", "required" => true}]

    needed =
      for type <- types do
        %{"name" => "a_#{type}", "label" => "A", "type" => type, "required" => true}
        |> Map.merge(if type =~ "select", do: %{"options" => choice}, else: %{})
        |> Map.merge(if type in ~w(group list), do: %{"fields" => inner}, else: %{})
      end

    formats =
      for format <- MishkaAutomation.Schema.Field.formats() -- ["file"],
          do: %{
            "name" => format,
            "label" => format,
            "type" => "string",
            "format" => format,
            "required" => true
          }

    note = %{"name" => "note", "label" => "Note", "type" => "string"}
    shape = %{"fields" => [note | needed ++ formats]}
    {:ok, built} = MishkaAutomation.Schema.builder(shape)

    filled = TryInput.fill(draft(%{"type" => "manual"}, "Hello"), shape, who(ctx))
    refute is_map_key(filled.input, "note")
    assert map_size(filled.input) == length(needed ++ formats)

    # As the form sends it, each box a text.
    assert {:ok, _input} = MishkaAutomation.Schema.cast(built, filled.input)
  end

  test "a draft whose steps read nothing asks for nothing", ctx do
    filled = TryInput.fill(draft(%{"type" => "manual"}, "Hello"), nil, who(ctx))
    assert %{filled: :nothing, input: input, input_rows: [%{optional?: true}]} = filled
    assert input == %{}
    assert unmarked(TryInput.said(%{defaults: filled})) =~ "may stay empty"
  end

  describe "a template that hears a webhook" do
    @call %{
      "action" => "opened",
      "issue" => %{"number" => 12, "title" => "The cart loses its lines on a reload"},
      "repository" => %{"full_name" => "octo-org/site"}
    }

    setup ctx do
      workflow =
        MishkaAutomation.create_from_template!(
          "check_issues",
          %{answers: %{"repo" => "octo-org/site", "approver" => "role:publisher"}},
          opts(ctx)
        )

      %{draft: workflow.draft, workflow: workflow}
    end

    test "opens on the whole call of its sample, with the repository the person named", ctx do
      filled = TryInput.fill(ctx.draft, nil, who(ctx, %{workflow_id: ctx.workflow.id}))
      assert {filled.input_given, filled.filled} == {@call, :template}
      assert Enum.map(filled.input_rows, & &1.name) == ~w(action issue repository)

      # What the form sends of boxes nobody changed is the call itself.
      assert RunStart.sent(%{"input" => filled.input}, filled) == %{"input" => @call}
    end

    test "asks its other start for what the steps on that line read, and for nothing of the call",
         ctx do
      filled = TryInput.fill(ctx.draft, nil, who(ctx, %{start_key: "all_the_same"}))
      assert %{input_given: %{"held" => %{"number" => 1}}, input_rows: [%{name: "held"}]} = filled
    end

    test "opens so where its page runs it too, but not once it is live", ctx do
      workflow = Ash.load!(ctx.workflow, :live_version, opts(ctx))
      assert %{sandbox: true, input_given: @call} = Actions.run_defaults(workflow)

      webhook = %{"type" => "webhook", "settings" => %{"verify" => "none"}}
      draft = webhook |> draft("{{input}}") |> Map.put("metadata", %{"sample" => @call})
      attrs = %{name: "Calls", project_id: ctx.project.id, draft: draft}
      live = attrs |> published_workflow!(opts(ctx)) |> Ash.load!(:live_version, opts(ctx))
      assert %{sandbox: false, input_given: given, input_rows: rows} = Actions.run_defaults(live)
      assert given == %{}
      assert Enum.map(rows, & &1.name) == ~w(action issue repository)
    end
  end

  test "each template of a repository tries with the one the person named", ctx do
    BlogDesk.install!()

    heard =
      for entry <- Template.list(%{site_id: ctx.site.id, actor: ctx.admin}),
          Enum.any?(entry.needs, &(&1[:name] == "GitHub")),
          %{"type" => "webhook"} <- [hd(draft_of(entry)["triggers"])] do
        {:ok, answers} = Template.answers(entry, %{"repo" => "octo-org/site"})
        sample = Template.sample_input(entry, answers)
        assert {entry.key, sample["repository"]} == {entry.key, %{"full_name" => "octo-org/site"}}
        entry.key
      end

    assert "check_issues" in heard
    assert "review_pull" in heard
  end

  defp draft_of(entry) do
    {:ok, answers} = Template.answers(entry, %{})
    Template.draft(entry, answers)
  end

  defp plain(values), do: Map.new(values, fn {name, value} -> {name, unmarked(value)} end)
end
