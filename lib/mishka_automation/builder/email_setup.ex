# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.EmailSetup do
  @moduledoc """
  The Setup of a "Send an email" step (`MishkaAutomation.StepType.SendEmail`): the people who get it,
  searched as those of a "Notify people" step are (`MishkaAutomation.Builder.AskSetup.people/2`), a
  switch for whoever starts the run, and a field for an address, a value of the run or a `role:<name>`;
  then its subject and its text. The three write the step's one `to`
  (`MishkaAutomation.StepType.SendEmail.Recipients`), saved as you type
  (`MishkaAutomation.Builder.Typed`). What is typed for an address and is none is said under its field
  in the Audit's sentence (`Receiver`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  @behaviour MishkaAutomation.Builder.SetupForm

  alias MishkaAutomation.Builder.{AskSetup, SetupForm, Typed}
  alias MishkaAutomation.Shapes
  alias MishkaAutomation.StepType.SendEmail.Recipients

  mishka_gervaz do
    form do
      identity do
        name :email_setup
      end

      source do
        actions do
          create :keep
          read :read
        end

        access :update, false
      end

      fields do
        field :people, :relation do
          resource MishkaCmsCore.Accounts.User
          readonly &AskSetup.looking?/1
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search_multi
          load_action :picker_read
          load &AskSetup.people/2

          ui do
            label fn -> dgettext("mishka_gervaz", "People who get it") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people by name or address") end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "Nobody of this site matches. Anyone else goes under \"Or an address\" below."
              )
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Each gets an email of their own, at the address they confirmed."
              )
            end
          end
        end

        field :starter, :toggle do
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Whoever starts the run") end
          end
        end

        field :to, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Or an address") end
            placeholder fn -> "{{input.email}}" end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "An address, a value of the run, or role:editor for everyone with that role in the project. A comma between two."
              )
            end
          end
        end

        field :subject, :text do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Subject") end
          end
        end

        field :body, :textarea do
          live_errors true
          readonly &AskSetup.looking?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Text") end
            rows 6
          end
        end
      end

      hooks do
        on_validate &Typed.changed/2
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :keep do
      accept :*
      manual Typed.Kept
      validate __MODULE__.Receiver
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :people, {:array, :string}, public?: true
    attribute :starter, :boolean, public?: true, default: false
    attribute :to, :string, public?: true
    attribute :subject, :string, public?: true
    attribute :body, :string, public?: true
  end

  @impl SetupForm
  def values(settings) do
    settings = Shapes.to_data(settings)
    parts = Recipients.parts(settings["to"])

    %{
      people: for({:user, id} <- parts, do: id),
      starter: :starter in parts,
      to:
        parts |> Enum.reject(&(&1 == :starter or match?({:user, _id}, &1))) |> Recipients.text(),
      subject: settings["subject"],
      body: settings["body"]
    }
  end

  @impl SetupForm
  @doc "The three ways to say who gets it, written as one `to`; what the browser did not send stays."
  def ops(id, values, defaults) do
    was = values(defaults[:settings] || %{})

    to =
      [
        starter(Map.get(values, "starter", was.starter)),
        for(id when id not in [nil, ""] <- List.wrap(values["people"]), do: "user:" <> id),
        values |> Map.get("to", was.to) |> to_string() |> String.trim()
      ]
      |> List.flatten()
      |> Enum.reject(&(&1 == ""))
      |> Enum.join(", ")

    texts = for key <- ["subject", "body"], is_map_key(values, key), do: {key, values[key]}
    for {key, value} <- [{"to", to} | texts], do: SetupForm.put(id, key, value)
  end

  defp starter(on?) when on? in [true, "true", "on"], do: "starter"
  defp starter(_off), do: ""

  @impl SetupForm
  def picks, do: [:people]

  @impl SetupForm
  def value_keys, do: ~w(to subject body)
end

defmodule MishkaAutomation.Builder.EmailSetup.Receiver do
  @moduledoc "Says under \"Or an address\" why the step could not write to what is typed there."
  use Ash.Resource.Validation

  alias Ash.Changeset
  alias MishkaAutomation.StepType.SendEmail.Recipients

  @impl true
  def validate(changeset, _opts, _context) do
    case changeset |> Changeset.get_attribute(:to) |> to_string() |> Recipients.refused() do
      nil -> :ok
      sentence -> {:error, field: :to, message: sentence}
    end
  end
end
