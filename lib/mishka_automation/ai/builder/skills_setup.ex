# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Builder.SkillsSetup do
  @moduledoc """
  The Skills chip of an AI step in the Builder (#266): the skills its model may load
  (`MishkaAutomationWeb.AI.Inspector.Picks`), saved as they are changed. It writes the step's
  `skills` and nothing else.
  """
  use Ash.Resource, domain: MishkaAutomation.AI.Builder, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  alias MishkaAutomation.Builder.{AskSetup, SetupForm, Typed}
  alias MishkaAutomationWeb.AI.Inspector.Picks

  mishka_gervaz do
    form do
      identity do
        name :ai_skills_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :skills, Picks do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Skills") end
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept [:skills]
      manual Typed.Kept
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :skills, :map, public?: true
  end

  @impl SetupForm
  @doc "The step's skills, as the value the picker puts."
  def values(settings), do: %{skills: %{"skills" => List.wrap(settings["skills"])}}

  @impl SetupForm
  def ops(id, %{"skills" => %{"skills" => slugs}}, _defaults) when is_list(slugs),
    do: [SetupForm.put(id, "skills", slugs |> Enum.filter(&is_binary/1) |> Enum.uniq())]

  def ops(_id, _values, _defaults), do: []
end
