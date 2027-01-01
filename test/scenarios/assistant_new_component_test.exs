# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.AssistantNewComponentTest do
  @moduledoc """
  Nobody gets a component they did not say yes to (#412): the page editor's assistant asks on a card that
  holds the markup; a yes makes it and the answer places it in the draft, a no makes nothing. One that is
  there is never changed, code never comes with one, and what would fail is refused before anybody is asked.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.AI.Assistant
  alias MishkaAutomation.AI.Assistant.Card
  alias MishkaAutomation.{AssistantMessage, Tools, Wait}
  alias MishkaAutomation.Builder.NewComponent
  alias MishkaAutomation.Hub.{Caller, Catalog}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{AI, AssistantPage}
  alias MishkaCmsBuilder.EditorSession
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Runtime.Authoring.Tree.Serializer
  alias MishkaCmsCore.Runtime.Compilers.LiveViewCompiler
  alias MishkaCmsCore.Runtime.{Component, LiveViewHelpers, Page}

  @rights ["admin:dashboard:runtime:page", "admin:dashboard:runtime:component"]
  @hours %{
    "name" => "opening-hours",
    "description" => "When the shop is open.",
    "template" =>
      ~s|<section class="rounded-2xl p-6"><h3>{@title}</h3><p :if={@late}>Late on Friday</p><img :if={@image != ""} src={@image} alt="" /><p>{@times}</p></section>|,
    "attributes" => [
      %{"name" => "title", "default" => "Opening hours"},
      %{"name" => "late", "type" => "boolean"},
      %{"name" => "times", "needed" => true, "help" => "From when to when"},
      %{"name" => "image"}
    ]
  }

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    AI.provider!(stand_in, opts(ctx))
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    %{
      stand_in: stand_in,
      page: create_page!(site_id: ctx.site.id, template: ~s(<div id="root"><h1>Shop</h1></div>)),
      editor: create_user_with_permissions!(@rights, site_id: ctx.site.id)
    }
  end

  defp person(%{who: :master}), do: create_user_with_permissions!(["admin:dashboard:*"])
  defp person(ctx), do: ctx.editor

  defp makes(ctx, given),
    do: AI.expect_call(ctx.stand_in, {:tool_call, "components-add", %{"input" => given}})

  defp says(ctx, text), do: AI.expect_call(ctx.stand_in, {:text, text})

  defp asked!(ctx, document, person) do
    assert {:ok, answer} = Assistant.ask(document, "Make a component of our hours.", person)
    drain()
    again(ctx, answer)
  end

  defp again(ctx, %{run_id: run_id}), do: AssistantMessage.of_run(run_id, ctx.site.id)

  defp made(ctx, name) do
    Component
    |> Ash.Query.for_read(:get_any, %{}, authorize?: false)
    |> Ash.Query.filter(name == ^name and site_id == ^ctx.site.id)
    |> Ash.read!()
  end

  defp heex(document) do
    {:ok, session} = EditorSession.fetch(document.token)
    Serializer.serialize(session.tree)
  end

  defp ctx_of(ctx, person), do: %{actor: person, site_id: ctx.site.id}

  for who <- [:site_admin, :master] do
    @tag who: who
    test "a #{who} says yes to the markup they see, and the draft gets the component", ctx do
      person = person(ctx)
      document = AssistantPage.open_page!(ctx.page, person)
      makes(ctx, @hours)
      answer = asked!(ctx, document, person)

      assert %{card: %{decision: decision} = card, may?: true} = Card.read(answer, person)
      assert unmarked(card.title) =~ ~s(Make the component "opening-hours"?)
      assert decision["body"] =~ "When the shop is open."
      assert unmarked(decision["body"]) =~ "through its attributes"
      assert [%{"name" => "opening-hours"} = shown] = decision["components"]
      assert shown["template"] == @hours["template"]
      assert made(ctx, "opening-hours") == []

      call =
        ~s(<.component component_name="opening-hours" site="#{ctx.site.name}" title="We are open" times="Ten to six" />)

      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "builder-document-apply",
         %{
           "input" => %{
             "source" => "page",
             "id" => ctx.page.id,
             "label" => "The hours",
             "ops" => [%{"kind" => "insert", "index" => 0, "template" => call}]
           }
         }}
      )

      says(ctx, "The hours are on the page.")
      assert {:ok, _answered} = Card.answer(card, :yes, person)
      drain()

      assert [%Component{stateful: false, helpers: [], body: nil} = component] =
               made(ctx, "opening-hours")

      assert [example] = component.examples
      assert example =~ ~s(component_name="opening-hours")

      assert %{state: :done, tried: [], changed: [first | _more]} = again(ctx, answer)
      assert unmarked(first) =~ ~s(Made the component "opening-hours")
      assert heex(document) =~ "opening-hours"

      drawn =
        LiveViewHelpers.rendering_for(ctx.site.name, fn ->
          LiveViewCompiler.render_template(call)
        end)

      assert drawn =~ "We are open"
      assert drawn =~ "Ten to six"
      refute drawn =~ "Late on Friday"
      refute drawn =~ "<img"

      # What a visitor sees is as it was.
      live = Ash.get!(Page, ctx.page.id, action: :get_any, authorize?: false)
      refute live.template =~ "opening-hours"
    end
  end

  test "a no makes nothing", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    makes(ctx, @hours)
    answer = asked!(ctx, document, ctx.editor)
    says(ctx, "Then I leave it.")
    %{card: card} = Card.read(answer, ctx.editor)
    assert {:ok, _answered} = Card.answer(card, :no, ctx.editor)
    drain()

    assert made(ctx, "opening-hours") == []
    assert %{state: :stopped, changed: [], note: "" <> _who_said_no} = again(ctx, answer)
  end

  test "set to run alone by the site, it still asks", ctx do
    {:ok, _set} =
      StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of("components.add"), :alone)

    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    makes(ctx, @hours)
    answer = asked!(ctx, document, ctx.editor)

    assert %{card: %Wait{}} = Card.read(answer, ctx.editor)
    assert made(ctx, "opening-hours") == []
  end

  test "one that is there is refused before anybody is asked, and stays as it is", ctx do
    create_component!(site_id: ctx.site.id, name: "opening-hours", template: "<p>Ours</p>")
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    makes(ctx, @hours)
    says(ctx, "There is one already.")
    answer = asked!(ctx, document, ctx.editor)

    assert answer.state == :asks
    assert Card.read(answer, ctx.editor) == nil
    assert [%{template: "<p>Ours</p>"}] = made(ctx, "opening-hours")
    assert JSON.encode!(AI.assert_asked(ctx.stand_in).body) =~ "never changed from here"
  end

  test "a name taken while the card waited makes nothing, and the model reads why", ctx do
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    makes(ctx, @hours)
    answer = asked!(ctx, document, ctx.editor)
    AI.assert_asked(ctx.stand_in)
    create_component!(site_id: ctx.site.id, name: "opening-hours", template: "<p>Ours</p>")

    says(ctx, "There is one now.")
    %{card: card} = Card.read(answer, ctx.editor)
    assert {:ok, _answered} = Card.answer(card, :yes, ctx.editor)
    drain()

    assert [%{template: "<p>Ours</p>"}] = made(ctx, "opening-hours")
    assert JSON.encode!(AI.assert_asked(ctx.stand_in).body) =~ "never changed from here"
  end

  test "a picture and a link, called so by a small model, are texts of the component", ctx do
    attributes = [
      %{"name" => "name", "type" => "text", "needed" => true},
      %{"name" => "image", "type" => "image"},
      %{"name" => "href", "type" => "link"}
    ]

    template = ~s(<a href={@href}><img src={@image} alt={@name} />{@name}</a>)
    given = %{"name" => "team-member", "template" => template, "attributes" => attributes}
    document = AssistantPage.open_page!(ctx.page, ctx.editor)
    makes(ctx, Map.merge(@hours, given))
    answer = asked!(ctx, document, ctx.editor)

    assert %{card: %Wait{} = card} = Card.read(answer, ctx.editor)
    says(ctx, "It is made.")
    assert {:ok, _answered} = Card.answer(card, :yes, ctx.editor)
    drain()
    assert [%Component{attrs: attrs}] = made(ctx, "team-member")
    assert Enum.map(attrs, &to_string(&1.type)) == ~w(string string string)
  end

  describe "what a component is refused with" do
    setup ctx do
      create_component!(site_id: nil, name: "shared-card")
      {:ok, caller: ctx_of(ctx, ctx.editor)}
    end

    for {what, given, sentence} <- [
          {"the name of a shared one", %{"name" => "shared-card"}, "never changed from here"},
          {"a name that is none", %{"name" => "Opening Hours"}, "small letters"},
          {"a script", %{"template" => "<div><script>x()</script></div>"}, "script"},
          {"a slot", %{"template" => "<div>{render_slot(@inner_block)}</div>"}, "no slot"},
          {"Elixir", %{"template" => ~s|<p>{File.read!("/etc/hosts")}</p>|}, "File.read"},
          {"an event handler", %{"template" => ~s|<p onclick="x()">A</p>|}, "onclick"},
          {"an address of a picture", %{"template" => ~s(<img src="https://a.example/b.png" />)},
           "src={@image}"},
          {"a picture of the library",
           %{
             "template" =>
               ~s(<img src="media:0190b6a1-0000-7000-8000-000000000000" alt="A mug" />)
           }, "src={@image}"},
          {"itself",
           %{"template" => ~s(<div><.component component_name="opening-hours" /></div>)},
           "inside itself"},
          {"what it does not declare", %{"template" => "<p>{@price}</p>"}, "@price"},
          {"a type nobody knows", %{"attributes" => [%{"name" => "title", "type" => "map"}]},
           "one of these"},
          {"a name twice", %{"attributes" => [%{"name" => "title"}, %{"name" => "title"}]},
           "twice"},
          {"markup that is not closed", %{"template" => "<div><p>A</div>"}, "could not be read"}
        ] do
      @tag given: given, sentence: sentence
      test what, %{caller: caller, given: given, sentence: sentence} do
        given = Map.merge(%{@hours | "template" => "<p>A</p>"}, given)
        assert unmarked(NewComponent.refused(given, caller)) =~ sentence
      end
    end

    test "nothing, when it is right", %{caller: caller} do
      assert NewComponent.refused(@hours, caller) == nil
    end

    test "the right of the person who asks", ctx do
      reader =
        create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)

      assert "" <> _why = NewComponent.refused(@hours, ctx_of(ctx, reader))
    end
  end

  test "the preview draws it with sample words, and no brace of them is read as code", ctx do
    braces = put_in(@hours, ["attributes", Access.at(0), "default"], "{1 + 1} <b>")
    assert {:ok, document} = NewComponent.preview(braces, ctx.site.id, "a-nonce")
    assert document =~ "{1 + 1} &lt;b&gt;"
    assert document =~ "Late on Friday"
    assert document =~ ~s(nonce="a-nonce")
    assert document =~ "bg-white"

    assert {:error, "" <> _sentence} =
             NewComponent.preview(
               %{@hours | "template" => ~s|<p>{System.halt(0)}</p>|},
               ctx.site.id,
               nil
             )
  end

  test "who may not write a component is not offered it, and hears why", ctx do
    reader = create_user_with_permissions!(["admin:dashboard:runtime:page"], site_id: ctx.site.id)
    document = AssistantPage.open_page!(ctx.page, reader)
    says(ctx, "I can't make one.")
    assert %{state: :asks} = asked!(ctx, document, reader)

    body = JSON.encode!(AI.assert_asked(ctx.stand_in).body)
    refute body =~ "components-add"
    assert body =~ "Make a new component: the person who asks has no right to it."
  end

  test "it is the page editor's alone", ctx do
    {:ok, caller} =
      Caller.builder(%{user: ctx.admin, site_id: ctx.site.id, group: "all", read_only: false})

    refute "components.add" in Enum.map(Catalog.for(caller, "all"), & &1.name)
  end
end
