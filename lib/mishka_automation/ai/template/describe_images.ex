# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.DescribeImages do
  @moduledoc """
  "Describe new images": when an image comes to the media library without a description, a model that
  reads pictures looks at it and writes its alt text, a person reads that beside the picture, and once
  they approve it is saved as the file's description (`runtime:media:update`), which is where the CMS
  keeps what a picture shows. "Ask for changes" goes back to the writing step with the note.

    * An image somebody described as they uploaded it, and any file that is no image, starts nothing.
      Saving the description is a change of the file and not a new one, so it starts nothing either.
    * The picture is the site's own file by its id (`MishkaAutomation.AI.Picture`); its name reaches
      the model between fences (`MishkaAutomation.AI.Fence`).
    * It needs a model that reads pictures: the to-do list says so before the workflow is published
      when the job Fast and cheap has none.
    * The language is one the site publishes in (`MishkaCmsCore.Runtime.Languages.site/1`).
  """

  defmodule Asks do
    @moduledoc "Its questions: the language, who approves, what it may spend and how its card waits."
    use GuardedStruct,
      fragments: [
        MishkaAutomation.Template.Asks.Approver,
        MishkaAutomation.Template.Asks.Card,
        MishkaAutomation.Template.Parts.Asks
      ]

    guardedstruct authorized_fields: true do
      field :language, String.t(),
        default: "en",
        derives:
          "sanitize(trim) validate(string, max_len=10, regex=^[A-Za-z]{2,3}(-[A-Za-z0-9]+)*$)"
    end
  end

  use MishkaAutomation.Template,
    key: "describe_images",
    label: "Describe new images",
    summary:
      "Writes the alt text of every image that is uploaded without one, for you to approve.",
    settings: Asks,
    group: "Content",
    source: "Media",
    icon: "photo",
    tint: :blue,
    usual_cost: "one small model call an image, one more for each change",
    needs: []

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Parts
  alias MishkaAutomation.Template.Questions
  alias MishkaCmsCore.Runtime.Languages

  @event "cms_core:media:any_create"
  @tool "runtime:media:update"
  @letters 300

  @task """
  You write the alt text of pictures on a web site, for people who cannot see them. Say what the \
  picture shows and what matters in it, in one or two short sentences. When it holds words a reader \
  needs, give them. Do not begin with "Image of" or "Picture of". Say only what is there to see: \
  guess no name, place or date.\
  """

  @doc "The CMS event it starts on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The media library's tool its last step calls."
  @spec tool() :: String.t()
  def tool, do: @tool

  @impl true
  def sample_input do
    %{
      "id" => "00000000-0000-4000-8000-000000000000",
      "name" => "blue-mug.jpg",
      "type" => "images",
      "relative_path" => "/uploads/blue-mug.jpg",
      "description" => nil
    }
  end

  @impl true
  def setup_keys(context) do
    [
      [
        name: :language,
        type: :select,
        mode: :search,
        options: Enum.map(Languages.site(context[:site_id]), &{Languages.name(&1), &1}),
        label: gettext("In which language?"),
        required: true
      ],
      Questions.approver_key(context)
    ] ++
      Parts.budget_keys() ++
      [Parts.voice_key(gettext("Such as: name the color of a product, and keep it short"))] ++
      Questions.card_keys()
  end

  @impl true
  def budgets(answers), do: Parts.budgets(answers)

  @impl true
  def describe(answers) do
    gettext("Each new image without a description gets one in {$language}, once approved.",
      language: Languages.name(answers.language)
    )
  end

  @impl true
  def draft(answers) do
    %{
      "meta" => %{"name" => info().label, "description" => describe(answers)},
      "triggers" => [
        %{
          "type" => "event",
          "settings" => %{
            "event" => @event,
            "only_when" => ~s(type is "images" and description is "")
          }
        }
      ],
      "groups" => [
        %{"key" => "look", "name" => gettext("Look at the image"), "x" => 0, "y" => 0},
        %{"key" => "ask", "name" => gettext("Ask a person"), "x" => 360, "y" => 0},
        %{"key" => "keep", "name" => gettext("Save the alt text"), "x" => 720, "y" => 0},
        %{"key" => "nothing", "name" => gettext("No alt text"), "x" => 360, "y" => 300}
      ],
      "steps" => steps(answers),
      "pipes" =>
        [
          %{"from" => "look", "to" => "ask"},
          %{
            "from" => "ask",
            "to" => "keep",
            "on" => "approved",
            "label" => gettext("Approved")
          }
        ] ++ Parts.no_answer("look")
    }
  end

  defp steps(answers) do
    [
      %{
        "id" => "describe",
        "group" => "look",
        "type" => "ai.extract",
        "name" => gettext("Write its alt text"),
        "settings" => %{
          "job" => "fast_cheap",
          "picture" => "{{input.id}}",
          "instructions" => Parts.instructions(@task, answers),
          "prompt" => prompt(answers),
          "max_tokens" => 1024,
          "fields" => [
            %{
              "name" => "text",
              "help" =>
                "The alt text, in the language with the code #{answers.language}, plain text.",
              "most" => @letters
            }
          ]
        }
      },
      %{
        "id" => "approve",
        "group" => "ask",
        "type" => "approval",
        "name" => gettext("Approve the alt text"),
        "settings" =>
          answers
          |> Questions.card(gettext("Save this alt text?"))
          |> Map.merge(%{
            "title" => "{{input.name}}",
            "picture" => "{{input.relative_path}}",
            "body" => "{{steps.describe.output.text}}"
          })
      },
      %{
        "id" => "save",
        "group" => "keep",
        "type" => "cms.tool_call",
        "name" => gettext("Save it with the image"),
        "settings" => %{
          "tool" => @tool,
          "answered_by" => [answers.approver],
          "args" => %{
            "id" => "{{input.id}}",
            "description" => "{{steps.describe.output.text}}"
          }
        }
      },
      Parts.nothing(
        ["describe.output.why", "describe.output.errors"],
        gettext("Say why there is no alt text"),
        gettext("The image was not described:")
      )
    ]
  end

  defp prompt(answers) do
    """
    Write the alt text of this picture in the language with the code #{answers.language}. The name of \
    its file may help you, or say nothing:

    <<<name
    {{input.name}}
    name>>>

    """ <> Parts.ask_again("approve", "describe", ["text"])
  end
end
