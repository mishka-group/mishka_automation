# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills.CategoriesTest do
  @moduledoc """
  A site's own categories of skills (#435): one list from the shipped, the added and the plugins'
  ones, in the site's order; a name that is there is refused; a skill is written into one, a new one
  among them; a removed one gives its skills to another and loses none; one site never reads or takes
  another's.
  """
  # A plugin's skills are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Resources.Changes.SkillCategoryChanged
  alias MishkaAutomation.{Scope, Skill, SkillCategory, SkillCategoryOrder, Skills}
  alias MishkaAutomation.Skills.Categories

  defmodule Shelf do
    @moduledoc "A plugin whose skills name the categories the test says."

    def call(%{skills: skills} = state) do
      mine =
        for {slug, category} <- Application.get_env(:mishka_automation, __MODULE__, []) do
          text = "---\nname: #{slug}\ndescription: Any.\n---\nBe kind."
          %{category: category, files: [%{path: "SKILL.md", text: text}]}
        end

      {:reply, %{state | skills: skills ++ mine}}
    end
  end

  doctest Categories

  setup :automation_site

  setup ctx do
    %{
      master: create_user_with_permissions!(["admin:dashboard:*"]),
      reader:
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )
    }
  end

  defp add!(name, ctx), do: MishkaAutomation.add_skill_category!(name, opts(ctx))

  defp files(slug),
    do: [%{path: "SKILL.md", text: "---\nname: #{slug}\ndescription: Any.\n---\nBe kind."}]

  defp skill(slug, attrs, ctx),
    do: MishkaAutomation.create_skill(Map.put(attrs, :files, files(slug)), opts(ctx))

  defp skill!(slug, category, ctx) do
    {:ok, skill} = skill(slug, %{category: category}, ctx)
    skill
  end

  defp arrange!(params, ctx) do
    fields = Map.keys(params) ++ [:updated_at]
    MishkaAutomation.arrange_skill_categories!(params, [upsert_fields: fields] ++ opts(ctx))
  end

  defp names(site_id), do: site_id |> Categories.list() |> Enum.map(& &1.name)
  defp of(skill), do: Ash.get!(Skill, skill.id, authorize?: false).category

  defp said({:error, error}),
    do:
      error
      |> Ash.Error.to_error_class()
      |> Map.get(:errors)
      |> Enum.map_join(" ", &Exception.message/1)
      |> unmarked()

  # Ships the skills the test says, `{slug, category}`, until it says others.
  defp plugins!(skills) do
    plug_in(MishkaAutomation.Events.skills(), Shelf)
    Application.put_env(:mishka_automation, Shelf, skills)
    on_exit(fn -> Application.delete_env(:mishka_automation, Shelf) end)
  end

  describe "the list" do
    test "is the shipped ones, then the site's, and no other site's", ctx do
      marketing = add!("  Customer   care ", ctx)
      other = create_site!()

      assert marketing.name == "Customer care"
      assert names(ctx.site.id) == ["Writing", "Engineering", "Support", "Customer care"]
      assert names(other.id) == ["Writing", "Engineering", "Support"]
      assert names(nil) == ["Writing", "Engineering", "Support"]
    end

    test "a master's own for every site is in each, told apart from a site's of that name", ctx do
      add!("Marketing", ctx)

      {:ok, _everywhere} =
        Scope.create(SkillCategory, :create, %{name: "marketing"}, ctx.master, nil)

      assert "marketing" in names(create_site!().id)
      assert ["marketing (every site)", "Marketing"] = ctx.site.id |> names() |> Enum.drop(3)
    end

    test "keeps the order and the hidden ones, a site's over the one for every site", ctx do
      %{id: id} = add!("Marketing", ctx)
      other = create_site!()

      {:ok, _order} =
        Scope.create(
          SkillCategoryOrder,
          :save,
          %{places: ["support"], hidden: ["writing"]},
          ctx.master,
          nil
        )

      assert names(other.id) == ["Support", "Writing", "Engineering"]
      assert [_support, %{name: "Writing", hidden?: true} | _rest] = Categories.list(other.id)
      assert Categories.first(Categories.list(other.id)) == "support"

      arrange!(%{places: [id, "engineering"]}, ctx)
      assert names(ctx.site.id) == ["Marketing", "Engineering", "Writing", "Support"]
      assert %{hidden?: true} = ctx.site.id |> Categories.list() |> Categories.find("writing")

      arrange!(%{hidden: []}, ctx)
      refute ctx.site.id |> Categories.list() |> Enum.any?(& &1.hidden?)
      assert ["Marketing" | _rest] = names(ctx.site.id)
    end

    test "a plugin's category falls into the one of that name, or is its own while it is there",
         ctx do
      add!("Customer care", ctx)
      plugins!([{"shop-tone", "Shop  floor"}, {"care-tone", "customercare"}])

      assert names(ctx.site.id) |> Enum.drop(3) == ["Customer care", "Shop floor"]
      assert %{cards: cards, categories: categories} = Skills.library(ctx.site.id)
      care = Enum.find(categories, &(&1.name == "Customer care"))
      assert %{cat: cat} = Enum.find(cards, &(&1.id == "care-tone"))
      assert {cat, care.count} == {care.value, 1}

      kept = skill!("floor-rules", "shop floor", ctx)
      plugins!([])
      assert "Shop floor" in names(ctx.site.id)
      refute "Shop floor" in names(create_site!().id)

      MishkaAutomation.new_skill_version!(
        kept,
        %{files: files("floor-rules"), category: "writing", opened: opened(kept)},
        opts(ctx)
      )

      refute "Shop floor" in names(ctx.site.id)
    end
  end

  defp opened(skill) do
    %{versions: [version | _older]} = Ash.load!(skill, :versions, authorize?: false)
    version.id
  end

  describe "a name" do
    test "that is there is refused in any case and spacing, against all four kinds", ctx do
      add!("Customer care", ctx)
      plugins!([{"shop-tone", "Shop floor"}])
      {:ok, _one} = Scope.create(SkillCategory, :create, %{name: "Legal"}, ctx.master, nil)

      for name <- ["customerCARE", " WRITING ", "shopfloor", "le gal"] do
        assert name |> MishkaAutomation.add_skill_category(opts(ctx)) |> said() =~
                 "is there already"
      end

      arrange!(%{hidden: ["writing"]}, ctx)

      assert "writing" |> MishkaAutomation.add_skill_category(opts(ctx)) |> said() =~
               "hidden. Show it under Manage categories"
    end

    test "is plain text with a letter, and no longer than the limit", ctx do
      for {name, why} <- [
            {"<b>Bold</b>", "plain text"},
            {"---", "a letter or a digit"},
            {String.duplicate("a", 41), "at most 40"}
          ] do
        assert name |> MishkaAutomation.add_skill_category(opts(ctx)) |> said() =~ why
      end

      assert %{name: "مراقبت از مشتری"} = add!("مراقبت از مشتری", ctx)
    end

    test "of the 31st is refused, and both limits are a developer's option", ctx do
      Application.put_env(:mishka_automation, Categories, most: 2, name_length: 5)
      on_exit(fn -> Application.delete_env(:mishka_automation, Categories) end)
      add!("One", ctx)
      add!("Two", ctx)

      assert "Three" |> MishkaAutomation.add_skill_category(opts(ctx)) |> said() =~
               "At most 2 categories"

      assert "Longer" |> MishkaAutomation.add_skill_category(opts(ctx)) |> said() =~ "At most 2"

      assert {:ok, _another_site} =
               Scope.create(SkillCategory, :create, %{name: "One"}, ctx.master, create_site!().id)
    end

    test "a rename touches no skill, and may change only the case", ctx do
      category = add!("marketing", ctx)
      skill = skill!("launch", "marketing", ctx)

      assert %{name: "Marketing"} =
               MishkaAutomation.rename_skill_category!(category, "Marketing", opts(ctx))

      assert of(skill) == category.id

      assert category |> MishkaAutomation.rename_skill_category("Support", opts(ctx)) |> said() =~
               "is there already"
    end
  end

  describe "a skill" do
    test "goes where its name or value says, and with neither to the first one shown", ctx do
      category = add!("Marketing", ctx)
      assert skill!("one", "MARKETING", ctx).category == category.id
      assert skill!("two", category.id, ctx).category == category.id
      assert skill!("three", "Support", ctx).category == "support"

      arrange!(%{hidden: ["writing"]}, ctx)
      assert {:ok, %{category: "engineering"}} = skill("four", %{}, ctx)
    end

    test "adds the category it names as new, or uses the one that is there", ctx do
      assert {:ok, %{category: id}} = skill("one", %{new_category: "Marketing"}, ctx)

      assert %{name: "Marketing", site_id: site_id} =
               Ash.get!(SkillCategory, id, authorize?: false)

      assert site_id == ctx.site.id
      assert {:ok, %{category: ^id}} = skill("two", %{new_category: "MARKETING "}, ctx)

      assert "three" |> skill(%{new_category: "<i>x</i>"}, ctx) |> said() =~ "plain text"
      refute "x" in names(ctx.site.id)
    end

    test "that is refused adds no category", ctx do
      skill!("one", "writing", ctx)
      assert {:error, _taken} = skill("one", %{new_category: "Marketing"}, ctx)
      refute "Marketing" in names(ctx.site.id)
    end

    test "of an unknown category, another site's among them, is told the names and how to add one",
         ctx do
      theirs = create_site!()

      {:ok, %{id: secret}} =
        Scope.create(SkillCategory, :create, %{name: "Secret plans"}, ctx.master, theirs.id)

      for given <- ["Marketing", secret, "Secret plans"] do
        refused = "one" |> skill(%{category: given}, ctx) |> said()
        assert refused =~ "Writing, Engineering, Support"
        assert refused =~ "new_category"
      end
    end

    test "keeps what a step reads of it whatever its category", ctx do
      skill = skill!("tone", "writing", ctx)
      MishkaAutomation.skill_go_live!(skill, 1, %{unchecked: true}, opts(ctx))
      {:ok, before} = Skills.live(ctx.site.id, ["tone"])

      add!("Marketing", ctx)

      skill
      |> Ash.Changeset.for_update(:sort, %{category: "support"})
      |> Ash.update!(authorize?: false)

      assert Skills.live(ctx.site.id, ["tone"]) == {:ok, before}
    end
  end

  describe "removing one" do
    test "needs a place for its skills, moves them all and says how many", ctx do
      category = add!("Marketing", ctx)
      skills = for slug <- ["one", "two"], do: skill!(slug, "marketing", ctx)

      assert category |> MishkaAutomation.remove_skill_category(opts(ctx)) |> said() =~
               "holds skills"

      for wrong <- ["Nowhere", "Marketing"] do
        assert category
               |> MishkaAutomation.remove_skill_category(%{move_to: wrong}, opts(ctx))
               |> said() =~ "no such category"
      end

      assert Enum.map(skills, &of/1) == [category.id, category.id]
      ref = watch_telemetry([SkillCategoryChanged.event()])

      :ok = MishkaAutomation.remove_skill_category(category, %{move_to: "Support"}, opts(ctx))
      assert_received {_event, ^ref, %{skills: 2}, %{act: :destroy}}
      assert Enum.map(skills, &of/1) == ["support", "support"]
      refute "Marketing" in names(ctx.site.id)
    end

    test "an empty one goes alone, and one for every site moves the skills of each", ctx do
      assert :ok = "Empty" |> add!(ctx) |> MishkaAutomation.remove_skill_category(opts(ctx))

      {:ok, everywhere} = Scope.create(SkillCategory, :create, %{name: "Legal"}, ctx.master, nil)
      skill = skill!("terms", "legal", ctx)

      assert {:error, _not_theirs} =
               MishkaAutomation.remove_skill_category(
                 everywhere,
                 %{move_to: "writing"},
                 opts(ctx)
               )

      assert of(skill) == everywhere.id
      assert :ok = Scope.destroy(everywhere, :destroy, ctx.master, %{move_to: "writing"})
      assert of(skill) == "writing"
    end

    test "a second time, or to one that is gone, is refused with a sentence", ctx do
      [one, two] = for name <- ["One", "Two"], do: add!(name, ctx)
      :ok = MishkaAutomation.remove_skill_category(two, opts(ctx))

      engine = [authorize?: false, tenant: ctx.site.id]

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.remove_skill_category(two, opts(ctx))

      assert two |> MishkaAutomation.remove_skill_category(engine) |> said() =~ "is gone"

      assert one
             |> MishkaAutomation.remove_skill_category(%{move_to: two.id}, opts(ctx))
             |> said() =~ "no such category"
    end

    test "while a skill is written into it, the skill is refused with what is there", ctx do
      category = add!("Marketing", ctx)

      writing =
        Ash.Changeset.for_create(
          Skill,
          :create,
          %{category: "marketing", files: files("late")},
          opts(ctx)
        )

      :ok = MishkaAutomation.remove_skill_category(category, opts(ctx))
      assert writing |> Ash.create() |> said() =~ "removed just now. There are Writing"
    end
  end

  describe "who may" do
    test "a reader of workflows reads the list and writes nothing", ctx do
      reader = [actor: ctx.reader, tenant: ctx.site.id]

      assert ["Writing" | _rest] =
               reader |> MishkaAutomation.list_skill_categories!() |> Enum.map(& &1.name)

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.add_skill_category("Mine", reader)

      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.arrange_skill_categories(%{hidden: ["writing"]}, reader)
    end

    test "a site admin arranges the site's list, never the one for every site", ctx do
      assert {:error, _not_a_master} =
               SkillCategory
               |> Ash.Changeset.for_create(:master_create, %{name: "All"}, actor: ctx.admin)
               |> Ash.create()

      refute "All" in names(nil)
    end

    test "one category stays shown", ctx do
      assert %{hidden: Enum.map(Categories.list(ctx.site.id), & &1.value)}
             |> MishkaAutomation.arrange_skill_categories(opts(ctx))
             |> said() =~ "One category stays shown"
    end

    test "an agent's read is the offered list, a hidden one left out", ctx do
      add!("Marketing", ctx)
      arrange!(%{hidden: ["engineering"]}, ctx)

      assert ["Writing", "Support", "Marketing"] =
               ctx |> opts() |> MishkaAutomation.list_skill_categories!() |> Enum.map(& &1.name)
    end
  end

  describe "the Library's read" do
    test "counts each category in one query however many there are", ctx do
      for name <- ["Zebra", "Two", "Three"], do: add!(name, ctx)
      skill!("one", "zebra", ctx)

      bare = create_site!()
      {_read, few} = queries(fn -> Skills.library(bare.id) end)
      {read, many} = queries(fn -> Skills.library(ctx.site.id) end)

      assert %{count: 1} = Enum.find(read.categories, &(&1.name == "Zebra"))
      assert length(many) == length(few)
      assert %{found: 1} = Skills.library(ctx.site.id, q: "zebra", per: 20)
      assert %{found: all, all: all} = Skills.library(ctx.site.id, category: "gone", per: 20)
    end
  end
end
