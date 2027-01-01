# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.CategoryMoveForm do
  @moduledoc """
  "Where do its skills go?" of the Library's Manage categories (#435): a category that holds skills
  is removed with the one its skills move to (`MishkaAutomation.SkillCategory :destroy`), as the
  person on the page. The page names it in its defaults (`category`).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Library.CategoryMoveForm
  alias MishkaAutomation.Skills.Categories

  mishka_gervaz do
    form do
      identity do
        name :library_category_move
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      fields do
        field :category, :hidden

        field :move_to, :select do
          mode :search
          required true
          options &CategoryMoveForm.targets/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Where do its skills go?") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the categories") end
            empty_text fn -> dgettext("mishka_gervaz", "No category by that name") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "The skills move and the category goes in one step. This cannot be taken back."
              )
            end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Move them and delete") end
          loading_label fn -> dgettext("mishka_gervaz", "Moving…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:category, :move_to]
      manual MishkaAutomation.Library.CategoryMoveForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :category, :uuid, allow_nil?: false, public?: true
    attribute :move_to, :string, allow_nil?: false, public?: true
  end

  @doc "The categories its skills may go to: those shown, without the one that is removed."
  @spec targets(map()) :: [{String.t(), String.t()}]
  def targets(%{current_user: %{site_id: site_id}} = state) do
    removed = state |> Map.get(:defaults) |> Kernel.||(%{}) |> Map.get(:category)

    for entry <- site_id |> Categories.list() |> Categories.offered(),
        entry.value != removed,
        do: {entry.name, entry.value}
  end
end

defmodule MishkaAutomation.Library.CategoryMoveForm.Save do
  @moduledoc "Saves `MishkaAutomation.Library.CategoryMoveForm`: the skills move and the category is removed."

  use Ash.Resource.ManualCreate

  alias MishkaAutomation.{Scope, SkillCategory}

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    %{category: id, move_to: move_to} = Map.merge(changeset.data, changeset.attributes)

    with {:ok, category} <- Ash.get(SkillCategory, id, actor: actor, tenant: actor.site_id),
         :ok <- Scope.destroy(category, :destroy, actor, %{move_to: move_to}) do
      {:ok, struct(changeset.resource, %{id: id, category: id, move_to: move_to})}
    end
  end
end
